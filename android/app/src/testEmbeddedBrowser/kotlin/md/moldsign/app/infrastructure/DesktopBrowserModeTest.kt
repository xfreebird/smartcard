package md.moldsign.app.infrastructure

import android.webkit.WebView
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class DesktopBrowserModeTest {
    @Test
    fun theModeIsOffUntilAskedForAndLeavesTheWebViewAsItFoundIt() {
        val settings = WebView(ApplicationProvider.getApplicationContext()).settings
        val stock = "Mozilla/5.0 (Linux; Android 16; Pixel 9 Build/BP2A; wv) AppleWebKit/537.36 (KHTML, like Gecko) " +
            "Version/4.0 Chrome/133.0.6943.137 Mobile Safari/537.36"
        settings.userAgentString = stock
        val mode = DesktopBrowserMode(settings)
        assertEquals(false, mode.isOn)
        assertEquals(stock, settings.userAgentString)

        mode.enter()
        mode.enter() // asking twice changes nothing more
        assertEquals(true, mode.isOn)
        assertEquals(DesktopBrowserMode.userAgent(stock), settings.userAgentString)

        mode.leave()
        mode.leave()
        assertEquals(false, mode.isOn)
        // Given back to the web view (null asks for its own), never left as the desktop one.
        assertEquals(false, settings.userAgentString.orEmpty().contains("X11"))
    }

    @Test
    fun theDesktopUserAgentKeepsTheWebViewsOwnEngineVersion() {
        val stock = "Mozilla/5.0 (Linux; Android 16; Pixel 9 Build/BP2A.250605.031; wv) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Version/4.0 Chrome/133.0.6943.137 Mobile Safari/537.36"
        assertEquals(
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36",
            DesktopBrowserMode.userAgent(stock))
    }

    @Test
    fun theDesktopUserAgentNamesNeitherThePhoneNorTheWebView() {
        val agent = DesktopBrowserMode.userAgent(
            "Mozilla/5.0 (Linux; Android 14; 22126RN91Y Build/UP1A; wv) AppleWebKit/537.36 (KHTML, like Gecko) " +
                "Version/4.0 Chrome/142.0.7444.102 Mobile Safari/537.36")
        for (part in listOf("Android", "Mobile", "wv", "22126RN91Y", "Version/4.0", "7444")) {
            assertEquals("$part in $agent", false, agent.contains(part))
        }
        assertEquals(true, agent.contains("Chrome/142.0.0.0"))
    }

    @Test
    fun aSyntheticMpassPageIncludesItsOwnElectronicSignatureChoiceOnlyForTheScopedDesktopRequest() {
        val settings = WebView(ApplicationProvider.getApplicationContext()).settings
        settings.userAgentString = "Mozilla/5.0 (Linux; Android 16; wv) Chrome/133.0.0.0 Mobile Safari/537.36"
        val mode = DesktopBrowserMode(settings)
        val policy = DesktopLoginPolicy()
        val list = "https://mpass.gov.md/login/saml"
        // Fake server fixture: current MPass omits these links from its mobile response.
        fun serverPage(): String = if (mode.isOn)
            "<a href='/moldsign/login?authenticationType=MoldSign'>Semnatura Electronica</a>" +
                "<a href='/moldsign/login?authenticationType=IdCard'>Identity card</a>"
            else "<a href='/password/login'>Password</a>"
        assertFalse(serverPage().contains("authenticationType=MoldSign"))
        policy.started(list)
        val request = policy.finished(list)
        assertEquals(DesktopLoginPolicy.Step.RequestDesktop(list), request)
        mode.enter()
        val response = serverPage()
        assertTrue(response.contains("href='/moldsign/login?authenticationType=MoldSign'"))
        policy.started(list)
        assertEquals(DesktopLoginPolicy.Step.RestoreStock, policy.finished(list))
        mode.leave()
        assertFalse(mode.isOn)
        // Rendering the received method list retains its genuine URL; no automatic method choice is made.
        assertTrue(response.contains("Semnatura Electronica"))
        assertFalse(response.contains("onclick"))
        assertEquals(DesktopLoginPolicy.Step.None,
            policy.finished("https://mpass.gov.md/moldsign/login?authenticationType=MoldSign"))
        assertFalse(mode.isOn)
    }

    @Test
    fun aWebViewThatReportsNoEngineGetsTheFixedVersion() {
        val fixed = "Chrome/${DesktopBrowserMode.FALLBACK_MAJOR}.0.0.0"
        assertEquals(true, DesktopBrowserMode.userAgent(null).contains(fixed))
        assertEquals(true, DesktopBrowserMode.userAgent("").contains(fixed))
        assertEquals(true, DesktopBrowserMode.userAgent("SomeView/1.0").contains(fixed))
    }
}
