package md.moldsign.core

import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy

/**
 * Native SafeNet IDPrime 930/930 Plus/940 signing session. The reader is borrowed until the
 * service powers it down. No fallback application, key, PIN or automatic retry is allowed.
 */
internal class IDPrimeCard private constructor(
    private val transport: ApduTransport,
    issuerDER: ByteArray,
    rootDER: ByteArray?,
) : UsbSigningToken {
    constructor(transport: ApduTransport) : this(transport, ChainCerts.mdQSign, ChainCerts.mdTrustCA)
    internal constructor(transport: ApduTransport, issuerDER: ByteArray) : this(transport, issuerDER, null)

    override val family = TokenFamily.IDPRIME
    private val atr = transport.answerToReset()?.copyOf()
    private val profile = TokenRecognizer.idPrimeProfile(atr) ?: throw UnsupportedTokenException(family)
    private val trust = UsbTokenTrust(issuerDER, rootDER)
    private val identities = discover()
    private var consumed = false

    private fun discover() = trust.eligible(IDPrimeObjects.read(profile, ::readFile)) { it.leaf }

    override val certificates: List<ByteArray> get() = identities.map { it.leaf.encoded }
    val certificate: ByteArray get() = identities.singleOrNull()?.leaf?.encoded
        ?: throw CardError.Protocol("Select a SafeNet certificate")

    private fun selected(der: ByteArray, choices: List<IDPrimeObjects.Identity>) =
        choices.singleOrNull { it.leaf.encoded.contentEquals(der) }
            ?: throw CardError.CardChanged(Sha.sha1(der).toHex(), "")

    override fun summary(der: ByteArray): CertificateSummary {
        val identity = selected(der, identities)
        return CertificateSummary.parse(identity.leaf.encoded).copy(
            isIDPrime = true, usesSignaturePin = identity.binding.key.pin == 0x83
        )
    }

    @Synchronized
    override fun sign(digestInfo: ByteArray, expectedCertificateDER: ByteArray, pin: CharArray,
                      enabled: () -> Boolean): ByteArray {
        if (consumed) throw CardError.Protocol("SafeNet session ended")
        consumed = true
        val info = digestInfo.copyOf()
        if (PhoneSignerDigestPolicy.algorithm(info) != XadesDigest.SHA256)
            throw CardError.Protocol("Unsupported SafeNet DigestInfo")
        if (!acceptsPIN(pin)) throw CardError.Protocol("Unsupported SafeNet PIN format")
        val der = expectedCertificateDER.copyOf()
        val approved = selected(der, identities)

        // A PIN prompt can outlive the original card. Re-read the public objects on this connection,
        // including the selected PIN role and key reference, immediately before the single VERIFY.
        fun checkSession() {
            if (!enabled()) throw UnsupportedTokenException(family)
            if (!atr.contentEquals(transport.answerToReset())) throw CardError.CardChanged(Sha.sha1(der).toHex(), "")
        }
        checkSession()
        if (!selected(der, discover()).sameBinding(approved)) throw CardError.CardChanged(Sha.sha1(der).toHex(), "")
        transport.requirePowerOffOnClose()
        val key = approved.binding.key
        checkSession()
        verifyPin(key.pin, pin)
        checkSession()
        exchange("002241B6068001428401".decodeHex() + key.reference.toByte(), 0)
        val digest = info.copyOfRange(info.size - 32, info.size)
        val echo = exchange("002A90A0229020".decodeHex() + digest + bytesOf(32), 32)
        if (!echo.contentEquals(digest)) throw CardError.Protocol("SafeNet digest mismatch")
        val size = approved.bits / 8
        val signature = exchange("002A9E9A00".decodeHex(), size)
        if (signature.size != size || !PhoneSignerDigestPolicy.verify(signature, info, der))
            throw CardError.Protocol("SafeNet signature did not verify")
        return signature
    }

    private fun verifyPin(reference: Int, pin: CharArray) {
        val size = if (profile == IDPrimeProfile.MD940) 16 else pin.size
        val command = bytesOf(0, 0x20, 0, reference, size) + ByteArray(size)
        val result = try {
            for (i in pin.indices) {
                val digit = pin[i]
                if (digit !in '0'..'9') throw CardError.Protocol("Unsupported SafeNet PIN format")
                command[i + 5] = digit.code.toByte()
            }
            val reply = try { transport.transmit(command) } catch (_: Exception) {
                throw CardError.TokenPinOutcomeUnknown("SafeNet")
            }
            if (reply.size != 2) throw CardError.TokenPinOutcomeUnknown("SafeNet")
            (reply.u8(0) shl 8) or reply.u8(1)
        } finally {
            command.fill(0)
        }
        when (result) {
            0x9000 -> Unit
            0x6983 -> throw CardError.PinBlocked()
            in 0x63C0..0x63CF -> throw CardError.WrongPin(result and 15)
            else -> throw CardError.TokenPinOutcomeUnknown("SafeNet")
        }
    }

    @Synchronized
    override fun close() {
        consumed = true
    }

    /** Only 61xx may continue a response. VERIFY never goes through this function. */
    private fun exchange(command: ByteArray, limit: Int): ByteArray {
        var next = command
        var output = byteArrayOf()
        repeat(16) {
            val raw = transport.transmit(next)
            if (raw.size > limit - output.size + 2) throw CardError.Protocol("Oversized SafeNet response")
            val response = ApduResponse.parse(raw)
            output += response.data
            if (response.isOk) return output
            if (response.sw1 != 0x61 || output.size >= limit)
                throw CardError.UnexpectedStatus(response.sw, "SafeNet")
            next = bytesOf(0, 0xC0, 0, 0, response.sw2)
        }
        throw CardError.Protocol("Too many SafeNet response fragments")
    }

    private fun readFile(fid: Int, byPath: Boolean, limit: Int): ByteArray {
        if (byPath) exchange("00A4040C0BA000000018800000000662".decodeHex(), 0)
        val select = bytesOf(0, 0xA4, if (byPath) 8 else 0, 0, 2, fid ushr 8, fid, 0)
        val size = fileSize(exchange(select, 512), fid)
        if (size !in 1..limit) throw CardError.Protocol("Invalid SafeNet file size")
        val file = ByteArray(size)
        var offset = 0
        while (offset < size) {
            val count = minOf(0xE0, size - offset)
            val chunk = exchange(bytesOf(0, 0xB0, offset ushr 8, offset, count), count)
            if (chunk.size != count) throw CardError.Protocol("Incomplete SafeNet file")
            chunk.copyInto(file, offset)
            offset += count
        }
        return file
    }

    companion object {
        fun matches(atr: ByteArray?) = TokenRecognizer.idPrimeProfile(atr) != null
        fun acceptsPIN(pin: CharArray) = pin.size in 4..16 && pin.all { it in '0'..'9' }

        /** A bounded ISO 7816 FCI/FCP template. Require a single unambiguous file length. */
        private fun fileSize(fci: ByteArray, fid: Int): Int {
            fun invalid(): Nothing = throw CardError.Protocol("Malformed SafeNet file metadata")
            var cursor = 0
            fun read(): Int = if (cursor < fci.size) fci.u8(cursor++) else invalid()
            fun end(limit: Int): Int {
                val length = when (val first = read()) {
                    in 0..127 -> first
                    0x81 -> read()
                    0x82 -> (read() shl 8) or read()
                    else -> invalid()
                }
                if (cursor + length > limit) invalid()
                return cursor + length
            }
            val template = read()
            if ((template != 0x6F && template != 0x62) || end(fci.size) != fci.size) invalid()
            var size: Int? = null
            var seenId = false
            fun fields(limit: Int, allowFcp: Boolean) {
                while (cursor < limit) {
                    val tag = read()
                    val until = end(limit)
                    when (tag) {
                        0x62 -> if (allowFcp) fields(until, false) else invalid()
                        0x80, 0x81 -> {
                            if (size != null || until - cursor !in 1..2) invalid()
                            size = if (until - cursor == 1) read() else (read() shl 8) or read()
                        }
                        0x83 -> {
                            if (seenId || until - cursor != 2 || ((read() shl 8) or read()) != fid) invalid()
                            seenId = true
                        }
                        else -> cursor = until
                    }
                }
            }
            fields(fci.size, template == 0x6F)
            return size ?: invalid()
        }
    }
}
