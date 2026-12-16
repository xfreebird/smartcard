package md.moldsign.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Drives [CosmoXCard] against a simulated CosmoX card built from the golden vectors.
 * The simulator keeps its OWN SSC and verifies every command MAC, so any host-side SSC drift
 * (e.g. forgetting the step for a SW-only response) fails like the real card would (6988).
 */
class CosmoXCardTest {
    private val v = SpecFiles.cardCrypto

    @Test
    fun authenticateReadCertificateVerifyAndSign() {
        val sim = SimulatedCard(v)
        val card = CosmoXCard(sim)
        card.authenticate()
        assertTrue(card.isAuthenticated)
        assertEquals(v.obj("kdf").str("serial_ascii"), String(card.serialNumber, Charsets.US_ASCII))

        card.selectMF()
        card.selectGenericADF()
        assertArrayEquals(sim.certificate, card.readCertificate())

        card.selectGenericADF()
        card.verifyPin(SimulatedCard.PIN.toCharArray())
        val di = DigestInfo.sha256("abc".toByteArray())
        val sig = card.sign(di)
        assertEquals(512, sig.size)
        assertArrayEquals(SimulatedCard.fakeSignature(di), sig)
        assertTrue("signature response used GET RESPONSE chaining", sim.getResponses > 0)
    }

    @Test
    fun wrongPinReportsRemainingAndKeepsSscInSync() {
        val sim = SimulatedCard(v)
        val card = CosmoXCard(sim).apply { authenticate() }
        try {
            card.verifyPin("00000000".toCharArray())
            fail("expected WrongPin")
        } catch (e: CardError.WrongPin) {
            assertEquals(2, e.remaining)
        }
        // The SW-only 63C2 consumed an SSC step on both sides: the next MAC must still verify.
        card.selectGenericADF()
        card.verifyPin(SimulatedCard.PIN.toCharArray())
    }

    @Test(expected = CardError.PinBlocked::class)
    fun pinBlocked() {
        val sim = SimulatedCard(v).apply { verifyOverride = 0x6983 }
        CosmoXCard(sim).apply { authenticate() }.verifyPin(SimulatedCard.PIN.toCharArray())
    }

    @Test(expected = CardError.CardStateStuck::class)
    fun conditionsNotSatisfiedIsCardStateStuck() {
        val sim = SimulatedCard(v).apply { mseOverride = 0x6985 }
        CosmoXCard(sim).apply { authenticate() }.sign(DigestInfo.sha256(byteArrayOf(1)))
    }

    @Test(expected = CardError.SmOutOfSync::class)
    fun sw6988IsSmOutOfSync() {
        val sim = SimulatedCard(v).apply { selectOverride = 0x6988 }
        CosmoXCard(sim).apply { authenticate() }.selectMF()
    }

    @Test
    fun plainAuthApdusMatchReference() {
        val sim = SimulatedCard(v)
        CosmoXCard(sim).authenticate()
        val expected = listOf(
            "00A404001" + "0" + v.obj("constants").str("ias_aid") + "00",
            "00A4000C023F0000",
            "00A4020402D00300",
            "00B0000012",
            "00A4020402D00400",
            "00B0000010",
            v.obj("constants").str("mse_sm_apdu"),
            "0084000010",
        )
        assertEquals(expected, sim.plainLog.take(expected.size))
        assertTrue(sim.plainLog[expected.size].startsWith("0082000060"))
    }
}
