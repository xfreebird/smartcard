package md.moldsign.app.infrastructure

import android.webkit.WebSettings
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewFeature

/**
 * Desktop mode of one web view, the way a browser's "Desktop site" does it (AND-18), for the one page that needs
 * it: MPass lists the identity card only for a desktop browser ([DesktopLoginPolicy]).
 *
 * Everywhere else the web view stays what it is. A web view cannot be a convincing desktop browser: its brand
 * still says "Android WebView". Cloudflare's human check takes the person's answer and then refuses the result
 * from such a browser, again and again; the same check passes in the same web view left alone.
 *
 * While the mode is on it tells one story: the user agent keeps the real engine version and the client hints say
 * desktop too. The brands stay the web view's own.
 */
internal class DesktopBrowserMode(private val settings: WebSettings) {
    // Read before any override: afterwards the web view no longer reports its own values.
    private val stockAgent: String? = settings.userAgentString
    private val stockHints: UserAgentMetadata? =
        if (WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) {
            WebSettingsCompat.getUserAgentMetadata(settings)
        } else null

    var isOn = false
        private set

    fun enter() {
        if (isOn) return
        isOn = true
        settings.userAgentString = userAgent(stockAgent)
        // An older web view keeps its mobile hints; nothing in the app can change them there.
        stockHints?.let {
            WebSettingsCompat.setUserAgentMetadata(settings, UserAgentMetadata.Builder(it)
                .setPlatform("Linux").setPlatformVersion("").setModel("").setMobile(false)
                .setArchitecture("x86").setBitness(64).setWow64(false)
                .build())
        }
    }

    fun leave() {
        if (!isOn) return
        isOn = false
        settings.userAgentString = null // the web view's own again
        stockHints?.let { WebSettingsCompat.setUserAgentMetadata(settings, it) }
    }

    companion object {
        private val engine = Regex("""Chrome/(\d+)""")

        /** For a web view whose own user agent cannot be read: the earlier fixed value. */
        internal const val FALLBACK_MAJOR = "131"

        /** The desktop user agent for a web view whose own user agent is [stock]: same engine version, reduced form. */
        fun userAgent(stock: String?): String {
            val major = stock?.let { engine.find(it)?.groupValues?.get(1) } ?: FALLBACK_MAJOR
            return "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$major.0.0.0 Safari/537.36"
        }
    }
}
