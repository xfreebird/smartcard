package md.moldsign.app

import android.app.Instrumentation
import android.os.SystemClock
import android.webkit.WebView
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import md.moldsign.app.infrastructure.PortalBrowserProxy
import md.moldsign.core.BridgeNameRelay
import md.moldsign.core.BridgeOriginPolicy
import md.moldsign.core.BridgeServer
import md.moldsign.core.BridgeTls
import java.net.BindException
import java.net.InetAddress

/**
 * Real WebView check: a page reaches the bridge by its name through the relay in the app, whatever the
 * network answers for that name. Uses the bridge's own HTTPS listener with its default routes; no card.
 */
internal class BridgeNameRouteIntegration(private val runner: Instrumentation) {
    private val html = """<!doctype html><html><head><title>asking</title></head><body><script>
        fetch('https://${BridgeNameRelay.HOST}:${BridgeServer.DEFAULT_TLS_PORT}/certificates', {mode: 'no-cors'})
          .then(function () { return 'reached'; }, function (e) { return 'failed: ' + e; })
          .then(function (t) { document.title = t; });
        </script></body></html>"""

    fun run(): String {
        check(WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE_REVERSE_BYPASS)) {
            "The relay needs an updated WebView provider"
        }
        val server = BridgeServer(BridgeOriginPolicy.bundled(), port = BridgeServer.DEFAULT_TLS_PORT,
            tls = BridgeTls.vendorContext())
        // The app's own bridge may already hold the port on this device; the relay then joins that one.
        try { server.start() } catch (_: BindException) {}
        try {
            // What the device's own resolver says, to tell a pass with the relay from a pass without it.
            val resolved = runCatching { InetAddress.getByName(BridgeNameRelay.HOST).isLoopbackAddress }.getOrDefault(false)
            val before = ask()
            // The control: where the network drops the name, a page without the relay must not get through.
            check(resolved || before.startsWith("failed")) { "Without the relay the page got through: $before" }
            runBlocking { withContext(Dispatchers.Main) { PortalBrowserProxy.prepare(runner.targetContext) } }
            val after = ask()
            check(after == "reached") { "The page did not reach the bridge by its name: $after" }
            return "PASS: a WebView page reached the bridge by its name through the relay " +
                "(the device's resolver ${if (resolved) "answers" else "does not answer"} that name; " +
                "without the relay: ${before.substringBefore(':')})"
        } finally {
            server.close()
        }
    }

    /** Loads the page in a new WebView and returns what it reports: `reached` or `failed: …`. */
    private fun ask(): String {
        lateinit var web: WebView
        runner.runOnMainSync {
            web = WebView(runner.targetContext).apply { settings.javaScriptEnabled = true }
            web.loadDataWithBaseURL("https://msign.gov.md/", html, "text/html", "UTF-8", null)
        }
        try {
            var title = ""
            val deadline = SystemClock.elapsedRealtime() + 30_000
            while (SystemClock.elapsedRealtime() < deadline) {
                runner.runOnMainSync { title = web.title.orEmpty() }
                if (title == "reached" || title.startsWith("failed")) return title
                SystemClock.sleep(200)
            }
            return "failed: no answer in 30 s ($title)"
        } finally {
            runner.runOnMainSync { web.destroy() }
        }
    }
}
