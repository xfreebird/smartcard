package md.moldsign.app.infrastructure

import android.app.Application
import android.net.ProxyInfo
import android.net.Uri
import androidx.webkit.ProxyConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class PortalBrowserProxyTest {
    @Test fun manualProxyPreservesEndpointAndExclusionsAndAddsOnlyTheHttpsBridge() {
        val settings = ProxyInfo.buildDirectProxy("proxy.example", 8888, listOf("*.internal", "intranet"))
        val config = requireNotNull(PortalBrowserProxy.configuration(settings))
        val upstream = config.proxyRules.single()
        assertEquals("http://proxy.example:8888", upstream.url)
        assertEquals(ProxyConfig.MATCH_ALL_SCHEMES, upstream.schemeFilter)
        assertEquals(listOf("*.internal", "intranet", "https://localhost.cts.md:18443"), config.bypassRules)
    }

    @Test fun automaticProxyRemainsUnderSystemControl() {
        val pac = ProxyInfo.buildPacProxy(Uri.parse("https://proxy.example/network.pac"))
        assertNull(PortalBrowserProxy.configuration(pac))
        assertNull(PortalBrowserProxy.configuration(pac, relayPort = 40123))
        assertNull(PortalBrowserProxy.configuration(null))
    }

    @Test fun withoutASystemProxyOnlyTheBridgeNameTakesTheRelay() {
        val config = requireNotNull(PortalBrowserProxy.configuration(null, relayPort = 40123))
        val relay = config.proxyRules.single()
        assertEquals("http://127.0.0.1:40123", relay.url)
        assertEquals(ProxyConfig.MATCH_HTTPS, relay.schemeFilter)
        assertEquals(listOf("https://localhost.cts.md:18443"), config.bypassRules)
        assertTrue(config.isReverseBypassEnabled)
    }

    @Test fun aSystemProxyKeepsItsPolicyAndTheBridgeNameStaysDirect() {
        val settings = ProxyInfo.buildDirectProxy("proxy.example", 8888)
        val config = requireNotNull(PortalBrowserProxy.configuration(settings, relayPort = 40123))
        assertEquals("http://proxy.example:8888", config.proxyRules.single().url)
        assertEquals(listOf("https://localhost.cts.md:18443"), config.bypassRules)
        assertFalse(config.isReverseBypassEnabled)
    }
}
