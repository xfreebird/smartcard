package md.moldsign.core.phonesigner

import md.moldsign.core.TokenFamily
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withTimeout

/** What the phone app supplies: its identity, and the approval + PIN + card flow for one request. */
class PhoneSignerPhoneHost(
    val phoneName: String,
    /** Public certificate of the card this phone signs with, or null when none is chosen. */
    val certificate: suspend () -> ByteArray?,
    /** The USB token that holds this certificate, or null for an identity card. The computer only draws it. */
    val tokenFamily: suspend (ByteArray) -> TokenFamily? = { null },
    /**
     * Runs approval, PIN and the card for one request and returns the card's signature. Throws
     * [PhoneSignerFailure] or a `CardError`. Cancelling the coroutine withdraws a request that has not reached
     * the card yet.
     */
    val sign: suspend (request: PhoneSignerSignRequest, computer: PhoneSignerPeer,
                       progress: (PhoneSignerStage) -> Unit) -> ByteArray,
    /**
     * Pairing: the computer shows a connection code; ask the owner to type it. `attemptsLeft` is null the first
     * time and the tries left after a wrong code (0: none, tell the owner). Null: the owner gave up. It is
     * cancelled when the computer goes away meanwhile.
     */
    val pairingCode: suspend (computer: PhoneSignerPeer, attemptsLeft: Int?) -> String? = { _, _ -> null },
    /** A computer completed pairing with the scanned code and the typed one: store it. */
    val paired: suspend (PhoneSignerPeer) -> Unit = {},
    /** A paired computer proved its key (the peer) or the link ended (null). Drives the status line only. */
    val connected: (PhoneSignerPeer?) -> Unit = {},
    /** Emits whenever the phone signs with another card (or none): the connected computer is told at once. */
    val identityChanges: Flow<Unit> = emptyFlow(),
    /** The owner explicitly approved sharing a saved MD preview or freshly read CEI data for this certificate and paired peer. */
    val sharePreview: (suspend (ByteArray, PhoneSignerPeer) -> ByteArray)? = null,
    val hubLogin: (suspend (PhoneSignerPeer) -> String)? = null,
) {
    /** A token has no identity document to preview. */
    internal suspend fun identity(certificate: ByteArray?, allowCEI: Boolean = false): PhoneSignerMessage.Identity {
        val cei = md.moldsign.core.RomanianCEI.issued(certificate)
        val announced = if (cei && !allowCEI) null else certificate
        val token = announced?.let { tokenFamily(it) }
        return PhoneSignerMessage.Identity(announced, phoneName, sharePreview != null && token == null && (!cei || allowCEI), token, hubLogin != null)
    }
}

/**
 * The phone's end of one link. It answers only computers it is paired with (or the one whose code was just
 * scanned), signs one request at a time and never acts before the computer has proven its key.
 */
object PhoneSignerPhoneSession {
    private class Opened(val channel: PhoneSignerChannel, val computer: PhoneSignerPeer, val check: PhoneSignerPairingCheck?)

    /** One request at a time; the computer may cancel the one that is running. */
    private class Active(private val work: CoroutineScope, private val outbox: Outbox) {
        private var id: String? = null
        private var job: Job? = null
        private var sharing = false
        private var previewCardChanged = false

        @Synchronized fun start(request: String, preview: Boolean = false, action: suspend () -> PhoneSignerMessage) {
            if (id != null) {
                outbox.send(failure(request, PhoneSignerFailureCode.Busy))
                return
            }
            id = request
            sharing = preview
            previewCardChanged = false
            val task = work.async(start = CoroutineStart.LAZY) { action() }
            job = task
            // Await separately so even cancellation before the task starts releases its slot.
            work.launch {
                val answer = try {
                    task.await()
                } catch (error: Throwable) {
                    PhoneSignerMessage.Failure(request, PhoneSignerFailure.of(error))
                }
                // A batch's next request can arrive immediately after the previous answer.
                val changed = synchronized(this@Active) {
                    id = null
                    job = null
                    previewCardChanged
                }
                outbox.send(if (changed) failure(request, PhoneSignerFailureCode.CardChanged) else answer)
            }
        }

        fun cardChanged() {
            synchronized(this) {
                if (!sharing || job == null) return
                previewCardChanged = true
                job
            }?.cancel()
        }

        fun cancel(request: String?) {
            synchronized(this) { if (request == null || request == id) job else null }?.cancel()
        }
    }

    /**
     * Sends messages one at a time in the order they were queued, so record counters stay in step when a
     * progress update and a result are produced on different coroutines.
     */
    private class Outbox(private val link: PhoneSignerLink, private val channel: PhoneSignerChannel, scope: CoroutineScope) {
        private class Pending(val message: PhoneSignerMessage, val delivered: CompletableDeferred<Unit>? = null)
        private val queue = Channel<Pending>(Channel.UNLIMITED)
        private val pump = scope.launch {
            for (pending in queue) {
                if (pending.delivered?.isCancelled == true) continue
                try {
                    link.send(channel.seal(pending.message))
                    pending.delivered?.complete(Unit)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    link.close()
                    break
                }
            }
        }

        fun send(message: PhoneSignerMessage) { queue.trySend(Pending(message)) }

        /** Keep at most one chunk in flight so a slow Bluetooth link can still be cancelled. */
        suspend fun sendChunk(message: PhoneSignerMessage.PreviewChunk) {
            val delivered = CompletableDeferred<Unit>(currentCoroutineContext()[Job])
            queue.send(Pending(message, delivered))
            delivered.await()
        }

        /** Lets queued messages go out, then stops. */
        suspend fun finish() {
            queue.close()
            pump.join()
        }
    }

    /**
     * Serves [link] until it ends. [pairing] is the code the owner just scanned and accepted, if any. Returns
     * normally when the computer goes away; throws when the link had to be refused.
     */
    suspend fun serve(link: PhoneSignerLink, identity: PhoneSignerIdentityKey, computers: List<PhoneSignerPeer>,
                      pairing: PhoneSignerPairingOffer? = null, host: PhoneSignerPhoneHost) {
        // Requests and the outbox must not keep this call from returning once the computer is gone.
        val work = CoroutineScope(currentCoroutineContext().minusKey(Job) + SupervisorJob())
        try {
            val opened = try {
                phoneSignerDeadline(PhoneSigner.HANDSHAKE_TIMEOUT_MS, link) { open(link, identity, computers, pairing, host) }
            } catch (failure: PhoneSignerHandshakeException) {
                // A phone cannot drop a Bluetooth central; tell an unknown computer to leave instead.
                try {
                    link.send(byteArrayOf(PhoneSignerRecordType.REJECT))
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    // The link is gone already.
                }
                throw failure
            }
            converse(link, opened, host, work)
        } catch (_: PhoneSignerLinkClosed) {
            // The computer went away.
        } finally {
            work.cancel()
            link.close()
        }
    }

    private suspend fun open(link: PhoneSignerLink, identity: PhoneSignerIdentityKey, computers: List<PhoneSignerPeer>,
                             pairing: PhoneSignerPairingOffer?, host: PhoneSignerPhoneHost): Opened {
        val first = link.receive()
        if (PhoneSignerPhoneHandshake.isPairingOffer(first)) {
            val scanned = pairing ?: throw PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.UnknownPeer)
            val reply = PhoneSignerPhoneHandshake.answerPairing(first, identity, scanned, host.phoneName)
            link.send(reply.answer)
            return Opened(reply.channel, PhoneSignerPeer(scanned.computerKey, scanned.computerName), reply.check)
        }
        val reply = PhoneSignerPhoneHandshake.answer(first, identity, computers.map { it.key })
        link.send(reply.answer)
        val known = computers.firstOrNull { it.key.contentEquals(reply.computer) } ?: PhoneSignerPeer(reply.computer, "-")
        return Opened(reply.channel, known, null)
    }

    private suspend fun converse(link: PhoneSignerLink, opened: Opened, host: PhoneSignerPhoneHost, work: CoroutineScope) {
        val channel = opened.channel
        var computer = opened.computer
        val outbox = Outbox(link, channel, work)
        val active = Active(work, outbox)
        var proven = false
        var allowCEI = false
        var announcing = false
        try {
            if (opened.check != null) {
                // A pairing link: nothing else is answered until the owner typed the computer's code.
                computer = pair(link, channel, outbox, opened.check, computer, host) ?: return
            }
            while (true) {
                when (val message = channel.open(link.receive())) {
                    is PhoneSignerMessage.Hello -> {
                        if (message.version != PhoneSigner.PROTOCOL_VERSION) {
                            outbox.send(PhoneSignerMessage.Failure("hello", PhoneSignerFailure(PhoneSignerFailureCode.Unsupported)))
                            outbox.finish()
                            return
                        }
                        if (!proven) allowCEI = message.ceiSigning == 1
                        computer = computer.named(message.name)
                        proven = true
                        host.connected(computer)
                        val certificate = host.certificate()
                        outbox.send(host.identity(certificate, allowCEI))
                        if (!announcing) {
                            announcing = true
                            work.launch(start = CoroutineStart.UNDISPATCHED) {
                                var previous = certificate
                                host.identityChanges.collect {
                                    val next = host.certificate()
                                    if (!previous.contentEquals(next)) active.cardChanged()
                                    previous = next
                                    outbox.send(host.identity(next, allowCEI))
                                }
                            }
                        }
                    }
                    is PhoneSignerMessage.HubLogin -> {
                        if (!proven) throw malformedHandshake()
                        active.start(message.id) {
                            val login = host.hubLogin ?: throw PhoneSignerFailure(PhoneSignerFailureCode.Unsupported)
                            val url = withTimeout(300_000L) { login(opened.computer) }
                            if (url.length > 8192 || !md.moldsign.core.RomanianHub.destination(url))
                                throw PhoneSignerFailure(PhoneSignerFailureCode.InvalidRequest)
                            PhoneSignerMessage.HubRedirect(message.id, url)
                        }
                    }
                    is PhoneSignerMessage.PreviewRequest -> {
                        if (!proven) throw malformedHandshake()
                        active.start(message.id, preview = true) {
                            withTimeout(PhoneSigner.PREVIEW_TIMEOUT_MS) {
                                // The stored name, even when a hello claims to be a different computer.
                                preview(message, allowCEI, opened.computer, host, outbox)
                            }
                        }
                    }
                    is PhoneSignerMessage.Sign -> {
                        if (!proven) throw malformedHandshake()
                        val request = message.request
                        if (!request.isWellFormed || (!allowCEI && PhoneSignerDigestPolicy.ceiDigest(request.digestInfo) != null)) {
                            outbox.send(failure(request.id, PhoneSignerFailureCode.InvalidRequest))
                            continue
                        }
                        val requester = computer
                        active.start(request.id) { sign(request, requester, host, outbox) }
                    }
                    is PhoneSignerMessage.Cancel -> active.cancel(message.id)
                    else -> Unit
                }
            }
        } finally {
            active.cancel(null)
            if (proven) host.connected(null)
        }
    }

    private fun failure(id: String, code: PhoneSignerFailureCode) = PhoneSignerMessage.Failure(id, PhoneSignerFailure(code))

    private suspend fun preview(request: PhoneSignerMessage.PreviewRequest, allowCEI: Boolean, computer: PhoneSignerPeer,
                                host: PhoneSignerPhoneHost, outbox: Outbox): PhoneSignerMessage {
        val share = host.sharePreview ?: throw PhoneSignerFailure(PhoneSignerFailureCode.Unsupported)
        val certificate = host.certificate() ?: throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        if (PhoneSignerDigestPolicy.certificateHash(certificate) != request.certificateSHA256) {
            throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
        }
        currentCoroutineContext().ensureActive()
        val cei = md.moldsign.core.RomanianCEI.issued(certificate)
        if (cei && !allowCEI) throw PhoneSignerFailure(PhoneSignerFailureCode.Unsupported)
        val bytes = share(certificate, computer)
        val limit = if (cei) 600 * 1024 else PhoneSigner.MAX_PREVIEW_BYTES
        if (bytes.size !in 1..limit) throw PhoneSignerFailure(PhoneSignerFailureCode.InvalidRequest)
        var offset = 0
        while (true) {
            if (!host.certificate().contentEquals(certificate)) throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
            currentCoroutineContext().ensureActive()
            val end = minOf(bytes.size, offset + PhoneSigner.PREVIEW_CHUNK_BYTES)
            val message = PhoneSignerMessage.PreviewChunk(request.id, request.certificateSHA256, offset, bytes.size,
                bytes.copyOfRange(offset, end))
            if (end == bytes.size) return message
            outbox.sendChunk(message)
            offset = end
        }
    }

    private suspend fun sign(request: PhoneSignerSignRequest, computer: PhoneSignerPeer, host: PhoneSignerPhoneHost,
                             outbox: Outbox): PhoneSignerMessage {
        val certificate = host.certificate() ?: throw PhoneSignerFailure(PhoneSignerFailureCode.NoCard)
        if (PhoneSignerDigestPolicy.certificateHash(certificate) != request.certificateSHA256) {
            throw PhoneSignerFailure(PhoneSignerFailureCode.CardChanged)
        }
        if (md.moldsign.core.RomanianCEI.issued(certificate) != (PhoneSignerDigestPolicy.ceiDigest(request.digestInfo) != null))
            throw PhoneSignerFailure(PhoneSignerFailureCode.InvalidRequest)
        outbox.send(PhoneSignerMessage.Progress(request.id, PhoneSignerStage.WaitingForApproval))
        val signature = host.sign(request, computer) { stage -> outbox.send(PhoneSignerMessage.Progress(request.id, stage)) }
        // Never hand over bytes that are not this card's signature of this digest.
        if (!PhoneSignerDigestPolicy.verify(signature, request.digestInfo, certificate)) {
            throw PhoneSignerFailure(PhoneSignerFailureCode.CardError)
        }
        return PhoneSignerMessage.Signature(request.id, signature, certificate)
    }

    private sealed class CodeEntry {
        class Typed(val code: String?) : CodeEntry()
        object LinkEnded : CodeEntry()
    }

    /**
     * The code step of pairing. Returns the stored computer when the link goes on as a session; null when the
     * owner gave up or ran out of tries.
     */
    private suspend fun pair(link: PhoneSignerLink, channel: PhoneSignerChannel, outbox: Outbox,
                             check: PhoneSignerPairingCheck, computer: PhoneSignerPeer, host: PhoneSignerPhoneHost): PhoneSignerPeer? {
        // This message opened with keys bound to the scanned secret: it is the computer whose code was scanned.
        val name = phoneSignerDeadline(PhoneSigner.HANDSHAKE_TIMEOUT_MS, link) {
            (channel.open(link.receive()) as? PhoneSignerMessage.Pair)?.name ?: throw malformedHandshake()
        }
        val asking = computer.named(name)
        var attemptsLeft: Int? = null
        while (true) {
            // While the owner types, the computer sends nothing: a record or the end of the link stops the asking.
            val tries = attemptsLeft
            val entry = coroutineScope {
                val typing = async { host.pairingCode(asking, tries) }
                val ending = async { try { link.receive() } catch (_: PhoneSignerLinkClosed) { null } }
                select<CodeEntry> {
                    typing.onAwait { CodeEntry.Typed(it) }
                    ending.onAwait { CodeEntry.LinkEnded }
                }.also {
                    typing.cancel()
                    ending.cancel()
                }
            }
            val typed = when (entry) {
                is CodeEntry.Typed -> entry.code
                CodeEntry.LinkEnded -> { link.close(); throw PhoneSignerLinkClosed() }
            }
            if (typed == null) {
                outbox.send(failure("pair", PhoneSignerFailureCode.Cancelled))
                outbox.finish()
                return null
            }
            outbox.send(PhoneSignerMessage.PairingCode(typed))
            val reply = phoneSignerDeadline(PhoneSigner.HANDSHAKE_TIMEOUT_MS, link) { channel.open(link.receive()) }
            when {
                reply is PhoneSignerMessage.Paired && reply.nonce != null -> {
                    // The computer says the digits are right; they must also be the ones it committed to.
                    if (!check.accepts(typed, reply.nonce)) throw failedAuthentication()
                    host.paired(asking)
                    outbox.send(PhoneSignerMessage.Paired(null))
                    return asking
                }
                reply is PhoneSignerMessage.Failure && reply.failure.code == PhoneSignerFailureCode.WrongCode -> {
                    val left = reply.failure.attemptsLeft
                    if (left == null || left <= 0) {
                        host.pairingCode(asking, 0)   // lets the owner see that the tries are used up
                        return null
                    }
                    attemptsLeft = left
                }
                else -> throw malformedHandshake()
            }
        }
    }
}
