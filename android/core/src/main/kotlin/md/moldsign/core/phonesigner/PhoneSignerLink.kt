package md.moldsign.core.phonesigner

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The other device went away or the link was closed locally. */
class PhoneSignerLinkClosed : Exception("Link closed")

/**
 * An ordered, reliable pipe of whole records between one computer and one phone. Bluetooth today; the protocol
 * above it does not depend on the carrier.
 */
interface PhoneSignerLink {
    suspend fun send(record: ByteArray)

    /** The next whole record. Throws [PhoneSignerLinkClosed] once the link has ended. */
    suspend fun receive(): ByteArray

    /** Ends the link; a waiting [receive] throws. Safe to call more than once. */
    fun close()
}

/**
 * One conversation over a carrier's connection. The owner (the Bluetooth peripheral, or a test) feeds received
 * bytes in and provides [write], which delivers one framed record in order.
 *
 * @param closing runs once, when either side ends the conversation.
 */
class PhoneSignerRecordLink(
    private val write: suspend (ByteArray) -> Unit,
    private val closing: () -> Unit = {},
) : PhoneSignerLink {
    private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
    private val stream = PhoneSignerRecordStream()
    private var closed = false

    val isOpen: Boolean @Synchronized get() = !closed

    /** Bytes from the other device, in arrival order. */
    fun received(bytes: ByteArray) {
        val records = synchronized(this) {
            if (closed) return
            try { stream.append(bytes) } catch (_: PhoneSignerRecordStream.Oversized) { null }
        }
        if (records == null) close() else records.forEach { incoming.trySend(it) }
    }

    override suspend fun send(record: ByteArray) {
        if (!isOpen) throw PhoneSignerLinkClosed()
        write(PhoneSignerRecordStream.frame(record))
    }

    /** Records already received are still delivered; after them every call throws. */
    override suspend fun receive(): ByteArray = incoming.receiveCatching().getOrNull() ?: throw PhoneSignerLinkClosed()

    override fun close() {
        synchronized(this) {
            if (closed) return
            closed = true
        }
        incoming.close()
        closing()
    }
}

/** Closes [link] if [operation] has not finished in time, which makes its pending `receive` throw. */
internal suspend fun <T> phoneSignerDeadline(milliseconds: Long, link: PhoneSignerLink, operation: suspend () -> T): T =
    coroutineScope {
        val watchdog = launch {
            delay(milliseconds)
            link.close()
        }
        try { operation() } finally { watchdog.cancel() }
    }
