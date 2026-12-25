package md.moldsign.transport.usb

import md.moldsign.core.CardError
import md.moldsign.core.DeviceProbe
import md.moldsign.core.TokenFamily
import md.moldsign.core.UnsupportedTokenException
import md.moldsign.core.decodeHex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class CryptoMate64Test {
    private val atr = "3BBE18000041052000A1B2C3D4E5F600009000".decodeHex()

    @Test fun detectionRequiresNoCommandsOrProtocolSetupAndCannotBeUsedForSigning() {
        val devices = listOf(SimulatedCcidReader.TPDU.copy(protocols = 1), SimulatedCcidReader.SHORT_APDU,
            SimulatedCcidReader.TPDU.copy(features = 0x00040040), null)
        for (descriptor in devices) for (dedicated in listOf(true, false)) {
            val reader = SimulatedCcidReader(apdu = { error("Unexpected APDU") }).also { it.atr = atr }
            val usb = CcidTransport(reader, null, "USB", descriptor, 100, readerId = "usb-1", cryptoMateReader = dedicated)
            usb.session().use { session ->
                assertFalse(session.supportsExtendedApdus())
                val report = DeviceProbe.run(session)
                assertTrue(report.contains("family cryptomate64"))
                assertTrue(report.contains("commands 0\npower-cycle no"))
                assertFalse(report.contains("A1B2C3D4E5F6"))
                assertFalse(session.powerCycle())
                val failure = assertThrows(UnsupportedTokenException::class.java) {
                    session.transmit("00CA018600".decodeHex())
                }
                assertEquals(TokenFamily.CRYPTOMATE64, failure.family)
            }
            assertNull(usb.atr)
            assertEquals(listOf(Ccid.PC_TO_RDR_ICC_POWER_OFF, Ccid.PC_TO_RDR_ICC_POWER_ON,
                Ccid.PC_TO_RDR_ICC_POWER_OFF), reader.commands)
        }
    }

    @Test fun dedicatedUsbIdNeverFallsBackToAnotherDriverOnAnUnexpectedAtr() {
        for (unexpected in listOf(SimulatedCcidReader.COSMOX_ATR,
            "3B7F96000080318065B0846160FB120FFD829000".decodeHex(),
            "3BBE9600004105300000000000000000009000".decodeHex(), atr.copyOf(18))) {
            val reader = SimulatedCcidReader().also { it.atr = unexpected }
            val usb = CcidTransport(reader, null, "USB", SimulatedCcidReader.TPDU, 100, readerId = "usb-1", cryptoMateReader = true)
            assertThrows(CardError.CardNotResponding::class.java) { usb.session() }
            assertNull(usb.atr)
            assertEquals(listOf(Ccid.PC_TO_RDR_ICC_POWER_OFF, Ccid.PC_TO_RDR_ICC_POWER_ON,
                Ccid.PC_TO_RDR_ICC_POWER_OFF), reader.commands)
        }
    }
}
