package md.moldsign.app.application

import android.app.Application
import android.net.Uri
import md.moldsign.app.R
import md.moldsign.app.presentation.toPinPromptContent
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.core.CardError
import md.moldsign.core.Consent
import md.moldsign.core.ConsentRequest
import md.moldsign.core.ConsentResult
import md.moldsign.core.Document
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.IOException

/** Local queue against a synthetic reader. No token, persistent PIN or timestamp server. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class UsbTokenSigningTest {
    private val signing = FakeSigningService.withSigningCertificate().apply { askConsent = true }
    private val token = signing.certificate.copy(isIDPrime = true, usesSignaturePin = true)
    private val epass = signing.certificate.copy(isEPass2003 = true)
    private val items = listOf("test.pdf", "example.txt").map {
        SignItem(PickedDocument(Uri.parse("test://$it"), it, 10, null))
    }
    private val prompts = mutableListOf<ConsentRequest>()
    private val consent = Consent { request ->
        prompts += request
        ConsentResult.Pin(CharArray(6) { '7' })
    }
    private val inputs = object : DocumentDataProvider {
        override fun document(item: PickedDocument) = Document(item.name, "%PDF-1.7\n%%EOF\n".toByteArray())
    }
    private val documents = SignDocuments(signing, inputs, DocumentOutputStore { _, _, _ -> Uri.EMPTY })

    @Test fun safeNetNeedsFreshApprovalForEachPdfAndXmlSignature() {
        for (signaturePin in listOf(true, false)) {
            prompts.clear()
            signing.certificate = token.copy(usesSignaturePin = signaturePin)
            documents.execute(items, "usb-1", signing.certificate, consent) {}
            assertEquals(items.map { listOf(it.doc.name) }, prompts.map { it.documentNames })
            assertEquals(items.map { it.format.label }, prompts.map { it.format })
            assertTrue(prompts.all { it.certificate.usesSignaturePin == signaturePin })
        }
    }

    @Test fun epassRetainsItsLocalBatchApproval() {
        signing.certificate = epass
        documents.execute(items, "usb-1", epass, consent) {}
        assertEquals(items.map { it.doc.name }, prompts.single().documentNames)
        assertEquals(items.map { it.doc.name }, signing.signed)
    }

    @Test fun aChangedTokenOrPinRoleStopsTheBatchBeforeAPromptEvenWithTheSameDer() {
        for (changed in listOf(epass, token.copy(usesSignaturePin = false))) {
            signing.certificate = changed
            assertThrows(CardError.CardChanged::class.java) {
                documents.execute(items, "usb-1", token, consent) {}
            }
        }
        assertTrue(prompts.isEmpty())
        assertTrue(signing.signed.isEmpty())
    }

    @Test fun neverStartTheNextDocumentAfterAnUnknownPinOutcomeOrAnOutputFailure() {
        signing.certificate = token
        val events = mutableListOf<SignDocuments.Event>()
        signing.failure = CardError.TokenPinOutcomeUnknown("SafeNet")
        assertThrows(CardError.TokenPinOutcomeUnknown::class.java) {
            documents.execute(items, "usb-1", token, consent, events::add)
        }
        assertEquals(listOf(items.first()), events.filterIsInstance<SignDocuments.Event.Started>().map { it.item })

        signing.failure = null
        val failingStore = DocumentOutputStore { _, _, _ -> throw IOException("output failure") }
        assertThrows(IOException::class.java) {
            SignDocuments(signing, inputs, failingStore).execute(items, "usb-1", token, consent) {}
        }
        assertEquals(1, prompts.size)
        assertEquals(listOf(items.first().doc.name), signing.signed)
    }

    @Test fun promptNamesThePinAndAcceptsOnlyTheExactSupportedInput() {
        for (signaturePin in listOf(true, false)) {
            val request = ConsentRequest(null, listOf("file.pdf"), "PAdES-T", token.copy(usesSignaturePin = signaturePin))
            val prompt = request.toPinPromptContent()
            assertEquals(UsbTokenBrand.SAFENET, prompt.tokenBrand)
            assertEquals(if (signaturePin) R.string.token_safenet_signature_pin_hint else R.string.token_safenet_pin_hint, prompt.pinHint)
            assertEquals(if (signaturePin) R.string.token_safenet_signature_pin_description else R.string.token_safenet_pin_description, prompt.pinHelp)
            for (length in 4..16) assertTrue(prompt.accepts("1".repeat(length)))
            for (invalid in listOf("1".repeat(3), "1".repeat(17), "abcd", "1234 ", "١٢٣٤")) assertFalse(prompt.accepts(invalid))
        }
        val prompt = ConsentRequest(null, listOf("file.pdf"), "PAdES-T", epass).toPinPromptContent()
        assertTrue(prompt.accepts(" aA~"))
        assertFalse(prompt.accepts(" aAé"))
    }
}
