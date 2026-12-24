package md.moldsign.core

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * X-06 (spec/diagnostics.md §3): a card that refuses mutual authentication is powered off and on by the reader
 * and asked once more, before any PIN is sent and never more than once.
 */
class CardRecoveryTest {
    private var clock = 1_800_000_000_000L

    /**
     * The simulated card behind a reader with a power switch. While [refusal] is set the card answers
     * EXTERNAL AUTHENTICATE with it; a power cycle clears it unless [refusalSurvivesPower].
     */
    private class Reader(private val canPowerCycle: Boolean = true) : ApduTransport {
        val card = SimulatedCard(SpecFiles.cardCrypto)
        var refusal: Int? = null
        var refusalSurvivesPower = false
        var failure: CardError? = null
        var powerCycles = 0
        var authentications = 0
        override val readerName = "Recovery reader"

        override fun transmit(apdu: ByteArray): ByteArray {
            if (apdu.size > 5 && apdu.u8(0) == 0x00 && apdu.u8(1) == 0x82) {
                authentications++
                failure?.let { throw it }
                refusal?.let { return bytesOf(it shr 8, it and 0xFF) }
            }
            return card.transmit(apdu)
        }

        override fun powerCycle(): Boolean {
            powerCycles++
            if (!canPowerCycle) return false
            if (!refusalSurvivesPower) refusal = null
            return true
        }

        override fun close() {}
    }

    @Before
    fun setUp() {
        CardRecovery.forget()
        CardRecovery.now = { clock }
    }

    @After
    fun tearDown() {
        CardRecovery.now = { System.nanoTime() / 1_000_000 }
        CardRecovery.forget()
    }

    @Test
    fun aRefusedCardIsPowerCycledAndReadWithoutThePersonDoingAnything() {
        for (status in listOf(0x6985, 0x6988)) {
            CardRecovery.forget()
            val reader = Reader().apply { refusal = status }
            val card = CosmoXCard(reader)
            card.authenticate()
            assertTrue(card.readCertificate().contentEquals(reader.card.certificate))
            assertEquals(1, reader.powerCycles)
            assertEquals(2, reader.authentications)
        }
    }

    @Test
    fun signingRecoversBeforeThePinIsSent() {
        val reader = Reader().apply { refusal = 0x6985 }
        val card = CosmoXCard(reader)
        card.authenticate()
        assertEquals("no PIN before the recovery", 3, reader.card.attempts)
        card.prepareForSigning(SimulatedCard.PIN.toCharArray(), null)
        assertEquals(512, card.sign(DigestInfo.sha256("abc".toByteArray())).size)
        assertEquals(1, reader.powerCycles)
    }

    @Test
    fun aCardThatStaysRefusedIsAskedTwiceAndNoMore() {
        val reader = Reader().apply { refusal = 0x6985; refusalSurvivesPower = true }
        try {
            CosmoXCard(reader).authenticate()
            fail("expected CardStateStuck")
        } catch (_: CardError.CardStateStuck) {
        }
        assertEquals(1, reader.powerCycles)
        assertEquals(2, reader.authentications)
    }

    @Test
    fun oneRecoveryPerReaderInTheInterval() {
        val reader = Reader().apply { refusal = 0x6985; refusalSurvivesPower = true }
        repeat(2) {
            try { CosmoXCard(reader).authenticate(); fail() } catch (_: CardError.CardStateStuck) {}
        }
        assertEquals("the second session did not power-cycle again", 1, reader.powerCycles)
        assertEquals(3, reader.authentications)
        clock += CardRecovery.INTERVAL_MS + 1
        try { CosmoXCard(reader).authenticate(); fail() } catch (_: CardError.CardStateStuck) {}
        assertEquals(2, reader.powerCycles)
    }

    @Test
    fun withoutAPowerSwitchTheRefusalIsReportedAsBefore() {
        val reader = Reader(canPowerCycle = false).apply { refusal = 0x6985 }
        try {
            CosmoXCard(reader).authenticate()
            fail("expected CardStateStuck")
        } catch (_: CardError.CardStateStuck) {
        }
        assertEquals(1, reader.authentications)
    }

    @Test
    fun aWrongCryptogramOrAMissingCardIsNeverRepeated() {
        val wrong = Reader().apply { refusal = 0x63C2 }
        try {
            CosmoXCard(wrong).authenticate()
            fail("expected a status error")
        } catch (error: CardError.UnexpectedStatus) {
            assertEquals(0x63C2, error.sw)
        }
        assertEquals(0, wrong.powerCycles)
        assertEquals(1, wrong.authentications)

        val gone = Reader().apply { failure = CardError.NoCard() }
        try {
            CosmoXCard(gone).authenticate()
            fail("expected NoCard")
        } catch (_: CardError.NoCard) {
        }
        assertEquals(0, gone.powerCycles)
        assertFalse(CardRecovery.appliesTo(CardError.WrongPin(2)))
        assertFalse(CardRecovery.appliesTo(CardError.PinBlocked()))
        assertFalse(CardRecovery.appliesTo(CardError.CardNotResponding()))
        assertTrue(CardRecovery.appliesTo(CardError.SmOutOfSync("mutual authentication MAC mismatch")))
    }
}
