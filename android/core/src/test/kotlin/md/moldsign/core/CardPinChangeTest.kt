package md.moldsign.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * PIN change against the simulated card, which checks every MAC and executes the commands like the chip
 * (port of Swift `CardPINChangeTests`). The command order and the counter answers come from
 * spec/vectors/card-crypto.json, shared with the Swift and C# ports.
 */
class CardPinChangeTest {
    private val v = SpecFiles.cardCrypto
    private val current = "12345678"
    private val new = "87651234"
    private val sha = Sha.sha1(TestCertificates.mdQSign).toHex()
    private val selected = WalletCard("usb-1", "Simulated miniLector", 1, CertificateSummary.parse(TestCertificates.mdQSign))
    private val objects = listOf(0x03, 0x0A, 0x0B)

    private fun simulated(pins: MutableMap<Int, SimulatedCard.PinObject> = SimulatedCard.issuedPins(current)) =
        SimulatedCard(v, TestCertificates.mdQSign, pins)

    private fun connect(card: SimulatedCard) = CosmoXCard(card).apply { authenticate() }

    /** Commands after the certificate read, which is the same for every test. */
    private fun afterCertificate(card: SimulatedCard): List<String> =
        card.executed.drop(card.executed.indexOfLast { it.startsWith("B0") } + 1)

    private inline fun <reified E : PinChangeError> failure(block: () -> Unit): E {
        try {
            block()
        } catch (error: PinChangeError) {
            assertTrue("expected ${E::class.simpleName}, got $error", error is E)
            return error as E
        }
        fail("expected ${E::class.simpleName}")
        throw AssertionError()
    }

    private fun change(card: CosmoXCard, from: String = current, to: String = new, expected: String? = null,
                       progress: (PinChangeStep) -> Unit = {}) =
        card.changePin(from.toCharArray(), to.toCharArray(), expected, progress = progress)

    // ------------------------------------------------------------------ status

    @Test
    fun statusReadsTriesWithoutSpendingOne() {
        val card = simulated().also { it.pins.getValue(0x03).triesLeft = 7 }
        assertEquals(CardPinStatus(7, 10, 5, 5), connect(card).readPinStatus())
        assertEquals(listOf("A4 00 0C 2", "CB 3F FF 10", "CB 3F FF 10"), card.executed)
        assertEquals(0, card.verifyAttempts)
        assertEquals(7, card.attempts)
    }

    @Test
    fun statusVectorsParseAndDamagedAnswersGiveNoNumber() {
        val vector = v.obj("pin_status")
        assertEquals((vector["tries_left"] as Number).toInt() to (vector["max_tries"] as Number).toInt(),
            PinControlParameters.counters(vector.hex("response"), 0x03))
        for (damaged in vector.list("malformed")) {
            assertNull(damaged as String, PinControlParameters.counters(damaged.decodeHex(), 0x03))
        }
    }

    // ------------------------------------------------------------------ the whole change

    @Test
    fun changesAllThreePinsInTheVendorsOrder() {
        val card = simulated()
        val steps = mutableListOf<PinChangeStep>()
        val status = change(connect(card), expected = sha) { steps += it }
        assertEquals(v.obj("pin_change").list("sequence"), afterCertificate(card))
        for (reference in objects) assertEquals(new, card.pins.getValue(reference).value)
        assertEquals(CardPinStatus(10, 10, 5, 5), status)
        assertEquals(listOf(PinChangeStep.CheckingCard, PinChangeStep.CheckingCurrentPin,
            PinChangeStep.Changing(CardPinReference.SIGNATURE), PinChangeStep.Changing(CardPinReference.ENCRYPTION),
            PinChangeStep.Changing(CardPinReference.MAIN), PinChangeStep.Done), steps)
    }

    @Test
    fun theNewPinSignsAfterwardsAndTheOldOneDoesNot() {
        val pins = SimulatedCard.issuedPins(current)
        change(connect(simulated(pins)))
        try {
            connect(simulated(pins)).prepareForSigning(current.toCharArray(), null)
            fail("the old PIN must be refused")
        } catch (wrong: CardError.WrongPin) {
            assertEquals(9, wrong.remaining)
        }
        val card = connect(simulated(pins))
        card.prepareForSigning(new.toCharArray(), null)
        assertEquals(512, card.sign(DigestInfo.sha256("abc".toByteArray())).size)
    }

    // ------------------------------------------------------------------ refusals before anything is sent

    @Test
    fun refusesPinsItCannotSendUnambiguously() {
        val card = simulated()
        val host = connect(card)
        for (fresh in listOf("1234567", "123456789", "1234567a", "１２３４５６７８")) {
            failure<PinChangeError.NewPinFormat> { change(host, to = fresh) }
        }
        for (old in listOf("123456", "")) failure<PinChangeError.CurrentPinLength> { change(host, from = old) }
        failure<PinChangeError.NewPinSameAsCurrent> { change(host, to = current) }
        assertEquals(emptyList<String>(), card.executed)
    }

    @Test
    fun anotherCardNeverReceivesAPin() {
        val card = SimulatedCard(v, TestCertificates.mdTrustCa, SimulatedCard.issuedPins(current))
        try {
            change(connect(card), expected = sha)
            fail("expected CardChanged")
        } catch (_: CardError.CardChanged) {
        }
        assertEquals(emptyList<String>(), afterCertificate(card))
        assertEquals(0, card.verifyAttempts + card.changeAttempts)
    }

    @Test
    fun aBlockedMainPinStopsBeforeAnyPinCommand() {
        val card = simulated().also { it.pins.getValue(0x03).triesLeft = 0 }
        val error = failure<PinChangeError.Blocked> { change(connect(card)) }
        assertEquals(CardPinReference.MAIN, error.at)
        assertEquals(0, card.verifyAttempts + card.changeAttempts)
    }

    // ------------------------------------------------------------------ wrong current PIN

    @Test
    fun aWrongCurrentPinCostsOneTryOnTheMainPinAndChangesNothing() {
        val card = simulated()
        assertEquals(9, failure<PinChangeError.WrongPin> { change(connect(card), from = "11112222") }.remaining)
        assertEquals("20 00 03 8", afterCertificate(card).last())
        assertEquals(0, card.changeAttempts)
        assertEquals(listOf(9, 10, 10), objects.map { card.pins.getValue(it).triesLeft })
        for (reference in objects) assertEquals(current, card.pins.getValue(reference).value)
    }

    // ------------------------------------------------------------------ PIN objects out of step

    @Test
    fun aDifferentSignaturePinStopsAfterTwoTriesWithNothingChanged() {
        val card = simulated().also { it.pins.getValue(0x0A).value = "55556666" }
        val error = failure<PinChangeError.DifferentPin> { change(connect(card)) }
        assertEquals(CardPinReference.SIGNATURE, error.at)
        assertEquals(8, error.remaining)
        assertEquals(emptyList<CardPinReference>(), error.changed)
        assertEquals(listOf("A4 04 04 15", "24 00 8A 16", "20 00 8A 8"), afterCertificate(card).takeLast(3))
        assertEquals(current, card.pins.getValue(0x03).value)
        assertEquals(current, card.pins.getValue(0x0B).value)
    }

    @Test
    fun aNearlyBlockedDifferentPinIsNotAskedASecondTime() {
        val card = simulated().also { it.pins.getValue(0x0A).apply { value = "55556666"; triesLeft = 2 } }
        assertEquals(1, failure<PinChangeError.DifferentPin> { change(connect(card)) }.remaining)
        assertEquals("24 00 8A 16", afterCertificate(card).last())
        assertEquals(1, card.pins.getValue(0x0A).triesLeft)
    }

    @Test
    fun aBlockedEncryptionPinStopsWithTheSignaturePinAlreadyChanged() {
        val card = simulated().also { it.pins.getValue(0x0B).triesLeft = 0 }
        val error = failure<PinChangeError.Blocked> { change(connect(card)) }
        assertEquals(CardPinReference.ENCRYPTION, error.at)
        assertEquals(listOf(CardPinReference.SIGNATURE), error.changed)
        assertFalse(error.mainPinMayHaveChanged)
        assertEquals(new, card.pins.getValue(0x0A).value)
        assertEquals(current, card.pins.getValue(0x03).value)
    }

    // ------------------------------------------------------------------ interruptions

    @Test
    fun aLostAnswerToAChangeIsReportedAsUnknownAndNothingElseIsSent() {
        val cases = listOf(
            Triple(0x8A, CardPinReference.SIGNATURE, emptyList()),
            Triple(0x8B, CardPinReference.ENCRYPTION, listOf(CardPinReference.SIGNATURE)),
            Triple(0x83, CardPinReference.MAIN, listOf(CardPinReference.SIGNATURE, CardPinReference.ENCRYPTION)),
        )
        for ((p2, reference, changedBefore) in cases) {
            val card = simulated()
            card.fault = { instruction, parameter -> if (instruction == 0x24 && parameter == p2) SimulatedCard.Fault.LostAfter else null }
            val error = failure<PinChangeError.OutcomeUnknown> { change(connect(card)) }
            assertEquals(reference, error.at)
            assertEquals(changedBefore, error.changed)
            assertEquals(reference == CardPinReference.MAIN, error.mainPinMayHaveChanged)
            assertEquals("24 00 %02X 16".format(p2), card.executed.last())
            assertEquals(changedBefore.size + 1, card.changeAttempts)
        }
    }

    @Test
    fun runningItAgainFinishesAChangeThatStoppedHalfWay() {
        for (p2 in listOf(0x8A, 0x8B)) {
            for (fault in listOf(SimulatedCard.Fault.LostBefore, SimulatedCard.Fault.LostAfter)) {
                val pins = SimulatedCard.issuedPins(current)
                val first = simulated(pins)
                first.fault = { instruction, parameter -> if (instruction == 0x24 && parameter == p2) fault else null }
                failure<PinChangeError> { change(connect(first)) }
                assertEquals("the main PIN goes last", current, pins.getValue(0x03).value)

                change(connect(simulated(pins)))
                for (reference in objects) {
                    assertEquals(new, pins.getValue(reference).value)
                    assertEquals(10, pins.getValue(reference).triesLeft)
                }
            }
        }
    }

    @Test
    fun aLostCardBeforeAChangeNamesThePinThatWasNotReached() {
        val card = simulated()
        var signatureChanged = false
        card.fault = { instruction, p2 ->
            if (instruction == 0x24 && p2 == 0x8A) signatureChanged = true
            if (signatureChanged && instruction == 0xA4) SimulatedCard.Fault.LostBefore else null   // the Generic application
        }
        val error = failure<PinChangeError.Stopped> { change(connect(card)) }
        assertEquals(CardPinReference.ENCRYPTION, error.before)
        assertEquals(listOf(CardPinReference.SIGNATURE), error.changed)
        assertEquals(1, card.changeAttempts)
    }

    @Test
    fun aMissingCheckAfterTheLastChangeStillCountsAsChanged() {
        val card = simulated()
        var mainChanged = false
        card.fault = { instruction, p2 ->
            if (instruction == 0x24 && p2 == 0x83) { mainChanged = true; null }
            else if (mainChanged) SimulatedCard.Fault.LostBefore else null
        }
        assertNull(change(connect(card)))
        for (reference in objects) assertEquals(new, card.pins.getValue(reference).value)
    }

    @Test
    fun aStatusOutsideSecureMessagingStopsWithoutRepeating() {
        for (status in listOf(0x6985, 0x6988)) {
            val card = simulated()
            card.fault = { instruction, p2 -> if (instruction == 0x24 && p2 == 0x8B) SimulatedCard.Fault.Bare(status) else null }
            val error = failure<PinChangeError.Refused> { change(connect(card)) }
            assertEquals(CardPinReference.ENCRYPTION, error.at)
            assertEquals(status, error.status)
            assertEquals(listOf(CardPinReference.SIGNATURE), error.changed)
            assertEquals(1, card.changeAttempts)
            assertEquals(current, card.pins.getValue(0x0B).value)
        }
    }

    // ------------------------------------------------------------------ service

    @Test
    fun anUnknownTransportCannotChangePinsEvenWithAReaderNameAndValidSelection() {
        val transport = object : ApduTransport {
            override val readerName = "USB reader"
            override fun transmit(apdu: ByteArray): ByteArray = error("No commands may reach this transport")
            override fun close() = Unit
        }
        val service = CardSigningService({ transport }, kotlinx.coroutines.flow.MutableStateFlow(ReaderState.CardPresent("USB reader")))
        val old = current.toCharArray()
        val fresh = new.toCharArray()
        assertThrows(CardError.NoReader::class.java) { service.pinStatus(selected.readerId, sha) }
        assertThrows(CardError.NoReader::class.java) { service.changePin(old, fresh, selected) }
        assertTrue(old.all { it == '\u0000' } && fresh.all { it == '\u0000' })
        assertThrows(CardError.NoReader::class.java) { CosmoXCard(transport).readPinStatus() }
        assertThrows(CardError.NoReader::class.java) { change(CosmoXCard(transport), expected = sha) }
    }

    @Test
    fun pinManagementRequiresTheOpenedReaderInsertionAndExactCertificate() {
        val card = simulated()
        val service = CardSigningService({ card }, kotlinx.coroutines.flow.MutableStateFlow(ReaderState.CardPresent(card.readerName)))
        fun change(target: WalletCard) = service.changePin(current.toCharArray(), new.toCharArray(), target)
        assertThrows(CardError.NoReader::class.java) { service.pinStatus("usb-2", sha) }
        assertThrows(CardError.NoReader::class.java) { change(selected.copy(readerId = "usb-2")) }
        assertThrows(CardError.NoCard::class.java) { change(selected.copy(generation = 2)) }
        val certificate = requireNotNull(selected.certificate)
        assertThrows(CardError.NoCard::class.java) { change(selected.copy(certificate = certificate.copy(der = null))) }
        assertTrue(card.executed.isEmpty())
        // Keep the routing fingerprint unchanged. The bytes must also match before any PIN is sent.
        assertThrows(CardError.CardChanged::class.java) {
            change(selected.copy(certificate = certificate.copy(der = TestCertificates.mdTrustCa)))
        }
        assertEquals(0, card.verifyAttempts + card.changeAttempts)
    }

    @Test
    fun theServiceChangesThePinWipesBothArraysAndRefusesAnotherCard() {
        val pins = SimulatedCard.issuedPins(current)
        val service = CardSigningService({ simulated(pins) }, kotlinx.coroutines.flow.MutableStateFlow(ReaderState.NoReader))
        assertEquals(10, service.pinStatus(expectedCertificateSha1 = sha).triesLeft)
        try {
            service.pinStatus(expectedCertificateSha1 = "0".repeat(40))
            fail("expected CardChanged")
        } catch (_: CardError.CardChanged) {
        }
        val old = current.toCharArray()
        val fresh = new.toCharArray()
        assertEquals(10, service.changePin(old, fresh, selected)?.triesLeft)
        assertTrue(old.all { it == '\u0000' } && fresh.all { it == '\u0000' })
        for (reference in objects) assertEquals(new, pins.getValue(reference).value)

        val short = "1234".toCharArray()
        failure<PinChangeError.NewPinFormat> { service.changePin(new.toCharArray(), short, selected) }
        assertTrue(short.all { it == '\u0000' })
    }

    // ------------------------------------------------------------------ what the holder is told

    @Test
    fun everyStopSaysWhatToDoAndWhichPinSigns() {
        val signature = listOf(CardPinReference.SIGNATURE)
        val two = listOf(CardPinReference.SIGNATURE, CardPinReference.ENCRYPTION)
        assertEquals(listOf(PinChangeMessage.NewPinFormat), PinChangeError.NewPinFormat().messages)
        assertEquals(listOf(PinChangeMessage.WrongPin(9)), PinChangeError.WrongPin(9).messages)
        assertEquals(listOf(PinChangeMessage.Blocked), PinChangeError.Blocked(CardPinReference.MAIN, emptyList()).messages)
        assertEquals(listOf(PinChangeMessage.AnotherPinBlocked, PinChangeMessage.SigningUsesCurrentPin),
            PinChangeError.Blocked(CardPinReference.ENCRYPTION, signature).messages)
        assertEquals(listOf(PinChangeMessage.DifferentPin(8), PinChangeMessage.SigningUsesCurrentPin),
            PinChangeError.DifferentPin(CardPinReference.SIGNATURE, 8, emptyList()).messages)
        assertEquals(listOf(PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin),
            PinChangeError.OutcomeUnknown(CardPinReference.ENCRYPTION, signature).messages)
        assertEquals(listOf(PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningMayUseNewPin),
            PinChangeError.OutcomeUnknown(CardPinReference.MAIN, two).messages)
        assertEquals(listOf(PinChangeMessage.Refused(0x6985), PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin),
            PinChangeError.Refused(CardPinReference.ENCRYPTION, 0x6985, signature).messages)
        assertEquals(listOf(PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin),
            PinChangeError.Stopped(CardPinReference.MAIN, two).messages)
    }

    @Test
    fun aSavedPinFollowsThePinThatSigns() {
        val two = listOf(CardPinReference.SIGNATURE, CardPinReference.ENCRYPTION)
        assertEquals(SavedPinAction.KEEP, PinChangeError.WrongPin(9).savedPinAction)
        assertEquals(SavedPinAction.KEEP, PinChangeError.Stopped(CardPinReference.MAIN, two).savedPinAction)
        assertEquals(SavedPinAction.KEEP, PinChangeError.OutcomeUnknown(CardPinReference.ENCRYPTION, two.take(1)).savedPinAction)
        assertEquals(SavedPinAction.DELETE, PinChangeError.OutcomeUnknown(CardPinReference.MAIN, two).savedPinAction)
        assertEquals(SavedPinAction.REPLACE, PinChangeError.Refused(CardPinReference.MAIN, 0x6985, two + CardPinReference.MAIN).savedPinAction)
    }

    // ------------------------------------------------------------------ object descriptions

    @Test
    fun berLookupReadsThreeByteTagsAndRejectsDamage() {
        val answer = "7010BF81030CA00A800200089A010A9B0107".decodeHex()
        val description = BerTlv.first(0xBF8103, BerTlv.first(0x70, answer)!!)!!
        assertEquals("07", BerTlv.first(0x9B, BerTlv.first(0xA0, description)!!)!!.toHex())
        assertNull(BerTlv.first(0x9B, "9A01".decodeHex()))
        assertNull(BerTlv.first(0x9B, "9B0501".decodeHex()))
        assertNull(BerTlv.first(0xBF8103, "BF81".decodeHex()))
        assertNull(BerTlv.first(0x9B, "9A840000000100".decodeHex()))
    }
}
