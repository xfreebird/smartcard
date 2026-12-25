package md.moldsign.app.presentation

import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import org.junit.Assert.*
import org.junit.Test

class SigningCardsTest {
    private val first = CertificateSummary.parse(ChainCerts.chain.first())
    private val second = CertificateSummary.parse(ChainCerts.chain.last()).copy(commonName = first.commonName)
    private val live = WalletCard("usb-1", "Reader", 2, first)

    @Test fun mergeOnlyIdenticalCertificateBytesAndKeepSelectedReader() {
        val other = live.copy(readerId = "usb-2", generation = 3)
        val wallet = WalletState(cards = listOf(live, other), selectedReaderId = "usb-2")
        val cards = signingCards(wallet, listOf(first, second), first, nfc = false, choice = null)
        assertEquals(2, cards.pages.size)
        assertEquals(other, cards.selected.reader)
        assertEquals(first, cards.selected.saved)
        assertEquals(second, cards.pages.last().saved)
        assertNull(cards.pages.last().reader)
    }

    @Test fun noDefaultKeepsNfcUnboundAndReaderShowsOnlySavedProfiles() {
        val known = listOf(second, first)
        val nfc = signingCards(WalletState(), known, null, nfc = true, choice = null)
        assertNull(nfc.selected.certificate)
        assertEquals(0, nfc.index)
        val reader = signingCards(WalletState(), known, null, nfc = false, choice = null)
        assertEquals(known, reader.pages.map { it.certificate })
        assertFalse(reader.canSign)
    }

    @Test fun swappingAReaderForAnIdenticallyNamedCardDoesNotTransferSelection() {
        val original = SigningCard(live, first)
        val swapped = WalletState(cards = listOf(live.copy(certificate = second, generation = 3)))
        val cards = signingCards(swapped, listOf(first), first, nfc = false, choice = original)
        assertTrue(cards.waitingForCard)
        assertFalse(cards.canSign)
        assertEquals(first, cards.selected.certificate)
        assertNull(cards.selected.reader)
    }

    @Test fun nfcDoesNotOfferAnUnregisteredLiveCard() {
        val wallet = WalletState(cards = listOf(live))
        val cards = signingCards(wallet, listOf(second), second, nfc = true, choice = null)
        assertEquals(listOf(null, second), cards.pages.map { it.certificate })
        assertEquals(second, cards.selected.certificate)
        assertTrue(cards.pages.none { it.reader != null })
    }
}
