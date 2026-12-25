package md.moldsign.core

import kotlin.experimental.xor
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class EPass2003Test {
    private val vectors = MiniJson.parse(SpecFiles.read("spec/vectors/epass2003.json"))
    private val info = vectors.hex("digestInfo")
    private val pin get() = vectors.str("syntheticPIN").toCharArray()
    private val der get() = SimulatedEPass2003.certificate
    private val expected = Sha.sha1(der).toHex()

    @Test fun sharedSecureMessagingVectors() {
        val host = vectors.hex("host")
        val response = vectors.hex("initializeResponse")
        assertThrows(CardError.SmOutOfSync::class.java) { EPass2003Channel.handshake(host, response.changed(21)) }
        val setup = EPass2003Channel.handshake(host, response)
        assertArrayEquals(vectors.hex("authenticate"), setup.command)
        val counter = setup.command.takeLast(8).toByteArray() + ByteArray(8)
        fun check(name: String, header: String, input: ByteArray, le: Int?, output: ByteArray) {
            counter[15]++
            val pair = vectors.obj(name)
            val command = EPass2003Channel.wrap(header.decodeHex(), input, le, setup.key, counter)
            assertArrayEquals(pair.hex("command"), command)
            val reply = pair.hex("reply")
            fun unwrap(bytes: ByteArray) = EPass2003Channel.unwrap(bytes, setup.key, counter)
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
        check("external", "0C820181", EPass2003Crypto.answer(challenge, pin), null, empty)
        check("mse", "0C2241B8", "8001848102A020".decodeHex(), null, empty)
        check("pso", "0C2A8086", EPass2003Card.signatureBlock(info), 0, ByteArray(256) { it.toByte() })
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
            assertThrows(CardError.Protocol::class.java) { EPass2003Card(token, der) }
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
            EPass2003Card(token, der).use { card ->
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
        assertThrows(CardError.Protocol::class.java) { EPass2003Crypto.answer(ByteArray(7), pin) }
    }

    private fun service(token: ApduTransport, enabled: () -> Boolean = { true },
                        tsa: TrustServices = OfflineValidatorTest.FakeTsa()) =
        CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            pades = PadesCmsSigner(tsa), xades = XadesDocumentSigner(tsa), experimentalTokens = enabled
        ).apply { openEPass2003 = { EPass2003Card(it, der) } }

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
        val token = SimulatedEPass2003()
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
        assertEquals(false, report.chainOk)
        assertEquals("PAdES-B-T", report.level)
        assertFalse(OfflineValidator().verifyPdf(result.output.changed(10)).single().integrityOk)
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
        val token = SimulatedEPass2003()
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

    @Test fun rawRsaSignatureMatchesTheOriginalMessageForBothDigestFormats() {
        val message = "Synthetic test document".toByteArray()
        val sha1Info = "3021300906052B0E03021A05000414".decodeHex() + Sha.sha1(message)
        for ((algorithm, input) in mapOf("SHA1withRSA" to sha1Info, "SHA256withRSA" to DigestInfo.sha256(message))) {
            val token = SimulatedEPass2003()
            EPass2003Card(token, der).use { card ->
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
