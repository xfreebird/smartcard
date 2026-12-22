package md.moldsign.app.presentation

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.R
import md.moldsign.core.CardError
import md.moldsign.core.PdfSigningFailure
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
}
