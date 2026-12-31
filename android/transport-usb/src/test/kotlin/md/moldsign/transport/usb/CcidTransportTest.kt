package md.moldsign.transport.usb

import md.moldsign.core.CardError
import md.moldsign.core.decodeHex
import md.moldsign.core.toHex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class CcidTransportTest {
    private fun transport(reader: SimulatedCcidReader, descriptor: Ccid.Descriptor? = SimulatedCcidReader.SHORT_APDU) =
        CcidTransport(reader, null, "miniLector EVO", descriptor, timeoutMs = 100, readerId = "usb-1")

    private val extended = Ccid.Descriptor(0, 3, 0x00040040, 271)

    private inline fun <reified E : Throwable> expect(block: () -> Unit): E {
        try { block() } catch (error: Throwable) {
            if (error is E) return error
            throw AssertionError("expected ${E::class.simpleName}, got $error", error)
        }
        fail("expected ${E::class.simpleName}")
        throw AssertionError()
    }

    @Test fun shortApduReaderExchangesWholeApdus() {
        val reader = SimulatedCcidReader(apdu = { command -> command + "9000".decodeHex() })
        reader.atr = SimulatedCcidReader.T0_ATR
        val t = transport(reader)
        assertEquals("miniLector EVO", t.readerName)
        // The first APDU powers the card on.
        assertArrayEquals("00A4000C9000".decodeHex(), t.transmit("00A4000C".decodeHex()))
        assertArrayEquals(SimulatedCcidReader.T0_ATR, t.atr)
        assertEquals(listOf(Ccid.PC_TO_RDR_ICC_POWER_OFF, Ccid.PC_TO_RDR_ICC_POWER_ON, Ccid.PC_TO_RDR_XFR_BLOCK), reader.commands)
        assertEquals(CcidTransport.SlotState.Active, t.slotStatus())
        reader.cardPresent = false
        assertEquals(CcidTransport.SlotState.Absent, t.slotStatus())
    }

    @Test fun answerToResetIsThePowerOnAtr() {
        val reader = SimulatedCcidReader(apdu = { command -> command + "9000".decodeHex() })
        val t = transport(reader)
        assertNull("not powered yet", t.answerToReset())
        val session = t.session()
        assertArrayEquals(SimulatedCcidReader.COSMOX_ATR, session.answerToReset())
        assertArrayEquals(SimulatedCcidReader.COSMOX_ATR, t.answerToReset())
        session.close()
        assertNull("powered off", t.answerToReset())
    }

    @Test fun repliesSplitAcrossTransfersAndTimeExtensionsAreReassembled() {
        val big = ByteArray(600) { it.toByte() } + "9000".decodeHex()
        val reader = SimulatedCcidReader(apdu = { big })
        reader.atr = SimulatedCcidReader.T0_ATR
        val t = transport(reader)
        t.resetCard()
        reader.transferSize = 64
        reader.timeExtensions = 3
        reader.staleBeforeReply = true
        reader.emptyTransferFirst = true
        assertArrayEquals(big, t.transmit("00B0000000".decodeHex()))
    }

    @Test fun cardSessionRetainsExtendedApduCapability() {
        for ((descriptor, supported) in listOf(SimulatedCcidReader.SHORT_APDU to false, extended to true, null to true)) {
            val t = transport(SimulatedCcidReader(), descriptor)
            t.session().use { assertEquals(supported, it.supportsExtendedApdus()) }
        }
    }

    @Test fun extendedReaderFetchesLongCertificateReplyWithoutResendingCommand() {
        val reader = SimulatedCcidReader()
        reader.transferSize = 64
        val command = "0CB00000".decodeHex() + ByteArray(17)
        val response = ByteArray(1885) { it.toByte() } + "9000".decodeHex()
        val replies = response.asList().chunked(240)
        var index = 0
        reader.xfrBlock = { level, bytes ->
            assertEquals(if (index == 0) 0 else 0x10, level)
            assertArrayEquals(if (index == 0) command else ByteArray(0), bytes)
            val flag = when (index) { 0 -> 1; replies.lastIndex -> 2; else -> 3 }
            flag to replies[index++].toByteArray()
        }
        assertArrayEquals(response, transport(reader, extended).transmit(command))
        assertEquals(replies.size, index)
    }

    @Test fun extendedSignatureCommandAndResponseCanBothBeChained() {
        val reader = SimulatedCcidReader()
        val command = "0C2A8086000122".decodeHex() + ByteArray(291) { it.toByte() }
        val response = ByteArray(293) { (it * 3).toByte() } + "9000".decodeHex()
        val levels = mutableListOf<Int>()
        var sent = ByteArray(0)
        reader.xfrBlock = { level, data ->
            levels += level
            sent += data
            when (level) {
                1, 3 -> 0x10 to ByteArray(0)
                2 -> 1 to response.copyOf(150)
                0x10 -> 2 to response.copyOfRange(150, response.size)
                else -> error("Unexpected level")
            }
        }
        val t = transport(reader, extended.copy(maxMessageLength = 160))
        assertArrayEquals(response, t.transmit(command))
        assertArrayEquals(command, sent)
        assertEquals(listOf(1, 2, 0x10), levels)
    }

    @Test fun incompleteOrMisorderedReplyNeverResendsApdu() {
        for (last in listOf(0 to byteArrayOf(0), 1 to byteArrayOf(0), 2 to ByteArray(0), 0x10 to ByteArray(0))) {
            val reader = SimulatedCcidReader()
            val levels = mutableListOf<Int>()
            reader.xfrBlock = { level, _ ->
                levels += level
                if (level == 0) 1 to byteArrayOf(0x90.toByte()) else last
            }
            val t = transport(reader, extended)
            expect<CardError.CardNotResponding> { t.transmit("0C820181".decodeHex()) }
            assertEquals(listOf(0, 0x10), levels)
            assertNull(t.atr)
        }
    }

    @Test fun unexpectedCommandAcknowledgementStopsBeforeFinalBlock() {
        val reader = SimulatedCcidReader()
        reader.xfrBlock = { _, _ -> 0 to "9000".decodeHex() }
        expect<CardError.CardNotResponding> { transport(reader, extended).transmit(ByteArray(298)) }
        assertEquals(1, reader.commands.count { it == Ccid.PC_TO_RDR_XFR_BLOCK })
    }

    @Test fun tpduReaderNegotiatesT1AndChainsBlocks() {
        val response = ByteArray(300) { (it * 3).toByte() } + "9000".decodeHex()
        val card = FakeT1Card { command -> if (command.toHex() == "0088000033") response else "6D00".decodeHex() }
        val reader = SimulatedCcidReader(t1Card = { card })
        val t = transport(reader, SimulatedCcidReader.TPDU)
        val session = t.session()
        assertEquals("miniLector EVO", session.readerName)
        // SetParameters: default Fi/Di, LRC + direct convention, TC1, TB3 0x45, no clock stop, IFSC 254, NAD 0.
        assertEquals("1110004500FE00", reader.parameters.single().toHex())
        assertEquals(254, card.ifsd)
        assertArrayEquals(response, session.transmit("0088000033".decodeHex()))
        session.close()
        assertNull(t.atr)
        assertEquals(Ccid.PC_TO_RDR_ICC_POWER_OFF, reader.commands.last())
    }

    @Test fun powerSelectionFollowsTheDescriptor() {
        val reader = SimulatedCcidReader()
        reader.atr = SimulatedCcidReader.T0_ATR
        transport(reader, Ccid.Descriptor(0, 1, 0x00020000, 271, voltageSupport = 2)).resetCard()
        transport(reader, null).resetCard()
        assertTrue(reader.commands.count { it == Ccid.PC_TO_RDR_ICC_POWER_ON } == 2)
    }

    @Test fun powerOnFailuresMapToCardErrors() {
        val reader = SimulatedCcidReader()
        val t = transport(reader)
        reader.cardPresent = false
        expect<CardError.NoCard> { t.resetCard() }
        reader.cardPresent = true
        reader.failNext = Ccid.ERR_ICC_MUTE
        expect<CardError.NoCard> { t.resetCard() }
        reader.failNext = Ccid.ERR_HW_ERROR
        expect<CardError.CardNotResponding> { t.resetCard() }
        reader.atr = ByteArray(0)
        expect<CardError.CardNotResponding> { t.resetCard() }
    }

    @Test fun tpduReaderRejectsCardsItCannotDrive() {
        val reader = SimulatedCcidReader(t1Card = { FakeT1Card { "9000".decodeHex() } })
        val t = transport(reader, SimulatedCcidReader.TPDU)
        reader.atr = SimulatedCcidReader.T0_ATR
        expect<CardError.CardNotResponding> { t.resetCard() }.also { assertTrue(it.message!!.contains("T=0")) }
        reader.atr = "3F".decodeHex()
        expect<CardError.CardNotResponding> { t.resetCard() }
        // TS=3B, TD1=81 (T=1), TD2=71 (T=1): TA3 20, TB3 45, TC3 01 = CRC.
        reader.atr = "3B80817120".decodeHex() + "4501".decodeHex()
        expect<CardError.CardNotResponding> { t.resetCard() }.also { assertTrue(it.message!!.contains("CRC")) }
        reader.atr = SimulatedCcidReader.COSMOX_ATR
        reader.failParameters = true
        expect<CardError.CardNotResponding> { t.resetCard() }.also { assertTrue(it.message!!.contains("SetParameters")) }
    }

    @Test fun t1BlockFailuresDropTheCardSession() {
        val reader = SimulatedCcidReader(t1Card = { FakeT1Card { "9000".decodeHex() } })
        val t = transport(reader, SimulatedCcidReader.TPDU)
        t.resetCard()
        reader.failNext = Ccid.ERR_ICC_MUTE
        expect<CardError.CardNotResponding> { t.transmit("00A4000C".decodeHex()) }
        assertNull(t.atr)
        // The next APDU powers the card up again with a fresh T=1 engine.
        assertArrayEquals("9000".decodeHex(), t.transmit("00A4000C".decodeHex()))
        reader.cardPresent = false
        expect<CardError.NoCard> { t.transmit("00A4000C".decodeHex()) }
        reader.cardPresent = true
        t.resetCard()
        reader.failNext = Ccid.ERR_HW_ERROR
        expect<CardError.CardNotResponding> { t.transmit("00A4000C".decodeHex()) }
        t.resetCard()
        reader.replyType = Ccid.RDR_TO_PC_SLOT_STATUS
        expect<CardError.CardNotResponding> { t.transmit("00A4000C".decodeHex()) }
    }

    @Test fun t1ResponseWithoutStatusWordIsRejected() {
        val reader = SimulatedCcidReader(t1Card = { FakeT1Card { "90".decodeHex() } })
        val t = transport(reader, SimulatedCcidReader.TPDU)
        expect<CardError.CardNotResponding> { t.transmit("00A4000C".decodeHex()) }
    }

    @Test fun shortApduFailuresMapToCardErrors() {
        val reader = SimulatedCcidReader()
        reader.atr = SimulatedCcidReader.T0_ATR
        val t = transport(reader)
        t.resetCard()
        reader.cardPresent = false
        expect<CardError.NoCard> { t.transmit("00".decodeHex()) }
        reader.cardPresent = true
        t.resetCard()
        reader.failNext = Ccid.ERR_ICC_MUTE
        expect<CardError.CardNotResponding> { t.transmit("00".decodeHex()) }.also { assertTrue(it.message!!.contains("mute")) }
        reader.failNext = Ccid.ERR_HW_ERROR
        expect<CardError.CardNotResponding> { t.transmit("00".decodeHex()) }
        reader.replyType = Ccid.RDR_TO_PC_SLOT_STATUS
        expect<CardError.CardNotResponding> { t.transmit("00".decodeHex()) }
        reader.replyType = null
        reader.shortReply = true
        expect<CardError.CardNotResponding> { t.transmit("00".decodeHex()) }
    }

    @Test fun usbFailuresAreReported() {
        val reader = SimulatedCcidReader()
        val t = transport(reader)
        reader.failSend = true
        expect<CardError.CardNotResponding> { t.slotStatus() }
        reader.failSend = false
        reader.receiveTimeout = true
        expect<CardError.CardNotResponding> { t.slotStatus() }.also { assertTrue(it.message!!.contains("timeout")) }
        reader.receiveTimeout = false
        reader.hugeLength = true
        expect<CardError.CardNotResponding> { t.slotStatus() }.also { assertTrue(it.message!!.contains("too long")) }
    }

    @Test fun endlessTimeExtensionsGiveUp() {
        val reader = SimulatedCcidReader()
        val t = transport(reader)
        reader.timeExtensions = 201
        expect<CardError.CardNotResponding> { t.slotStatus() }
    }

    @Test fun tokenSessionRequiresPowerOffConfirmationFromTheSameSlot() {
        fun reject(type: Int = Ccid.RDR_TO_PC_SLOT_STATUS, slot: Int = 0, status: Int = Ccid.ICC_PRESENT_INACTIVE,
                   data: ByteArray = ByteArray(0)) {
            val reader = SimulatedCcidReader()
            val t = transport(reader, extended)
            val session = t.session()
            session.requirePowerOffOnClose()
            reader.powerOffReply = { seq -> Ccid.command(type, slot, seq, data, b7 = status) }
            expect<CardError.CardNotResponding> { session.close() }
            assertNull(t.atr)
            assertEquals(2, reader.commands.count { it == Ccid.PC_TO_RDR_ICC_POWER_OFF }) // initial reset + close
        }
        reject(type = Ccid.RDR_TO_PC_DATA_BLOCK)
        reject(slot = 1)
        reject(status = (Ccid.CMD_FAILED shl 6) or Ccid.ICC_PRESENT_ACTIVE)
        reject(status = (Ccid.CMD_FAILED shl 6) or Ccid.ICC_PRESENT_INACTIVE)
        reject(status = 3)
        reject(data = byteArrayOf(0))
        for (present in listOf(true, false)) {
            val reader = SimulatedCcidReader()
            val session = transport(reader, extended).session()
            session.requirePowerOffOnClose()
            reader.cardPresent = present
            session.close()
        }
    }

    /** The ePass2003 answers IccPowerOff with status 00 (active); a finished signature was thrown away for it. */
    @Test fun aTokenThatStaysActiveAfterPowerOffIsResetInstead() {
        fun session(reader: SimulatedCcidReader): Pair<CcidTransport, md.moldsign.core.ApduTransport> {
            val t = transport(reader, extended)
            val session = t.session()
            session.requirePowerOffOnClose()
            reader.commands.clear()
            reader.powerOffReply = { seq -> Ccid.command(Ccid.RDR_TO_PC_SLOT_STATUS, 0, seq) }
            return t to session
        }
        val reader = SimulatedCcidReader()
        val (t, session) = session(reader)
        session.close()
        assertNull(t.atr)
        assertEquals(listOf(Ccid.PC_TO_RDR_ICC_POWER_OFF, Ccid.PC_TO_RDR_ICC_POWER_ON, Ccid.PC_TO_RDR_ICC_POWER_OFF), reader.commands)

        // No reset, or another card's answer: the login may still be open.
        val refused = SimulatedCcidReader()
        val (_, failing) = session(refused)
        refused.failNext = Ccid.ERR_HW_ERROR
        expect<CardError.CardNotResponding> { failing.close() }
        val swapped = SimulatedCcidReader()
        val (_, other) = session(swapped)
        swapped.atr = SimulatedCcidReader.T0_ATR
        expect<CardError.CardNotResponding> { other.close() }
        assertEquals(listOf(Ccid.PC_TO_RDR_ICC_POWER_OFF, Ccid.PC_TO_RDR_ICC_POWER_ON), swapped.commands)
    }

    @Test fun tokenPowerOffTimeoutStillFailsAfterAnApduErrorClearedTheAtr() {
        val reader = SimulatedCcidReader()
        val t = transport(reader, extended)
        val session = t.session()
        session.requirePowerOffOnClose()
        reader.receiveTimeout = true
        expect<CardError.CardNotResponding> { session.transmit(byteArrayOf(0)) }
        assertNull(t.atr)
        expect<CardError.CardNotResponding> { session.close() }
        assertEquals(Ccid.PC_TO_RDR_ICC_POWER_OFF, reader.commands.last())
    }

    @Test fun closingPowersOffAndReleasesTheInterfaceOnce() {
        val reader = SimulatedCcidReader()
        reader.atr = SimulatedCcidReader.T0_ATR
        val t = transport(reader)
        t.resetCard()
        t.close()
        assertTrue(reader.released)
        val sent = reader.commands.size
        t.close()
        t.powerOff()
        assertEquals(sent, reader.commands.size)
        expect<CardError.NoReader> { t.slotStatus() }
    }
}
