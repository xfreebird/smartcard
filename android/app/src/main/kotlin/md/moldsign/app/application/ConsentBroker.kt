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
    val certificate: CertificateSummary?, val attemptsLeft: Int? = null) {
    val isUsbToken: Boolean get() = certificate?.isUsbToken == true
}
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
        private val remember: (CharArray, CertificateSummary?) -> Unit = { _, _ -> }) {
        private var closed = false
        private var submitted: ConsentResult? = null
        private var delivered: ConsentResult? = null

        @Synchronized fun answer(value: ConsentResult, rememberPin: Boolean = false) {
            if (closed || result.isCompleted) {
                if (value is ConsentResult.Pin) discardUndelivered(value.pin)
            } else {
                submitted = value
                if (rememberPin && rememberAvailable && value is ConsentResult.Pin) remember(value.pin, request.certificate)
                result.complete(value)
            }
        }

        /** Saved credentials belong to this prompt's authority, captured before the PIN sheet was published. */
        @Synchronized internal fun permitsSavedPin(account: String): Boolean =
            !closed && !result.isCompleted && request.certificate?.pinAccountId == account && authority(account)

        /** A biometric callback cannot release a credential revoked while this older dialog was open. */
        @Synchronized internal fun answerSaved(pin: CharArray): Boolean {
            val account = request.certificate?.pinAccountId
            if (account == null || !permitsSavedPin(account)) {
                discardUndelivered(pin)
                return false
            }
            answer(ConsentResult.Pin(pin))
            return true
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

    fun obtainPin(request: PinRequest, timeoutMs: Long? = null): ConsentResult {
        // Capture before the first prompt/await. An older dialog must never acquire fresh authority after deletion.
        val operation = saveOperation.get()
        if (operation != null && !operation.mayRemember(request)) return ConsentResult.Cancelled
        val approval = if (operation != null) operation::permits else authorizePinSave()
        val deferred = CompletableDeferred<ConsentResult>()
        val mayRemember = if (operation != null) operation.mayRemember(request) else request.requester == null
        val prompt = PendingConsent(request, deferred, approval, mayRemember) { pin, certificate ->
            if (operation != null) operation.remember(request, pin) else remember(pin, certificate, approval)
        }
        if (!_pending.compareAndSet(null, prompt)) {
            deferred.cancel()
            return ConsentResult.Cancelled
        }
        var answer: ConsentResult = ConsentResult.Cancelled
        try {
            answer = runBlocking {
                if (timeoutMs == null) deferred.await() else withTimeoutOrNull(timeoutMs) { deferred.await() } ?: ConsentResult.Cancelled
            }
            return answer
        } finally {
            prompt.finish(answer)
            _pending.compareAndSet(prompt, null)
        }
    }

    fun cancelPending() { _pending.value?.answer(ConsentResult.Cancelled) }

    val consent = Consent { request -> obtain(request) }
}
