package md.moldsign.app

import android.app.Instrumentation
import android.os.SystemClock
import android.webkit.WebView
import androidx.webkit.WebViewFeature
import md.moldsign.app.infrastructure.DesktopBrowserMode

/**
 * Real WebView check of the in-app browser's desktop mode (AND-18). Left alone, the web view says what it is.
 * With the mode on, the user agent and the client hints tell the same desktop story with the real engine version.
 * With the mode off again, it is itself again: the portal a person returns to must see the browser it saw before.
 */
internal class BrowserIdentityIntegration(private val runner: Instrumentation) {
    private data class Told(val agent: String, val mobile: String, val platform: String, val engine: String)

    fun run(): String {
        lateinit var web: WebView
        lateinit var mode: DesktopBrowserMode
        runner.runOnMainSync {
            web = WebView(runner.targetContext).apply { settings.javaScriptEnabled = true }
            mode = DesktopBrowserMode(web.settings)
        }
        try {
            val stock = ask(web, "first")
            check(stock.agent.contains("Android") && !stock.agent.contains("X11")) { "Not the web view's own user agent: ${stock.agent}" }
            runner.runOnMainSync { mode.enter() }
            val desktop = ask(web, "desktop")
            check(desktop.agent.contains("(X11; Linux x86_64)") && !desktop.agent.contains("Android") && !desktop.agent.contains("Mobile")) {
                "Not a desktop user agent: ${desktop.agent}"
            }
            runner.runOnMainSync { mode.leave() }
            val again = ask(web, "again")
            check(again == stock) { "After desktop mode the web view is not itself again: $again, before: $stock" }
            if (!WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) {
                return "PASS: desktop user agent on and off; this WebView cannot change its client hints"
            }
            check(desktop.mobile == "false" && desktop.platform == "Linux") {
                "The client hints contradict the desktop user agent: mobile=${desktop.mobile}, platform=${desktop.platform}"
            }
            check(desktop.engine.isNotEmpty() && desktop.agent.contains("Chrome/${desktop.engine}.0.0.0")) {
                "The user agent names another engine version than the client hints (${desktop.engine}): ${desktop.agent}"
            }
            check(stock.platform == "Android") { "The web view's own client hints name ${stock.platform}" }
            return "PASS: desktop mode says desktop Linux in the user agent and the client hints (engine ${desktop.engine}); " +
                "before and after it the web view says what it is (Android, mobile=${stock.mobile})"
        } finally {
            runner.runOnMainSync { web.destroy() }
        }
    }

    /** Loads a page that reports the user agent and the client hints; [round] keeps the answers apart. */
    private fun ask(web: WebView, round: String): Told {
        val html = """<!doctype html><html><head><title>asking</title></head><body><script>
            var hints = navigator.userAgentData;
            var engine = hints ? (hints.brands.filter(function (b) { return b.brand === 'Chromium'; })[0] || {}).version : '';
            document.title = ['$round', navigator.userAgent, hints ? hints.mobile : '', hints ? hints.platform : '', engine].join('|');
            </script></body></html>"""
        // An HTTPS origin: pages read client hints only in a secure context.
        runner.runOnMainSync { web.loadDataWithBaseURL("https://msign.gov.md/", html, "text/html", "UTF-8", null) }
        var title = ""
        val deadline = SystemClock.elapsedRealtime() + 30_000
        while (SystemClock.elapsedRealtime() < deadline && !title.startsWith("$round|")) {
            runner.runOnMainSync { title = web.title.orEmpty() }
            SystemClock.sleep(200)
        }
        check(title.startsWith("$round|")) { "The page did not answer in 30 s ($title)" }
        val (agent, mobile, platform, engine) = title.split('|').drop(1)
        return Told(agent, mobile, platform, engine)
    }
}
