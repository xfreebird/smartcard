package md.moldsign.app.application

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import md.moldsign.core.Consent
import md.moldsign.core.ConsentRequest
import md.moldsign.core.ConsentResult
import md.moldsign.core.CertificateSummary
import md.moldsign.app.pin.pinAccountId

data class PinRequest(val requester: String?, val documentNames: List<String>, val format: String,
    val certificate: CertificateSummary?, val attemptsLeft: Int? = null,
    /** A card held to the phone said that it is a Romanian identity card. Its certificate is not read yet. */
    val expectsRomanianCard: Boolean = false,
    /** The card access number is asked for with the PIN: over NFC, while none is kept for the card. */
    val asksAccessNumber: Boolean = false) {
    val isUsbToken: Boolean get() = certificate?.isUsbToken == true

    /** The signing PIN of a Romanian identity card is asked for, by that card's rule. The card decides, nobody chooses. */
    val isRomanian: Boolean get() = certificate?.isRomanianCEI == true || expectsRomanianCard
}

/** What the PIN sheet gave: the PIN and, when it was asked for, the card access number. */
class PinEntry(val pin: CharArray, val accessNumber: String?)
class PinToSave(val certificate: CertificateSummary, val pin: CharArray,
    internal val approval: (String) -> Boolean = { true })

/**
 * Bridges the synchronous core [Consent] callback (called on the signing thread) to Compose:
 * the request is published in [pending], the PIN sheet answers through [PendingConsent.answer].
 *
 * Bridge requests arrive while the app is in the background: `BridgeService` posts a heads-up notification that opens
 * the sheet, and asks with a timeout so an unanswered request cannot hold the card forever (AND-05).
 * The same prompt offers biometric retrieval for a selected saved identity on either transport.
 */
class ConsentBroker(private val authorizePinSave: () -> ((String) -> Boolean) = { { true } }) {
    class PendingConsent(val request: PinRequest, private val result: CompletableDeferred<ConsentResult>,
        private val authority: (String) -> Boolean = { true },
        val rememberAvailable: Boolean = true,
        /** A PIN typed a moment ago for the same documents, shown again so that only the number is added. */
        private val carried: CharArray? = null,
        /** "Remember" was chosen on the sheet that is shown again: it stays chosen. */
        val carriedRemember: Boolean = false,
        private val remember: (CharArray, CertificateSummary?) -> Unit = { _, _ -> }) {
        private var closed = false
        /** The card access number given with the answer. Printed on the card: not a PIN. */
        @Volatile internal var accessNumber: String? = null
            private set

        /** What the field starts with. Empty unless the sheet came back only to ask the access number. */
        fun carriedPin(): String = carried?.takeIf { request.asksAccessNumber }?.concatToString().orEmpty()
        private var submitted: ConsentResult? = null
        private var delivered: ConsentResult? = null

        @Synchronized fun answer(value: ConsentResult, rememberPin: Boolean = false, number: String? = null) {
            // A sheet that asks for the access number is answered with one, or not at all.
            val incomplete = value is ConsentResult.Pin && request.asksAccessNumber &&
                (number == null || !md.moldsign.core.RomanianCEI.accepts(number))
            if (closed || result.isCompleted || incomplete) {
                if (value is ConsentResult.Pin) discardUndelivered(value.pin)
            } else {
                if (value is ConsentResult.Pin && request.asksAccessNumber) accessNumber = number
                submitted = value
                if (rememberPin && rememberAvailable && value is ConsentResult.Pin) remember(value.pin, request.certificate)
                result.complete(value)
            }
        }

        /** Saved credentials belong to this prompt's authority, captured before the PIN sheet was published. */
        @Synchronized internal fun permitsSavedPin(account: String): Boolean =
            !closed && !result.isCompleted && request.certificate?.pinAccountId == account && authority(account)

        /** A biometric callback cannot release a credential revoked while this older dialog was open. */
        @Synchronized internal fun answerSaved(pin: CharArray, number: String? = null): Boolean {
            val account = request.certificate?.pinAccountId
            if (account == null || !permitsSavedPin(account)) {
                discardUndelivered(pin)
                return false
            }
            answer(ConsentResult.Pin(pin), number = number)
            return result.isCompleted
        }

        private fun discardUndelivered(pin: CharArray) {
            // Duplicate callbacks must not wipe the array already owned by the signing thread.
            if (pin !== (submitted as? ConsentResult.Pin)?.pin && pin !== (delivered as? ConsentResult.Pin)?.pin)
                pin.fill('\u0000')
        }

        @Synchronized internal fun finish(consumed: ConsentResult) {
            closed = true
            val unused = submitted
            if (unused is ConsentResult.Pin && unused !== consumed) unused.pin.fill('\u0000')
            delivered = consumed
            submitted = null
            result.cancel()
        }
    }

    private val _pending = MutableStateFlow<PendingConsent?>(null)
    val pending: StateFlow<PendingConsent?> = _pending.asStateFlow()
    private val saveOperation = ThreadLocal<PinSaveOperation?>()

    fun beginPinSaving(request: PinRequest, stillCurrent: () -> Boolean = { true }): PinSaveOperation =
        PinSaveOperation(request, authorizePinSave(), stillCurrent)

    fun <T> withPinSaving(operation: PinSaveOperation, block: () -> T): T {
        val previous = saveOperation.get()
        saveOperation.set(operation)
        return try { block() } finally { saveOperation.set(previous) }
    }
    private var rememberedPin: CharArray? = null
    private var rememberedIdentity: String? = null
    private var rememberedApproval: ((String) -> Boolean)? = null
    @Synchronized private fun remember(pin: CharArray, certificate: CertificateSummary?, approval: (String) -> Boolean) {
        discardRemembered()
        val account = certificate?.pinAccountId
        if (certificate != null && (account == null || !approval(account))) return
        rememberedApproval = approval
        rememberedPin = pin.copyOf()
        rememberedIdentity = certificate?.pinAccountId
    }
    /** The person asked to remember the PIN of the signature in progress. */
    @Synchronized fun remembers(): Boolean = rememberedPin != null
    @Synchronized fun discardRemembered() { rememberedPin?.fill('\u0000'); rememberedPin = null; rememberedIdentity = null; rememberedApproval = null }
    @Synchronized fun afterSuccess(certificate: CertificateSummary): PinToSave? {
        val pin = rememberedPin ?: return null
        val account = certificate.pinAccountId
        val approval = rememberedApproval ?: { _: String -> false }
        if (account == null || !approval(account) ||
            rememberedIdentity != null && rememberedIdentity != certificate.pinAccountId ||
            rememberedIdentity == null && certificate.isUsbToken) { discardRemembered(); return null }
        rememberedPin = null; rememberedIdentity = null; rememberedApproval = null
        return PinToSave(certificate, pin, approval)
    }

    /**
     * Blocks the calling (signing) thread until the UI answers, or [timeoutMs] passes (then [ConsentResult.Cancelled]).
     * Never call on the main thread.
     */
    fun obtain(request: ConsentRequest, timeoutMs: Long? = null): ConsentResult {
        return obtainPin(PinRequest(request.requester, request.documentNames, request.format, request.certificate, request.attemptsLeft), timeoutMs)
    }

    fun obtainPin(request: PinRequest, timeoutMs: Long? = null): ConsentResult = ask(request, timeoutMs, null).first

    /** The PIN and, for a request that asks for it, the card access number. Null when the person declined. */
    fun obtainEntry(request: PinRequest, carried: CharArray? = null, remember: Boolean = false): PinEntry? {
        val (answer, number) = ask(request, null, carried, remember)
        val pin = (answer as? ConsentResult.Pin)?.pin ?: return null
        if (request.asksAccessNumber && number == null) { pin.fill('\u0000'); return null }
        return PinEntry(pin, number)
    }

    private fun ask(request: PinRequest, timeoutMs: Long?, carried: CharArray?, remember: Boolean = false): Pair<ConsentResult, String?> {
        // Capture before the first prompt/await. An older dialog must never acquire fresh authority after deletion.
        val operation = saveOperation.get()
        if (operation != null && !operation.mayRemember(request)) return ConsentResult.Cancelled to null
        val approval = if (operation != null) operation::permits else authorizePinSave()
        val deferred = CompletableDeferred<ConsentResult>()
        val mayRemember = if (operation != null) operation.mayRemember(request) else request.requester == null
        val prompt = PendingConsent(request, deferred, approval, mayRemember, carried, remember && mayRemember) { pin, certificate ->
            if (operation != null) operation.remember(request, pin) else remember(pin, certificate, approval)
        }
        if (!_pending.compareAndSet(null, prompt)) {
            deferred.cancel()
            return ConsentResult.Cancelled to null
        }
        var answer: ConsentResult = ConsentResult.Cancelled
        try {
            answer = runBlocking {
                if (timeoutMs == null) deferred.await() else withTimeoutOrNull(timeoutMs) { deferred.await() } ?: ConsentResult.Cancelled
            }
            return answer to prompt.accessNumber
        } finally {
            prompt.finish(answer)
            _pending.compareAndSet(prompt, null)
        }
    }

    fun cancelPending() { _pending.value?.answer(ConsentResult.Cancelled) }

    val consent = Consent { request -> obtain(request) }
}
