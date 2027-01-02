package md.moldsign.app.phonesigner

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.Job
import md.moldsign.app.application.ConsentBroker
import md.moldsign.app.application.PinRequest
import md.moldsign.app.application.PinToSave
import md.moldsign.app.application.PinSaveOperation
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.pin.invalidatesSavedPin
import md.moldsign.app.nfc.NfcConnectionLost
import md.moldsign.app.nfc.NfcScanTimeout
import md.moldsign.app.nfc.NfcSigningController
import md.moldsign.app.nfc.NfcUnavailable
import md.moldsign.core.CardError
import md.moldsign.core.CardSigningService
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ChainCerts
import md.moldsign.core.Consent
import md.moldsign.core.ConsentResult
import md.moldsign.app.application.PinEntry
import md.moldsign.app.nfc.AccessNumberBook
import md.moldsign.core.ContactlessEid
import md.moldsign.core.RomanianCeiError
import md.moldsign.core.ReaderState
import md.moldsign.core.SigningService
import md.moldsign.core.TransportProvider
import md.moldsign.core.XadesDigest
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerFailure
import md.moldsign.core.phonesigner.PhoneSignerFailureCode
import md.moldsign.core.phonesigner.PhoneSignerPeer
import md.moldsign.core.phonesigner.PhoneSignerSignRequest
import md.moldsign.core.phonesigner.PhoneSignerStage
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/** The card this phone signs with for a computer. [readerId] is null when the card is held to the phone. */
class ComputerSigningCard(val certificate: CertificateSummary, val readerId: String?)

/**
 * One card signature for a paired computer (spec/phone-signer.md §5, PS-09). Approval and PIN once per eID batch
 * or per USB token signature. The PIN and the card never leave this phone; the computer receives the signature.
 *
 * The card conversation follows the rules of local signing (docs/17): the card is identified and its exact
 * certificate compared before authentication and again before VERIFY; one VERIFY; nothing is retried.
 */
class ComputerSigning(
    private val consent: ConsentBroker,
    private val nfc: NfcSigningController,
    private val reader: SigningService,
    /** Runs the job with the app's "busy" light on, which also keeps the app's own flows from starting. */
    private val whileBusy: suspend (suspend () -> ByteArray) -> ByteArray,
    private val isBusy: () -> Boolean,
    /** A document was signed for [computer]: the activity list says so. */
    private val signed: (document: String, computer: String) -> Unit = { _, _ -> },
    /** A rejected or uncertain PIN invalidates only this credential account. */
    private val wrongPin: (pinAccount: String) -> Unit = {},
    private val now: () -> Long = System::currentTimeMillis,
    private val rememberCard: (CertificateSummary) -> Unit = {},
    private val numbers: AccessNumberBook? = null,
    private val savePin: (PinToSave) -> Unit = { it.pin.fill('\u0000') },
) {
    /** The card chosen on screen, or null. Set by the screen's model. */
    @Volatile var card: () -> ComputerSigningCard? = { null }

    /** False while the app is in a flow of its own. Set by the screen's model. */
    @Volatile var idle: () -> Boolean = { false }

    private val _failures = MutableSharedFlow<Pair<String, Throwable>>(extraBufferCapacity = 8)

    /** Card failures while signing for a computer: the document and what went wrong, for the screen. */
    val failures: SharedFlow<Pair<String, Throwable>> = _failures.asSharedFlow()

    /** One approval and one PIN entry serve the documents of one batch. Memory only. */
    private data class BatchKey(val computer: String, val batch: String, val certificateSha1: String,
                                val documents: List<String>?, val index: Int)
    private class Batch(val key: BatchKey, val pin: CharArray, var used: Long)

    private var batch: Batch? = null

    /** Dropped on any failure, when the app leaves the foreground and after [PhoneSigner.BATCH_IDLE_LIMIT_MS]. */
    @Synchronized fun forgetBatch(certificateSha1: String? = null) {
        if (certificateSha1 != null && !certificateSha1.equals(batch?.key?.certificateSha1, ignoreCase = true)) return
        batch?.pin?.fill('\u0000')
        batch = null
    }

    @Synchronized private fun batchPin(key: BatchKey): CharArray? {
        val current = batch?.takeIf { it.key == key && now() - it.used < PhoneSigner.BATCH_IDLE_LIMIT_MS }
        if (current == null) forgetBatch()
        return current?.pin?.copyOf()
    }

    @Synchronized private fun keep(key: BatchKey, pin: CharArray) {
        val current = batch
        if (current != null && current.key == key) current.used = now()
        else {
            forgetBatch()
            batch = Batch(key, pin.copyOf(), now())
        }
    }

    suspend fun sign(request: PhoneSignerSignRequest, computer: PhoneSignerPeer, progress: (PhoneSignerStage) -> Unit): ByteArray {
        if (!idle() || isBusy() || consent.pending.value != null) throw PhoneSignerFailure(PhoneSignerFailureCode.Busy)
        val card = card() ?: throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        val certificate = card.certificate
        if (certificate.isUsbToken && card.readerId.isNullOrBlank()) throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        if (certificate.isIDPrime && PhoneSignerDigestPolicy.algorithm(request.digestInfo) != XadesDigest.SHA256 &&
            (certificate.usesSignaturePin || !request.isMPassLogin))
            throw PhoneSignerFailure(PhoneSignerFailureCode.InvalidRequest)
        val der = certificate.der?.copyOf() ?: throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        if (PhoneSignerDigestPolicy.certificateHash(der) != request.certificateSHA256) {
            throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
        }
        val name = request.documents[request.index]
        val cei = certificate.isRomanianCEI
        if (!request.isWellFormed || cei != (PhoneSignerDigestPolicy.ceiDigest(request.digestInfo) != null))
            throw PhoneSignerFailure(PhoneSignerFailureCode.InvalidRequest)
        val key = BatchKey(computer.id, request.batch, certificate.sha1Hex,
            if (cei) request.documents else null, if (cei) request.index else 0)
        val needsCAN = cei && card.readerId == null
        val savedCAN = if (needsCAN) numbers?.number(der) else null
        val owner = currentCoroutineContext()[Job]
        val requester = request.origin?.let { "${computer.name} · $it" } ?: computer.name
        val documents = if (certificate.isUsbToken) listOf(name) else request.documents
        val pinSaving = consent.beginPinSaving(PinRequest(requester, documents, "", certificate)) { owner?.isCancelled != true }
        owner?.invokeOnCompletion { cause -> if (cause != null) pinSaving.cancel() }
        try { return whileBusy {
            val askCAN = needsCAN && savedCAN == null
            val cached = if (certificate.isUsbToken || askCAN) null else batchPin(key)
            val entry = cached?.let { PinEntry(it, null) } ?: ask(request, computer, certificate, pinSaving, askCAN)
            val pin = entry.pin
            try {
                progress(PhoneSignerStage.WaitingForCard)
                val signature = try {
                    if (card.readerId == null) overNfc(request, name, computer, certificate, der, pin, entry.accessNumber ?: savedCAN, progress)
                    else {
                        progress(PhoneSignerStage.Signing)
                        withContext(Dispatchers.IO) {
                            val approval = bound(certificate, der, pin, card.readerId)
                            val result = if (cei) reader.signPairedCei(request.digestInfo, name, approval, computer.name,
                                card.readerId, certificate.sha1Hex)
                            else reader.signDigestInfo(request.digestInfo, name, approval, computer.name,
                                card.readerId, certificate.sha1Hex, request.isMPassLogin)
                            if (!result.certificateDer.contentEquals(der)) throw CardError.CardChanged(certificate.sha1Hex, "")
                            result.signature
                        }
                    }
                } catch (error: Throwable) {
                    forgetBatch()
                    if (needsCAN && error is RomanianCeiError.AccessNumberRejected) numbers?.rejected(der)
                    if (error.invalidatesSavedPin) certificate.pinAccountId?.let(wrongPin)
                    if (error !is CancellationException && error !is CardError.Cancelled) _failures.tryEmit(name to error)
                    throw reported(error)
                }
                currentCoroutineContext().ensureActive()
                if (!PhoneSignerDigestPolicy.verify(signature, request.digestInfo, der))
                    throw CardError.Protocol("The computer signature did not verify")
                if (!certificate.isUsbToken) {
                    if (cei && request.index == request.documents.lastIndex) forgetBatch()
                    else keep(if (cei) key.copy(index = request.index + 1) else key, pin)
                    rememberCard(certificate)
                    if (needsCAN) entry.accessNumber?.let { numbers?.accepted(it, certificate) }
                }
                signed(name, computer.name)
                currentCoroutineContext().ensureActive()
                pinSaving.afterSuccess(certificate)?.let(savePin)
                signature
            } finally {
                pin.fill('\u0000')
            }
        } } catch (error: Throwable) { forgetBatch(); pinSaving.cancel(); throw error }
        finally { pinSaving.close() }
    }

    /** Each token approval names only the document about to be signed. An eID approval covers the batch. */
    private suspend fun ask(request: PhoneSignerSignRequest, computer: PhoneSignerPeer, certificate: CertificateSummary,
                            pinSaving: PinSaveOperation, askCAN: Boolean): PinEntry {
        val requester = request.origin?.let { "${computer.name} · $it" } ?: computer.name
        val documents = if (certificate.isUsbToken) listOf(request.documents[request.index]) else request.documents
        val typed = AtomicReference<PinEntry?>()
        val answer = try {
            blocking(onCancel = consent::cancelPending) {
                consent.withPinSaving(pinSaving) {
                    consent.obtainEntry(PinRequest(requester, documents, format = "", certificate = certificate,
                        asksAccessNumber = askCAN)).also(typed::set)
                }
            }
        } catch (error: CancellationException) {
            // Withdrawn at the moment the owner confirmed: the PIN is not used and not kept.
            typed.get()?.pin?.fill('\u0000')
            throw error
        }
        return answer ?: throw PhoneSignerFailure(PhoneSignerFailureCode.Declined)
    }

    private suspend fun overNfc(request: PhoneSignerSignRequest, name: String, computer: PhoneSignerPeer,
                                certificate: CertificateSummary, der: ByteArray, pin: CharArray, can: String?,
                                progress: (PhoneSignerStage) -> Unit): ByteArray = blocking(onCancel = nfc::cancel) {
        nfc.open().use { session ->
            try {
                // Nothing is authenticated before the card is known to be the one the request was built for.
                val tapped = ContactlessEid.identify(session, can, expectingRomanian = certificate.isRomanianCEI)
                try {
                    if (tapped.certificate.der?.contentEquals(der) != true) throw CardError.CardChanged(certificate.sha1Hex, "")
                    session.identified()
                    progress(PhoneSignerStage.Signing)
                    val service = CardSigningService(TransportProvider { tapped.transport }, MutableStateFlow(ReaderState.CardPresent("NFC")),
                        chainDer = ChainCerts.chain, onCardSignature = session::cardSigned, onProgress = session::step, nativeTokens = { false })
                    val approval = bound(certificate, der, pin)
                    if (certificate.isRomanianCEI)
                        service.signPairedCei(request.digestInfo, name, approval, computer.name, null, certificate.sha1Hex).signature
                    else service.signDigestInfo(request.digestInfo, name, approval, computer.name, null, certificate.sha1Hex).signature
                } finally { tapped.session?.end() }
            } catch (error: Throwable) {
                session.failure(error)
                throw error
            }
        }
    }

    /** Hands the PIN only to the card with exactly this certificate; asked once, right before VERIFY. */
    private fun bound(certificate: CertificateSummary, der: ByteArray, pin: CharArray,
                      readerId: String? = null) = Consent { live ->
        if (certificate.isUsbToken || certificate.isRomanianCEI) {
            val selected = card()?.takeIf { it.readerId == readerId } ?: throw CardError.NoCard()
            certificate.requireSameCard(selected.certificate)
        }
        certificate.requireSameCard(live.certificate)
        if (live.certificate.der?.contentEquals(der) != true) {
            throw CardError.CardChanged(certificate.sha1Hex, live.certificate.sha1Hex)
        }
        ConsentResult.Pin(pin.copyOf())
    }

    /** What the computer is told when the phone's own NFC step ended; card errors are named by the core. */
    private fun reported(error: Throwable): Throwable = when (error) {
        is NfcConnectionLost -> PhoneSignerFailure(PhoneSignerFailureCode.ConnectionLost)
        is NfcScanTimeout -> PhoneSignerFailure(PhoneSignerFailureCode.Cancelled)
        is NfcUnavailable -> PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        else -> error
    }

    /**
     * Blocking card or consent work, off the caller's thread. When the computer withdraws the request,
     * [onCancel] makes the work return; it is never abandoned half way.
     */
    private suspend fun <T> blocking(onCancel: () -> Unit, work: () -> T): T = coroutineScope {
        val finished = AtomicBoolean(false)
        val watcher = launch(start = CoroutineStart.UNDISPATCHED) {
            try { awaitCancellation() } finally { if (!finished.get()) onCancel() }
        }
        try {
            withContext(Dispatchers.IO) { work() }
        } finally {
            finished.set(true)
            watcher.cancel()
        }
    }
}
