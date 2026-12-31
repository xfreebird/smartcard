package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import md.moldsign.core.protection.CardEncryptionIdentity
import md.moldsign.core.protection.EncryptionKey
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files

/** Known USB families never receive eID commands, including through direct or privacy-sensitive readers. */
class EidTokenIsolationTest {
    private val eidAtr = "3BDF96008131FE4580738421E0574D44415F415350810F78".decodeHex()
    private val tokens = listOf(
        TokenFamily.EPASS2003 to "3B9F958131FE9F006646530500000071DF000000000000", // Unsupported COS.
        TokenFamily.IDPRIME to "3BFF1800008131804380318065B0A1B2C3D412021082900055", // Masked, unsupported profile.
        TokenFamily.IDPRIME to "3B7F00000080318065B0850300EF120FFE829000", // MD840 is not MD940.
        TokenFamily.SAFENET_JAVA to "3BD518008131FE7D8073C82110F4", // Installed-client-only family.
        TokenFamily.CRYPTOMATE64 to "3BBE18000041052000A1B2C3D4E5F600009000",
        TokenFamily.EPASS2003 to "3B9F958131FE9F006646530540081871DF000000000053", // Supported native profile.
        TokenFamily.IDPRIME to "3BFF9600008131FE4380318065B085A1B2C3120178829000AC",
    )
    private val certificate = CertificateSummary.parse(TestCertificates.mdQSign)
    private val encryption = CardEncryptionIdentity(EncryptionKey("fixture", "Fixture", 1, 256, 4, 8, 2), TestCertificates.mdQSign)
    private val document = IdentityDocument("A00000001", "TEST", "HOLDER", "MDA", "MDA", "<", "000101", "300101", ByteArray(0))

    private class Recording(var atr: ByteArray?) : LocalReaderTransport {
        override val readerName = "Fictional reader"
        override val readerId = "token"
        override val generation = 1L
        val commands = mutableListOf<ByteArray>()
        var closed = false
        var afterCommand: (() -> Unit)? = null
        var response = "6A82".decodeHex()
        override fun answerToReset() = atr
        override fun transmit(apdu: ByteArray): ByteArray {
            commands += apdu.copyOf()
            afterCommand?.invoke()
            return response
        }
        override fun powerCycle(): Boolean = error("No recovery for a rejected token")
        override fun close() { closed = true }
    }

    @Test fun allEidOnlyServiceOperationsRejectKnownTokensUnderEverySetting() {
        for ((family, atr) in tokens) for (native in listOf(false, true)) for (experimental in listOf(false, true)) {
            fun refused(action: (CardSigningService) -> Unit) {
                val transport = Recording(atr.decodeHex())
                val service = CardSigningService(TransportProvider { transport }, MutableStateFlow(ReaderState.NoReader),
                    experimentalTokens = { experimental }, nativeTokens = { native })
                val error = assertThrows(UnsupportedTokenException::class.java) { action(service) }
                assertEquals(family, error.family)
                assertTrue("$family native=$native experimental=$experimental", transport.commands.isEmpty())
                assertTrue(transport.closed)
            }
            refused { it.encryptionIdentities("token") }
            refused { it.decryptFile(ByteArray(0), encryption, "12345678".toCharArray(), "token") }
            refused { it.pinStatus("token", certificate.sha1Hex) }
            refused {
                val current = "12345678".toCharArray()
                val replacement = "87654321".toCharArray()
                try { it.changePin(current, replacement, WalletCard("token", "Fictional reader", 1, certificate)) }
                finally {
                    assertTrue(current.all { value -> value == '\u0000' })
                    assertTrue(replacement.all { value -> value == '\u0000' })
                }
            }
        }
    }

    @Test fun unsupportedSigningAndDiscoveryNeverReachConsentOrAnEidDriver() {
        for ((family, atr) in tokens.filterNot { EPass2003Card.matches(it.second.decodeHex()) || IDPrimeCard.matches(it.second.decodeHex()) })
            for (native in listOf(false, true)) for (experimental in listOf(false, true)) {
                for (operation in 0..2) {
                    val transport = Recording(atr.decodeHex())
                    val service = CardSigningService(TransportProvider { transport }, MutableStateFlow(ReaderState.NoReader),
                        experimentalTokens = { experimental }, nativeTokens = { native })
                    val consent = Consent { error("A recognized unsupported token must not request a PIN") }
                    val error = assertThrows(UnsupportedTokenException::class.java) {
                        when (operation) {
                            0 -> service.certificates("token")
                            1 -> service.signDigestInfo(DigestInfo.sha256(byteArrayOf(1)), "fixture", consent, reader = "token", expectedCertificateSha1 = certificate.sha1Hex)
                            else -> service.signXades(listOf(Document("fixture.txt", byteArrayOf(1))), XadesLevel.BES,
                                XadesPackaging.Detached, consent, reader = "token", expectedCertificateSha1 = certificate.sha1Hex)
                        }
                    }
                    assertEquals(family, error.family)
                    assertTrue(transport.commands.isEmpty())
                    assertTrue(transport.closed)
                }
            }
    }

    @Test fun directEidAndPublicCertificateEntrypointsRejectAllKnownFamilies() {
        for ((family, atr) in tokens) {
            for (operation in 0..3) {
                val transport = Recording(atr.decodeHex())
                val error = assertThrows(UnsupportedTokenException::class.java) {
                    when (operation) {
                        0 -> CosmoXCard(transport).authenticate()
                        1 -> ContactlessCertificateReader.read(transport)
                        2 -> ContactlessCertificateReader.readIdentity(transport, null)
                        else -> CardSigningService.withReaderSession(TransportProvider { transport }, "token") {
                            error("A token must not enter an eID document session")
                        }
                    }
                }
                assertEquals(family, error.family)
                assertTrue(transport.commands.isEmpty())
                assertEquals("Only the service-owned session closes its transport", operation == 3, transport.closed)
                assertFalse(error.message.orEmpty().contains(atr, ignoreCase = true))
            }
        }
    }

    @Test fun travelDocumentEntryPointsRejectTokensWithoutIdentifyingErrorsOrCommands() {
        for ((_, atr) in tokens) for (operation in 0..2) {
            val transport = Recording(atr.decodeHex())
            val error = assertThrows(TravelDocumentException::class.java) {
                when (operation) {
                    0 -> TravelDocumentReader.read(transport, "L898902C", "690806", "940623")
                    1 -> TravelDocumentReader.readCertificate(transport, document)
                    else -> BacSession.open(transport, ByteArray(16), ByteArray(24))
                }
            }
            assertEquals(TravelDocumentFailure.APPLICATION_UNAVAILABLE, error.reason)
            assertEquals(TravelDocumentFailure.APPLICATION_UNAVAILABLE.name, error.message)
            assertNull(error.cause)
            assertTrue(transport.commands.isEmpty())
            assertFalse("The caller still owns the borrowed connection", transport.closed)
        }
    }

    @Test fun aKnownTokenCannotEnterAnExistingEidDriverOrResponseChain() {
        for ((family, atr) in tokens) {
            val transport = Recording(eidAtr)
            val card = CosmoXCard(transport)
            transport.atr = atr.decodeHex()
            assertEquals(family, assertThrows(UnsupportedTokenException::class.java) { card.authenticate() }.family)
            assertTrue(transport.commands.isEmpty())
            for (bac in listOf(false, true)) {
                val changing = Recording(eidAtr).apply {
                    response = "6101".decodeHex()
                    afterCommand = { this.atr = atr.decodeHex() }
                }
                if (bac) assertThrows(TravelDocumentException::class.java) { BacSession.open(changing, ByteArray(16), ByteArray(24)) }
                else assertThrows(UnsupportedTokenException::class.java) { ContactlessCertificateReader.read(changing) }
                assertEquals("No GET RESPONSE goes to the newly recognized token", 1, changing.commands.size)
            }
        }
    }

    @Test fun genuineEidCertificateAndPinStatusRemainAvailableUnderEverySetting() {
        for (native in listOf(false, true)) for (experimental in listOf(false, true)) {
            val simulations = mutableListOf<SimulatedCard>()
            val provider = TransportProvider {
                val card = SimulatedCard(SpecFiles.cardCrypto, TestCertificates.mdQSign).also(simulations::add)
                object : LocalReaderTransport by card { override fun answerToReset() = eidAtr }
            }
            val service = CardSigningService(provider, MutableStateFlow(ReaderState.NoReader),
                experimentalTokens = { experimental }, nativeTokens = { native })
            assertArrayEquals(TestCertificates.mdQSign, service.certificate("usb-1").der)
            assertEquals(CardPinStatus(3, 3, 5, 5), service.pinStatus("usb-1", certificate.sha1Hex))
            assertTrue(simulations.all { it.plainLog.isNotEmpty() && it.verifyAttempts == 0 })
        }
    }

    @Test fun explicitTokenMetadataCannotAuthorizePrivateEidReadingOnANoAtrTransport() {
        val holderID = "2000000000001"
        val eid = CertificateSummary.parse(TestEidCard("Fictional holder", subjectSerial = holderID).certificate)
        assertEquals(holderID, TravelDocumentReader.boundHolderID(eid, holderID))
        for (token in listOf(eid.copy(isEPass2003 = true), eid.copy(isIDPrime = true),
            eid.copy(isIDPrime = true, usesSignaturePin = true))) {
            val transport = Recording(null)
            val failure = assertThrows(TravelDocumentException::class.java) {
                TravelDocumentReader.read(transport, "L898902C", "690806", "940623", token, holderID)
            }
            assertEquals(TravelDocumentFailure.APPLICATION_UNAVAILABLE, failure.reason)
            assertEquals(TravelDocumentFailure.APPLICATION_UNAVAILABLE.name, failure.message)
            assertNull(failure.cause)
            assertTrue(transport.commands.isEmpty())
            assertFalse(transport.closed)
        }
    }

    @Test fun defaultDisabledRecognitionStillMasksUnsupportedTokenAtrInDiagnostics() {
        val atr = "3BFF1800008131804380318065B0A1B2C3D412021082900055"
        val file = Files.createTempFile("fictional-token-isolation", ".jsonl").toFile()
        try {
            assertTrue(DiagnosticLog.shared.start(file, "fixture", "0", "test", "en"))
            val transport = Recording(atr.decodeHex())
            val service = CardSigningService(TransportProvider { transport }, MutableStateFlow(ReaderState.NoReader),
                experimentalTokens = { false }, nativeTokens = { false })
            assertThrows(UnsupportedTokenException::class.java) { service.certificate("token") }
            DiagnosticLog.shared.stop()
            val log = file.readText()
            assertTrue(log.contains("3BFF0000008131004380318065B00000000012021082900000"))
            assertFalse(log.contains(atr) || log.contains("A1B2C3D4"))
            assertTrue(log.contains("card.unsupported-token"))
            assertFalse(log.contains("card.exchange"))
        } finally { DiagnosticLog.shared.stop(); file.delete() }
    }
}
