package md.moldsign.core

import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import kotlin.experimental.xor
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class EPass2003Test {
    private val vectors = MiniJson.parse(SpecFiles.read("spec/vectors/epass2003.json"))
    private val info = vectors.hex("digestInfo")
    private val pin get() = vectors.str("syntheticPIN").toCharArray()
    private val der get() = SimulatedEPass2003.certificate
    private val issuer = SimulatedEPass2003.issuer
    private val pair = listOf(SimulatedEPass2003.first, SimulatedEPass2003.second)
    private val expected = Sha.sha1(der).toHex()

    private fun local(token: SimulatedEPass2003): LocalReaderTransport = object : LocalReaderTransport {
        override val readerName get() = token.readerName
        override val readerId = "fictional-local-token"
        override val generation = 1L
        override fun answerToReset() = token.answerToReset()
        override fun transmit(apdu: ByteArray) = token.transmit(apdu)
        override fun powerCycle() = token.powerCycle()
        override fun requirePowerOffOnClose() = token.requirePowerOffOnClose()
        override fun close() = token.close()
    }

    @Test fun userPinLimitReportsOnlyThePublicMaximumAndConsumesTheSession() {
        for (cipher in EPass2003Cipher.entries) for (maximum in listOf(1, 7, 15)) for (other in listOf(0, 1, 255)) {
            val token = SimulatedEPass2003(cipher = cipher).apply { files[0x9F00] = bytesOf(maximum, other) }
            val card = EPass2003Card(local(token), issuer)
            val before = token.calls
            val status = card.readUserPINLimit(token.readerName, der)
            assertEquals(TokenPinRetries(maximum = maximum), status)
            assertEquals(TokenPinCounterMeaning.UNKNOWN, status.meaning)
            assertNull(status.value)
            assertFalse(status.hasExactRemaining)
            assertFalse(TokenPinChangeCapability().isAvailable)
            assertTrue(token.closed)
            assertEquals(listOf("0CA40000", "0CB00000"), token.commandHeaders.drop(before))
            val calls = token.calls
            assertThrows(CardError.CardChanged::class.java) { card.readUserPINLimit(token.readerName, der) }
            assertThrows(CardError.Protocol::class.java) { card.sign(info, der, pin) }
            assertEquals(calls, token.calls)
            assertEquals(0, token.pinAttempts)
            assertEquals(0, token.signatures)
            assertEquals(0, token.powerCycles)
            assertFalse(token.confirmPowerOff)
        }
    }

    @Test fun userPinLimitRejectsAnyMismatchedTargetBeforeReadingMetadata() {
        for (mismatch in listOf("reader", "empty-reader", "remote", "certificate", "changed-atr", "disabled")) {
            val token = SimulatedEPass2003().apply { files[0x9F00] = bytesOf(7, 1) }
            val transport: ApduTransport = if (mismatch == "remote") token else local(token)
            val card = EPass2003Card(transport, issuer)
            if (mismatch == "changed-atr") token.atr = token.atr.changed(12)
            val before = token.calls
            val action = {
                card.readUserPINLimit(when (mismatch) { "reader" -> "other"; "empty-reader" -> ""; else -> token.readerName },
                    if (mismatch == "certificate") byteArrayOf() else der, enabled = { mismatch != "disabled" })
            }
            if (mismatch == "disabled") assertThrows(UnsupportedTokenException::class.java) { action() }
            else assertThrows(CardError.CardChanged::class.java) { action() }
            assertEquals(before, token.calls)
            assertTrue(token.closed)
            assertEquals(0, token.pinAttempts)
            assertEquals(0, token.signatures)
        }
    }

    @Test fun userPinLimitFailsClosedForMissingMalformedOrUnauthenticatedMetadata() {
        val metadataFiles = listOf(null, bytesOf(5), bytesOf(0, 9), bytesOf(16, 9), bytesOf(255, 9), bytesOf(5, 9, 0))
        for (file in metadataFiles) {
            val token = SimulatedEPass2003().apply {
                if (file == null) files.remove(0x9F00) else files[0x9F00] = file
            }
            val card = EPass2003Card(local(token), issuer)
            assertThrows(CardError::class.java) { card.readUserPINLimit(token.readerName, der) }
            assertTrue(token.closed)
            assertEquals(0, token.pinAttempts)
            assertEquals(0, token.powerCycles)
        }
        val token = SimulatedEPass2003().apply { files[0x9F00] = bytesOf(7, 1) }
        val card = EPass2003Card(local(token), issuer)
        token.tamperMacOn = "0CB00000"
        assertThrows(CardError.SmOutOfSync::class.java) { card.readUserPINLimit(token.readerName, der) }
        assertTrue(token.closed)
        assertEquals(0, token.pinAttempts)
        assertEquals(0, token.signatures)
    }

    @Test fun userPinLimitStopsOnRevocationOrCancellationWithoutContinuingTheSession() {
        for (stage in listOf("disabled-after-read", "cancelled-before-read", "cancelled-after-read")) {
            val token = SimulatedEPass2003().apply { files[0x9F00] = bytesOf(7, 1) }
            val card = EPass2003Card(local(token), issuer)
            val before = token.calls
            var checks = 0
            try {
                if (stage == "cancelled-before-read") Thread.currentThread().interrupt()
                val action = {
                    card.readUserPINLimit(token.readerName, der) {
                        checks++
                        if (stage == "cancelled-after-read" && checks == 2) Thread.currentThread().interrupt()
                        stage != "disabled-after-read" || checks < 2
                    }
                }
                if (stage == "disabled-after-read") assertThrows(UnsupportedTokenException::class.java) { action() }
                else assertThrows(CardError.Cancelled::class.java) { action() }
            } finally { Thread.interrupted() }
            assertEquals(if (stage == "cancelled-before-read") before else before + 2, token.calls)
            assertTrue(token.closed)
            assertEquals(0, token.pinAttempts)
            assertEquals(0, token.signatures)
            assertEquals(0, token.powerCycles)
        }
    }

    @Test fun sharedSecureMessagingVectors() {
        for (cipher in EPass2003Cipher.entries) checkWireVectors(cipher)
    }

    private fun checkWireVectors(cipher: EPass2003Cipher) {
        val vectors = MiniJson.parse(SpecFiles.read("spec/vectors/" +
            (if (cipher == EPass2003Cipher.AES128) "epass2003" else "epass2003-tdea") + ".json"))
        val host = vectors.hex("host")
        val response = vectors.hex("initializeResponse")
        assertThrows(CardError.SmOutOfSync::class.java) { EPass2003Channel.handshake(host, response.changed(21), cipher) }
        val setup = EPass2003Channel.handshake(host, response, cipher)
        assertArrayEquals(vectors.hex("authenticate"), setup.command)
        val counter = setup.command.takeLast(8).toByteArray() + ByteArray(cipher.blockSize - 8)
        fun check(name: String, header: String, input: ByteArray, le: Int?, output: ByteArray) {
            counter[counter.lastIndex]++
            val pair = vectors.obj(name)
            val command = EPass2003Channel.wrap(header.decodeHex(), input, le, setup.key, counter, cipher)
            assertArrayEquals(pair.hex("command"), command)
            val reply = pair.hex("reply")
            fun unwrap(bytes: ByteArray) = EPass2003Channel.unwrap(bytes, setup.key, counter, cipher)
            assertArrayEquals(output, unwrap(reply))
            for (i in listOf(0, reply.size - 14, reply.size - 3, reply.lastIndex)) {
                assertThrows(CardError.SmOutOfSync::class.java) { unwrap(reply.changed(i)) }
            }
            assertThrows(CardError.SmOutOfSync::class.java) { unwrap("63C2".decodeHex()) }
        }
        val empty = ByteArray(0)
        val challenge = "0011223344556677".decodeHex()
        check("select", "0CA40000", "2003".decodeHex(), 0, SimulatedEPass2003.DF.decodeHex())
        check("challenge", "0C840000", empty, 8, challenge)
        val login = pin
        check("external", "0C820181", EPass2003Crypto.answer(challenge, login), null, empty)
        assertTrue(login.all { it == '\u0000' })
        check("mse", "0C2241B8", "8001848102A020".decodeHex(), null, empty)
        check("pso", "0C2A8086", EPass2003Card.signatureBlock(info), 0, ByteArray(256) { it.toByte() })
        check("pinChange", "8CE50401", bytesOf(0x77) + EPass2003Crypto.pinHash("12345678".toCharArray()), null, empty)
    }

    @Test fun tdeaReadsPublicMetadataSignsOnceAndDoesNotRetryFailures() {
        val discovery = SimulatedEPass2003(cipher = EPass2003Cipher.TDEA)
        assertEquals(1, service(discovery).certificates(discovery.readerName).size)
        assertEquals(0, discovery.pinAttempts)
        for (failure in listOf("none", "wrong", "lost", "mac")) {
            val token = SimulatedEPass2003(cipher = EPass2003Cipher.TDEA).apply {
                losePinResponse = failure == "lost"
                if (failure == "mac") tamperMacOn = "0C820181"
            }
            EPass2003Card(token, issuer).use { card ->
                if (failure == "none") {
                    val signature = card.sign(info, der, pin)
                    assertTrue(PhoneSignerDigestPolicy.verify(signature, info, der))
                } else assertThrows(CardError::class.java) {
                    card.sign(info, der, if (failure == "wrong") "wrong".toCharArray() else pin)
                }
                assertThrows(CardError::class.java) { card.sign(info, der, pin) }
            }
            assertEquals(1, token.pinAttempts)
            assertEquals(if (failure == "none") 1 else 0, token.signatures)
            assertEquals(0, token.powerCycles)
        }
    }

    @Test fun largeReadsAndSignatureUseConsistentApduLengths() {
        for (cipher in EPass2003Cipher.entries) {
            val key = ByteArray(16) { (it + 1).toByte() }
            val counter = ByteArray(cipher.blockSize)
            for (le in listOf(255, 256, 0x738)) {
                val command = EPass2003Channel.wrap("0CB00000".decodeHex(), byteArrayOf(), le, key, counter, cipher)
                if (le == 255) {
                    assertEquals(19, command.size)
                    assertArrayEquals("0CB000000D9701FF".decodeHex(), command.copyOf(8))
                    assertEquals(255.toByte(), command.last())
                } else {
                    assertEquals(23, command.size)
                    assertArrayEquals("0CB0000000000E9702".decodeHex(), command.copyOf(9))
                    assertArrayEquals(byteArrayOf((le ushr 8).toByte(), le.toByte()), command.copyOfRange(9, 11))
                    assertArrayEquals(command.copyOfRange(9, 11), command.takeLast(2).toByteArray())
                }
            }
            val signature = EPass2003Channel.wrap("0C2A8086".decodeHex(), ByteArray(256), 0, key, counter, cipher)
            assertEquals(0.toByte(), signature[4])
            val length = (signature[5].toInt() and 255) * 256 + (signature[6].toInt() and 255)
            assertEquals(7 + length + 2, signature.size)
            assertArrayEquals(byteArrayOf(0, 0), signature.takeLast(2).toByteArray())
        }
    }

    @Test fun companyKeepsTheIssuedOrganizationAndShortensOnlyDisplay() {
        val summary = CertificateSummary.parse(der).copy(organization = "EXEMPLU 1234567890123")
        assertEquals("EXEMPLU 1234567890123", summary.organization)
        assertEquals("EXEMPLU", summary.organizationName)
        assertTrue(summary.signingHolder.endsWith(" · EXEMPLU"))
        assertEquals("Example 1234", summary.copy(organization = "Example 1234").organizationName)
    }

    @Test fun profilesMustMatchTheExactAtrBeforeTheHandshake() {
        for (cipher in EPass2003Cipher.entries) {
            val token = SimulatedEPass2003(cipher = cipher)
            token.atr = if (cipher == EPass2003Cipher.AES128) EPass2003Card.TDEA_ATR else EPass2003Card.ATR
            assertThrows(CardError::class.java) { EPass2003Card(token, issuer) }
            assertEquals(1, token.calls)
            assertEquals(0, token.pinAttempts)
        }
    }

    @Test fun invalidDirectoryFailsBeforeAnyFileRead() {
        val table = SimulatedEPass2003().files.getValue(0x6F01)
        val duplicate = table.copyOf().also { table.copyInto(it, 90, 0, 30) }
        val otherContainer = duplicate.copyOf().also { it[90] = 0xE0.toByte(); it[109] = '2'.code.toByte() }
        val oversized = table.copyOf().also { it.fill(-1, 26, 30) }
        for (invalid in listOf(duplicate, otherContainer, oversized, table.changed(12), table.copyOf(1499))) {
            assertThrows(CardError.Protocol::class.java) {
                EPass2003Objects.load(invalid) { _, _ -> error("Unsafe directory caused an object read") }
            }
        }
    }

    @Test fun rejectsMismatchedKeysAndMalformedAttributesBeforeLogin() {
        // Change attribute length, class, CKA_ID, modulus, CKA_SIGN, always-authenticate and handle in turn.
        for (index in listOf(4, 8, 32, 60, 324, 333, 342)) {
            val token = SimulatedEPass2003()
            val privateFile = token.files.getValue(0x24A0)
            token.files[0x24A0] = privateFile.changed(index)
            assertThrows(CardError.Protocol::class.java) { EPass2003Card(token, issuer) }
            assertEquals(0, token.pinAttempts)
        }
        val files = SimulatedEPass2003().files
        assertThrows(CardError.Protocol::class.java) {
            EPass2003Objects.load(files.getValue(0x6F01)) { fid, size -> files.getValue(fid).copyOf(size - 1) }
        }
    }

    @Test fun guardChecksRunBeforeThePinChallengeAndConsumeTheSession() {
        fun refuse(digestInfo: ByteArray = info, certificate: ByteArray = der, login: CharArray = pin) {
            val token = SimulatedEPass2003()
            EPass2003Card(token, issuer).use { card ->
                val before = token.calls
                val error = assertThrows(CardError::class.java) { card.sign(digestInfo, certificate, login) }
                if (!der.contentEquals(certificate)) assertTrue(error is CardError.CardChanged)
                assertThrows(CardError.Protocol::class.java) { card.sign(info, der, pin) }
                assertEquals(before, token.calls)
            }
            assertEquals(0, token.pinAttempts)
        }
        refuse(certificate = der.changed(der.lastIndex))
        for (input in listOf(ByteArray(256), ByteArray(51), info.changed(14), info + byteArrayOf(0))) refuse(input)
        for (invalid in listOf("", "abc", "x".repeat(17), "12\n34", "testé")) refuse(login = invalid.toCharArray())
    }

    @Test fun externalAuthenticationRejectsInvalidInputAndConsumesThePin() {
        for ((size, login) in listOf(7 to pin, 8 to CharArray(3) { 'x' })) {
            assertThrows(CardError.Protocol::class.java) { EPass2003Crypto.answer(ByteArray(size), login) }
            assertTrue(login.all { it == '\u0000' })
        }
        for ((block, key) in listOf(8 to 16, 8 to 23, 8 to 25, 16 to 24)) {
            assertThrows(IllegalArgumentException::class.java) {
                encryptEPass2003Challenge(ByteArray(block), ByteArray(key))
            }
        }
    }

    private fun service(token: ApduTransport, enabled: () -> Boolean = { true },
                        tsa: TrustServices = OfflineValidatorTest.FakeTsa()) =
        CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            pades = PadesCmsSigner(tsa), xades = XadesDocumentSigner(tsa), nativeTokens = enabled, experimentalTokens = { true }
        ).apply { openEPass2003 = { EPass2003Card(it, issuer) } }

    @Test fun aBatchKeepsItsOwnPinWhenEachEPassSessionErasesItsCopy() {
        val names = listOf("one", "two")
        var prompts = 0
        val copies = mutableListOf<CharArray>()
        BatchConsent(Consent { prompts++; ConsentResult.Pin(pin) }, names).use { batch ->
            for (name in names) {
                val token = SimulatedEPass2003()
                val consent = Consent { request ->
                    val answer = batch.obtain(request) as ConsentResult.Pin
                    copies += answer.pin
                    answer
                }
                service(token).signDigestInfo(info, name, consent, reader = token.readerName, expectedCertificateSha1 = expected)
                assertEquals(1, token.pinAttempts)
                assertEquals(1, token.signatures)
                assertTrue(copies.last().all { it == '\u0000' })
            }
        }
        assertEquals(1, prompts)
        assertTrue(copies[0] !== copies[1])
    }

    @Test fun bothCredentialsSignWithTheSelectedHandleDespiteReorderedFiles() {
        // Same subject, different certificates and RSA keys. The cert suffix deliberately
        // disagrees with the key suffix so matching by order cannot accidentally succeed.
        fun present(mapped: Boolean) = SimulatedEPass2003(pair, includeMap = mapped).apply {
            val a = files.getValue(0x24C0)
            files[0x24C0] = files.getValue(0x24C1)
            files[0x24C1] = a
        }
        val discovery = present(true)
        val summaries = service(discovery).certificates(discovery.readerName)
        assertEquals(pair.map { Sha.sha1(it.certificate).toHex() }.sorted(), summaries.map { it.sha1Hex }.sorted())
        assertTrue(summaries.all { it.isEPass2003 })
        assertEquals(0, discovery.pinAttempts)
        assertTrue(discovery.closed)
        for ((index, credential) in pair.withIndex()) {
            val token = present(mapped = index == 1)
            val selection = summaries.single { credential.certificate.contentEquals(it.der) }
            val message = "Selected credential".toByteArray()
            val result = service(token).signDigestInfo(DigestInfo.sha256(message), "test", Consent {
                selection.requireSameCard(it.certificate)
                ConsentResult.Pin(pin)
            }, reader = token.readerName, expectedCertificateSha1 = selection.sha1Hex.lowercase())
            assertArrayEquals(credential.certificate, result.certificateDer)
            assertTrue(java.security.Signature.getInstance("SHA256withRSA").run {
                initVerify(credential.publicKey)
                update(message)
                verify(result.signature)
            })
            assertEquals(if (index == 0) 0xA020 else 0xA040, token.selectedHandle)
            assertEquals(1, token.pinAttempts)
            assertEquals(1, token.signatures)
        }
    }

    @Test fun expiredCredentialIsNeitherOfferedNorASigningFallback() {
        val expired = SimulatedEPass2003.expired
        val current = SimulatedEPass2003.second
        fun present() = SimulatedEPass2003(listOf(expired, current), includeMap = true)
        val discovery = present()
        val summary = service(discovery).certificates(discovery.readerName).single()
        assertArrayEquals(current.certificate, summary.der)
        assertEquals(0, discovery.pinAttempts)
        val token = present()
        val result = service(token).signDigestInfo(info, "test", Consent { ConsentResult.Pin(pin) },
            reader = token.readerName, expectedCertificateSha1 = summary.sha1Hex)
        assertArrayEquals(current.certificate, result.certificateDer)
        assertEquals(0xA040, token.selectedHandle)
        val refused = present()
        assertThrows(CardError.CardChanged::class.java) {
            service(refused).signDigestInfo(info, "test", Consent { error("Unexpected PIN request") },
                reader = refused.readerName, expectedCertificateSha1 = Sha.sha1(expired.certificate).toHex())
        }
        assertEquals(0, refused.pinAttempts)
        val allExpired = SimulatedEPass2003(listOf(expired))
        assertThrows(CardError.Protocol::class.java) { service(allExpired).certificates(allExpired.readerName) }
        assertEquals(0, allExpired.pinAttempts)
    }

    @Test fun ambiguousOrStaleSelectionsNeverReachLogin() {
        val singular = SimulatedEPass2003(pair)
        assertThrows(CardError.Protocol::class.java) { service(singular).certificate(singular.readerName) }
        assertEquals(0, singular.pinAttempts)
        for (selector in listOf(null, "", Sha.sha1(der.changed(0)).toHex())) {
            val token = SimulatedEPass2003(pair)
            assertThrows(CardError::class.java) {
                service(token).signDigestInfo(info, "test", Consent { error("Unexpected PIN request") },
                    reader = token.readerName, expectedCertificateSha1 = selector)
            }
            assertEquals(0, token.pinAttempts)
            assertFalse(token.confirmPowerOff)
        }
        val token = SimulatedEPass2003(pair)
        EPass2003Card(token, issuer).use { card ->
            assertThrows(CardError.Protocol::class.java) { card.certificate }
            val stale = card.certificates.last()
            stale[0] = stale[0] xor 1
            assertThrows(CardError.CardChanged::class.java) { card.sign(info, stale, pin) }
        }
        assertEquals(0, token.pinAttempts)
    }

    @Test fun ineligibleNeighborNeverHidesTheUsableCredential() {
        for (flag in listOf(324, 333)) { // CKA_SIGN off or CKA_ALWAYS_AUTHENTICATE on
            val token = SimulatedEPass2003(pair, includeMap = true)
            token.files[0x24A0] = token.files.getValue(0x24A0).changed(flag)
            val available = service(token).certificates(token.readerName)
            assertArrayEquals(pair.last().certificate, available.single().der)
            assertEquals(0, token.pinAttempts)
        }
    }

    @Test fun renewalWithTheSamePublicKeyStillUsesTheChosenCertificateAndHandle() {
        val renewed = SimulatedEPass2003.Credential(4, reuseKeyOf = pair.first())
        val token = SimulatedEPass2003(listOf(pair.first(), renewed), includeMap = true)
        val result = service(token).signDigestInfo(info, "test", Consent {
            assertArrayEquals(renewed.certificate, it.certificate.der)
            ConsentResult.Pin(pin)
        }, reader = token.readerName, expectedCertificateSha1 = Sha.sha1(renewed.certificate).toHex())
        assertArrayEquals(renewed.certificate, result.certificateDer)
        assertEquals(0xA040, token.selectedHandle)
    }

    @Test fun inconsistentMappingAndDuplicateCertificatesFailBeforeLogin() {
        fun refuse(token: SimulatedEPass2003) {
            assertThrows(CardError.Protocol::class.java) { service(token).certificates(token.readerName) }
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
        refuse(SimulatedEPass2003(listOf(pair.first(), pair.first())))
        // Duplicate the private handle, then separately cross the two map records.
        refuse(SimulatedEPass2003(pair).apply {
            val privateKey = files.getValue(0x24A1)
            privateKey[privateKey.size - 4] = 0x20
        })
        refuse(SimulatedEPass2003(pair, includeMap = true).apply {
            val map = files.getValue(0x2420)
            map[36] = 0x20
            map[60] = 0
        })
        // After two entries, reject nonzero padding in the empty record, a later record or a partial tail.
        for (offset in listOf(88, 104, 1023)) {
            refuse(SimulatedEPass2003(pair, includeMap = true).apply {
                files.getValue(0x2420)[offset] = 1
            })
        }
    }

    @Test fun unsupportedReadersAndDisabledTokensGetNoCommands() {
        val token = SimulatedEPass2003()
        assertTrue(EPass2003Card.matches(token.answerToReset()))
        assertFalse(EPass2003Card.matches(null))
        assertFalse(EPass2003Card.matches(token.answerToReset().changed(12)))
        assertThrows(UnsupportedTokenException::class.java) { service(token, { false }).certificate(token.readerName) }
        assertTrue(token.closed)
        assertEquals(0, token.calls)

        val short = SimulatedEPass2003()
        val reader = object : ApduTransport by short { override fun supportsExtendedApdus() = false }
        assertThrows(UnsupportedTokenException::class.java) { service(reader).certificate(reader.readerName) }
        assertTrue(short.closed)
        assertEquals(0, short.calls)
    }

    @Test fun productionTrustRejectsTheSyntheticCertificateWithoutLogin() {
        val token = SimulatedEPass2003()
        val app = CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            experimentalTokens = { true })
        assertThrows(CardError.Protocol::class.java) { app.certificate(token.readerName) }
        assertTrue(token.closed)
        assertEquals(0, token.pinAttempts)
    }

    @Test fun discoveryReadsTheWholeCertificateWithoutLoginAndBindsBothTypeAndDer() {
        val token = SimulatedEPass2003()
        val summary = service(token).certificate(token.readerName)
        assertTrue(summary.isEPass2003)
        assertFalse(token.confirmPowerOff)
        assertArrayEquals(der, summary.der)
        assertEquals(expected, summary.sha1Hex)
        assertEquals(listOf(0, 0, 0x738, 0, 0), token.readOffsets)
        assertEquals(0, token.pinAttempts)
        assertTrue(token.closed)
        summary.requireSameCard(summary.copy(der = der))
        for (other in listOf(summary.copy(der = null), summary.copy(der = der.changed(0)), summary.copy(isEPass2003 = false))) {
            assertThrows(CardError.CardChanged::class.java) { summary.requireSameCard(other) }
        }
    }

    @Test fun signingRequiresSelectionAndValidInputBeforeConsent() {
        fun refusal(reader: String? = "reader", identity: String? = expected, digestInfo: ByteArray = info) {
            val token = SimulatedEPass2003()
            val consent = Consent { error("Unexpected PIN request") }
            assertThrows(CardError::class.java) {
                service(token).signDigestInfo(digestInfo, "test", consent, reader = reader, expectedCertificateSha1 = identity)
            }
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
        refusal(reader = null)
        refusal(identity = null)
        refusal(identity = Sha.sha1(der.changed(0)).toHex())
        refusal(digestInfo = ByteArray(256))
    }

    @Test fun changingSettingsWhileAwaitingConsentStopsBeforeLogin() {
        val token = SimulatedEPass2003()
        var enabled = true
        val app = service(token, { enabled })
        val login = pin
        assertThrows(UnsupportedTokenException::class.java) {
            app.signDigestInfo(info, "test", Consent { enabled = false; ConsentResult.Pin(login) },
                reader = token.readerName, expectedCertificateSha1 = expected)
        }
        assertEquals(0, token.pinAttempts)
        assertTrue(login.all { it == '\u0000' })
        assertTrue(token.closed)
    }

    @Test fun signsAndValidatesOnePdfWithTheTokenDisconnectedBeforeTimestamping() {
        for (cipher in EPass2003Cipher.entries) {
        val token = SimulatedEPass2003(cipher = cipher)
        var timestamps = 0
        val app = service(token, tsa = OfflineValidatorTest.FakeTsa { imprint ->
            assertTrue(token.closed)
            timestamps++
            imprint
        })
        val pdf = TestDocuments.samplePdf()
        val login = pin
        val result = app.signPdf(Document("test.pdf", pdf), Consent {
            assertTrue(it.certificate.isEPass2003)
            assertArrayEquals(der, it.certificate.der)
            ConsentResult.Pin(login)
        }, reader = token.readerName, expectedCertificateSha1 = expected)
        assertTrue(login.all { it == '\u0000' })
        assertEquals(1, token.pinAttempts)
        assertEquals(1, token.signatures)
        assertEquals(1, timestamps)
        assertArrayEquals(pdf, result.output.copyOf(pdf.size))
        val report = OfflineValidator().verifyPdf(result.output).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertEquals(1, PdfSignatureInspection.inspect(result.output).size)
        assertEquals(false, report.chainOk)
        assertEquals("PAdES-B-T", report.level)
        assertFalse(OfflineValidator().verifyPdf(result.output.changed(10)).single().integrityOk)
        }
    }

    @Test fun powerOffFailureStopsTimestampingAndPreservesEarlierLoginErrors() {
        for (failure in listOf(null, CardError.WrongPin::class.java, CardError.TokenPinOutcomeUnknown::class.java)) {
            val token = SimulatedEPass2003()
            token.losePinResponse = failure == CardError.TokenPinOutcomeUnknown::class.java
            val login = if (failure == CardError.WrongPin::class.java) "Incorrect".toCharArray() else pin
            token.failPowerOff = true
            val app = service(token, tsa = OfflineValidatorTest.FakeTsa { error("Timestamp after failed power-off") })
            val result = assertThrows(CardError::class.java) {
                app.signPdf(Document("test.pdf", TestDocuments.samplePdf()), Consent { ConsentResult.Pin(login) },
                    reader = token.readerName, expectedCertificateSha1 = expected)
            }
            assertEquals(failure ?: CardError.CardNotResponding::class.java, result.javaClass)
            assertTrue(token.confirmPowerOff)
            assertTrue(login.all { it == '\u0000' })
            assertEquals(1, token.pinAttempts)
            assertEquals(if (failure == null) 1 else 0, token.signatures)
            assertTrue(token.closed)
            if (failure != null) assertTrue(result.suppressed.single() is CardError.CardNotResponding)
        }
    }

    @Test fun powerOffMustBeAvailableBeforeLogin() {
        val token = SimulatedEPass2003()
        val incapable = object : ApduTransport by token {
            override fun requirePowerOffOnClose() { throw CardError.CardNotResponding() }
        }
        assertThrows(CardError.CardNotResponding::class.java) {
            service(incapable).signDigestInfo(info, "test", Consent { ConsentResult.Pin(pin) },
                reader = token.readerName, expectedCertificateSha1 = expected)
        }
        assertEquals(0, token.pinAttempts)
        assertTrue(token.closed)
    }

    @Test fun portalXmlSignatureValidatesWithTheRequestedDigest() {
        for (cipher in EPass2003Cipher.entries) {
        val token = SimulatedEPass2003(cipher = cipher)
        val xml = Document("test.xml", "<sample/>".toByteArray())
        val result = service(token).signXades(listOf(xml), XadesLevel.BES, XadesPackaging.Detached,
            Consent { ConsentResult.Pin(pin) }, reader = token.readerName,
            expectedCertificateSha1 = expected, digest = XadesDigest.SHA1)
        val report = OfflineValidator().verifyXades(result.output, listOf(xml)).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertEquals("XAdES-BES", report.level)
        assertEquals(1, token.signatures)
        assertTrue(token.closed)
        }
    }

    @Test fun rawRsaSignatureMatchesTheOriginalMessageForBothDigestFormats() {
        val message = "Synthetic test document".toByteArray()
        val sha1Info = "3021300906052B0E03021A05000414".decodeHex() + Sha.sha1(message)
        for ((algorithm, input) in mapOf("SHA1withRSA" to sha1Info, "SHA256withRSA" to DigestInfo.sha256(message))) {
            val token = SimulatedEPass2003()
            EPass2003Card(token, issuer).use { card ->
                val signature = card.sign(input, der, pin)
                assertTrue(java.security.Signature.getInstance(algorithm).run {
                    initVerify(SimulatedEPass2003.publicKey)
                    update(message)
                    verify(signature)
                })
                assertThrows(CardError.Protocol::class.java) { card.sign(input, der, pin) }
            }
            assertEquals(1, token.pinAttempts)
            assertEquals(1, token.signatures)
        }
    }

    @Test fun oneAttemptOnlyOnRejectionBlockedPinLostResponseBadMacOrInvalidSignature() {
        fun failure(token: SimulatedEPass2003, login: CharArray = pin, attempts: Int = 1, signs: Int = 0): CardError {
            val error = assertThrows(CardError::class.java) {
                service(token).signDigestInfo(info, "test", Consent { ConsentResult.Pin(login) },
                    reader = token.readerName, expectedCertificateSha1 = expected)
            }
            assertEquals(attempts, token.pinAttempts)
            assertEquals(signs, token.signatures)
            assertEquals(0, token.powerCycles)
            assertTrue(token.closed)
            if (attempts > 0) assertTrue(login.all { it == '\u0000' })
            return error
        }
        val wrong = failure(SimulatedEPass2003(), "Incorrect".toCharArray())
        assertEquals(2, (wrong as CardError.WrongPin).remaining)
        // The real token names no count (31 December 2026).
        val uncounted = failure(SimulatedEPass2003().apply { pinStatus = 0x6300 })
        assertNull((uncounted as CardError.WrongPin).remaining)
        assertEquals("card.wrong-pin.unknown", md.moldsign.core.DiagnosticLog.codeFor(uncounted))
        assertTrue(failure(SimulatedEPass2003().apply { pinStatus = 0x6A80 }) is CardError.TokenPinOutcomeUnknown)
        assertTrue(failure(SimulatedEPass2003().apply { pinStatus = 0x6983 }) is CardError.PinBlocked)
        val lost = failure(SimulatedEPass2003().apply { losePinResponse = true })
        assertTrue(lost is CardError.TokenPinOutcomeUnknown)
        val forgedRejection = SimulatedEPass2003().apply { pinStatus = 0x63C2; tamperMacOn = "0C820181" }
        assertTrue(failure(forgedRejection) is CardError.TokenPinOutcomeUnknown)
        assertTrue(failure(SimulatedEPass2003().apply { tamperMacOn = "0CA40000" }, attempts = 0) is CardError.SmOutOfSync)
        assertTrue(failure(SimulatedEPass2003().apply { incorrectSignature = true }, signs = 1) is CardError.Protocol)
    }

    private fun ByteArray.changed(i: Int) = copyOf().also { it[i] = it[i] xor 1 }
}
