package md.moldsign.core

import java.security.Signature
import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.core.SimulatedIDPrime.Companion.exchange
import md.moldsign.core.SimulatedIDPrime.Companion.issuer
import md.moldsign.core.SimulatedIDPrime.Companion.pin
import md.moldsign.core.SimulatedIDPrime.Companion.signing
import md.moldsign.core.SimulatedIDPrime.Model
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class IDPrimeTest {
    private val message = "Synthetic IDPrime test document".toByteArray()
    private val info = DigestInfo.sha256(message)
    private val expected = Sha.sha1(signing.certificate).toHex()

    private fun service(token: ApduTransport, enabled: () -> Boolean = { true },
                        tsa: TrustServices = OfflineValidatorTest.FakeTsa()) =
        CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            pades = PadesCmsSigner(tsa), xades = XadesDocumentSigner(tsa), nativeTokens = enabled, experimentalTokens = { true }
        ).apply { openIDPrime = { IDPrimeCard(it, issuer) } }

    @Test fun sharedVectorBindsTheDedicatedPinToTheSelectedKey() {
        val vector = MiniJson.parse(SpecFiles.read("spec/vectors/idprime.json"))
        val card = SimulatedIDPrime()
        card.atr = vector.hex("atr")
        card.files.clear()
        vector.obj("files").forEach { (fid, data) -> card.files[fid.toInt(16)] = (data as String).decodeHex() }
        var stage = 0
        val ok = bytesOf(0x90, 0)
        val transport = object : ApduTransport by card {
            override fun transmit(apdu: ByteArray): ByteArray {
                if (apdu.u8(1) == 0xA4 && apdu.u8(2) == 4) assertArrayEquals(vector.hex("select"), apdu)
                if (stage == 0 && apdu.u8(1) != 0x20) return card.transmit(apdu)
                return when (stage++) {
                    0 -> {
                        check(apdu.size == 21 && apdu.u8(3) == 0x83 && apdu.u8(4) == 16)
                        ok
                    }
                    1 -> { assertArrayEquals(vector.hex("mse"), apdu); ok }
                    2 -> { assertArrayEquals(vector.hex("hash"), apdu); apdu.copyOfRange(7, 39) + ok }
                    3 -> { assertArrayEquals(vector.hex("compute"), apdu); vector.hex("signature") + ok }
                    else -> error("Unexpected command")
                }
            }
        }
        val der = vector.hex("certificate")
        IDPrimeCard(transport, der).use {
            assertArrayEquals(der, it.certificate)
            assertTrue(it.summary(der).usesSignaturePin)
            assertArrayEquals(vector.hex("signature"), it.sign(vector.hex("digestInfo"), der, pin()))
        }
        assertEquals(4, stage)
    }

    @Test fun selectionBindsSparseSlotAndModelSpecificKeyAndPin() {
        for (model in Model.entries) {
            val discovery = SimulatedIDPrime(model, second = exchange)
            val list = service(discovery).certificates(discovery.readerName)
            assertEquals(2, list.size)
            assertTrue(list.all { it.isUsbToken && it.isIDPrime && !it.isEPass2003 })
            assertEquals(0, discovery.pinAttempts)
            assertTrue(discovery.closed)
            for (identity in listOf(signing, exchange)) {
                val token = SimulatedIDPrime(model, second = exchange)
                token.splitSignature = identity === exchange
                val selection = list.single { identity.certificate.contentEquals(it.der) }
                val signaturePin = model == Model.MD940 && identity === exchange
                assertEquals(signaturePin, selection.usesSignaturePin)
                val login = pin()
                val result = service(token).signDigestInfo(info, "test", Consent {
                    selection.requireSameCard(it.certificate)
                    assertEquals(signaturePin, it.certificate.usesSignaturePin)
                    ConsentResult.Pin(login)
                }, reader = token.readerName, expectedCertificateSha1 = selection.sha1Hex.lowercase())
                assertTrue(login.all { it.code == 0 })
                assertArrayEquals(identity.certificate, result.certificateDer)
                assertTrue(Signature.getInstance("SHA256withRSA").run {
                    initVerify(identity.publicKey)
                    update(message)
                    verify(result.signature)
                })
                assertEquals(if (signaturePin) 0x83 else 0x11, token.pinReference)
                assertEquals(if (identity === signing) model.signingKey else model.exchangeKey, token.selectedKey)
                assertEquals(if (token.splitSignature) 1 else 0, token.getResponses)
                assertEquals(1, token.pinAttempts)
                assertEquals(1, token.signatures)
                assertTrue(token.confirmPowerOff && token.closed)
            }
        }
    }

    @Test fun shortApduReaderSupportsLargeSignaturesWithGetResponse() {
        val key = SimulatedIDPrime.Credential(4, bits = 3072)
        val unsupported = SimulatedIDPrime(Model.MD930, first = key)
        assertThrows(CardError.Protocol::class.java) { service(unsupported).certificate(unsupported.readerName) }
        assertEquals(0, unsupported.pinAttempts)
        for (model in listOf(Model.MD930_PLUS, Model.MD940)) {
            val token = SimulatedIDPrime(model, first = key).apply { alternateFci = true }
            val shortReader = object : ApduTransport by token {
                override fun supportsExtendedApdus() = false
            }
            val result = service(shortReader).signDigestInfo(info, "test", Consent { ConsentResult.Pin(pin()) },
                reader = token.readerName, expectedCertificateSha1 = Sha.sha1(key.certificate).toHex())
            assertTrue(Signature.getInstance("SHA256withRSA").run {
                initVerify(key.publicKey)
                update(message)
                verify(result.signature)
            })
            assertEquals(1, token.getResponses)
            assertEquals(1, token.pinAttempts)
            assertEquals(1, token.signatures)
        }
    }

    @Test fun contactCardReturnsSelectAndHashDataOnlyViaGetResponse() {
        val token = SimulatedIDPrime(Model.MD930)
        var pending: ByteArray? = null
        var selections = 0
        var hashes = 0
        val reader = object : ApduTransport by token {
            override fun transmit(apdu: ByteArray): ByteArray {
                pending?.let {
                    check(apdu.contentEquals(bytesOf(0, 0xC0, 0, 0, it.size - 2)))
                    pending = null
                    return it
                }
                val result = token.transmit(apdu)
                when {
                    apdu.u8(1) == 0xA4 && apdu.u8(2) != 4 -> selections++
                    apdu.u8(1) == 0x2A && apdu.u8(2) == 0x90 -> hashes++
                    else -> return result
                }
                pending = result
                return bytesOf(0x61, result.size - 2)
            }
        }
        service(reader).signDigestInfo(info, "test", Consent { ConsentResult.Pin(pin()) },
            reader = token.readerName, expectedCertificateSha1 = expected)
        assertTrue(selections > 0 && pending == null)
        assertEquals(1, hashes)
        assertEquals(1, token.pinAttempts)
        assertEquals(1, token.signatures)
    }

    @Test fun staleOrAmbiguousSelectionAndInvalidDigestsFailBeforeConsent() {
        val singular = SimulatedIDPrime(second = exchange)
        assertThrows(CardError.Protocol::class.java) { service(singular).certificate(singular.readerName) }
        assertEquals(0, singular.pinAttempts)
        fun refuse(reader: String? = "reader", identity: String? = expected, input: ByteArray = info) {
            val token = SimulatedIDPrime(second = exchange)
            assertThrows(CardError::class.java) {
                service(token).signDigestInfo(input, "test", Consent { error("Unexpected PIN request") },
                    reader = reader, expectedCertificateSha1 = identity)
            }
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
        refuse(reader = null)
        refuse(identity = null)
        refuse(identity = Sha.sha1(message).toHex())
        refuse(input = "3021300906052B0E03021A05000414".decodeHex() + Sha.sha1(message))
        refuse(input = ByteArray(51))
        refuse(input = info + bytesOf(0))
    }

    @Test fun issuerValidityAndExactCredentialAreCheckedBeforeVerify() {
        val untrusted = SimulatedIDPrime()
        assertThrows(CardError::class.java) { IDPrimeCard(untrusted).use { it.certificates } }
        assertEquals(0, untrusted.pinAttempts)
        val encryptionOnly = SimulatedIDPrime(first = SimulatedIDPrime.Credential(5, signingUsage = false))
        assertThrows(CardError::class.java) { service(encryptionOnly).certificates(encryptionOnly.readerName) }
        assertEquals(0, encryptionOnly.pinAttempts)
        val mixed = SimulatedIDPrime(first = SimulatedIDPrime.expired, second = exchange)
        val active = service(mixed).certificates(mixed.readerName).single()
        assertArrayEquals(exchange.certificate, active.der)
        assertTrue(active.usesSignaturePin)
        assertEquals(0, mixed.pinAttempts)
        for (other in listOf(active.copy(isIDPrime = false), active.copy(usesSignaturePin = false),
            active.copy(der = signing.certificate), active.copy(der = null))) {
            assertThrows(CardError.CardChanged::class.java) { active.requireSameCard(other) }
        }
    }

    @Test fun refusesChangesDuringConsentBeforeAnyVerify() {
        fun reject(change: (SimulatedIDPrime) -> Unit) {
            val token = SimulatedIDPrime()
            val login = pin()
            assertThrows(CardError::class.java) {
                service(token).signDigestInfo(info, "test", Consent {
                    change(token)
                    ConsentResult.Pin(login)
                }, reader = token.readerName, expectedCertificateSha1 = expected)
            }
            assertTrue(login.all { it.code == 0 })
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
        reject { it.atr[15] = 0x01 } // same masked model but a different device
        reject { it.replaceFirstFile(exchange.certificate) }
        reject { it.files.getValue(0x0204)[4] = 0x31 } // replaced container with the same key mapping
        reject { it.files.getValue(0x0005)[1] = 0x12 }
        reject { it.files.getValue(0x0005)[7] = 3 }
    }

    @Test fun malformedOrAmbiguousDirectoryNeverEnablesLogin() {
        fun reject(modify: SimulatedIDPrime.() -> Unit) {
            val token = SimulatedIDPrime().apply(modify)
            assertThrows(CardError::class.java) { service(token).certificates(token.readerName) }
            assertEquals(0, token.pinAttempts)
            assertTrue(token.closed)
        }
        reject { malformedFci = true }
        reject { files.remove(0x0005) }
        reject { files[0x0005] = files.getValue(0x0005).copyOf(7) }
        reject { files[0x0005] = files.getValue(0x0005) + files.getValue(0x0005) }
        reject { files.getValue(0x0005)[7] = 2 }
        reject { files.getValue(0x0005)[1] = 0 }
        reject { files.getValue(0x0005)[1] = -1 }
        reject { files.getValue(0x0204)[80] = 0 }
        reject { files.getValue(0x0204)[83] = 16 }
        reject { files.getValue(0x0101)[8] = 'x'.code.toByte() }
        reject { files.getValue(0x0101)[12] = 1 } // name has a nonzero suffix
        reject { files.getValue(0x0101)[18] = 1 } // directory has a nonzero suffix
        reject { files.getValue(0x0101)[2] = 4 } // reserved container map FID
        reject { files.getValue(0x0101)[0] = 2 } // truncated index
        reject {
            val index = files.getValue(0x0101)
            files[0x0101] = (index + index.copyOfRange(1, index.size)).also { it[0] = 2 }
        }
        val duplicate = SimulatedIDPrime(second = signing)
        assertThrows(CardError::class.java) { service(duplicate).certificates(duplicate.readerName) }
        assertEquals(0, duplicate.pinAttempts)
        val reused = SimulatedIDPrime(second = exchange)
        reused.files.getValue(0x0005)[1] = 0x1B // two active slots, one key reference
        assertThrows(CardError::class.java) { service(reused).certificates(reused.readerName) }
        assertEquals(0, reused.pinAttempts)
    }

    @Test fun deletedOrUnmappedSlotNeverHidesTheRemainingSigningKey() {
        for (missingMap in listOf(true, false)) {
            val token = SimulatedIDPrime(second = exchange)
            if (missingMap) token.files.getValue(0x0005).fill(0, 8, 16)
            else token.files.getValue(0x0204).fill(0, 0, 86)
            val summary = service(token).certificates(token.readerName).single()
            assertArrayEquals(exchange.certificate, summary.der)
            assertTrue(summary.usesSignaturePin)
            assertEquals(0, token.pinAttempts)
        }
    }

    @Test fun compressedCertificateMustBeCompleteBoundedAndMatchIndex() {
        val compressed = SimulatedIDPrime.compressed(signing.certificate)
        val token = SimulatedIDPrime()
        token.replaceFirstFile(compressed, indexLength = signing.certificate.size)
        assertArrayEquals(signing.certificate, service(token).certificate(token.readerName).der)
        fun reject(file: ByteArray, length: Int = file.size) {
            val invalid = SimulatedIDPrime()
            invalid.replaceFirstFile(file, length)
            assertThrows(CardError::class.java) { service(invalid).certificates(invalid.readerName) }
            assertEquals(0, invalid.pinAttempts)
        }
        reject(compressed, 7)
        reject(compressed.copyOf(compressed.size - 1))
        reject(compressed + bytesOf(0))
        reject(compressed.copyOf().also { it[3] = 0x7F })
        reject(SimulatedIDPrime.compressed(ByteArray(8193)))
        reject(signing.certificate + bytesOf(0))
        reject(ByteArray(8193))
    }

    @Test fun invalidPinOrWrongDerCannotBeRetriedOnTheSameSession() {
        for (invalid in listOf("", "123", "a1234", "1234 ", "1234\n", "٢٣٤٥", "1".repeat(17), null)) {
            val token = SimulatedIDPrime()
            IDPrimeCard(token, issuer).use { card ->
                val der = if (invalid == null) exchange.certificate else signing.certificate
                assertThrows(CardError::class.java) { card.sign(info, der, invalid?.toCharArray() ?: pin()) }
                assertThrows(CardError::class.java) { card.sign(info, signing.certificate, pin()) }
            }
            assertEquals(0, token.pinAttempts)
        }
    }

    @Test fun neverRetriesOnRejectionOrLostRepliesAndChecksEchoAndSignature() {
        fun failure(signs: Int = 0, modify: SimulatedIDPrime.() -> Unit): CardError {
            val token = SimulatedIDPrime().apply(modify)
            val login = pin()
            val failure = assertThrows(CardError::class.java) {
                service(token).signDigestInfo(info, "test", Consent { ConsentResult.Pin(login) },
                    reader = token.readerName, expectedCertificateSha1 = expected)
            }
            assertTrue(login.all { it.code == 0 })
            assertEquals(1, token.pinAttempts)
            assertEquals(signs, token.signatures)
            assertEquals(0, token.powerCycles)
            assertTrue(token.confirmPowerOff && token.closed)
            return failure
        }
        assertEquals(2, (failure { pinStatus = 0x63C2 } as CardError.WrongPin).remaining)
        assertTrue(failure { pinStatus = 0x6983 } is CardError.PinBlocked)
        assertTrue(failure { losePinResponse = true } is CardError.TokenPinOutcomeUnknown)
        assertTrue(failure { malformedPinResponse = true } is CardError.TokenPinOutcomeUnknown)
        assertTrue(failure { wrongEcho = true } is CardError.Protocol)
        assertTrue(failure(1) { corruptSignature = true } is CardError.Protocol)
        failure(1) { lostSignature = true }
    }

    @Test fun disabledTokenNeverGetsACommandAndRevocationDuringConsentStopsLogin() {
        val unsupported = SimulatedIDPrime().apply { bytesOf(0x03, 0x00, 0xEF).copyInto(atr, 15) }
        assertThrows(UnsupportedTokenException::class.java) { service(unsupported).certificates(unsupported.readerName) }
        assertEquals(0, unsupported.calls)
        val disabled = SimulatedIDPrime()
        val error = assertThrows(UnsupportedTokenException::class.java) {
            service(disabled, { false }).certificates(disabled.readerName)
        }
        assertEquals(TokenFamily.IDPRIME, error.family)
        assertEquals(0, disabled.calls)
        val token = SimulatedIDPrime()
        var enabled = true
        val login = pin()
        assertThrows(UnsupportedTokenException::class.java) {
            service(token, { enabled }).signDigestInfo(info, "test", Consent {
                enabled = false
                ConsentResult.Pin(login)
            }, reader = token.readerName, expectedCertificateSha1 = expected)
        }
        assertTrue(login.all { it.code == 0 })
        assertEquals(0, token.pinAttempts)
    }

    @Test fun disableDuringMetadataRecheckAlsoStopsBeforeVerify() {
        val token = SimulatedIDPrime()
        val app = service(token, { !token.confirmPowerOff })
        assertThrows(UnsupportedTokenException::class.java) {
            app.signDigestInfo(info, "test", Consent { ConsentResult.Pin(pin()) },
                reader = token.readerName, expectedCertificateSha1 = expected)
        }
        assertEquals(0, token.pinAttempts)
        assertTrue(token.closed)
    }

    @Test fun signsAPdfOfflineAndPowersOffBeforeTimestamping() {
        val token = SimulatedIDPrime()
        var timestamped = false
        val app = service(token, tsa = OfflineValidatorTest.FakeTsa { imprint ->
            assertTrue(token.closed && token.confirmPowerOff)
            timestamped = true
            imprint
        })
        val result = app.signPdf(Document("test.pdf", TestDocuments.samplePdf()),
            Consent { ConsentResult.Pin(pin()) }, reader = token.readerName, expectedCertificateSha1 = expected)
        assertTrue(timestamped)
        val report = OfflineValidator().verifyPdf(result.output).single()
        assertTrue(report.signatureOk && report.integrityOk)
        assertEquals(false, report.chainOk)
    }
}
