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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import md.moldsign.core.BridgeNameRelay
import md.moldsign.core.BridgeServer
import kotlin.coroutines.resume
import kotlin.coroutines.suspendCoroutine

/**
 * The WebView override is process-wide. Observe the application's effective proxy for its lifetime.
 *
 * Without a system proxy the override sends one host, the bridge's own name, through [BridgeNameRelay] in
 * this app: a router with DNS rebind protection drops that name's answer (127.0.0.1), and the page would
 * find no card although the bridge runs. Every other address stays direct.
 */
internal class PortalBrowserProxy private constructor(context: Context, private val controller: ProxyController) {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val executor = ContextCompat.getMainExecutor(context)
    private val scope = MainScope()
    private val lock = Mutex()
    private val relay = BridgeNameRelay()
    private val relaySupported = WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE_REVERSE_BYPASS)
    private var lastProcessed: Pair<ProxyInfo?, Int>? = null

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
            // Started again here if its socket was closed; the port is part of what the override says.
            val relayPort = if (!relaySupported) -1 else withContext(Dispatchers.IO) {
                runCatching { relay.start() }.getOrDefault(-1)
            }
            val state = settings to relayPort
            if (state == lastProcessed) return@withLock

            // A proxy change can arrive while the provider applies the previous one. Wait for
            // its completion and recheck the current network before releasing a new WebView.
            suspendCoroutine<Unit> { continuation ->
                val complete = Runnable { continuation.resume(Unit) }
                try {
                    val config = configuration(settings, relayPort)
                    if (config == null) controller.clearProxyOverride(executor, complete)
                    else controller.setProxyOverride(config, executor, complete)
                } catch (_: IllegalArgumentException) {
                    // A provider can reject a device-specific bypass pattern. Restore the
                    // entire system policy rather than dropping that exclusion or going direct.
                    controller.clearProxyOverride(executor, complete)
                }
            }
            lastProcessed = state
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

        private const val BRIDGE = "https://${BridgeNameRelay.HOST}:${BridgeServer.DEFAULT_TLS_PORT}"

        /**
         * @param relayPort where [BridgeNameRelay] listens, or -1 without it (an older WebView).
         * @return null to leave WebView under the system's own proxy policy.
         */
        internal fun configuration(settings: ProxyInfo?, relayPort: Int = -1): ProxyConfig? {
            if (settings == null) {
                if (relayPort !in 1..65535) return null
                // "Reverse bypass": the listed address is the only one that takes the proxy.
                return ProxyConfig.Builder()
                    .addProxyRule("http://127.0.0.1:$relayPort", ProxyConfig.MATCH_HTTPS)
                    .addBypassRule(BRIDGE)
                    .setReverseBypassEnabled(true)
                    .build()
            }
            // With a system proxy the bridge's name stays direct, as before: one override cannot send
            // one host to the relay and the rest to another proxy.
            if (settings.pacFileUrl != Uri.EMPTY || settings.port !in 1..65535) return null
            val host = settings.host?.takeIf { it.isNotBlank() } ?: return null
            val authority = if (':' in host && !host.startsWith('[')) "[$host]" else host
            val builder = ProxyConfig.Builder().addProxyRule("http://$authority:${settings.port}")
            for (pattern in settings.exclusionList.orEmpty()) {
                if (pattern.isNotBlank()) builder.addBypassRule(pattern.trim())
            }
            // WebView already exempts numeric loopback addresses. The portal uses this DNS alias.
            return builder.addBypassRule(BRIDGE).build()
        }
    }
}
