package md.moldsign.app.application

import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.testing.FakeReaderGateway
import md.moldsign.app.testing.FakeSigningService
import md.moldsign.app.testing.awaitMain
import md.moldsign.core.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.concurrent.atomic.AtomicInteger

/** Return to the screen after a lock, with a simulated reader. Only public certificate reads are counted. */
@RunWith(RobolectricTestRunner::class)
class ReaderRecoveryTest {
    private val signer = FakeSigningService.withSigningCertificate()
    private val reads = AtomicInteger()
    @Volatile private var failure: Exception? = null
    private val readers = FakeReaderGateway()
    private lateinit var container: AppContainer

    private fun start(problem: Exception?) {
        failure = problem
        container = AppContainer(ApplicationProvider.getApplicationContext(), readerFactory = { _, _ -> readers },
            signingFactory = { object : SigningService by signer {
                override fun certificates(reader: String?): List<CertificateSummary> {
                    reads.incrementAndGet()
                    failure?.let { throw it }
                    return listOf(signer.certificate)
                }
            } })
        container.start()
        awaitMain { container.wallet.value.selectedCard?.let { it.problem != null || it.isReady } == true }
        assertEquals(1, reads.get())
    }

    private val card get() = container.wallet.value.selectedCard

    /** All attempts are over: the container's clock is the real one. */
    private fun allAttempts() = Thread.sleep(5_000)

    @After fun stop() {
        container.stop()
        assertTrue("Nothing was signed and no PIN was used", signer.signed.isEmpty() && signer.pinChanges.isEmpty())
    }

    @Test fun aReadThatGotNoAnswerIsRepeatedWithoutReplugging() {
        start(CardError.CardNotResponding())
        failure = null
        container.recoverReaders()
        awaitMain { card?.isReady == true }
        allAttempts()
        assertEquals("Once read, never again", 2, reads.get())
    }

    @Test fun theAttemptsAreBounded() {
        start(CardError.CardNotResponding())
        container.recoverReaders()
        allAttempts()
        assertEquals(4, reads.get())
        assertEquals(3, readers.rescans)
    }

    @Test fun aLiveTokenIsNotReadAgain() {
        start(null)
        container.recoverReaders()
        allAttempts()
        assertEquals(1, reads.get())
        assertEquals(1, readers.rescans)
    }

    @Test fun aCardThatRefusedIsNotAskedAgain() {
        start(CardError.CardStateStuck())
        container.recoverReaders()
        allAttempts()
        assertEquals(1, reads.get())
    }

    @Test fun nothingHappensDuringAnOperationOrAfterLeavingTheScreen() {
        start(CardError.CardNotResponding())
        container.beginBusy()
        container.recoverReaders()
        allAttempts()
        assertEquals(1, reads.get())
        assertEquals(0, readers.rescans)
        container.endBusy()
        container.recoverReaders()
        awaitMain { reads.get() == 2 }
        container.pauseReaderRecovery()
        allAttempts()
        assertEquals("Only the attempt already started", 2, reads.get())
    }
}
