package md.moldsign.app.infrastructure

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Proxy
import android.net.ProxyInfo
import android.net.Uri
import androidx.annotation.MainThread
import androidx.core.content.ContextCompat
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import md.moldsign.core.BridgeServer
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine

/** The WebView override is process-wide. Observe the application's effective proxy for its lifetime. */
internal class PortalBrowserProxy private constructor(context: Context, private val controller: ProxyController) {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val executor = ContextCompat.getMainExecutor(context)
    private val scope = MainScope()
    private val lock = Mutex()
    private var lastProcessed: ProxyInfo? = null

    init {
        // PROXY_CHANGE_ACTION is a protected system broadcast. Read the effective OS settings again.
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                scope.launch { synchronize() }
            }
        }
        ContextCompat.registerReceiver(context, receiver, IntentFilter(Proxy.PROXY_CHANGE_ACTION),
            ContextCompat.RECEIVER_EXPORTED)
    }

    private suspend fun synchronize() = lock.withLock {
        while (true) {
            val settings = connectivity?.defaultProxy
            if (settings == lastProcessed) return@withLock

            // A proxy change can arrive while the provider applies the previous one. Wait for
            // its completion and recheck the current network before releasing a new WebView.
            suspendCoroutine<Unit> { continuation ->
                val complete = Runnable { continuation.resume(Unit) }
                try {
                    val config = configuration(settings)
                    if (config == null) controller.clearProxyOverride(executor, complete)
                    else controller.setProxyOverride(config, executor, complete)
                } catch (_: IllegalArgumentException) {
                    // A provider can reject a device-specific bypass pattern. Restore the
                    // entire system policy rather than dropping that exclusion or going direct.
                    controller.clearProxyOverride(executor, complete)
                }
            }
            lastProcessed = settings
        }
    }

    companion object {
        private var instance: PortalBrowserProxy? = null

        @MainThread
        suspend fun prepare(context: Context) {
            if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) return
            val proxy = instance ?: PortalBrowserProxy(context.applicationContext, ProxyController.getInstance())
                .also { instance = it }
            proxy.synchronize()
        }

        internal fun configuration(settings: ProxyInfo?): ProxyConfig? {
            if (settings == null || settings.pacFileUrl != Uri.EMPTY || settings.port !in 1..65535) return null
            val host = settings.host?.takeIf { it.isNotBlank() } ?: return null
            val authority = if (':' in host && !host.startsWith('[')) "[$host]" else host
            val builder = ProxyConfig.Builder().addProxyRule("http://$authority:${settings.port}")
            for (pattern in settings.exclusionList.orEmpty()) {
                if (pattern.isNotBlank()) builder.addBypassRule(pattern.trim())
            }
            // WebView already exempts numeric loopback addresses. The portal uses this DNS alias.
            return builder.addBypassRule("https://localhost.cts.md:${BridgeServer.DEFAULT_TLS_PORT}").build()
        }
    }
}
