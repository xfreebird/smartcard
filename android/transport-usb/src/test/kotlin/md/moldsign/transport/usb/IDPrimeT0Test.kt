package md.moldsign.transport.usb

import md.moldsign.core.CardError
import md.moldsign.core.decodeHex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class IDPrimeT0Test {
    private val md930 = "3B7F96000080318065B0846160FB120FFD829000".decodeHex()
    private val md940 = "3B7F96000080318065B085A1B2C3120FFE829000".decodeHex()
    private val tpdu = SimulatedCcidReader.TPDU
    private val select = "00A4080002020400".decodeHex()
    private val verify = "0020001104".decodeHex() + ByteArray(4)

    private fun transport(reader: SimulatedCcidReader, descriptor: Ccid.Descriptor = tpdu) =
        CcidTransport(reader, null, "synthetic CCID", descriptor, timeoutMs = 100, readerId = "usb-1")

    @Test fun contactProfilesUseOneBlockPerCommandAndDropOnlyCaseFourLe() {
        val hash = "002A90A0229020".decodeHex() + ByteArray(32) + byteArrayOf(32)
        val cases = listOf(
            "00A4000C" to "00A4000C00",
            "00A4040C0BA000000018800000000662" to "00A4040C0BA000000018800000000662",
            "00A4080002020400" to "00A40800020204",
            "00C0000006" to "00C0000006",
            "00B00000E0" to "00B00000E0",
            "002241B606800142840113" to "002241B606800142840113",
            "002A9E9A00" to "002A9E9A00",
        )
        for (atr in listOf(md930, md940)) {
            val reader = SimulatedCcidReader().apply { this.atr = atr }
            var sent = 0
            var expected = byteArrayOf()
            reader.xfrBlock = { level, data ->
                sent++
                assertEquals(0, level)
                assertArrayEquals(expected, data)
                0 to (if (data[1].toInt() == 0x2A && data.size > 5) "6120" else "9000").decodeHex()
            }
            transport(reader).session().use { session ->
                assertFalse(session.supportsExtendedApdus())
                assertEquals(0, reader.parameterProtocol)
                assertArrayEquals("1100000A00".decodeHex(), reader.parameters.single())
                for ((apdu, wire) in cases) {
                    expected = wire.decodeHex()
                    session.transmit(apdu.decodeHex())
                }
                expected = hash.copyOf(hash.size - 1)
                assertArrayEquals("6120".decodeHex(), session.transmit(hash))
                assertEquals(cases.size + 1, sent)
            }
            assertEquals(Ccid.PC_TO_RDR_ICC_POWER_OFF, reader.commands.last())
        }
    }

    @Test fun automaticNegotiationAndApduLevelReadersKeepTheirOwnHandling() {
        val reader = SimulatedCcidReader(apdu = {
            assertArrayEquals(select, it)
            "9000".decodeHex()
        }).apply { atr = md930 }
        transport(reader, tpdu.copy(features = 0x00010040)).session().use {
            assertFalse(it.supportsExtendedApdus())
        }
        for (level in listOf(0x00020040, 0x00040040)) {
            transport(reader, tpdu.copy(features = level)).session().use { it.transmit(select) }
        }
        assertTrue(reader.parameters.isEmpty())
    }

    @Test fun unsupportedContactCardsReadersAndInvalidNegotiationStopBeforeExchange() {
        val md840 = "3B7F96000080318065B0850300EF120FFE829000".decodeHex()
        fun reject(reader: SimulatedCcidReader, descriptor: Ccid.Descriptor = tpdu) {
            val usb = transport(reader, descriptor)
            assertThrows(CardError.CardNotResponding::class.java) { usb.session() }
            assertNull(usb.atr)
            assertFalse(reader.commands.contains(Ccid.PC_TO_RDR_XFR_BLOCK))
        }
        reject(SimulatedCcidReader().apply { atr = md840 })
        reject(SimulatedCcidReader().apply { atr = md930 }, tpdu.copy(protocols = 2))
        reject(SimulatedCcidReader().apply { atr = md930 }, tpdu.copy(maxMessageLength = 267))
        reject(SimulatedCcidReader().apply { atr = md930; failParameters = true })
        reject(SimulatedCcidReader().apply { atr = md930; parameterReply = ByteArray(5) })
    }

    @Test fun extendedAndMalformedCommandsNeverReachReader() {
        val reader = SimulatedCcidReader().apply { atr = md940 }
        for (apdu in listOf(ByteArray(3), "00B00000000100".decodeHex(), "00A4000002AB".decodeHex(),
            "00A4000001ABCDEE".decodeHex(), ByteArray(262))) {
            transport(reader).session().use {
                assertThrows(CardError.CardNotResponding::class.java) { it.transmit(apdu) }
            }
        }
        assertFalse(reader.commands.contains(Ccid.PC_TO_RDR_XFR_BLOCK))
    }

    @Test fun noAutomaticResendOnAnyStatusOrLostVerifyReply() {
        for (response in listOf("6C04", "6104", "63C2", "6983", null)) {
            val reader = SimulatedCcidReader(apdu = { (response ?: "9000").decodeHex() }).apply { atr = md930 }
            transport(reader).session().use {
                it.requirePowerOffOnClose()
                if (response == null) {
                    reader.receiveTimeout = true
                    assertThrows(CardError.CardNotResponding::class.java) { it.transmit(verify) }
                    reader.receiveTimeout = false
                } else assertArrayEquals(response.decodeHex(), it.transmit(verify))
            }
            assertEquals(1, reader.commands.count { it == Ccid.PC_TO_RDR_XFR_BLOCK })
            assertEquals(Ccid.PC_TO_RDR_ICC_POWER_OFF, reader.commands.last())
        }
    }

    @Test fun invalidTpduReplyCannotStartAnotherTransfer() {
        for ((chain, response) in listOf(1 to "9000", 0 to "90", 0 to "AB9000")) {
            val reader = SimulatedCcidReader().apply {
                atr = md930
                xfrBlock = { _, _ -> chain to response.decodeHex() }
            }
            transport(reader).session().use {
                assertThrows(CardError.CardNotResponding::class.java) { it.transmit(select) }
            }
            assertEquals(1, reader.commands.count { it == Ccid.PC_TO_RDR_XFR_BLOCK })
        }
    }
}
