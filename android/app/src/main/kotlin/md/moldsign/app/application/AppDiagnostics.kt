package md.moldsign.app.application

import android.content.Context
import android.net.Uri
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.edit
import md.moldsign.app.BuildConfig
import md.moldsign.app.nfc.NfcConnectionLost
import md.moldsign.app.nfc.NfcScanTimeout
import md.moldsign.app.nfc.NfcUnavailable
import md.moldsign.app.nfc.NfcUnsupportedCard
import md.moldsign.core.DiagnosticLog
import md.moldsign.core.DiagnosticValue
import java.io.File

/**
 * The diagnostic log's switch and file in the app (spec/diagnostics.md §1). Off until the person turns it on in
 * Settings; the file stays on the phone until they share it.
 */
class AppDiagnostics(context: Context, private val log: DiagnosticLog = DiagnosticLog.shared) {
    private val context = context.applicationContext
    private val preferences get() = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private val folder get() = File(context.filesDir, FOLDER)

    val file: File get() = File(folder, LOG_NAME)
    private val report: File get() = File(folder, REPORT_NAME)

    /** What the person chose. */
    val isEnabled: Boolean get() = preferences.getBoolean(ENABLED, false)
    /** What the switch shows: the log was chosen and its file is open. A log that could not be started is off. */
    val isRecording: Boolean get() = isEnabled && log.isEnabled
    /** The log was chosen and nothing is written: its file could not be created or opened. */
    val failedToStart: Boolean get() = isEnabled && !log.isEnabled
    val hasContent: Boolean get() = file.length() > 0

    /**
     * Turns the log on or off. False: it was asked on and its file could not be created or opened. The choice is
     * then not kept, so the switch never says "on" for a log that is not written. Nothing is removed.
     */
    fun setEnabled(enabled: Boolean): Boolean {
        if (!enabled) {
            preferences.edit { putBoolean(ENABLED, false) }
            log.stop()
            return true
        }
        val started = start()
        preferences.edit { putBoolean(ENABLED, started) }
        return started
    }

    /** At launch: continues the log when it was left on. A report written for sharing in an earlier run goes. */
    fun startIfWanted() {
        report.delete()
        if (isEnabled) start()
    }

    /** Removes the file, and a report written for sharing. A log that is still on starts a new one. */
    fun delete() {
        log.delete(file)
        report.delete()
        if (isEnabled) start()
    }

    /** The app's label on a device report. */
    val appLine: String get() = "app $APP ${DiagnosticLog.clean(version)} ${DiagnosticLog.clean(platform)}"

    /** The log for the share sheet: the receiver may read this one file. */
    fun shareableLog(): Uri = FileProvider.getUriForFile(context, authority, file)

    /** A device report as a file for the share sheet; it replaces the one shared before. */
    fun shareableReport(text: String): Uri {
        folder.mkdirs()
        report.writeText(text)
        return FileProvider.getUriForFile(context, authority, report)
    }

    private val authority get() = "${context.packageName}.protected-files"
    private val version get() = BuildConfig.VERSION_NAME
    private val platform get() = "Android-${Build.VERSION.RELEASE}"

    /** The app's language, which is not always the phone's. */
    private val language: String
        get() = ContextCompat.getContextForLanguage(context).resources.configuration.locales[0].language.take(2).ifEmpty { "ro" }

    private fun start(): Boolean = log.start(file, APP, version, platform, language)

    companion object {
        const val LOG_NAME = "esemnbun-diagnostics.jsonl"
        const val REPORT_NAME = "esemnbun-device-report.txt"
        private const val APP = "eSemnBun"
        private const val FOLDER = "diagnostics"
        private const val ENABLED = "diagnosticLogEnabled"

        /**
         * An error as a code word. The app's own NFC outcomes are named here: the core knows only its own
         * errors, and a class name does not survive the release build's renaming.
         */
        fun code(error: Throwable): String = when (error) {
            is NfcUnavailable -> "nfc.unavailable"
            is NfcScanTimeout -> "nfc.timeout"
            is NfcUnsupportedCard -> "nfc.unsupported-card"
            is NfcConnectionLost -> "nfc.connection-lost"
            else -> DiagnosticLog.codeFor(error)
        }

        /** The person was shown [error]: its code, never its description. */
        fun shown(error: Throwable, log: DiagnosticLog = DiagnosticLog.shared) =
            log.record("ui.error", "error" to DiagnosticValue.code(code(error)))
    }
}
