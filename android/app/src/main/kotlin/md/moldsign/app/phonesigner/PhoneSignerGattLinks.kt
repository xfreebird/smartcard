package md.moldsign.app.phonesigner

import kotlinx.coroutines.CompletableDeferred
import md.moldsign.core.phonesigner.PhoneSignerLinkClosed
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import java.io.ByteArrayOutputStream

/**
 * The conversations of the Bluetooth peripheral, without the radio (spec/phone-signer.md §6). Every computer
 * that subscribes and writes gets a conversation; the handshake above decides whether it is answered.
 *
 * The radio adapter reports what the GATT server saw and provides [notify], which hands one notification to
 * the Bluetooth stack and reports whether it was taken; [notificationSent] continues after each one.
 *
 * @param accepted receives each new conversation; nothing about the computer is trusted yet.
 */
internal class PhoneSignerGattLinks(
    private val notify: (device: String, chunk: ByteArray) -> Boolean,
    private val accepted: (PhoneSignerRecordLink) -> Unit,
) {
    private class Outgoing(val link: PhoneSignerRecordLink, val chunks: ArrayDeque<ByteArray>, val done: CompletableDeferred<Unit>)

    private class Computer {
        var mtu = DEFAULT_MTU
        var subscribed = false
        var link: PhoneSignerRecordLink? = null
        var conversations = 0
        var awaitingAck = false
        val outgoing = ArrayDeque<Outgoing>()
        val prepared = ByteArrayOutputStream()
    }

    private val computers = HashMap<String, Computer>()

    @Synchronized fun mtuChanged(device: String, mtu: Int) {
        computers.getOrPut(device, ::Computer).mtu = mtu
    }

    @Synchronized fun subscribed(device: String) {
        computers.getOrPut(device, ::Computer).subscribed = true
    }

    @Synchronized fun isSubscribed(device: String): Boolean = computers[device]?.subscribed == true

    /** The computer stopped listening: its conversation cannot be answered any more. */
    fun unsubscribed(device: String) {
        synchronized(this) { computers[device]?.also { it.subscribed = false }?.link }?.close()
    }

    fun disconnected(device: String) {
        synchronized(this) { computers.remove(device)?.link }?.close()
    }

    /** Ends every conversation, as when the service is withdrawn. */
    fun closeAll() {
        val links = synchronized(this) {
            computers.values.mapNotNull { it.link }.also { computers.clear() }
        }
        links.forEach { it.close() }
    }

    /** One complete write to the to-phone characteristic. The bytes of all writes form one stream. */
    fun written(device: String, value: ByteArray) {
        var fresh = false
        val link = synchronized(this) {
            // A computer that has not subscribed could not receive an answer: nothing to do for it.
            val computer = computers[device]?.takeIf { it.subscribed } ?: return
            computer.link?.takeIf { it.isOpen } ?: run {
                // A stranger may connect, but not keep the phone busy: conversations per connection are limited.
                if (computer.conversations >= CONVERSATION_LIMIT) return
                computer.conversations++
                fresh = true
                makeLink(device, computer).also { computer.link = it }
            }
        }
        if (fresh) accepted(link)
        link.received(value)
    }

    /** A part of a long write; false when it does not continue the parts before it. */
    @Synchronized fun prepared(device: String, offset: Int, value: ByteArray): Boolean {
        val computer = computers[device] ?: return false
        if (offset != computer.prepared.size() || offset + value.size > MAX_ATTRIBUTE_BYTES) {
            computer.prepared.reset()
            return false
        }
        computer.prepared.write(value)
        return true
    }

    /** The end of a long write: its parts count as one write, or are dropped. */
    fun executed(device: String, commit: Boolean) {
        val value = synchronized(this) {
            val computer = computers[device] ?: return
            computer.prepared.toByteArray().also { computer.prepared.reset() }
        }
        if (commit && value.isNotEmpty()) written(device, value)
    }

    /** The stack finished one notification and can take the next. */
    fun notificationSent(device: String, delivered: Boolean) {
        val failed = synchronized(this) {
            val computer = computers[device] ?: return
            computer.awaitingAck = false
            if (delivered) pump(device, computer) else computer.link
        }
        failed?.close()
    }

    private fun makeLink(device: String, computer: Computer): PhoneSignerRecordLink {
        lateinit var link: PhoneSignerRecordLink
        link = PhoneSignerRecordLink(write = { framed ->
            val done = CompletableDeferred<Unit>()
            val failed = synchronized(this) {
                if (computers[device] !== computer || computer.link !== link || !computer.subscribed) throw PhoneSignerLinkClosed()
                // A 517-byte packet has room for 514 bytes, but no notification may carry more than an attribute
                // value holds: Android refuses the longer one, and the computer would wait for it for ever.
                val size = (computer.mtu - ATT_HEADER).coerceIn(MINIMUM_CHUNK, MAX_ATTRIBUTE_BYTES)
                val chunks = (framed.indices step size).map { framed.copyOfRange(it, minOf(it + size, framed.size)) }
                computer.outgoing += Outgoing(link, ArrayDeque(chunks), done)
                pump(device, computer)
            }
            failed?.close()
            done.await()
        }, closing = {
            synchronized(this) {
                if (computer.link === link) computer.link = null
                val abandoned = computer.outgoing.filter { it.link === link }
                computer.outgoing.removeAll(abandoned)
                abandoned
            }.forEach { it.done.completeExceptionally(PhoneSignerLinkClosed()) }
        })
        return link
    }

    /** Sends as far as the stack takes it. Returns the link to end when the stack refused a notification. */
    private fun pump(device: String, computer: Computer): PhoneSignerRecordLink? {
        while (!computer.awaitingAck) {
            val head = computer.outgoing.firstOrNull() ?: return null
            val chunk = head.chunks.firstOrNull()
            if (chunk == null) {
                computer.outgoing.removeFirst()
                head.done.complete(Unit)
                continue
            }
            if (!notify(device, chunk)) return head.link
            head.chunks.removeFirst()
            computer.awaitingAck = true
        }
        return null
    }

    companion object {
        const val CONVERSATION_LIMIT = 8
        const val DEFAULT_MTU = 23
        private const val ATT_HEADER = 3
        private const val MINIMUM_CHUNK = 20
        /** The longest attribute value of the Bluetooth specification: the limit of one write or notification. */
        const val MAX_ATTRIBUTE_BYTES = 512
    }
}
