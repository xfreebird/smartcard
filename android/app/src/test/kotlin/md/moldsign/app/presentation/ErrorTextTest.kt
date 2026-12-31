package md.moldsign.app.presentation

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.R
import md.moldsign.core.*
import md.moldsign.app.pin.invalidatesSavedPin
import md.moldsign.app.testing.FakeSigningService
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** A PDF that cannot be signed is refused with a sentence in the app's language that says why. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class ErrorTextTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private fun text(id: Int) = app.appString(id)

    @Test fun pdfFailuresSayWhyAndWhatToDo() {
        assertEquals("${text(R.string.error_pdf_encrypted)}. ${text(R.string.error_pdf_encrypted_recovery)}",
            errorText(app, CardError.Format(PdfSigningFailure.ENCRYPTED)))
        assertEquals("${text(R.string.error_pdf_damaged)}. ${text(R.string.error_pdf_damaged_recovery)}",
            errorText(app, CardError.Format(PdfSigningFailure.DAMAGED, IllegalStateException("xref"))))
        assertEquals("${text(R.string.error_stamp_picture)}. ${text(R.string.error_stamp_picture_recovery)}",
            errorText(app, CardError.Format(PdfSigningFailure.EMBLEM)))
    }

    @Test fun aMissingTimestampAsksForInternetAndOtherServicesKeepTheirMessage() {
        for (service in listOf("MDQTSA", "MDQTSA (status 2)", "TSA"))
            assertEquals(text(R.string.timestamp_failed), errorText(app, CardError.Network(service)))
        for (service in listOf("OCSP", "CRL"))
            assertEquals(text(R.string.operation_failed_safe), errorText(app, CardError.Network(service)))
    }

    @Test fun aWrongPinShowsTheAttemptsOnlyWhenTheTokenNamesThem() {
        assertEquals(app.appString(R.string.error_wrong_pin, 2), errorText(app, CardError.WrongPin(2)))
        assertEquals(text(R.string.error_wrong_pin_no_count), errorText(app, CardError.WrongPin(null)))
    }

    @Test fun otherFormatFailuresNeverShowTheCoresEnglish() {
        val shown = errorText(app, CardError.Format("The signature stamp must fit inside the page"))
        assertEquals(text(R.string.error_sign_failed), shown)
        assertFalse(shown.contains("stamp must fit"))
    }

    @Test @Config(qualifiers = "ro") fun inRomanian() {
        val shown = errorText(app, CardError.Format(PdfSigningFailure.ENCRYPTED))
        assertEquals("${text(R.string.error_pdf_encrypted)}. ${text(R.string.error_pdf_encrypted_recovery)}", shown)
        assertFalse("not the English sentence", shown.contains("protected with a password"))
    }

    @Test @Config(qualifiers = "en") fun mpassSafeNetSha1HasActionableEnglishBeforePin() = mpassRefusal()
    @Test @Config(qualifiers = "ro") fun mpassSafeNetSha1HasActionableRomanianBeforePin() = mpassRefusal()
    @Test @Config(qualifiers = "ru") fun mpassSafeNetSha1HasActionableRussianBeforePin() = mpassRefusal()

    private fun mpassRefusal() {
        val signer = FakeSigningService.withSigningCertificate().apply {
            certificate = certificate.copy(isIDPrime = true, usesSignaturePin = true)
            askConsent = true
        }
        val origin = "https://mpass.gov.md"
        val encoded = java.util.Base64.getEncoder().encodeToString(requireNotNull(signer.certificate.der))
        val body = """{"data":"ZmljdGlvbmFsIGxvZ2luIGNoYWxsZW5nZQ==","contentType":"Text","signFormat":"XAdES-T","signatureType":"Embedded","algorithm":"SHA-1","certificateBase64":"$encoded"}"""
        var consentCalls = 0
        var opened = 0
        var failure: Throwable? = null
        SigningBridgeRoutes(signer, { listOf(BridgeCard("fictional-token", signer.certificate)) },
            Consent { consentCalls++; error("The unavailable method cannot ask for or load a PIN") },
            errorMessage = { failure = it; errorText(app, it) },
            withSigningService = { _, _, _, _ -> opened++; error("The unavailable method cannot open a signing session") }).use { routes ->
            val headers = mapOf("origin" to origin, "host" to "localhost.cts.md:18443")
            val created = routes.handle(BridgeRequest("POST", "/sign/data", null, headers, body.toByteArray()))
            val id = created.headers.single { it.first == "sessionId" }.second
            val done = routes.handle(BridgeRequest("GET", "/sign/data/PKCS11/$id/Any", null, headers, ByteArray(0)))
            assertEquals(400, done.status)
            val message = JSONObject(done.body.toString(Charsets.UTF_8)).getString("error")
            assertEquals(text(R.string.token_mpass_mobile_unsupported), message)
            assertFalse(message == text(R.string.error_card_stuck))
            assertFalse(message.contains("SAC") || message.contains("middleware") || message.contains("APDU"))
            assertTrue(failure is UnsupportedTokenSignatureInput)
            assertFalse(requireNotNull(failure).invalidatesSavedPin)
            assertEquals(0, consentCalls)
            assertEquals(0, opened)
            assertTrue(signer.signed.isEmpty())
        }
    }

    @Test fun otherTokenInputFailuresDoNotSuggestRetryingOrDesktopSoftware() {
        val message = errorText(app, UnsupportedTokenSignatureInput(TokenFamily.IDPRIME, XadesDigest.SHA1, false))
        assertEquals(app.appString(R.string.token_recognized_unsupported, TokenFamily.IDPRIME.displayName), message)
        assertFalse(message == text(R.string.token_mpass_mobile_unsupported))
        assertFalse(message == text(R.string.error_card_stuck))
    }
}
