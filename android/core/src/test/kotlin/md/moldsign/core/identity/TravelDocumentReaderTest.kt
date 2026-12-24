package md.moldsign.core

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CancellationException

/** ICAO 9303-11 Appendix D, followed by synthetic protected replies shared with Swift tests. */
class TravelDocumentReaderTest {
    private val terminal = "781723860C06C2260B795240CB7049B01C19B33E32804F0B".decodeHex()
    private val challenge = "4608F919887022129000"
    private val authenticated = "46B9342A41396CD7386BF5803104D7CEDC122B9132139BAF2EEDC94EE178534F2F2D235D074D74499000"
    private val selected = "990290008E08FA855A5D4C50A8ED9000"
    private val header = "8709017E6579287CE3E600990290008E088B1C69B6883C7E899000"
    private val tail = "870901B575408C86D02B78990290008E08EBF44273C8EF8AC99000"

    private class Script(vararg replies: String) : ApduTransport {
        override val readerName = "Simulated"
        val commands = mutableListOf<String>()
        val responses = replies.iterator()
        override fun transmit(apdu: ByteArray): ByteArray {
            commands += apdu.toHex()
            assertTrue("Unexpected additional APDU", responses.hasNext())
            return responses.next().decodeHex()
        }
        override fun close() = fail("Borrowed connection")
        override fun powerCycle(): Boolean = throw AssertionError("No recovery or retry")
    }

    private fun open(script: Script): BacSession {
        val seed = TravelDocumentReader.accessSeed("L898902C", "690806", "940623")
        assertEquals("239AB9CB282DAF66231DC5A4DF6BFBAE", seed.toHex())
        return BacSession.open(script, seed, terminal)
    }

    @Test fun publishedBACAndProtectedRead() {
        val script = Script("9000", challenge, authenticated, selected, header, tail)
        assertEquals("75065F01AABBCC00", open(script).file(BacSession.File.DG2).toHex())
        assertEquals(listOf(
            "00A4040C07A0000002471001",
            "0084000008",
            "008200002872C29C2371CC9BDB65B779B8E8D37B29ECC154AA56A8799FAE2F498F76ED92F25F1448EEA8AD90A728",
            "0CA4020C15870901C8328FBC732CB68D8E088D8FDD86C456F83C00",
            "0CB000000D9701048E08ED6705417E96BA5500",
            "0CB000040D9701048E089ED029A181FA6B9100",
        ), script.commands)
    }

    @Test fun largePortraitReadsUseOddInstructionAndTwoOrThreeByteOffsets() {
        val script = Script("9000", challenge, authenticated,
            "8508F09874352B9F83E7990290008E0841808FD6841DE4459000",
            "8508F09874352B9F83E7990290008E088A8BED1A857CC6279000")
        val session = open(script)
        for (offset in listOf(0x807F, 0x10203)) assertEquals("7F80AABB00", session.readBinary(offset, 5).toHex())
        assertEquals(listOf(
            "0CB100001785082AFEABA37E3459609701078E08994B51ECF5216FB700",
            "0CB100001785083722FD33E83503FD9701078E089CF93C6B5308DE0200",
        ), script.commands.takeLast(2))
    }

    @Test fun invalidInputStopsBeforeCardIO() {
        assertTrue(TravelDocumentReader.validInput("L898902C<", "000229", "300101"))
        for (value in listOf("L898902C<<", "", "<<", "X<Y", "x", "Ș", "𝟙")) {
            assertFalse(TravelDocumentReader.validInput(value, "000229", "300101"))
        }
        for (date in listOf("990229", "001300", "000001", "19991231", "20XX01")) {
            assertFalse(TravelDocumentReader.validInput("A12345678", date, "300101"))
        }
        val script = Script()
        val failure = assertThrows(TravelDocumentException::class.java) {
            TravelDocumentReader.read(script, "L898902C", "690806", "940623", expectedHolderID = "invalid")
        }
        assertEquals(TravelDocumentFailure.INVALID_INPUT, failure.reason)
        assertTrue(script.commands.isEmpty())
    }

    @Test fun savedCardMustHaveAMatchingHolderBeforeOpeningTheDocument() {
        val id = "0000000000001"
        val card = TestEidCard(subjectSerial = id)
        val certificate = CertificateSummary.parse(card.certificate)
        val script = Script()
        for (invalid in listOf(certificate.copy(der = null), certificate.copy(der = ByteArray(0)),
            certificate.copy(der = card.certificate + bytesOf(0)), certificate.copy(der = ByteArray(4097)))) {
            val failure = assertThrows(TravelDocumentException::class.java) {
                TravelDocumentReader.read(script, "L898902C", "690806", "940623", invalid, id)
            }
            assertEquals(TravelDocumentFailure.WRONG_CARD, failure.reason)
        }
        val mismatch = assertThrows(TravelDocumentException::class.java) {
            TravelDocumentReader.read(script, "L898902C", "690806", "940623", certificate, "0000000000002")
        }
        assertEquals(TravelDocumentFailure.WRONG_CARD, mismatch.reason)
        assertTrue(script.commands.isEmpty())
    }

    @Test fun rejectsBadInputsOrInaccessibleApplicationsWithoutRetry() {
        assertThrows(IllegalArgumentException::class.java) { TravelDocumentReader.checkDigit("ABC?") }
        assertArrayEquals(TravelDocumentReader.accessSeed("L898902C<", "690806", "940623"),
            TravelDocumentReader.accessSeed("L898902C", "690806", "940623"))
        val invalid = Script()
        val error = assertThrows(TravelDocumentException::class.java) {
            TravelDocumentReader.read(invalid, "L898902C", "690806", "940631")
        }
        assertEquals(TravelDocumentFailure.INVALID_INPUT, error.reason)
        assertTrue(invalid.commands.isEmpty())
        for ((script, reason) in listOf(
            Script("6A82") to TravelDocumentFailure.APPLICATION_UNAVAILABLE,
            Script("90") to TravelDocumentFailure.INVALID_RESPONSE,
            Script("9000", "6982") to TravelDocumentFailure.AUTHENTICATION_FAILED,
            Script("9000", "019000") to TravelDocumentFailure.AUTHENTICATION_FAILED,
        )) {
            val failure = assertThrows(TravelDocumentException::class.java) {
                TravelDocumentReader.read(script, "L898902C", "690806", "940623")
            }
            assertEquals(reason, failure.reason)
            assertFalse(script.responses.hasNext())
        }
    }

    @Test fun transportErrorsRemainPrivateAndInterruptedCallsPreserveCancellation() {
        val transport = object : ApduTransport {
            override val readerName = "Simulated"
            override fun transmit(apdu: ByteArray): ByteArray = throw java.io.IOException("private reader description")
            override fun close() = fail("Borrowed connection")
        }
        val failure = assertThrows(TravelDocumentException::class.java) {
            TravelDocumentReader.read(transport, "L898902C", "690806", "940623")
        }
        assertEquals(TravelDocumentFailure.CONNECTION_LOST, failure.reason)
        assertEquals("CONNECTION_LOST", failure.message)
        assertNull(failure.cause)
        try {
            val interrupted = object : ApduTransport by transport {
                override fun transmit(apdu: ByteArray): ByteArray = throw InterruptedException()
            }
            assertThrows(CancellationException::class.java) {
                TravelDocumentReader.read(interrupted, "L898902C", "690806", "940623")
            }
            assertTrue(Thread.currentThread().isInterrupted)
            val unused = Script()
            assertThrows(CancellationException::class.java) {
                TravelDocumentReader.read(unused, "L898902C", "690806", "940623")
            }
            assertTrue(unused.commands.isEmpty())
        } finally {
            Thread.interrupted()
        }
    }

    @Test fun oneAttemptOnlyAndNoSigningCommands() {
        val script = Script("62006102", "01029000", challenge, "6985")
        val failure = assertThrows(TravelDocumentException::class.java) {
            TravelDocumentReader.read(script, "L898902C", "690806", "940623")
        }
        assertEquals(TravelDocumentFailure.AUTHENTICATION_FAILED, failure.reason)
        assertEquals(listOf("A4", "C0", "84", "82"), script.commands.map { it.substring(2, 4) })
        assertFalse(failure.toString().contains("L898902C"))
        val badTag = Script("9000", challenge, "00" + authenticated.drop(2))
        assertEquals(TravelDocumentFailure.AUTHENTICATION_FAILED,
            assertThrows(TravelDocumentException::class.java) { open(badTag) }.reason)
    }

    @Test fun rejectsUnauthenticatedDataStatusAndUnboundedContinuation() {
        for (response in listOf("9000", header.dropLast(4) + "6A82", "00" + header.drop(2), tail)) {
            val script = Script("9000", challenge, authenticated, selected, response)
            assertEquals(TravelDocumentFailure.INVALID_RESPONSE, assertThrows(TravelDocumentException::class.java) {
                open(script).file(BacSession.File.DG2)
            }.reason)
        }
        for (script in listOf(Script("6100", "6100", "6100", "6100"), Script("00".repeat(257) + "9000"))) {
            assertEquals(TravelDocumentFailure.INVALID_RESPONSE,
                assertThrows(TravelDocumentException::class.java) { open(script) }.reason)
        }
    }

    @Test fun cancellationIsNotMappedToAReaderFailure() {
        val cancelled = object : ApduTransport {
            override val readerName = "Simulated"
            override fun transmit(apdu: ByteArray): ByteArray = throw CancellationException()
            override fun close() = Unit
        }
        assertThrows(CancellationException::class.java) {
            TravelDocumentReader.read(cancelled, "L898902C", "690806", "940623")
        }
    }
}
