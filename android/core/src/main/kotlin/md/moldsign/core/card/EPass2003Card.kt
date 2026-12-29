package md.moldsign.core

import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import java.security.GeneralSecurityException

/**
 * TOK-08. One login for a selected STISC certificate on a borrowed USB transport. The service owns
 * the transport and the reader lock. Closing the card erases channel state and never reconnects.
 */
internal class EPass2003Card private constructor(
    private val transport: ApduTransport,
    issuerDER: ByteArray,
    rootDER: ByteArray?,
) : UsbSigningToken {
    constructor(transport: ApduTransport) : this(transport, ChainCerts.mdQSign, ChainCerts.mdTrustCA)

    /** A synthetic token has a locally issued certificate. No issuer is selected by the token. */
    internal constructor(transport: ApduTransport, issuerDER: ByteArray) : this(transport, issuerDER, null)

    private val channel = EPass2003Channel(transport)
    private val identities: List<EPass2003Objects>
    private var consumed = false

    override val family = TokenFamily.EPASS2003
    override fun summary(der: ByteArray) = CertificateSummary.parse(der.copyOf()).copy(isEPass2003 = true)
    override val certificates: List<ByteArray> get() = identities.map { it.certificate.copyOf() }
    val certificate: ByteArray get() = identities.singleOrNull()?.certificate?.copyOf()
        ?: throw CardError.Protocol("Select an ePass2003 certificate")

    init {
        try {
            val df = channel.send(0xA4, 0, 0, "2003".decodeHex(), le = 0)
            if (!df.contentEquals("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF".decodeHex())) {
                throw CardError.Protocol("Unsupported ePass2003 application")
            }
            val candidates = EPass2003Objects.load(readFile(0x6F01, 1500), ::readFile)
            identities = UsbTokenTrust(issuerDER, rootDER).eligible(candidates) { it.leaf }
        } catch (error: Exception) {
            channel.close()
            throw error
        }
    }

    private fun readFile(fid: Int, size: Int): ByteArray {
        if (size !in 1..4096) throw CardError.CardNotResponding()
        val id = bytesOf(fid ushr 8, fid)
        val fci = channel.send(0xA4, 0, 0, id, le = 0)
        val expected = "6F168002".decodeHex() + bytesOf(size ushr 8, size) + "820201008302".decodeHex() +
            id + "86089096FF96FFFFFFFF".decodeHex()
        if (!fci.contentEquals(expected)) throw CardError.Protocol("Unexpected ePass2003 file metadata")
        val output = ByteArray(size)
        var offset = 0
        while (offset < size) {
            val count = minOf(0x738, size - offset)
            val chunk = channel.send(0xB0, offset ushr 8, offset and 0xFF, le = count)
            if (chunk.size != count) throw CardError.CardNotResponding()
            chunk.copyInto(output, offset)
            offset += count
        }
        return output
    }

    /**
     * Public CardFS DF 2003 / EF 9F00 metadata for an internal preparation review.
     * The first byte is the configured ceiling on this exact layout; neither byte proves remaining attempts.
     * This consumes and disconnects the session without a holder-PIN challenge, authentication or write.
     */
    @Synchronized
    internal fun readUserPINLimit(reader: String, certificate: ByteArray, enabled: () -> Boolean = { true }): TokenPinRetries {
        if (consumed) throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "")
        consumed = true
        fun checkEnabled() {
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
            if (!enabled()) throw UnsupportedTokenException(family)
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
        }
        try {
            checkEnabled()
            val selected = identities.singleOrNull { it.certificate.contentEquals(certificate) }
            if (transport !is LocalReaderTransport || reader.isEmpty() || reader != transport.readerName ||
                !ATR.contentEquals(transport.answerToReset()) || selected == null)
                throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "")
            try { selected.leaf.checkValidity() }
            catch (_: GeneralSecurityException) { throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "") }
            val file = readFile(0x9F00, 2)
            checkEnabled()
            val maximum = file[0].toInt() and 255
            if (maximum !in 1..15) throw CardError.Protocol("Unsupported ePass2003 PIN limit")
            return TokenPinRetries(maximum = maximum)
        } finally {
            try { close() } finally { transport.close() }
        }
    }

    /** Bind the live certificate and validate the complete DigestInfo before requesting a PIN challenge. */
    @Synchronized
    override fun sign(digestInfo: ByteArray, expectedCertificateDER: ByteArray, pin: CharArray,
                      enabled: () -> Boolean): ByteArray {
        if (consumed) throw CardError.Protocol("ePass2003 session ended")
        consumed = true
        try {
            val selected = identities.singleOrNull { it.certificate.contentEquals(expectedCertificateDER) }
                ?: throw CardError.CardChanged(Sha.sha1(expectedCertificateDER).toHex(), "")
            // Consent may have taken long enough for the selected credential to expire.
            try {
                selected.leaf.checkValidity()
            } catch (_: GeneralSecurityException) {
                throw CardError.Protocol("Invalid or expired ePass2003 certificate")
            }
            val info = digestInfo.copyOf()
            val block = signatureBlock(info)
            if (!acceptsPIN(pin)) throw CardError.Protocol("Unsupported ePass2003 PIN format")
            transport.requirePowerOffOnClose()
            val challenge = channel.send(0x84, 0, 0, le = 8)
            if (!enabled()) throw UnsupportedTokenException(family)
            authenticate(EPass2003Crypto.answer(challenge, pin))

            val handle = selected.privateHandle
            val mse = "8001848102".decodeHex() + bytesOf(handle ushr 8, handle)
            if (channel.send(0x22, 0x41, 0xB8, mse).isNotEmpty()) throw CardError.CardNotResponding()
            val signature = channel.send(0x2A, 0x80, 0x86, block, le = 0)
            if (signature.size != 256 || !PhoneSignerDigestPolicy.verify(signature, info, selected.certificate)) {
                throw CardError.Protocol("ePass2003 signature did not verify")
            }
            return signature
        } finally {
            close()
        }
    }

    private fun authenticate(answer: ByteArray) {
        val reply = try {
            channel.send(0x82, 1, 0x81, answer)
        } catch (error: CardError.UnexpectedStatus) {
            when (error.sw) {
                0x6983 -> throw CardError.PinBlocked()
                in 0x63C0..0x63CF -> throw CardError.WrongPin(error.sw and 15)
                else -> throw CardError.TokenPinOutcomeUnknown()
            }
        } catch (_: Exception) {
            throw CardError.TokenPinOutcomeUnknown()
        } finally {
            answer.fill(0)
        }
        if (reply.isNotEmpty()) throw CardError.TokenPinOutcomeUnknown()
    }

    @Synchronized
    override fun close() {
        consumed = true
        channel.close()
    }

    companion object {
        internal val ATR = "3B9F958131FE9F006646530540081871DF000000000053".decodeHex()
        internal val TDEA_ATR = "3B9F958131FE9F006646530540301871DF00000000006B".decodeHex()
        fun matches(atr: ByteArray?): Boolean = ATR.contentEquals(atr) || TDEA_ATR.contentEquals(atr)
        fun acceptsPIN(pin: CharArray): Boolean = pin.size in 4..16 && pin.all { it.code in 0x20..0x7E }

        /** Only permit complete SHA-256 and legacy portal SHA-1 DigestInfo values. */
        fun signatureBlock(info: ByteArray): ByteArray {
            if (PhoneSignerDigestPolicy.algorithm(info) == null) throw CardError.Protocol("Unsupported ePass2003 DigestInfo")
            return bytesOf(0, 1) + ByteArray(253 - info.size) { 0xFF.toByte() } + bytesOf(0) + info
        }
    }
}
