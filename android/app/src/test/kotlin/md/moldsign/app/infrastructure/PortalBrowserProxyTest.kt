package md.moldsign.app.infrastructure

import android.app.Application
import android.net.ProxyInfo
import android.net.Uri
import androidx.webkit.ProxyConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
        assertNull(PortalBrowserProxy.configuration(null))
    }
}
