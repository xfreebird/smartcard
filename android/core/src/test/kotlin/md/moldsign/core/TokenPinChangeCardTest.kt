package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The holder PIN change of both native USB tokens (TOK-18, spec/token-pin-change.md), against simulated cards only:
 * wrong PINs, loss and interruption are never tried on hardware.
 */
class TokenPinChangeCardTest {
    private class LocalReader(private val token: ApduTransport, override val generation: Long = 7) : LocalReaderTransport {
        override val readerName get() = token.readerName
        override val readerId = "fictional-slot"
        override fun answerToReset() = token.answerToReset()
        override fun transmit(apdu: ByteArray) = token.transmit(apdu)
        override fun requirePowerOffOnClose() = token.requirePowerOffOnClose()
        override fun close() = token.close()
    }

    private val new = "12345678"
    private val eCurrent = MiniJson.parse(SpecFiles.read("spec/vectors/epass2003.json")).str("syntheticPIN")
    private val eDer get() = SimulatedEPass2003.certificate
    private val iCurrent = String(SimulatedIDPrime.pin())
    private val iDer = SimulatedIDPrime.signing.certificate

    // [(7<<4)|7] || SHA1("12345678") || uint32be(8), computed independently.
    private val ePayload = "777C222FB2927D828AF22F592134E8932480637C0D00000008"

    private fun ePass(maximum: Int = 7, cipher: EPass2003Cipher = EPass2003Cipher.AES128) =
        SimulatedEPass2003(cipher = cipher).apply { files[0x9F00] = bytesOf(maximum, 1) }

    private fun SimulatedEPass2003.change(current: String = eCurrent, new: String = this@TokenPinChangeCardTest.new,
        confirmation: String = new, consent: Boolean = true, reader: String = readerName, der: ByteArray = eDer,
        local: Boolean = true, progress: (TokenPinChangeStep) -> Unit = {}): TokenPinChangeOutcome =
        EPass2003Card(if (local) LocalReader(this) else this, SimulatedEPass2003.issuer)
            .changeUserPIN(current, new, confirmation, reader, "7", der, consent, progress = progress)

    private fun SimulatedIDPrime.change(current: String = iCurrent, new: String = this@TokenPinChangeCardTest.new,
        confirmation: String = new, consent: Boolean = true, reader: String = readerName, der: ByteArray = iDer,
        local: Boolean = true, progress: (TokenPinChangeStep) -> Unit = {}): TokenPinChangeOutcome =
        IDPrimeCard(if (local) LocalReader(this) else this, SimulatedIDPrime.issuer)
            .changeUserPIN(current, new, confirmation, reader, "7", der, consent, progress = progress)

    private fun account(family: String, der: ByteArray) = "token-v1:$family:user:" + Sha.sha256(der).toHex().lowercase()
    private fun padded(pin: String) = pin.toByteArray().copyOf(16).toHex()

    private fun service(transport: ApduTransport, enabled: () -> Boolean = { true }) =
        CardSigningService(TransportProvider { transport }, MutableStateFlow(ReaderState.NoReader), nativeTokens = enabled).apply {
            openEPass2003 = { EPass2003Card(it, SimulatedEPass2003.issuer) }
            openIDPrime = { IDPrimeCard(it, SimulatedIDPrime.issuer) }
        }

    // ------------------------------------------------------------------ ePass2003

    @Test fun ePassSendsOneAuthenticationAndOneChange() {
        for (cipher in EPass2003Cipher.entries) for ((maximum, payload) in mapOf(7 to ePayload, 10 to "AA" + ePayload.drop(2))) {
            val token = ePass(maximum, cipher).apply { expectedChangePayload = payload }
            val steps = mutableListOf<TokenPinChangeStep>()
            val outcome = token.change { steps += it }
            assertEquals(TokenPinChangeStep.entries.toList(), steps)
            assertEquals(TokenPinChangeResultKind.CHANGED, outcome.result.kind)
            assertEquals(setOf(account("epass2003", eDer)), outcome.affectedAccounts)
            assertEquals(listOf(payload), token.changeCommands)
            assertEquals(1, token.mutations)
            assertEquals(1, token.pinAttempts)
            assertEquals(1, token.probeReads)
            assertTrue(token.closed)
        }
    }

    @Test fun ePassRefusedOrLostAuthenticationNeverReachesTheChange() {
        val wrong = ePass()
        val refused = wrong.change(current = "Wrong-99!")
        assertEquals(TokenPinChangeResult(TokenPinChangeResultKind.WRONG_CURRENT, 2), refused.result)
        assertEquals(setOf(account("epass2003", eDer)), refused.affectedAccounts)
        val uncounted = ePass().apply { pinStatus = 0x6300 }
        assertEquals(TokenPinChangeResult(TokenPinChangeResultKind.WRONG_CURRENT), uncounted.change(current = "Wrong-99!").result)
        val blocked = ePass().apply { pinStatus = 0x6983 }
        assertEquals(TokenPinChangeResult(TokenPinChangeResultKind.BLOCKED, 0), blocked.change().result)
        val lost = ePass().apply { losePinResponse = true }
        assertEquals(TokenPinChangeResultKind.AUTHENTICATION_UNKNOWN, lost.change().result.kind)
        for (token in listOf(wrong, uncounted, blocked, lost)) {
            assertEquals(1, token.pinAttempts)
            assertTrue(token.changeCommands.isEmpty())
            assertTrue(token.closed)
        }
    }

    @Test fun ePassLostOrRefusedChangeIsUnknownAndNotRepeated() {
        val faults = listOf<Pair<Int, SimulatedEPass2003.() -> Unit>>(
            0 to { loseChangeBeforeMutation = true }, 1 to { loseChangeAfterMutation = true }, 0 to { changeStatus = 0x6985 })
        for ((mutations, fault) in faults) {
            val token = ePass().apply(fault)
            val outcome = token.change()
            assertEquals(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN, outcome.result.kind)
            assertTrue(outcome.result.mayHaveChanged)
            assertEquals(setOf(account("epass2003", eDer)), outcome.affectedAccounts)
            assertEquals(1, token.changeCommands.size)
            assertEquals(mutations, token.mutations)
        }
        val unchecked = ePass().apply { losePostcheckRead = true }
        assertEquals(TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE, unchecked.change().result.kind)
        assertEquals(1, unchecked.changeCommands.size)
    }

    @Test fun ePassStopsBeforeAnySecret() {
        fun stop(token: SimulatedEPass2003 = ePass(), attempt: SimulatedEPass2003.() -> Unit): TokenPinChangeStop {
            val stop = assertThrows(TokenPinChangeStop::class.java) { token.attempt() }
            assertEquals(0, token.pinAttempts)
            assertTrue(token.changeCommands.isEmpty())
            assertTrue(token.closed)
            return stop
        }
        for (remaining in listOf(0, 1)) {
            val stop = stop(ePass().apply { userPINRemaining = remaining }) { change() }
            assertEquals(remaining, (stop as TokenPinChangeStop.RetryBudgetUnsafe).remaining)
        }
        assertSame(TokenPinChangeStop.StatusUnknown, stop(ePass().apply { probeStatus = 0x6985 }) { change() })
        assertSame(TokenPinChangeStop.StatusUnknown, stop(ePass(maximum = 0)) { change() })
        // A model that answers the status question differently, or has no limit file, never gets the PIN.
        assertSame(TokenPinChangeStop.StatusUnknown, stop(ePass(cipher = EPass2003Cipher.TDEA).apply { probeStatus = 0x6985 }) { change() })
        val unlimited = ePass(cipher = EPass2003Cipher.TDEA).apply { files.remove(0x9F00) }
        assertThrows(CardError::class.java) { unlimited.change() }
        assertEquals(0, unlimited.pinAttempts)
        val swapped = ePass(cipher = EPass2003Cipher.TDEA)
        assertSame(TokenPinChangeStop.CardChanged, stop(swapped) {
            change { if (it == TokenPinChangeStep.READING_STATUS) swapped.atr = EPass2003Card.ATR }
        })
        assertSame(TokenPinChangeStop.NotLocalReader, stop { change(local = false) })
        assertSame(TokenPinChangeStop.ConsentRequired, stop { change(consent = false) })
        assertSame(TokenPinChangeStop.CardChanged, stop { change(reader = "Another reader") })
        assertSame(TokenPinChangeStop.CardChanged, stop { change(der = SimulatedEPass2003.second.certificate) })
    }

    // ------------------------------------------------------------------ SafeNet md940

    @Test fun safeNetSendsOneChangeWithoutVerify() {
        val token = SimulatedIDPrime(second = SimulatedIDPrime.exchange)
        val steps = mutableListOf<TokenPinChangeStep>()
        val outcome = token.change { steps += it }
        assertEquals(TokenPinChangeStep.entries.toList(), steps)
        assertEquals(TokenPinChangeResultKind.CHANGED, outcome.result.kind)
        // The second certificate uses the signature PIN, which this change does not touch.
        assertEquals(setOf(account("idprime", iDer)), outcome.affectedAccounts)
        assertEquals(listOf("0024001120" + padded(iCurrent) + padded(new)), token.changeCommands)
        assertEquals(new, token.storedUserPIN)
        assertEquals(0, token.pinAttempts)
        assertEquals(3, token.userPINRemaining)
        assertEquals(2, token.statusReads)
        assertTrue(token.closed)
    }

    @Test fun safeNetRefusedLostAndMalformedAnswersAreClassifiedOnce() {
        fun result(mutations: Int = 0, current: String = iCurrent, setup: SimulatedIDPrime.() -> Unit = {}): TokenPinChangeResult {
            val token = SimulatedIDPrime().apply(setup)
            val outcome = token.change(current = current)
            assertEquals(1, token.changeCommands.size)
            assertEquals(mutations, token.mutations)
            assertEquals(setOf(account("idprime", iDer)), outcome.affectedAccounts)
            assertTrue(token.closed)
            return outcome.result
        }
        val unknown = TokenPinChangeResult(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN)
        assertEquals(TokenPinChangeResult(TokenPinChangeResultKind.WRONG_CURRENT, 2), result(current = "111111"))
        assertEquals(TokenPinChangeResult(TokenPinChangeResultKind.BLOCKED, 0), result { changeReply = bytesOf(0x69, 0x83) })
        assertEquals(unknown, result { loseChangeBeforeMutation = true })
        assertEquals(unknown, result(mutations = 1) { loseChangeAfterMutation = true })
        for (reply in listOf(bytesOf(0x69, 0x85), bytesOf(0x6A, 0x80), bytesOf(0x90, 0, 0), bytesOf(0x90)))
            assertEquals(unknown, result { changeReply = reply })
        assertEquals(TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE, result(mutations = 1) { losePostcheckRead = true }.kind)
    }

    @Test fun safeNetStopsBeforeAnySecret() {
        fun stop(token: SimulatedIDPrime = SimulatedIDPrime(), attempt: SimulatedIDPrime.() -> Unit): TokenPinChangeStop {
            val stop = assertThrows(TokenPinChangeStop::class.java) { token.attempt() }
            assertTrue(token.changeCommands.isEmpty())
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
            return stop
        }
        for (remaining in listOf(0, 1)) {
            val stop = stop(SimulatedIDPrime().apply { userPINRemaining = remaining }) { change() }
            assertEquals(remaining, (stop as TokenPinChangeStop.RetryBudgetUnsafe).remaining)
        }
        for (reply in listOf(bytesOf(0x90, 0), bytesOf(0x69, 0x83), bytesOf(0xA0, 0, 0x90, 0)))
            assertSame(TokenPinChangeStop.StatusUnknown, stop(SimulatedIDPrime().apply { pinInfoReply = reply }) { change() })
        assertSame(TokenPinChangeStop.UnsupportedProfile, stop(SimulatedIDPrime(SimulatedIDPrime.Model.MD930)) { change() })
        assertSame(TokenPinChangeStop.NotLocalReader, stop { change(local = false) })
        assertSame(TokenPinChangeStop.ConsentRequired, stop { change(consent = false) })
        assertSame(TokenPinChangeStop.CardChanged, stop { change(reader = "Another reader") })
        // The signature-PIN certificate cannot select a user-PIN change.
        assertSame(TokenPinChangeStop.CardChanged,
            stop(SimulatedIDPrime(second = SimulatedIDPrime.exchange)) { change(der = SimulatedIDPrime.exchange.certificate) })
    }

    // ------------------------------------------------------------------ both

    @Test fun invalidInputStopsBeforeAnyReaderIsOpened() {
        val service = CardSigningService(TransportProvider { error("No reader may open") }, MutableStateFlow(ReaderState.NoReader))
        val cases = listOf(
            Triple(new.reversed(), "1234567", "1234567") to TokenPinInputIssue.NEW_FORMAT,
            Triple(new.reversed(), "1234567a", "1234567a") to TokenPinInputIssue.NEW_FORMAT,
            Triple(new.reversed(), "1".repeat(17), "1".repeat(17)) to TokenPinInputIssue.NEW_FORMAT,
            Triple(new.reversed(), new, "00000000") to TokenPinInputIssue.CONFIRMATION_MISMATCH,
            Triple(new, new, new) to TokenPinInputIssue.SAME_AS_CURRENT,
            Triple("abc", new, new) to TokenPinInputIssue.CURRENT_FORMAT,
        )
        for ((pins, issue) in cases) {
            val (current, proposal, confirmation) = pins
            val stops = listOf(
                assertThrows(TokenPinChangeStop.Input::class.java) {
                    service.changeEPassUserPIN(current, proposal, confirmation, "fictional-slot", eDer, "7", true) },
                assertThrows(TokenPinChangeStop.Input::class.java) {
                    service.changeSafeNetUserPIN(current, proposal, confirmation, "fictional-slot", iDer, "7", true) })
            assertEquals(listOf(issue, issue), stops.map { it.issue })
        }
    }

    @Test fun theServiceBindsTheSlotAndTheInsertionTheHolderReviewed() {
        val safeNet = SimulatedIDPrime()
        assertEquals(TokenPinChangeResultKind.CHANGED, service(LocalReader(safeNet))
            .changeSafeNetUserPIN(iCurrent, new, new, "fictional-slot", iDer, "7", true).result.kind)
        val ePass = ePass()
        assertEquals(TokenPinChangeResultKind.CHANGED, service(LocalReader(ePass))
            .changeEPassUserPIN(eCurrent, new, new, "fictional-slot", eDer, "7", true).result.kind)
        assertEquals(2, safeNet.mutations + ePass.mutations)

        fun refused(error: Class<out Exception>, transport: (ApduTransport) -> ApduTransport = { LocalReader(it) },
                    slot: String = "fictional-slot", insertion: String = "7", enabled: Boolean = true) {
            val first = SimulatedIDPrime()
            val second = ePass()
            assertThrows(error) { service(transport(first)) { enabled }
                .changeSafeNetUserPIN(iCurrent, new, new, slot, iDer, insertion, true) }
            assertThrows(error) { service(transport(second)) { enabled }
                .changeEPassUserPIN(eCurrent, new, new, slot, eDer, insertion, true) }
            assertEquals(0, first.calls + second.calls)
            assertEquals(enabled, first.closed && second.closed)
        }
        refused(CardError.NoReader::class.java, slot = "other-slot")
        refused(CardError.NoReader::class.java, transport = { it }) // NFC and remote links are not local readers
        refused(TokenPinChangeStop.CardChanged::class.java, insertion = "6")
        refused(UnsupportedTokenException::class.java, enabled = false)
    }

    @Test fun statusReadsSpendNothing() {
        val safeNet = SimulatedIDPrime()
        val status = service(LocalReader(safeNet)).safeNetUserPINStatus("fictional-slot", iDer)
        assertEquals(TokenPinRetries(TokenPinCounterMeaning.REMAINING, 3), status)
        assertEquals(3, safeNet.userPINRemaining)
        val ePass = ePass()
        val limit = service(LocalReader(ePass)).ePassUserPINLimit("fictional-slot", eDer)
        assertEquals(TokenPinRetries(maximum = 7), limit)
        assertEquals(0, safeNet.pinAttempts + ePass.pinAttempts + ePass.probeReads)
        assertTrue(safeNet.closed && ePass.closed)
        val signatureRole = SimulatedIDPrime(second = SimulatedIDPrime.exchange)
        assertThrows(CardError.CardChanged::class.java) {
            service(LocalReader(signatureRole)).safeNetUserPINStatus("fictional-slot", SimulatedIDPrime.exchange.certificate) }
        assertEquals(0, signatureRole.statusReads)
    }

    @Test fun withoutTheOwnerOverrideTheEvidenceGateHolds() {
        TokenPinChangeAcceptance.ownerValidating = false
        try {
            val safeNet = SimulatedIDPrime()
            val ePass = ePass()
            val first = assertThrows(TokenPinChangeStop.Preparation::class.java) { safeNet.change() }
            val second = assertThrows(TokenPinChangeStop.Preparation::class.java) { ePass.change() }
            assertTrue(TokenPinChangeIssue.POLICY_EVIDENCE_MISSING in first.issues)
            assertTrue(second.issues.containsAll(listOf(TokenPinChangeIssue.POLICY_EVIDENCE_MISSING, TokenPinChangeIssue.RETRY_METADATA_UNSAFE)))
            assertTrue(safeNet.changeCommands.isEmpty() && ePass.changeCommands.isEmpty())
            assertEquals(0, ePass.probeReads + ePass.pinAttempts)
            val service = service(LocalReader(safeNet))
            for (capability in listOf(service.safeNetPINChangeCapability(), service.ePassPINChangeCapability())) {
                assertFalse(capability.isAvailable)
                assertEquals("policyEvidenceMissing", capability.reason)
            }
        } finally { TokenPinChangeAcceptance.ownerValidating = true }
        assertTrue(service(SimulatedIDPrime()).safeNetPINChangeCapability().isAvailable)
    }

    // ------------------------------------------------------------------ the MPass login

    private val login = Document("document.xml", "fictional login challenge".toByteArray())

    private fun mpass(token: SimulatedIDPrime, der: ByteArray = iDer, enabled: () -> Boolean = { true }, asked: () -> Unit = {}) =
        CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            xades = XadesDocumentSigner(OfflineValidatorTest.FakeTsa())).apply { openIDPrime = { IDPrimeCard(it, SimulatedIDPrime.issuer) } }
            .signIDPrimeMPass(login, Consent { asked(); ConsentResult.Pin(SimulatedIDPrime.pin()) }, "https://mpass.gov.md",
                token.readerName, Sha.sha1(der).toHex(), enabled)

    @Test fun mpassLoginSignsOneSha1XadesT() {
        val token = SimulatedIDPrime()
        val result = mpass(token)
        assertEquals("XAdES-T", result.format)
        assertArrayEquals(iDer, result.certificate.der)
        val report = OfflineValidator().verifyXades(result.output, emptyList()).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertTrue(String(result.output).contains("http://www.w3.org/2000/09/xmldsig#rsa-sha1"))
        assertEquals(1, token.pinAttempts)
        assertEquals(1, token.signatures)
    }

    @Test fun mpassLoginNeedsTheUserPinTheMd940AndTheSettingAfterConsent() {
        var asked = 0
        val signaturePin = SimulatedIDPrime(second = SimulatedIDPrime.exchange)
        assertThrows(UnsupportedTokenSignatureInput::class.java) { mpass(signaturePin, SimulatedIDPrime.exchange.certificate) { asked++ } }
        val off = SimulatedIDPrime()
        assertThrows(UnsupportedTokenSignatureInput::class.java) { mpass(off, enabled = { false }) { asked++ } }
        assertEquals(0, asked)
        val revoked = SimulatedIDPrime()
        var on = true
        assertThrows(UnsupportedTokenSignatureInput::class.java) { mpass(revoked, enabled = { on }) { on = false } }
        val older = SimulatedIDPrime(SimulatedIDPrime.Model.MD930)
        assertThrows(CardError.Protocol::class.java) { mpass(older) }
        for (token in listOf(signaturePin, off, revoked, older)) {
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
    }
}
