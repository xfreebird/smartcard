package md.moldsign.app.nfc

import android.app.Activity
import android.content.Context
import android.nfc.NfcAdapter
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import md.moldsign.core.*
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicBoolean

/**
 * One foreground reader-mode session, one tag, one connection. Never reconnects. A batch of documents uses
 * one session: opening a connection per document lost the card on the second document, because a card that
 * stays at the antenna is not reliably found and activated again after its connection was closed.
 *
 * Reader mode itself is owned by [NfcReaderModeGate]: after a session has seen a card it stays enabled,
 * absorbing the card, until the activity pauses. Releasing it while the eID is still on the phone would
 * hand the card to the system dispatcher ("No supported app for this NFC tag").
 */
class NfcSigningController internal constructor(
    private val radio: NfcRadio,
    private val diagnosticsContext: Context,
    private val scanTimeoutMs: Long = SCAN_TIMEOUT_MS,
) {
    constructor(context: Context) : this(AndroidNfcRadio(NfcAdapter.getDefaultAdapter(context)), context.applicationContext)

    enum class Phase { Waiting, Reading, Signing }
    private val gate = NfcReaderModeGate(radio)
    private var host = WeakReference<Activity>(null)
    private var active: Session? = null
    private val state = MutableStateFlow<Phase?>(null)
    val phase = state.asStateFlow()
    // Only the active sheet presents progress. Document reads never show the signing dialog.
    private val details = MutableStateFlow<Phase?>(null)
    val detailPhase = details.asStateFlow()
    val progress = MutableStateFlow(SigningStep.Idle)
    /** Documents of the open session that have their card signature, and how many it will sign. */
    data class Batch(val signed: Int, val total: Int)
    private val batchState = MutableStateFlow<Batch?>(null)
    val batch = batchState.asStateFlow()
    val available: Boolean get() = radio.available
    val enabled: Boolean get() = radio.enabled

    /** Reader mode is on: waiting for a card, or holding one after a session. */
    internal val readerModeActive: Boolean get() = gate.active

    /** The activity is on screen. After a recreation the session that was open goes on with this instance. */
    @Synchronized fun resumed(activity: Activity) {
        host = WeakReference(activity)
        val session = active
        session?.host = activity
        try { gate.resumed(activity) } catch (error: Exception) { session?.failure(error) }
    }

    /**
     * The activity leaves the screen: an open session ends with it. A recreation ([recreating]: the theme, the
     * language or the font size changed) is not leaving: the session, and a card it already talks to, stay, and
     * [resumed] hands reader mode to the next instance. Nothing is retried on either path.
     */
    @Synchronized fun paused(activity: Activity, recreating: Boolean = false) {
        if (recreating && active != null && host.get() === activity) { gate.recreating(activity); return }
        if (host.get() === activity) { cancel(); host.clear() }
        gate.paused(activity)
    }
    @Synchronized fun cancel() { active?.finish("cancelled") }

    /** Worker thread only. The same IsoDep connection is returned to the document signer. */
    fun open(): Session = open(state)
    fun openDetails(): Session = open(details)
    internal fun openSensitive(): Session = open(state, sensitive = true)

    private fun open(target: MutableStateFlow<Phase?>, sensitive: Boolean = false): Session {
        val session: Session
        synchronized(this) {
            check(active == null) { "NFC session already active" }
            val activity = host.get() ?: throw CardError.Cancelled()
            if (!enabled) throw NfcUnavailable()
            session = Session(activity, target, sensitive)
            active = session
            target.value = Phase.Waiting
            progress.value = SigningStep.Connecting
            activity.runOnUiThread {
                synchronized(this) {
                    if (active !== session || session.closed.get()) return@runOnUiThread
                    try { gate.open(activity, session.route) } catch (error: Exception) { session.failure(error) }
                }
            }
        }
        try { session.connect(); return session }
        catch (error: Throwable) { session.failure(error); throw error }
    }

    inner class Session internal constructor(@Volatile internal var host: Activity, private val phaseState: MutableStateFlow<Phase?>, private val sensitive: Boolean = false) : ApduTransport {
        internal val closed = AtomicBoolean(false)
        private val tag = CompletableDeferred<NfcTagHandle>()
        private var iso: IsoDepLink? = null
        @Volatile private var history: ByteArray? = null
        private val report = NfcDiagnostics(diagnosticsContext)
        override val readerName = "NFC"

        /** The card's own word about what it is, where Android hands it over. The core reads it before any command. */
        override fun answerToReset(): ByteArray? = history?.copyOf()

        /** Reader-mode callback; the first card wins and late callbacks cannot reactivate a closed session. */
        internal val route = NfcReaderModeGate.Route<NfcTagHandle> { if (!closed.get()) tag.complete(it) }
        internal fun connect() {
            val value = runBlocking { withTimeoutOrNull(scanTimeoutMs) { tag.await() } } ?: throw NfcScanTimeout()
            val connection = value.isoDep() ?: throw NfcUnsupportedCard()
            synchronized(this@NfcSigningController) {
                if (closed.get()) throw CardError.Cancelled()
                iso = connection
            }
            try { connection.connect() }
            catch (_: java.io.IOException) { if (closed.get()) throw CardError.Cancelled() else throw NfcConnectionLost() }
            if (closed.get()) { connection.close(); throw CardError.Cancelled() }
            connection.timeout = TRANSCEIVE_TIMEOUT_MS
            history = runCatching { connection.historicalBytes }.getOrNull()?.takeIf { it.size in 1..64 }
            report.event("connected", value = connection.maxTransceiveLength)
            phaseState.value = Phase.Reading
        }
        override fun transmit(apdu: ByteArray): ByteArray {
            if (closed.get()) throw CardError.Cancelled()
            val connection = iso ?: throw CardError.NoCard()
            if (apdu.size > connection.maxTransceiveLength) throw CardError.Protocol("NFC command too large")
            return try {
                connection.transceive(apdu).also { response ->
                    if (!sensitive) report.command(apdu.getOrNull(1)?.toInt()?.and(255) ?: 0, response)
                }
            } catch (error: java.io.IOException) {
                if (closed.get()) throw CardError.Cancelled()
                report.event("connection_lost")
                throw NfcConnectionLost()
            }
        }
        fun step(value: SigningStep) { progress.value = value; report.event(value.name) }
        fun identified() { report.event("identity_bound"); state.value = Phase.Signing }
        fun cardSigned() { finish("card_signature_received") }
        /** The card signed one document of [total] and the next one follows: the connection stays. */
        fun cardSignedMoreFollow(signed: Int, total: Int) {
            report.event("card_signature_received", value = signed)
            if (!closed.get()) batchState.value = Batch(signed, total)
        }
        /**
         * This connection for one document of a batch. The signing core closes its transport after every
         * document; here that must not end the connection the next document needs. The session ends it.
         */
        fun shared(): ApduTransport = object : ApduTransport {
            override val readerName get() = this@Session.readerName
            override fun answerToReset() = this@Session.answerToReset()
            override fun transmit(apdu: ByteArray) = this@Session.transmit(apdu)
            override fun close() {}
        }

        /**
         * The card turned out to be a Romanian identity card nobody had named. Nothing failed and nothing secret
         * was sent: the scan ends here and the person is asked for the card's access number.
         */
        internal fun romanianCardAnnounced() { report.event("romanian_card"); finish("access_number_needed") }
        fun documentSaved(last: Boolean = true) { report.event("document_saved"); if (last) report.finish("document_saved") }
        fun failure(error: Throwable) {
            report.event("failure", category = error.javaClass.simpleName, value = (error as? CardError.UnexpectedStatus)?.sw)
            val outcome = if (error is CardError.Cancelled) "cancelled" else "failed"
            finish(outcome, error)
            // The core closes its transport before propagating an error. Preserve the final cause
            // even when RF cleanup already ran, or when timestamp/storage failed after card release.
            report.finish(outcome)
        }
        internal fun finish(outcome: String, error: Throwable? = null) {
            if (!closed.compareAndSet(false, true)) return
            // For a diagnostic log that is on: how the scan ended, in the app's own words. No tag or card data.
            val result = "result" to DiagnosticValue.code(outcome)
            if (error == null || error is CardError.Cancelled) DiagnosticLog.shared.record("nfc.session", result)
            else DiagnosticLog.shared.record("nfc.session", result,
                "error" to DiagnosticValue.code(md.moldsign.app.application.AppDiagnostics.code(error)))
            tag.completeExceptionally(CardError.Cancelled())
            runCatching { iso?.close() }
            synchronized(this@NfcSigningController) {
                if (active === this) { active = null; phaseState.value = null; batchState.value = null }
            }
            // Every outcome (signature, failure, cancel, timeout) goes through the gate: it keeps reader mode
            // while a seen card may still be in the field, and never releases a later scan's reader mode.
            host.runOnUiThread {
                synchronized(this@NfcSigningController) {
                    if (gate.finished(route)) report.event("reader_mode_held")
                }
            }
            report.finish(outcome)
        }
        override fun close() { finish("closed") }
    }

    private companion object {
        const val SCAN_TIMEOUT_MS = 60_000L
        const val TRANSCEIVE_TIMEOUT_MS = 8_000
    }
}

class NfcUnavailable : Exception()
class NfcScanTimeout : Exception()
class NfcUnsupportedCard : Exception()
class NfcConnectionLost : Exception()
