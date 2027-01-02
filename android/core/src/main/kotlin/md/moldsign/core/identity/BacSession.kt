package md.moldsign.core

import java.nio.ByteBuffer
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** The legacy primitive shared by BAC and the ePass2003 PIN challenge. Each owner gets a fresh cipher. */
private class CardTdea {
    private val zeroIV = IvParameterSpec(ByteArray(8))
    @Suppress("kotlin:S5547")
    private val cipher = Cipher.getInstance("DESede/CBC/NoPadding")

    fun key(key: ByteArray): SecretKeySpec {
        require(key.size == 24)
        return SecretKeySpec(key, "DESede")
    }

    fun cbc(bytes: ByteArray, key: SecretKeySpec, mode: Int): ByteArray {
        cipher.init(mode, key, zeroIV)
        return cipher.doFinal(bytes)
    }
}

/** One ePass2003 EXTERNAL AUTHENTICATE block. The caller supplies all three key components. */
internal fun encryptEPass2003Challenge(challenge: ByteArray, key: ByteArray): ByteArray {
    require(challenge.size == 8)
    val cipher = CardTdea()
    return cipher.cbc(challenge, cipher.key(key), Cipher.ENCRYPT_MODE)
}

/** ICAO 9303-11 §9.7.2, Appendix D. Two-key TDEA and ISO 9797-1 MAC algorithm 3. */
private class BacKeys(seed: ByteArray) {
    private val cipher = CardTdea()
    private val encryption = derive(seed, 1)
    private val mac = derive(seed, 2)
    private val k1 = mac.encoded.let { key ->
        try {
            for (i in 8 until key.size) key[i] = key[i % 8]
            cipher.key(key)
        } finally {
            key.fill(0)
        }
    }

    private fun derive(seed: ByteArray, counter: Int): SecretKeySpec {
        val digest = Sha.sha1(seed, bytesOf(0, 0, 0, counter))
        val key = ByteArray(24)
        try {
            for (i in key.indices) {
                val value = digest.u8(i % 16)
                key[i] = (if (value.countOneBits() % 2 == 0) value xor 1 else value).toByte()
            }
            return cipher.key(key)
        } finally {
            digest.fill(0)
            key.fill(0)
        }
    }

    fun encrypt(bytes: ByteArray) = cipher.cbc(bytes, encryption, Cipher.ENCRYPT_MODE)
    fun decrypt(bytes: ByteArray) = cipher.cbc(bytes, encryption, Cipher.DECRYPT_MODE)

    fun tag(message: ByteArray): ByteArray {
        val padded = Iso9797.pad(message, 8)
        val last = padded.copyOfRange(padded.size - 8, padded.size)
        if (padded.size > 8) {
            val prior = cipher.cbc(padded.copyOf(padded.size - 8), k1, Cipher.ENCRYPT_MODE)
            for (i in last.indices) last[i] = (last.u8(i) xor prior.u8(prior.size - 8 + i)).toByte()
        }
        return cipher.cbc(last, mac, Cipher.ENCRYPT_MODE)
    }

    fun authentic(message: ByteArray, expected: ByteArray) = MessageDigest.isEqual(tag(message), expected)
}

/** Single read-only BAC session. Only production caller supplies fresh SecureRandom bytes. */
internal class BacSession private constructor(
    private val transport: ApduTransport,
    private val keys: BacKeys,
    private var counter: Long,
) {
    companion object {
        fun open(transport: ApduTransport, seed: ByteArray, random: ByteArray): BacSession {
            require(seed.size == 16 && random.size == 24)
            if (!exchange(transport, "00A4040C07A0000002471001".decodeHex()).isOk)
                throw TravelDocumentException(TravelDocumentFailure.APPLICATION_UNAVAILABLE)
            return documentStep(TravelDocumentFailure.AUTHENTICATION_FAILED) {
                val challenge = exchange(transport, "0084000008".decodeHex())
                require(challenge.isOk && challenge.data.size == 8)
                val card = challenge.data
                val nonce = random.copyOf(8)
                val secret = random.copyOfRange(8, 24)
                val access = BacKeys(seed)
                val cipher = access.encrypt(nonce + card + secret)
                val reply = exchange(transport, bytesOf(0, 0x82, 0, 0, 40) + cipher + access.tag(cipher) + bytesOf(40))
                require(reply.isOk && reply.data.size == 40)
                val encrypted = reply.data.copyOf(32)
                require(access.authentic(encrypted, reply.data.copyOfRange(32, 40)))
                val plain = access.decrypt(encrypted)
                require(MessageDigest.isEqual(plain.copyOf(16), card + nonce))
                val session = ByteArray(16) { (secret.u8(it) xor plain.u8(it + 16)).toByte() }
                val counter = ByteBuffer.wrap(card.copyOfRange(4, 8) + nonce.copyOfRange(4, 8)).long
                BacSession(transport, BacKeys(session), counter)
            }
        }

        private fun exchange(transport: ApduTransport, command: ByteArray): ApduResponse {
            var next = command
            var data = ByteArray(0)
            // GET RESPONSE continues a split short APDU. Do not repeat the command.
            repeat(4) {
                documentStep(TravelDocumentFailure.APPLICATION_UNAVAILABLE) {
                    TokenRecognizer.requireEid(transport.answerToReset())
                }
                val raw = documentStep(TravelDocumentFailure.CONNECTION_LOST) { transport.transmit(next) }
                if (raw.size !in 2..(258 - data.size)) throw TravelDocumentException(TravelDocumentFailure.INVALID_RESPONSE)
                val response = ApduResponse.parse(raw)
                data += response.data
                if (response.sw1 != 0x61) return ApduResponse(data, response.sw)
                next = bytesOf(0, 0xC0, 0, 0, response.sw2)
            }
            throw TravelDocumentException(TravelDocumentFailure.INVALID_RESPONSE)
        }
    }

    private fun nextCounter(): ByteArray = ByteBuffer.allocate(8).putLong(++counter).array()

    private fun send(ins: Int, parameters: Int, data: ByteArray = ByteArray(0), le: Int? = null): ApduResponse {
        val header = bytesOf(0x0C, ins, parameters ushr 8, parameters)
        val odd = ins and 1 != 0
        var objects = ByteArray(0)
        if (data.isNotEmpty()) {
            val cipher = keys.encrypt(Iso9797.pad(data, 8))
            objects += if (odd) Der.tlv(0x85, cipher) else Der.tlv(0x87, bytesOf(1) + cipher)
        }
        if (le != null) objects += Der.tlv(0x97, bytesOf(le))
        objects += Der.tlv(0x8E, keys.tag(nextCounter() + Iso9797.pad(header, 8) + objects))
        val reply = exchange(transport, header + bytesOf(objects.size) + objects + bytesOf(0))
        return unwrap(reply, odd)
    }

    private fun unwrap(reply: ApduResponse, odd: Boolean): ApduResponse {
        val body = reply.data
        // Verify the full protected status and data before any decryption or status handling.
        val statusOffset = body.size - 14
        require(statusOffset >= 0)
        val status = ChipReader(body.copyOfRange(statusOffset, body.size))
        val code = status.child(0x99)
        val sw = code.int(2)
        code.finish()
        val tag = status.only(0x8E)
        require(tag.size == 8 && keys.authentic(nextCounter() + body.copyOf(statusOffset + 4), tag))
        require(reply.isOk || reply.sw == sw)
        if (statusOffset == 0) return ApduResponse(ByteArray(0), sw)
        val data = ChipReader(body.copyOf(statusOffset)).onlyChild(if (odd) 0x85 else 0x87)
        if (!odd) require(data.int(1) == 1)
        require(data.remaining > 0 && data.remaining % 8 == 0)
        val plain = keys.decrypt(data.take(data.remaining))
        val marker = plain.indexOfLast { it.toInt() != 0 }
        require(marker >= plain.size - 8 && plain.u8(marker) == 0x80)
        return ApduResponse(plain.copyOf(marker), sw)
    }

    enum class File(val id: Int, val tag: Int, val limit: Int) {
        SOD(29, 0x77, 65536), DG1(1, 0x61, 128), DG2(2, 0x75, IdentityDocument.PORTRAIT_LIMIT), DG11(11, 0x6B, 16384),
        DG7(7, 0x67, IdentityDocument.PORTRAIT_LIMIT),
    }

    fun file(file: File): ByteArray = requireNotNull(ChipFiles.readFile(file, ::send))

    internal fun readBinary(offset: Int, count: Int): ByteArray = ChipFiles.readBinary(offset, count, ::send)
}

internal typealias ChipCommand = (Int, Int, ByteArray, Int?) -> ApduResponse

internal object ChipFiles {
    private fun send(command: ChipCommand, ins: Int, parameters: Int, data: ByteArray = ByteArray(0), le: Int? = null) =
        command(ins, parameters, data, le)

    fun readFile(file: BacSession.File, command: ChipCommand): ByteArray? = documentStep(TravelDocumentFailure.INVALID_RESPONSE) {
        val selection = send(command, 0xA4, 0x020C, bytesOf(1, file.id))
        require(selection.data.isEmpty())
        if (file == BacSession.File.DG7 && selection.sw == 0x6A82) return@documentStep null
        if (!selection.isOk) throw TravelDocumentException(TravelDocumentFailure.FILE_UNAVAILABLE)
        var prefix = readBinary(0, 4, command)
        if (prefix.u8(1) == 0x83) prefix += readBinary(4, 1, command)
        val total = documentStep(TravelDocumentFailure.INVALID_DOCUMENT) {
            val reader = ChipReader(prefix)
            require(reader.tag() == file.tag)
            val length = reader.length()
            val size = prefix.size - reader.remaining + length
            require(length > 0 && size in prefix.size..file.limit)
            size
        }
        val bytes = prefix.copyOf(total)
        var offset = prefix.size
        while (offset < total) {
            val chunk = readBinary(offset, minOf(216, total - offset), command)
            chunk.copyInto(bytes, offset)
            offset += chunk.size
        }
        bytes
    }

    /** B0 accepts 15 offset bits. Larger offsets use B1 with DO54 and DO53 (§3.6.6). */
    fun readBinary(offset: Int, count: Int, command: ChipCommand): ByteArray {
        require(offset in 0 until BacSession.File.DG2.limit && count in 1..216)
        val odd = offset >= 0x8000
        val response = if (!odd) send(command, 0xB0, offset, le = count) else {
            val bytes = if (offset < 65536) bytesOf(offset ushr 8, offset)
                else bytesOf(offset ushr 16, offset ushr 8, offset)
            send(command, 0xB1, 0, Der.tlv(0x54, bytes), count + if (count < 128) 2 else 3)
        }
        require(response.isOk)
        val part = if (odd) ChipReader(response.data).only(0x53) else response.data
        require(part.size == count)
        return part
    }
}
