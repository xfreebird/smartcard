package md.moldsign.app.presentation

import md.moldsign.app.application.AppContainer
import md.moldsign.core.CardError
import md.moldsign.core.CardSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import md.moldsign.core.TravelDocumentException
import md.moldsign.core.TravelDocumentFailure
import md.moldsign.core.TravelDocumentReader

/** Unsaved result. Never put the document into a Bundle, a log, or signing consent. */
class CardPreview internal constructor(val certificate: CertificateSummary, val document: IdentityDocument)

/** A successful document read whose public signing certificate still needs an explicit tap. */
class IncompleteCardRead internal constructor(val document: IdentityDocument) : Exception()

/** PIN-free chip reads only. The signing workflows never invoke this reader. */
internal class CardPreviewReader(private val container: AppContainer) {
    fun usb(number: String, birth: String, expiry: String, expected: CertificateSummary?,
        expectedHolderId: String? = null): CardPreview {
        val wallet = container.wallet.value
        val selected = expected?.der?.let { der -> wallet.readyCards.firstOrNull { der.contentEquals(it.certificate?.der) } }
            ?: wallet.selectedCard ?: throw CardError.NoCard()
        val certificate = selected.certificate ?: throw CardError.NoCard()
        // A Romanian identity card is read with its access number, never with a travel document's key.
        if (certificate.isUsbToken || certificate.isRomanianCEI) throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
        checkCertificate(certificate, expected)
        return CardSigningService.withReaderSession(container.readerMonitor.transportProvider, selected.readerId) { transport ->
            // Also check the selected card's exact DER on this connection, even for a new entry.
            val document = TravelDocumentReader.read(transport, number, birth, expiry, expectedCertificate = certificate,
                expectedHolderID = expectedHolderId)
            CardPreview(certificate, document)
        }
    }

    fun nfc(expected: CertificateSummary?, readDocument: (md.moldsign.core.ApduTransport) -> IdentityDocument): CardPreview {
        // A Romanian identity card is read with its access number, never with a travel document's key.
        if (expected?.isRomanianCEI == true) throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
        return container.nfc.openDetails().use { session ->
            try {
                // Nor is a card that says so itself, before it is asked anything.
                if (md.moldsign.core.RomanianCEI.isRomanian(session.answerToReset()))
                    throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
                val document = readDocument(session)
                // A second tap can also supply an existing document. Never surface a partial
                // result for a different holder if the public certificate step is interrupted.
                if (expected != null && !document.matchesSigningCertificate(expected))
                    throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
                val certificate = try {
                    TravelDocumentReader.readCertificate(session, document)
                } catch (error: TravelDocumentException) {
                    if (error.reason == TravelDocumentFailure.APPLICATION_UNAVAILABLE ||
                        error.reason == TravelDocumentFailure.CONNECTION_LOST) throw IncompleteCardRead(document)
                    throw error
                }
                checkCertificate(certificate, expected)
                CardPreview(certificate, document)
            } catch (error: Throwable) {
                session.failure(error)
                throw error
            }
        }
    }

    private fun checkCertificate(card: CertificateSummary, expected: CertificateSummary?) {
        if (card.der == null || expected != null && !card.der.contentEquals(expected.der))
            throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
    }
}
