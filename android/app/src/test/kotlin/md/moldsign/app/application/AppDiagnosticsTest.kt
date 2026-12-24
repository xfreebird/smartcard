package md.moldsign.app.application

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import md.moldsign.app.nfc.NfcConnectionLost
import md.moldsign.app.nfc.NfcScanTimeout
import md.moldsign.app.nfc.NfcUnavailable
import md.moldsign.app.nfc.NfcUnsupportedCard
import md.moldsign.app.testing.resetStaticAndroidState
import md.moldsign.core.CardError
import md.moldsign.core.DiagnosticLog
import md.moldsign.core.DiagnosticValue
import md.moldsign.core.PdfSigningFailure
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** The diagnostic log's switch, its file and what the app adds to it. A log of its own: the shared one stays off. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class AppDiagnosticsTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val log = DiagnosticLog()
    private val file = File(app.filesDir, "diagnostics/esemnbun-diagnostics.jsonl")

    @Before fun setUp() = resetStaticAndroidState()
    @After fun tearDown() = log.stop()

    private fun lines() = file.readLines().filter { it.isNotEmpty() }

    @Test fun offUntilThePersonTurnsItOn() {
        val diagnostics = AppDiagnostics(app, log)
        assertFalse(diagnostics.isEnabled)
        diagnostics.startIfWanted()
        log.record("card.connect", "ok" to DiagnosticValue.bool(true))
        AppDiagnostics.shown(CardError.NoReader(), log)
        assertFalse(log.isEnabled)
        assertFalse("nothing is written while it is off", file.exists())
        assertFalse(diagnostics.hasContent)
        assertEquals(file, diagnostics.file)
    }

    @Test fun onItStartsWithTheAppLineAndContinuesAfterARestart() {
        AppDiagnostics(app, log).setEnabled(true)
        assertTrue(log.isEnabled)
        assertEquals(file, log.file)
        val start = lines().single()
        assertTrue(start, start.contains("\"e\":\"log.start\"") && start.contains("\"app\":\"eSemnBun\""))
        assertTrue(start, Regex("\"platform\":\"Android-[^\"]+\"").containsMatchIn(start))
        assertTrue(start, Regex("\"language\":\"[a-z]{2}\"").containsMatchIn(start))
        assertTrue(start, Regex("\"version\":\"[^\"]+\"").containsMatchIn(start) && !start.contains("invalid"))

        // The next start of the app: the choice was kept and the same file goes on.
        log.stop()
        val restarted = AppDiagnostics(app, log)
        assertTrue(restarted.isEnabled)
        assertTrue(restarted.hasContent)
        restarted.startIfWanted()
        assertTrue(log.isEnabled)
        assertEquals(2, lines().count { it.contains("\"e\":\"log.start\"") })

        restarted.setEnabled(false)
        assertFalse(log.isEnabled)
        assertFalse(AppDiagnostics(app, log).isEnabled)
        assertTrue("turning it off keeps the file for sharing", restarted.hasContent)
    }

    /** The folder of the log cannot be made: something else has its name. */
    private fun blockTheFolder(): File {
        val blocker = File(app.filesDir, "diagnostics")
        blocker.deleteRecursively()
        blocker.writeText("kept")
        return blocker
    }

    @Test fun aLogThatCannotBeCreatedIsNotOn() {
        val blocker = blockTheFolder()
        try {
            val diagnostics = AppDiagnostics(app, log)
            assertFalse("the switch is told that nothing started", diagnostics.setEnabled(true))
            assertFalse(log.isEnabled)
            assertFalse(diagnostics.isRecording)
            assertFalse("the choice is not kept: the next start does not find a log that is on", diagnostics.isEnabled)
            assertFalse(AppDiagnostics(app, log).isEnabled)
            assertFalse(diagnostics.failedToStart)
            assertFalse(diagnostics.hasContent)
            assertEquals("nothing is removed to make room for the log", "kept", blocker.readText())
            // Off is always possible.
            assertTrue(diagnostics.setEnabled(false))
        } finally {
            blocker.delete()
        }
        // The folder can be made again: the same switch works.
        val diagnostics = AppDiagnostics(app, log)
        assertTrue(diagnostics.setEnabled(true))
        assertTrue(diagnostics.isRecording)
        assertFalse(diagnostics.failedToStart)
    }

    @Test fun aLogLeftOnThatCannotBeOpenedAtTheNextStartShowsAsOffAndKeepsItsFile() {
        val first = AppDiagnostics(app, log)
        assertTrue(first.setEnabled(true))
        log.record("card.connect", "ok" to DiagnosticValue.bool(true))
        log.stop()
        val written = file.readText()
        assertTrue(written.isNotEmpty())
        // The next start of the app cannot open the file for writing.
        assertTrue(file.setWritable(false))
        try {
            val restarted = AppDiagnostics(app, log)
            restarted.startIfWanted()
            if (log.isEnabled) return   // this system lets its owner write a read-only file: nothing to show
            assertTrue("the choice stays for a later start", restarted.isEnabled)
            assertFalse("the switch does not say on for a log that is not written", restarted.isRecording)
            assertTrue(restarted.failedToStart)
            assertEquals("what was logged stays for the person to share", written, file.readText())
            assertTrue(restarted.hasContent)
        } finally {
            file.setWritable(true)
        }
    }

    @Test fun shownErrorsAreCodesNeverText() {
        val diagnostics = AppDiagnostics(app, log)
        diagnostics.setEnabled(true)
        AppDiagnostics.shown(CardError.Format(PdfSigningFailure.ENCRYPTED), log)
        AppDiagnostics.shown(CardError.WrongPin(2), log)
        AppDiagnostics.shown(NfcScanTimeout(), log)
        AppDiagnostics.shown(java.io.FileNotFoundException("/storage/emulated/0/Documents/Contract Ion Exemplu.pdf"), log)
        val written = lines().drop(1)
        assertEquals(4, written.size)
        assertTrue(written.all { it.contains("\"e\":\"ui.error\"") })
        assertTrue(written[0], written[0].contains("\"error\":\"pdf.encrypted\""))
        assertTrue(written[1], written[1].contains("\"error\":\"card.wrong-pin.2\""))
        assertTrue(written[2], written[2].contains("\"error\":\"nfc.timeout\""))
        assertTrue(written[3], written[3].contains("\"error\":\"other.FileNotFoundException\""))
        assertFalse("no path, no name", file.readText().contains("Exemplu") || file.readText().contains("storage"))

        assertEquals("nfc.unavailable", AppDiagnostics.code(NfcUnavailable()))
        assertEquals("nfc.unsupported-card", AppDiagnostics.code(NfcUnsupportedCard()))
        assertEquals("nfc.connection-lost", AppDiagnostics.code(NfcConnectionLost()))
        assertEquals("card.no-reader", AppDiagnostics.code(CardError.NoReader()))
        assertEquals("sign.failed", AppDiagnostics.code(CardError.Format("Something about /a/path.pdf")))
    }

    @Test fun deleteRemovesTheFileAndALogThatIsOnStartsAnew() {
        val diagnostics = AppDiagnostics(app, log)
        diagnostics.setEnabled(true)
        log.record("card.connect", "ok" to DiagnosticValue.bool(true))
        diagnostics.shareableReport("reader usb\n")
        assertEquals(2, lines().size)
        diagnostics.delete()
        assertTrue("still on: a new file", log.isEnabled)
        assertEquals(1, lines().size)
        assertFalse("the report written for sharing goes too", File(app.filesDir, "diagnostics/esemnbun-device-report.txt").exists())

        diagnostics.setEnabled(false)
        diagnostics.delete()
        assertFalse(file.exists())
        assertFalse(diagnostics.hasContent)
        assertFalse(log.isEnabled)
    }

    @Test fun theLogAndAReportAreSharedThroughTheAppsOwnProvider() {
        val diagnostics = AppDiagnostics(app, log)
        diagnostics.setEnabled(true)
        val shared = diagnostics.shareableLog()
        assertEquals("content", shared.scheme)
        assertEquals("${app.packageName}.protected-files", shared.authority)
        assertEquals("esemnbun-diagnostics.jsonl", shared.lastPathSegment)
        assertEquals(file.readText(), app.contentResolver.openInputStream(shared)!!.use { it.readBytes().decodeToString() })

        val text = diagnostics.appLine + "\nreader usb\natr 3B9F\n"
        val report = diagnostics.shareableReport(text)
        assertEquals("esemnbun-device-report.txt", report.lastPathSegment)
        assertEquals(text, app.contentResolver.openInputStream(report)!!.use { it.readBytes().decodeToString() })

        // The next start of the app removes the copy made for sharing; the log itself stays.
        log.stop()
        AppDiagnostics(app, log).startIfWanted()
        assertFalse(File(app.filesDir, "diagnostics/esemnbun-device-report.txt").exists())
        assertTrue(file.exists())
    }

    @Test fun theAppLineOfADeviceReport() {
        val line = AppDiagnostics(app, log).appLine
        assertTrue(line, Regex("app eSemnBun [0-9A-Za-z._:+-]+ Android-[0-9A-Za-z._:+-]+").matches(line))
        assertFalse(line, line.contains("invalid"))
    }
}
