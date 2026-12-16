package md.moldsign.app.infrastructure

import android.content.Context
import java.io.File

/**
 * What the in-app browser of an earlier build stored on the phone: the system WebView's profile (cookies, site
 * data, saved state), its caches and its preferences. The AppGallery edition has no in-app browser and no screen
 * that could clear this, so it removes the files themselves (D-21). Nothing here loads the WebView.
 */
object LeftoverBrowserData {
    fun locations(context: Context): List<File> {
        val data = context.dataDir
        val profiles = data.listFiles { file -> file.isDirectory && (file.name == "app_webview" || file.name.startsWith("app_webview_")) }
        return profiles.orEmpty().toList() + listOf(
            File(context.cacheDir, "WebView"),
            File(context.cacheDir, "org.chromium.android_webview"),
            File(data, "shared_prefs/WebViewChromiumPrefs.xml"),
        )
    }

    /** True when nothing of it is left. */
    fun remove(context: Context): Boolean = locations(context).map { !it.exists() || it.deleteRecursively() }.all { it }
}
