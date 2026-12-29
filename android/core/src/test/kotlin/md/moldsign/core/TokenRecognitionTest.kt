package md.moldsign.core

import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.assertThrows
import org.junit.Test

/** Phase TOK: the Kotlin table equals spec/tokens/token-families.json, its vectors hold, and the gate sends no APDU. */
class TokenRecognitionTest {
    private val spec: Any? by lazy { MiniJson.parse(SpecFiles.read("spec/tokens/token-families.json")) }

    @Test fun tableMatchesSpec() {
        val fromSpec = spec.list("families").flatMap { family ->
            val id = family.str("id")
            assertEquals(family.str("name"), TokenFamily.values().firstOrNull { it.id == id }?.displayName)
            family.list("patterns").map { "$id ${it.str("atr")} ${it.str("mask")}" }
        }
        val table = TokenRecognizer.patterns.map { (family, p) -> "${family.id} ${Hex.encode(p.atr)} ${Hex.encode(p.mask)}" }
        assertEquals("regenerate TokenRecognizer.patterns from spec/tokens/token-families.json", fromSpec, table)
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun vectors() {
        val vectors = spec.list("vectors")
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val v = vector as Map<String, Any?>
            val atr = Hex.decode(v["atr"] as String)
            val label = v["comment"] as String
            assertEquals(label, v["family"] as String?, TokenRecognizer.family(atr)?.id)
            val profile = when (TokenRecognizer.idPrimeProfile(atr)) {
                IDPrimeProfile.MD930 -> "md930"
                IDPrimeProfile.MD930_PLUS -> "md930Plus"
                IDPrimeProfile.MD940 -> "md940"
                null -> null
            }
            assertEquals(label, v["profile"] as String?, profile)
            assertEquals(label, v["profile"] != null, IDPrimeCard.matches(atr))
        }
        assertNull(TokenRecognizer.family(null))
    }

    @Test fun diagnosticLogMasksOnlyVariableIdentifierBytes() {
        val serial = "3BFF1800008131804380318065B0A1B2C3D412021082900055"
        val masked = "3BFF0000008131004380318065B00000000012021082900000"
        val cryptoMate = "3BBE18000041052000A1B2C3D4E5F600009000"
        val cryptoMateMasked = "3BBE0000004105200000000000000000009000"
        val exact = "3BFF9600008131FE4380318065B00000000012917882900069"
        val safeNetUsb = "3BFF9600008131FE4380318065B085A1B2C3120178829000AC"
        val safeNetMasked = "3BFF0000008131004380318065B08500000012017882900000"
        val ePass = "3B9F958131FE9F006646530501001171DF00000000005A"
        val other = "3B00"
        for ((input, expected) in listOf(serial to masked, safeNetUsb to safeNetMasked, cryptoMate to cryptoMateMasked,
            exact to exact, ePass to ePass, other to other)) {
            val bytes = input.decodeHex()
            val line = DiagnosticLog.line("card.session", listOf("atr" to DiagnosticValue.hex(bytes)))
            assertEquals("\"e\":\"card.session\",\"atr\":\"$expected\"", line)
            assertEquals(input, bytes.toHex())
        }
    }

    @Test fun cryptoMate64NeverStartsSigningCertificateOrEidOperations() {
        val atr = "3BBE18000041052000A1B2C3D4E5F600009000".decodeHex()
        assertTrue(TokenRecognizer.isCryptoMate64(atr))
        assertFalse(TokenRecognizer.supportsIDPrimeT0(atr))
        for (enabled in listOf(false, true)) {
            fun refused(operation: (CardSigningService, TransportProvider) -> Unit) {
                val device = RecordingTransport(atr)
                val provider = TransportProvider { device }
                val service = CardSigningService(provider, MutableStateFlow(ReaderState.NoReader),
                    experimentalTokens = { enabled })
                val error = assertThrows(UnsupportedTokenException::class.java) { operation(service, provider) }
                assertEquals(TokenFamily.CRYPTOMATE64, error.family)
                assertEquals("card.unsupported-token", DiagnosticLog.codeFor(error))
                assertTrue(device.sent.isEmpty() && device.closed)
            }
            refused { service, _ -> service.certificates("token") }
            refused { service, _ -> service.encryptionIdentities("token") }
            refused { service, _ ->
                service.signDigestInfo(DigestInfo.sha256(ByteArray(1)), "test", Consent { error("Unexpected PIN") },
                    reader = "token", expectedCertificateSha1 = "synthetic")
            }
            refused { _, provider ->
                CardSigningService.withReaderSession(provider, "token") { error("Unexpected document read") }
            }
        }
    }

    @Test fun recognizedTokenGetsNoApduWhenEnabled() {
        val token = RecordingTransport(Hex.decode("3B9F958131FE9F006646530500000071DF000000000000"))
        val service = CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
            experimentalTokens = { true })
        val failure = runCatching { service.certificate("token") }.exceptionOrNull()
        assertEquals(TokenFamily.EPASS2003, (failure as? UnsupportedTokenException)?.family)
        assertEquals("card.unsupported-token", DiagnosticLog.codeFor(requireNotNull(failure)))
        assertTrue("a recognized token must not receive IAS/ECC commands", token.sent.isEmpty())
        assertTrue(token.closed)
    }

    @Test fun disabledStillRejectsMaskedUnsupportedTokensBeforeEidCommands() {
        for ((family, atr) in listOf(
            TokenFamily.EPASS2003 to "3B9F958131FE9F006646530500000071DF000000000000",
            TokenFamily.IDPRIME to "3BFF1800008131804380318065B0A1B2C3D412021082900055",
            TokenFamily.SAFENET_JAVA to "3BD518008131FE7D8073C82110F4",
        )) for (native in listOf(false, true)) for (experimental in listOf(false, true)) {
            val token = RecordingTransport(atr.decodeHex())
            val service = CardSigningService(TransportProvider { token }, MutableStateFlow(ReaderState.NoReader),
                experimentalTokens = { experimental }, nativeTokens = { native })
            val error = assertThrows(UnsupportedTokenException::class.java) { service.certificate("token") }
            assertEquals(family, error.family)
            assertTrue("a recognized unsupported token never receives eID commands", token.sent.isEmpty())
            assertTrue(token.closed)
        }
    }

    @Test fun supportedNativeProfilesDefaultOnButTheirStableOptOutSendsNoCommand() {
        for (atr in listOf("3B9F958131FE9F006646530540081871DF000000000053",
            "3BFF9600008131FE4380318065B0855956FB12017882900088")) {
            val native = RecordingTransport(atr.decodeHex())
            val provider = TransportProvider {
                object : ApduTransport by native { override fun supportsExtendedApdus() = true }
            }
            val available = CardSigningService(provider, MutableStateFlow(ReaderState.NoReader))
            val failure = runCatching { available.certificates("synthetic") }.exceptionOrNull()
            assertNotNull(failure)
            assertFalse(failure is UnsupportedTokenException)
            assertTrue(native.sent.isNotEmpty())
            assertTrue(native.closed)
            for (experimental in listOf(false, true)) {
                val disabled = RecordingTransport(atr.decodeHex())
                val service = CardSigningService(TransportProvider { disabled }, MutableStateFlow(ReaderState.NoReader),
                    nativeTokens = { false }, experimentalTokens = { experimental })
                assertThrows(UnsupportedTokenException::class.java) { service.certificates("synthetic") }
                assertTrue(disabled.sent.isEmpty())
                assertTrue(disabled.closed)
            }
        }
    }

    @Test fun eidIsNotATokenWhenEnabled() {
        val eid = RecordingTransport(Hex.decode("3BDF96008131FE4580738421E0574D44415F415350810F78"))
        val service = CardSigningService(TransportProvider { eid }, MutableStateFlow(ReaderState.NoReader),
            experimentalTokens = { true })
        val failure = runCatching { service.certificate("eid") }.exceptionOrNull()
        assertTrue(failure != null)
        assertFalse("the CosmoX eID is never a token", failure is UnsupportedTokenException)
        assertFalse(eid.sent.isEmpty())
    }

    @Test fun transportsWithoutAnAtrKeepTheEidPath() {
        val plain = PlainTransport()
        val service = CardSigningService(TransportProvider { plain }, MutableStateFlow(ReaderState.NoReader),
            experimentalTokens = { true })
        val failure = runCatching { service.certificate("plain") }.exceptionOrNull()
        assertFalse(failure is UnsupportedTokenException)
        assertFalse("no ATR: treated as an eID", plain.sent.isEmpty())
    }

    /** No [ApduTransport.answerToReset] override: the default (no ATR known). */
    private class PlainTransport : ApduTransport {
        override val readerName = "Plain reader"
        val sent = mutableListOf<ByteArray>()
        override fun transmit(apdu: ByteArray): ByteArray { sent += apdu; return byteArrayOf(0x6A, 0x82.toByte()) }
        override fun close() {}
    }

    /** Answers every APDU with 6A82, like a token asked for the IAS/ECC application. */
    private class RecordingTransport(private val atr: ByteArray) : ApduTransport {
        override val readerName = "Recording reader"
        val sent = mutableListOf<ByteArray>()
        var closed = false
        override fun transmit(apdu: ByteArray): ByteArray { sent += apdu; return byteArrayOf(0x6A, 0x82.toByte()) }
        override fun answerToReset(): ByteArray = atr
        override fun close() { closed = true }
    }
}
