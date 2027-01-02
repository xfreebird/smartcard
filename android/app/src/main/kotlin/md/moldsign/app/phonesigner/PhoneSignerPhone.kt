package md.moldsign.app.phonesigner

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import md.moldsign.app.pin.IdentityHolderMismatch
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import md.moldsign.core.TokenFamily
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerPairingOffer
import md.moldsign.core.phonesigner.PhoneSignerPeer
import md.moldsign.core.phonesigner.PhoneSignerPhoneHost
import md.moldsign.core.phonesigner.PhoneSignerPhoneSession
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import md.moldsign.core.phonesigner.PhoneSignerSignRequest
import md.moldsign.core.phonesigner.PhoneSignerStage

/** Approval, PIN and card for one request of a paired computer; returns the card's signature. */
typealias PhoneSignerSigner =
    suspend (request: PhoneSignerSignRequest, computer: PhoneSignerPeer, progress: (PhoneSignerStage) -> Unit) -> ByteArray

/**
 * The phone's side of "sign on a computer" (spec/phone-signer.md, PS-09): which computers may ask, whether one
 * is connected, and the connection sheet. Approval, PIN and the card stay with [ComputerSigning], which uses the
 * app's ordinary flows.
 */
class PhoneSignerPhone internal constructor(
    private val store: PhoneSignerKeyStore,
    private val scope: CoroutineScope,
    private val phoneName: () -> String,
    private val radioFactory: PhoneSignerRadioFactory,
    private val now: () -> Long = System::currentTimeMillis,
) {
    /** The connection sheet, opened by scanning the computer's code. One sheet: its content changes. */
    sealed interface Pairing {
        data class Confirm(val offer: PhoneSignerPairingOffer) : Pairing

        /** Accepted here: looking for the computer, or the computer is checking the typed code. */
        data class Waiting(val computer: String) : Pairing

        /** The computer shows a code; the owner types it here. [attemptsLeft] after a wrong one. */
        data class Code(val computer: String, val attemptsLeft: Int?) : Pairing

        data class Connected(val computer: String) : Pairing
        data object Failed : Pairing
    }

    private val lock = Any()
    private val _computers = MutableStateFlow(store.peers)
    private val _connected = MutableStateFlow<PhoneSignerPeer?>(null)
    private val _availability = MutableStateFlow(PhoneSignerAvailability.Unknown)
    private val _pairing = MutableStateFlow<Pairing?>(null)
    class Hub(val computer: String) {
        internal val decision = CompletableDeferred<String>()
    }
    private val _hub = MutableStateFlow<Hub?>(null)
    val hub = _hub.asStateFlow()
    private val _preview = MutableStateFlow<Preview?>(null)
    private val approval = Mutex()

    val computers: StateFlow<List<PhoneSignerPeer>> = _computers.asStateFlow()

    /** A paired computer has proven its key on a live link. */
    val connected: StateFlow<PhoneSignerPeer?> = _connected.asStateFlow()
    val availability: StateFlow<PhoneSignerAvailability> = _availability.asStateFlow()
    val pairing: StateFlow<Pairing?> = _pairing.asStateFlow()

    /** One consent decision per request. Neither the signed document nor a PIN enters this flow. */
    class Preview internal constructor(val computer: String, val certificate: ByteArray) {
        internal val decision = CompletableDeferred<IdentityDocument>()
        val cei = md.moldsign.core.RomanianCEI.issued(certificate)
        internal val images = CompletableDeferred<ByteArray>()
    }

    val preview: StateFlow<Preview?> = _preview.asStateFlow()
    @Volatile var previewAvailable: ((ByteArray) -> Boolean)? = null

    internal fun declinePreview(request: Preview) {
        if (_preview.value === request) request.decision.completeExceptionally(PhoneSignerFailure(PhoneSignerFailureCode.Declined))
    }

    internal fun cancelPreview(request: Preview) {
        if (_preview.compareAndSet(request, null)) {
            request.decision.cancel()
            request.images.cancel()
        }
    }

    /** Only an explicit refusal in the consent dialog means declined. The vault may fail or be locked again. */
    internal suspend fun unlockComputerPreview(request: Preview, unlock: suspend (ByteArray) -> IdentityDocument?) {
        if (_preview.value !== request || request.decision.isCompleted) return
        try {
            val document = unlock(request.certificate.copyOf())
            if (!certificate().contentEquals(request.certificate)) throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
            if (document == null) cancelPreview(request)
            else request.decision.complete(document)
        } catch (cancelled: CancellationException) {
            cancelPreview(request)
            throw cancelled
        } catch (_: IdentityHolderMismatch) {
            request.decision.completeExceptionally(PhoneSignerFailure(PhoneSignerFailureCode.CardChanged))
        } catch (error: Exception) {
            request.decision.completeExceptionally(PhoneSignerFailure.of(error))
        }
    }

    /** Public certificate of the card this phone signs with. */
    @Volatile var certificate: suspend () -> ByteArray? = { null }

    /** The USB token that holds this certificate; null for an identity card. The computer draws it. */
    @Volatile var tokenFamily: suspend (ByteArray) -> TokenFamily? = { null }

    /** Null while the app has no screen that could ask the owner: requests are then answered "busy". */
    @Volatile var sign: PhoneSignerSigner? = null

    private var radio: PhoneSignerRadio? = null
    private var foreground = false
    private var offer: Pair<PhoneSignerPairingOffer, Long>? = null
    private val live = LinkedHashMap<Any, PhoneSignerPeer>()
    private var patience: Job? = null

    /** The owner is typing the computer's code: who waits for it, and on which link. */
    private var codeEntry: CompletableDeferred<String?>? = null
    private var codeLink: Any? = null

    /** Live sessions hear here that the phone signs with another card. */
    private val cardChanges = MutableSharedFlow<Unit>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    /** `esemnbun://pair?…` from a scanned code. True when the link was a pairing link, valid or not. */
    fun receive(url: String): Boolean {
        if (!PhoneSignerPairingOffer.isPairingLink(url)) return false
        _hub.value?.decision?.cancel()
        _preview.value?.let(::cancelPreview)
        endPairing()
        _pairing.value = PhoneSignerPairingOffer.parse(url)?.let { Pairing.Confirm(it) } ?: Pairing.Failed
        return true
    }

    fun acceptPairing() {
        synchronized(lock) {
            val scanned = (_pairing.value as? Pairing.Confirm)?.offer ?: return
            if (store.identity() == null) { _pairing.value = Pairing.Failed; return }
            offer = scanned to now()
            _pairing.value = Pairing.Waiting(scanned.computerName)
            patience?.cancel()
            patience = scope.launch {
                delay(PhoneSigner.PAIRING_CONFIRMATION_TIMEOUT_MS)
                synchronized(lock) {
                    if (_pairing.value !is Pairing.Waiting) return@launch
                    offer = null
                    _pairing.value = Pairing.Failed
                }
                refresh()
            }
        }
        refresh()
    }

    /** The six digits from the computer's screen, typed by the owner. */
    fun submitCode(code: String) {
        val entry = synchronized(lock) {
            val asking = _pairing.value as? Pairing.Code ?: return
            val entry = codeEntry ?: return
            codeEntry = null
            _pairing.value = Pairing.Waiting(asking.computer)
            entry
        }
        entry.complete(code)
    }

    fun endPairing() {
        val entry = synchronized(lock) {
            patience?.cancel()
            patience = null
            offer = null
            _pairing.value = null
            codeLink = null
            codeEntry.also { codeEntry = null }
        }
        entry?.complete(null) // the computer is told that the owner gave up
        refresh()
    }

    /** Screenshot fixture only: one step of the connection sheet. Nothing is paired, stored or sent. */
    internal fun previewPairing(step: Pairing) {
        if (md.moldsign.app.DemoMode.supportsResultPreview) _pairing.value = step
    }

    fun forget(computer: PhoneSignerPeer) {
        synchronized(lock) {
            _hub.value?.decision?.cancel()
            _preview.value?.let(::cancelPreview)
            val remaining = _computers.value.filterNot { it.key.contentEquals(computer.key) }
            _computers.value = remaining
            if (remaining.isEmpty()) store.reset() else store.save(remaining)
            // A forgotten computer must lose its live link too.
            radio?.restart()
        }
        refresh()
    }

    /** The phone signs only while the app is on screen. */
    fun setForeground(active: Boolean) {
        synchronized(lock) {
            foreground = active
            if (!active) _hub.value?.decision?.cancel()
            if (!active) _preview.value?.let(::cancelPreview)
        }
        refresh()
    }

    /** The owner answered the system's question about nearby devices, or switched Bluetooth on. */
    fun bluetoothChanged() = refresh()

    /** The phone now signs with another card: connected computers are told over the link they have. */
    fun cardChanged() {
        cardChanges.tryEmit(Unit)
    }

    // MARK: Link

    private fun refresh() {
        synchronized(lock) {
            if (!foreground || (_computers.value.isEmpty() && offer == null)) {
                radio?.stop()
                live.clear()
                _connected.value = null
                return
            }
            val current = radio ?: radioFactory({ _availability.value = it }, ::serve).also { radio = it }
            current.start()
        }
    }

    private fun serve(link: PhoneSignerRecordLink) {
        val id = Any()
        val (known, scanned) = synchronized(lock) {
            if (!foreground) null
            else _computers.value to offer?.takeIf { now() - it.second < PhoneSignerPairingOffer.LIFETIME_MS }?.first
        } ?: return link.close()
        val identity = store.identity() ?: return link.close()
        val host = PhoneSignerPhoneHost(
            phoneName = phoneName(),
            certificate = { certificate() },
            tokenFamily = { tokenFamily(it) },
            sign = { request, computer, progress ->
                withApproval {
                    (sign ?: throw PhoneSignerFailure(PhoneSignerFailureCode.Busy))(request, computer, progress)
                }
            },
            pairingCode = { computer, attemptsLeft -> askCode(computer, attemptsLeft, id) },
            paired = ::paired,
            connected = { computer ->
                synchronized(lock) {
                    if (computer == null) live.remove(id) else if (foreground) live[id] = computer
                    _connected.value = live.values.firstOrNull()
                }
            },
            identityChanges = cardChanges,
            hubLogin = { computer ->
                withApproval {
                    val request = synchronized(lock) {
                        Hub(paired(computer, link, id).name).also { _hub.value = it }
                    }
                    try {
                        val url = request.decision.await()
                        synchronized(lock) { paired(computer, link, id) }
                        url
                    } finally {
                        _hub.compareAndSet(request, null)
                    }
                }
            },
            sharePreview = { der, computer ->
                withApproval { sharePreview(der, computer, link, id) }
            })
        scope.launch {
            try {
                PhoneSignerPhoneSession.serve(link, identity, known, scanned, host)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // A computer that is not answered, or a link that broke: nothing to show.
            } finally {
                linkEnded(id)
            }
        }
    }

    /** Multiple paired computers may be connected. Never stack approval prompts from different links. */
    private suspend fun <T> withApproval(action: suspend () -> T): T {
        if (!approval.tryLock()) throw PhoneSignerFailure(PhoneSignerFailureCode.Busy)
        return try { action() } finally { approval.unlock() }
    }

    private fun paired(computer: PhoneSignerPeer, link: PhoneSignerRecordLink, id: Any): PhoneSignerPeer {
        if (!foreground || !link.isOpen || !live[id]?.key.contentEquals(computer.key)) {
            throw PhoneSignerFailure(PhoneSignerFailureCode.ConnectionLost)
        }
        if (_pairing.value != null) throw PhoneSignerFailure(PhoneSignerFailureCode.Busy)
        return _computers.value.firstOrNull { it.key.contentEquals(computer.key) }
            ?: throw PhoneSignerFailure(PhoneSignerFailureCode.ConnectionLost)
    }

    private suspend fun sharePreview(der: ByteArray, computer: PhoneSignerPeer, link: PhoneSignerRecordLink, id: Any): ByteArray {
        val cei = md.moldsign.core.RomanianCEI.issued(der)
        suspend fun checkSaved() {
            if (!certificate().contentEquals(der)) throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
            if (cei) return
            val available = previewAvailable ?: throw PhoneSignerFailure(PhoneSignerFailureCode.Busy)
            if (!available(der)) throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        }
        checkSaved()
        val request = synchronized(lock) {
            Preview(paired(computer, link, id).name, der.copyOf()).also { _preview.value = it }
        }
        try {
            if (cei) {
                val bytes = request.images.await()
                synchronized(lock) { paired(computer, link, id) }
                checkSaved()
                if (!_preview.compareAndSet(request, null)) throw PhoneSignerFailure(PhoneSignerFailureCode.Cancelled)
                return bytes
            }
            val document = request.decision.await()
            synchronized(lock) { paired(computer, link, id) }
            checkSaved()
            if (!document.matchesSigningCertificate(CertificateSummary.parse(der))) {
                throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
            }
            // The encrypted phone copy is bound to a document reference. Desktop IDP v1 binds to this exact DER.
            val payload = document.savedPreview(der)
            // A screen lock can revoke even a completed unlock while its result awaits dispatch.
            if (!_preview.compareAndSet(request, null)) throw PhoneSignerFailure(PhoneSignerFailureCode.Cancelled)
            return payload
        } finally {
            _preview.compareAndSet(request, null)
        }
    }

    /**
     * The computer whose code was scanned now shows its digits. Returns what the owner typed, or null when they
     * gave up, the tries are used up or the computer went away.
     */
    private suspend fun askCode(computer: PhoneSignerPeer, attemptsLeft: Int?, id: Any): String? {
        val entry = CompletableDeferred<String?>()
        val replaced = synchronized(lock) {
            if (_pairing.value == null || offer == null) return null
            if (attemptsLeft == 0) {
                failPairing()
                return null
            }
            patience?.cancel() // the computer answered; from here it keeps the time
            codeLink = id
            _pairing.value = Pairing.Code(computer.name, attemptsLeft)
            codeEntry.also { codeEntry = entry }
        }
        replaced?.complete(null)
        try {
            return entry.await()
        } catch (error: CancellationException) {
            // The computer went away while the owner was typing.
            synchronized(lock) {
                if (codeEntry === entry) {
                    codeEntry = null
                    if (_pairing.value is Pairing.Code) failPairing()
                }
            }
            throw error
        }
    }

    /** A link ended. If it was the one pairing ran on and pairing did not complete, say so. */
    private fun linkEnded(id: Any) {
        synchronized(lock) {
            live.remove(id)
            _connected.value = live.values.firstOrNull()
            if (codeLink !== id) return
            codeLink = null
            if (_pairing.value is Pairing.Code || _pairing.value is Pairing.Waiting) failPairing()
        }
    }

    /** Call with [lock] held. */
    private fun failPairing() {
        patience?.cancel()
        offer = null
        codeLink = null
        codeEntry?.complete(null)
        codeEntry = null
        _pairing.value = Pairing.Failed
        refresh()
    }

    private fun paired(computer: PhoneSignerPeer) {
        synchronized(lock) {
            val computers = listOf(computer) + _computers.value.filterNot { it.key.contentEquals(computer.key) }
            _computers.value = computers
            store.save(computers)
            patience?.cancel()
            offer = null
            codeLink = null
            if (_pairing.value != null) _pairing.value = Pairing.Connected(computer.name)
        }
    }
}
