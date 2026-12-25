package md.moldsign.app.pin

import android.app.Application
import android.content.Intent
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import md.moldsign.core.IdentityDocument
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class CardUnlockSessionTest {
    @Test fun screenOffClearsAllCachedDocumentsAndRejectsLateBiometricResults() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        var locks = 0
        val session = CardUnlockSession(app) { locks++ }
        val document = IdentityDocument("AA1111111", "TEST", "ANA", "MDA", "MDA", "F",
            "990301", "330901", byteArrayOf(1))
        val epoch = session.generation.value
        assertTrue(session.cache("a", document, epoch))
        assertTrue(session.cache("b", document, epoch))
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_ON))
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, session.documents.value.size)
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, locks)
        assertTrue(session.documents.value.isEmpty())
        assertFalse(session.cache("a", document, epoch))
        assertTrue(session.cache("a", document, session.generation.value))
        val beforeClose = session.generation.value
        session.close()
        session.close()
        assertTrue(session.documents.value.isEmpty())
        assertFalse(session.cache("a", document, beforeClose))
        assertFalse(session.cache("a", document, session.generation.value))
        app.sendBroadcast(Intent(Intent.ACTION_SCREEN_OFF))
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, locks)
        assertEquals(beforeClose + 1, session.generation.value)
    }
}
