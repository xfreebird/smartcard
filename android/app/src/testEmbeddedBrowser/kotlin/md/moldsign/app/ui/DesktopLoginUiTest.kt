package md.moldsign.app.ui

import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import md.moldsign.app.infrastructure.DesktopBrowserMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/**
 * The in-app browser and MPass's list of sign-in methods (AND-18): the page callbacks are the web view's own
 * client, called here as the web view calls it. Robolectric loads no page.
 */
class DesktopLoginUiTest : AppUiTest() {
    private val list = "https://mpass.gov.md/login/saml"

    private fun webView(root: View): WebView? = when (root) {
        is WebView -> root
        is ViewGroup -> (0 until root.childCount).firstNotNullOfOrNull { webView(root.getChildAt(it)) }
        else -> null
    }

    private fun desktop(view: WebView) = view.settings.userAgentString.orEmpty().contains("X11; Linux")

    @Test fun mpassListIsAskedAgainOnceAsADesktopPageAndTheBrowserGoesBackToItself() {
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use { scenario ->
            awaitText(string(md.moldsign.app.R.string.browser_home))
            scenario.onActivity { activity ->
                val view = assertNotNullView(webView(activity.window.decorView))
                val client = shadowOf(view).webViewClient
                assertFalse("a portal's page is read as the phone's web view", desktop(view))

                // The portal's form POST has loaded MPass's short list.
                client.onPageStarted(view, list, null)
                client.onPageFinished(view, list)
                assertTrue(desktop(view))
                assertEquals(DesktopBrowserMode.userAgent(""), view.settings.userAgentString)
                assertEquals("location.replace(\"https:\\/\\/mpass.gov.md\\/login\\/saml\")", shadowOf(view).lastEvaluatedJavascript)

                // MPass answers the desktop request by sending the browser to its full list.
                client.onPageStarted(view, "https://mpass.gov.md/login", null)
                client.onPageFinished(view, "https://mpass.gov.md/login")
                assertFalse("the card page and every other site get the phone's web view again", desktop(view))

                // That list is not asked for a second time.
                val before = shadowOf(view).lastEvaluatedJavascript
                client.onPageStarted(view, "https://mpass.gov.md/login", null)
                client.onPageFinished(view, "https://mpass.gov.md/login")
                assertFalse(desktop(view))
                assertEquals(before, shadowOf(view).lastEvaluatedJavascript)
            }
        }
    }

    @Test fun leavingForAnotherPageWhileTheDesktopPageLoadsEndsTheDesktopMode() {
        launch("one", "browser") { putExtra("capture_dialog", "browser-window") }.use { scenario ->
            awaitText(string(md.moldsign.app.R.string.browser_home))
            scenario.onActivity { activity ->
                val view = assertNotNullView(webView(activity.window.decorView))
                val client = shadowOf(view).webViewClient
                client.onPageStarted(view, list, null)
                client.onPageFinished(view, list)
                assertTrue(desktop(view))
            }
            // The person reloads before the desktop page has come.
            clickDescription(string(md.moldsign.app.R.string.browser_reload))
            scenario.onActivity { activity ->
                assertFalse(desktop(assertNotNullView(webView(activity.window.decorView))))
            }
        }
    }

    private fun assertNotNullView(view: WebView?): WebView {
        assertNotNull("the in-app browser shows a web view", view)
        return view!!
    }
}
