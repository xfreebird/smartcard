package md.moldsign.app.infrastructure

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** D-21: the files an earlier build's in-app browser left behind, and nothing else. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class LeftoverBrowserDataTest {
    private val app: Application get() = ApplicationProvider.getApplicationContext()

    private fun file(root: File, path: String) = File(root, path).apply {
        parentFile!!.mkdirs()
        writeText(path)
    }

    @Test fun removesTheBrowsersProfileCachesAndPreferences() {
        val leftovers = listOf(
            file(app.dataDir, "app_webview/Default/Cookies"),
            file(app.dataDir, "app_webview/Default/Local Storage/leveldb/000003.log"),
            file(app.dataDir, "app_webview_other/Default/Cookies"),
            file(app.cacheDir, "WebView/Default/HTTP Cache/Cache_Data/index"),
            file(app.cacheDir, "org.chromium.android_webview/index"),
            file(app.dataDir, "shared_prefs/WebViewChromiumPrefs.xml"),
        )
        val kept = listOf(
            file(app.dataDir, "shared_prefs/settings.xml"),
            file(app.dataDir, "shared_prefs/browser-launcher.xml"),
            file(app.dataDir, "app_webviews/note"),
            file(app.filesDir, "signed/contract-semnat.pdf"),
            file(app.cacheDir, "shared/session/one/document.pdf"),
        )
        assertTrue(LeftoverBrowserData.remove(app))
        assertEquals(emptyList<File>(), leftovers.filter { it.exists() })
        assertFalse(File(app.dataDir, "app_webview").exists())
        assertFalse(File(app.dataDir, "app_webview_other").exists())
        assertFalse(File(app.cacheDir, "WebView").exists())
        assertEquals(kept, kept.filter { it.isFile })
    }

    @Test fun nothingToRemoveIsNotAFailure() {
        assertTrue(LeftoverBrowserData.locations(app).none { it.exists() })
        assertTrue(LeftoverBrowserData.remove(app))
    }
}
