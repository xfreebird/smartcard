package md.moldsign.app.infrastructure

import md.moldsign.app.testing.testCertificate
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import md.moldsign.core.ReaderSlot
import org.junit.Assert.*
import org.junit.Test
import java.util.Date

class BrowserTokenCapabilityTest {
    private val now = Date(1_800_000_000_000L)
    private val certificate = testCertificate(der = byteArrayOf(1)).copy(notBefore = Date(0), notAfter = Date(Long.MAX_VALUE))
    private fun wallet(card: md.moldsign.core.CertificateSummary?) = WalletState(readers = listOf(ReaderSlot("usb", "Synthetic", ReaderSlot.State.Card, 1)),
        cards = listOf(WalletCard("usb", "Synthetic", 1, card)), selectedReaderId = "usb")
    private fun available(state: WalletState, reader: Boolean = true, enabled: Boolean = true, demo: Boolean = false) =
        BrowserTokenCapability.available(state, reader, enabled, demo, now)

    @Test fun selectedSupportedNativeTokenFamiliesUseTheExistingMpassMethodListCompatibility() {
        for (token in listOf(certificate.copy(isEPass2003 = true), certificate.copy(isIDPrime = true),
            certificate.copy(isIDPrime = true, usesSignaturePin = true))) assertTrue(available(wallet(token)))
    }

    @Test fun disconnectedUnselectedUnknownExpiredOrDisabledTokensDoNotAdvertiseTheCapability() {
        val token = certificate.copy(isIDPrime = true)
        assertFalse(available(WalletState()))
        assertFalse(available(wallet(token), reader = false))
        assertFalse(available(wallet(token), enabled = false))
        assertFalse(available(wallet(token), demo = true))
        assertFalse(available(wallet(token).copy(readers = emptyList())))
        assertFalse(available(wallet(token).copy(readers = listOf(ReaderSlot("usb", "Synthetic", ReaderSlot.State.PermissionRequired)))))
        assertFalse(available(wallet(certificate)))
        assertFalse(available(wallet(token.copy(der = null))))
        assertFalse(available(wallet(token.copy(isEPass2003 = true))))
        assertFalse(available(wallet(token.copy(notAfter = Date(now.time - 1)))))
        assertFalse(available(wallet(token.copy(notBefore = Date(now.time + 1)))))
        assertFalse(available(WalletState(readers = listOf(ReaderSlot("eid", "Synthetic eID", ReaderSlot.State.Card, 1),
            ReaderSlot("usb", "Synthetic token", ReaderSlot.State.Card, 2)), cards = listOf(WalletCard("eid", "Synthetic eID", 1, certificate),
            WalletCard("usb", "Synthetic token", 2, token)), selectedReaderId = "eid")))
        assertFalse(available(wallet(null)))
    }
}
