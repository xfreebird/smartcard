package md.moldsign.core

import org.bouncycastle.asn1.x9.ECNamedCurveTable
import org.bouncycastle.util.BigIntegers
import java.math.BigInteger
import java.security.MessageDigest
import java.security.SecureRandom

/** The card's side of the key agreement did not hold. This alone cannot identify a bad CAN. */
internal class CeiCryptographyFailed : IllegalArgumentException("The Romanian identity-card secure channel failed")

/** The status word the card refused with. Null for everything else: a lost connection, an answer that is not valid. */
internal val CardError.refusal: Int?
    get() = when (this) {
        is CardError.UnexpectedStatus -> sw
        is CardError.CardStateStuck -> 0x6985
        is CardError.PinBlocked -> 0x6983
        is CardError.SmOutOfSync -> statusWord
        else -> null
    }

/** One CAN-authenticated channel. The transport remains owned by the outer card operation. */
internal class CeiPace private constructor(
    private val transport: ApduTransport,
    private val encryption: ByteArray,
    private val mac: ByteArray,
) : ApduTransport {
    override val readerName get() = transport.readerName
    private val ssc = ByteArray(16)
    private var closed = false

    override fun close() {
        closed = true
        encryption.fill(0)
        mac.fill(0)
    }

    private fun next() {
        for (i in ssc.indices.reversed()) {
            ssc[i] = (ssc[i] + 1).toByte()
            if (ssc[i].toInt() != 0) return
        }
        throw CardError.SmOutOfSync("Counter exhausted")
    }

    /** Any failure ends the channel: its counters no longer match the card's, and nothing is sent again. */
    override fun transmit(apdu: ByteArray): ByteArray {
        if (closed) throw CardError.Protocol("This card operation has already ended")
        try {
            return exchange(apdu)
        } catch (error: Exception) {
            close()
            throw error
        }
    }

    private fun exchange(apdu: ByteArray): ByteArray {
        require(apdu.size in 4..261 && apdu.u8(0) and 12 == 0)
        val lc = if (apdu.size > 5) apdu.u8(4) else 0
        require(apdu.size <= 5 || lc > 0 && apdu.size in (5 + lc)..(6 + lc))
        val header = apdu.copyOf(4)
        header[0] = (header[0].toInt() or 12).toByte()
        val cipher = Aes(encryption)
        next()
        var objects = ByteArray(0)
        if (lc > 0) {
            val plaintext = Iso9797.pad(apdu.copyOfRange(5, 5 + lc))
            val encrypted = cipher.cbcEncrypt(plaintext, cipher.ecbEncryptBlock(ssc))
            plaintext.fill(0)
            objects = Der.tlv(0x87, bytesOf(1) + encrypted)
        }
        if (apdu.size == 6 + lc || apdu.size == 5) objects += Der.tlv(0x97, byteArrayOf(apdu.last()))
        val tag = Cmac.aesCmac(mac, Iso9797.pad(ssc + Iso9797.pad(header) + objects)).copyOf(8)
        objects += Der.tlv(0x8E, tag)
        require(objects.size <= 255)
        var raw = transport.transmit(header + bytesOf(objects.size) + objects + bytesOf(0))
        // Through a reader's contacts a card may keep a protected answer and say only "61 xx, so many bytes
        // wait": GET RESPONSE brings it, in parts when it is long. That is how the answer travels, not a refusal.
        // An answer that comes with its body is judged as it is; over NFC all do.
        if (transport is LocalReaderTransport && raw.size == 2 && raw.u8(0) == 0x61) {
            var parts = ByteArray(0)
            do {
                parts += raw.copyOf(raw.size - 2)
                if (parts.size > 4096) throw CardError.Protocol("Invalid CEI response")
                raw = transport.transmit(bytesOf(0, 0xC0, 0, 0, raw.u8(raw.size - 1)))
            } while (raw.size >= 2 && raw.u8(raw.size - 2) == 0x61)
            raw = parts + raw
        }
        val reply = ApduResponse.parse(raw)
        // A status without protected objects: the card left secure messaging and says why.
        if (reply.data.isEmpty() && !reply.isOk) throw CardError.fromStatusWord(reply.sw, "CEI secure messaging")
        if (raw.size !in 16..4096) throw CardError.Protocol("Invalid CEI response")
        next()
        val body = reply.data
        val offset = body.size - 14
        if (body.u8(offset) != 0x99 || body.u8(offset + 1) != 2 || body.u8(body.size - 10) != 0x8E || body.u8(body.size - 9) != 8)
            throw CardError.Protocol("Invalid CEI response")
        // The status the card reports for the command (a wrong PIN, for one) travels inside, under the MAC.
        // The status outside must be success or repeat it.
        if (!reply.isOk && reply.sw != (body.u8(offset + 2) shl 8 or body.u8(offset + 3))) throw CardError.Protocol("Invalid CEI response")
        val expected = Cmac.aesCmac(mac, Iso9797.pad(ssc + body.copyOf(body.size - 10))).copyOf(8)
        if (!MessageDigest.isEqual(expected, body.takeLast(8).toByteArray())) throw CardError.SmOutOfSync("CEI response MAC")
        val data = if (offset == 0) ByteArray(0) else {
            val value = ChipReader(body.copyOf(offset)).only(0x87)
            require(value.size > 1 && value.u8(0) == 1 && value.size % 16 == 1)
            Iso9797.unpad(cipher.cbcDecrypt(value.copyOfRange(1, value.size), cipher.ecbEncryptBlock(ssc)))
        }
        return data + body.copyOfRange(offset + 2, offset + 4)
    }

    companion object {
        private val prefix = "04007F000702020402".decodeHex()
        private val curves = mapOf(12 to "secp256r1", 13 to "brainpoolP256r1", 15 to "secp384r1", 16 to "brainpoolP384r1")
        private data class Suite(val oid: ByteArray, val id: Int, val bytes: Int)

        private fun suite(access: ByteArray): Suite {
            val entries = ChipReader(access).onlyChild(0x31)
            var selected: Suite? = null
            var count = 0
            while (!entries.done) {
                require(++count <= 32)
                val item = entries.child(0x30)
                val oid = item.read(6)
                if (oid.size != 10 || !oid.copyOf(9).contentEquals(prefix) || oid.u8(9) !in 2..4) continue
                require(item.smallNumber() == 2)
                val id = item.smallNumber()
                item.finish()
                val size = oid.u8(9) * 8
                if (id in curves && size > (selected?.bytes ?: 0)) selected = Suite(oid, id, size)
            }
            return selected ?: throw CardError.Protocol("Unsupported CEI PACE profile")
        }

        /** EF.CardAccess: a public file. Fails when it names no mechanism this app knows. */
        fun readParameters(transport: ApduTransport) {
            val plain = CeiFiles(transport)
            plain.checked("00A4000C023F00".decodeHex())
            suite(plain.file(0x011C, 0x31))
        }

        /**
         * [throughReader]: the channel is asked of a card in a reader for what the card is known to give over
         * NFC, as an attempt. A step the card refuses by status word then means it does not give this through
         * the reader ([RomanianCeiError.ContactlessOnly]). `63xx` to the key agreement stays what it is: the
         * card's word about the access number. Nothing is sent again in either case.
         */
        fun open(transport: ApduTransport, can: String, national: Boolean, throughReader: Boolean = false): CeiPace {
            require(RomanianCEI.accepts(can))
            val plain = CeiFiles(transport)
            fun <T> offered(aboutTheNumber: Boolean = false, step: () -> T): T = try { step() } catch (error: CardError) {
                val status = error.refusal
                if (!throughReader || status == null || (aboutTheNumber && status ushr 8 == 0x63)) throw error
                throw RomanianCeiError.ContactlessOnly()
            }
            val selected = offered {
                plain.checked("00A4000C023F00".decodeHex())
                suite(plain.file(0x011C, 0x31))
            }
            if (national) plain.select(RomanianCEI.national, 0)
            val curve = ECNamedCurveTable.getByName(curves.getValue(selected.id))
            val setup = Der.tlv(0x80, selected.oid) + bytesOf(0x83, 1, 2, 0x84, 1, selected.id)
            offered(aboutTheNumber = true) { plain.checked(bytesOf(0, 0x22, 0xC1, 0xA4, setup.size) + setup) }
            fun exchange(tag: Int, value: ByteArray = ByteArray(0)): ByteArray {
                val input = Der.tlv(0x7C, if (tag == 0) value else Der.tlv(tag, value))
                val command = bytesOf(if (tag == 0x85) 0 else 0x10, 0x86, 0, 0, input.size) + input + bytesOf(0)
                val reply = offered(aboutTheNumber = true) { plain.checked(command) }
                return ChipReader(reply).onlyChild(0x7C).only(if (tag == 0) 0x80 else tag + 1)
            }
            fun key(secret: ByteArray, counter: Int): ByteArray {
                val seed = secret + bytesOf(0, 0, 0, counter)
                val algorithm = if (selected.bytes == 16) "SHA-1" else "SHA-256"
                return try { MessageDigest.getInstance(algorithm).digest(seed).copyOf(selected.bytes) } finally { seed.fill(0) }
            }
            val random = SecureRandom()
            val width = (curve.n.bitLength() + 7) / 8
            fun scalar() = BigIntegers.createRandomInRange(BigInteger.ONE, curve.n.subtract(BigInteger.ONE), random)
            fun point(encoded: ByteArray): org.bouncycastle.math.ec.ECPoint {
                require(encoded.size == 1 + 2 * width && encoded.u8(0) == 4)
                val decoded = try { curve.curve.decodePoint(encoded) } catch (error: RuntimeException) { throw CeiCryptographyFailed() }
                if (decoded.isInfinity || !decoded.isValid) throw CeiCryptographyFailed()
                return decoded
            }
            fun token(encoded: ByteArray, mac: ByteArray): ByteArray {
                val fields = Der.oid(selected.oid) + Der.tlv(0x86, encoded)
                return Cmac.aesCmac(mac, bytesOf(0x7F) + Der.tlv(0x49, fields)).copyOf(8)
            }

            val encrypted = exchange(0)
            require(encrypted.size in 16..64 && encrypted.size % 16 == 0)
            val password = can.encodeToByteArray()
            val passwordKey = key(password, 3)
            password.fill(0)
            val nonce = Aes(passwordKey).cbcDecrypt(encrypted, ByteArray(16))
            passwordKey.fill(0)
            val mapping = scalar()
            val peerMap = point(exchange(0x81, curve.g.multiply(mapping).getEncoded(false)))
            val generator = curve.g.multiply(BigInteger(1, nonce)).add(peerMap.multiply(mapping)).normalize()
            nonce.fill(0)
            if (generator.isInfinity) throw CeiCryptographyFailed()
            val ephemeral = scalar()
            val terminal = generator.multiply(ephemeral).getEncoded(false)
            val peer = exchange(0x83, terminal)
            if (peer.contentEquals(terminal)) throw CeiCryptographyFailed()
            val shared = point(peer).multiply(ephemeral).normalize()
            val secret = BigIntegers.asUnsignedByteArray(width, shared.affineXCoord.toBigInteger())
            val session = CeiPace(transport, key(secret, 1), key(secret, 2))
            secret.fill(0)
            try {
                val proof = try {
                    exchange(0x85, token(peer, session.mac))
                } catch (error: CardError) {
                    if (national && error.refusal == 0x6300) throw RomanianCeiError.AccessNumberRejected()
                    throw error
                }
                if (!MessageDigest.isEqual(proof, token(terminal, session.mac))) throw CeiCryptographyFailed()
                return session
            } catch (error: Exception) {
                session.close()
                throw error
            }
        }
    }
}
