package md.moldsign.app.phonesigner

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import md.moldsign.core.phonesigner.PhoneSignerLinkClosed
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The Bluetooth conversations without the radio (spec/phone-signer.md §6): who gets a conversation, how records
 * are cut to the packet size, and that a peer cannot keep the phone busy.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class PhoneSignerGattLinksTest {
    private val sent = mutableListOf<Pair<String, ByteArray>>()
    private val accepted = mutableListOf<PhoneSignerRecordLink>()
    private var refuse = false
    private val links = PhoneSignerGattLinks(notify = { device, chunk -> if (refuse) false else { sent += device to chunk; true } },
        accepted = { accepted += it })

    private fun framed(record: ByteArray) = byteArrayOf((record.size shr 8).toByte(), record.size.toByte()) + record

    @Test
    fun aSubscribedComputersWritesBecomeOneConversation() = runTest {
        // Without a subscription an answer could not be delivered: nothing starts.
        links.written("A", framed(byteArrayOf(1)))
        assertTrue(accepted.isEmpty())
        assertFalse(links.isSubscribed("A"))

        links.subscribed("A")
        assertTrue(links.isSubscribed("A"))
        val record = ByteArray(50) { it.toByte() }
        val bytes = framed(record)
        // One record over three writes, cut anywhere.
        links.written("A", bytes.copyOfRange(0, 1))
        links.written("A", bytes.copyOfRange(1, 30))
        links.written("A", bytes.copyOfRange(30, bytes.size))
        val link = accepted.single()
        assertArrayEquals(record, link.receive())
        // The next record continues the same conversation.
        links.written("A", framed(byteArrayOf(9)))
        assertEquals(1, accepted.size)
        assertArrayEquals(byteArrayOf(9), link.receive())
    }

    @Test
    fun answersGoOutOnePacketAtATimeCutToTheNegotiatedSize() = runTest {
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        val link = accepted.single()
        val record = ByteArray(45) { (it + 1).toByte() }
        val sending = async { link.send(record) }
        runCurrent()
        // Default packet: 23 bytes, 20 of them payload. The second piece waits for the first to leave.
        assertEquals(1, sent.size)
        assertEquals(20, sent[0].second.size)
        assertFalse(sending.isCompleted)
        links.notificationSent("A", delivered = true)
        links.notificationSent("A", delivered = true)
        assertEquals(listOf(20, 20, 7), sent.map { it.second.size })
        assertFalse(sending.isCompleted)
        links.notificationSent("A", delivered = true)
        sending.await()
        assertArrayEquals(framed(record), sent.flatMap { it.second.asList() }.toByteArray())

        // A larger packet size is used from the next record on; a smaller one never goes below 20.
        sent.clear()
        links.mtuChanged("A", 185)
        val second = async { link.send(ByteArray(300)) }
        runCurrent()
        links.notificationSent("A", delivered = true)
        links.notificationSent("A", delivered = true)
        second.await()
        assertEquals(listOf(182, 120), sent.map { it.second.size })
        sent.clear()
        links.mtuChanged("A", 10)
        val third = async { link.send(ByteArray(30)) }
        runCurrent()
        links.notificationSent("A", delivered = true)
        links.notificationSent("A", delivered = true)
        third.await()
        assertEquals(listOf(20, 12), sent.map { it.second.size })
        // A stray acknowledgement changes nothing.
        links.notificationSent("A", delivered = true)
        links.notificationSent("nobody", delivered = true)
        assertEquals(2, sent.size)
    }

    @Test
    fun noPacketIsLongerThanAnAttributeValue() = runTest {
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        val link = accepted.single()
        // What a Mac negotiates with an Android phone: 517 bytes, with room for 514 in a notification. Android
        // refuses a notification above 512, so a record with a card certificate (about 2.5 kB) must not use them.
        links.mtuChanged("A", 517)
        val record = ByteArray(2500) { it.toByte() }
        val sending = async { link.send(record) }
        runCurrent()
        repeat(5) { links.notificationSent("A", delivered = true) }
        sending.await()
        assertEquals(listOf(512, 512, 512, 512, 454), sent.map { it.second.size })
        assertArrayEquals(framed(record), sent.flatMap { it.second.asList() }.toByteArray())
    }

    @Test
    fun recordsOfOneConversationLeaveInOrder() = runTest {
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        val link = accepted.single()
        val first = async { link.send(ByteArray(25) { 1 }) }
        val second = async { link.send(ByteArray(3) { 2 }) }
        runCurrent()
        repeat(3) { links.notificationSent("A", delivered = true) }
        first.await()
        second.await()
        assertArrayEquals(framed(ByteArray(25) { 1 }) + framed(ByteArray(3) { 2 }), sent.flatMap { it.second.asList() }.toByteArray())
    }

    @Test
    fun aComputerThatLeavesOrStopsListeningEndsItsConversation() = runTest {
        for (leave in listOf<(String) -> Unit>(links::unsubscribed, links::disconnected)) {
            accepted.clear()
            links.subscribed("A")
            links.written("A", framed(byteArrayOf(1)))
            val link = accepted.single()
            val sending = async { runCatching { link.send(ByteArray(60)) } }
            runCurrent()
            leave("A")
            assertFalse(link.isOpen)
            assertTrue(sending.await().exceptionOrNull() is PhoneSignerLinkClosed)
            // Nothing more is accepted from it until it subscribes again.
            links.written("A", framed(byteArrayOf(2)))
            assertEquals(1, accepted.size)
            links.notificationSent("A", delivered = true)
        }
        // Leaving twice, or leaving without ever having been here, is harmless.
        links.unsubscribed("B")
        links.disconnected("B")
    }

    @Test
    fun aPacketTheStackRefusesEndsTheConversation() = runTest {
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        val link = accepted.single()
        refuse = true
        try { link.send(byteArrayOf(1, 2, 3)); fail("the link ended") } catch (_: PhoneSignerLinkClosed) {}
        assertFalse(link.isOpen)

        // The stack took the packet but reports that it was not delivered.
        refuse = false
        links.written("A", framed(byteArrayOf(2)))
        val next = accepted.last()
        val sending = async { runCatching { next.send(ByteArray(40)) } }
        runCurrent()
        links.notificationSent("A", delivered = false)
        assertTrue(sending.await().exceptionOrNull() is PhoneSignerLinkClosed)
        assertFalse(next.isOpen)
    }

    @Test
    fun aConnectionGetsALimitedNumberOfConversations() = runTest {
        links.subscribed("A")
        repeat(PhoneSignerGattLinks.CONVERSATION_LIMIT + 3) {
            links.written("A", framed(byteArrayOf(1)))
            accepted.lastOrNull()?.close()
        }
        assertEquals(PhoneSignerGattLinks.CONVERSATION_LIMIT, accepted.size)
        // A new connection starts over; another computer was never affected.
        links.subscribed("B")
        links.written("B", framed(byteArrayOf(1)))
        links.disconnected("A")
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        assertEquals(PhoneSignerGattLinks.CONVERSATION_LIMIT + 2, accepted.size)
    }

    @Test
    fun aLengthOutsideTheContractEndsTheConversation() = runTest {
        links.subscribed("A")
        links.written("A", byteArrayOf(0, 0, 1))
        assertFalse(accepted.single().isOpen)
    }

    @Test
    fun longWritesCountAsOneWriteOrAreDropped() = runTest {
        links.subscribed("A")
        val bytes = framed(ByteArray(40) { 7 })
        assertTrue(links.prepared("A", 0, bytes.copyOfRange(0, 18)))
        assertTrue(links.prepared("A", 18, bytes.copyOfRange(18, bytes.size)))
        assertTrue(accepted.isEmpty())
        links.executed("A", commit = true)
        assertArrayEquals(ByteArray(40) { 7 }, accepted.single().receive())

        // Cancelled, out of order or oversized parts never reach the conversation.
        assertTrue(links.prepared("A", 0, framed(byteArrayOf(1))))
        links.executed("A", commit = false)
        assertFalse(links.prepared("A", 5, byteArrayOf(1)))
        assertTrue(links.prepared("A", 0, ByteArray(500)))
        assertFalse(links.prepared("A", 500, ByteArray(13)))
        links.executed("A", commit = true)
        links.executed("A", commit = true)
        assertFalse(links.prepared("stranger", 0, byteArrayOf(1)))
        links.executed("stranger", commit = true)
        links.written("A", framed(byteArrayOf(5)))
        assertSame(accepted.single(), accepted.last())
        assertArrayEquals(byteArrayOf(5), accepted.single().receive())
    }

    @Test
    fun withdrawingTheServiceEndsEveryConversation() = runTest {
        links.subscribed("A")
        links.subscribed("B")
        links.written("A", framed(byteArrayOf(1)))
        links.written("B", framed(byteArrayOf(1)))
        links.closeAll()
        assertTrue(accepted.none { it.isOpen })
        assertFalse(links.isSubscribed("A"))
        // A link that is closed from above forgets what it still had to send.
        links.subscribed("A")
        links.written("A", framed(byteArrayOf(1)))
        val link = accepted.last()
        val sending = async { runCatching { link.send(ByteArray(60)) } }
        runCurrent()
        link.close()
        assertTrue(sending.await().exceptionOrNull() is PhoneSignerLinkClosed)
        links.notificationSent("A", delivered = true)
        assertEquals(1, sent.count { it.first == "A" })
    }
}
