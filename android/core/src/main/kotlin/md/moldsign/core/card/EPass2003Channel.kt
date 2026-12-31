package md.moldsign.core

import java.io.Closeable
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

internal enum class EPass2003Cipher(val blockSize: Int) { AES128(16), TDEA(8) }

/** Exact ATR-bound AES/TDEA transport profiles. See docs/epass2003.md and the shared vectors. */
internal object EPass2003Crypto {
    fun crypt(data: ByteArray, key: ByteArray, iv: ByteArray = Aes.ZERO_IV, decrypt: Boolean = false): ByteArray {
        if (key.size != 16 || iv.size != 16 || data.size !in 16..4096 || data.size % 16 != 0) {
            throw CardError.Protocol("Invalid ePass2003 cipher input")
        }
        return if (decrypt) Aes(key).cbcDecrypt(data, iv) else Aes(key).cbcEncrypt(data, iv)
    }

    fun mac(message: ByteArray, key: ByteArray, iv: ByteArray = Aes.ZERO_IV): ByteArray {
        val blocks = crypt(Iso9797.pad(message), key, iv)
        return blocks.copyOfRange(blocks.size - 16, blocks.size - 8)
    }

    fun crypt(data: ByteArray, key: ByteArray, cipher: EPass2003Cipher, decrypt: Boolean = false): ByteArray {
        if (cipher == EPass2003Cipher.AES128) return crypt(data, key, decrypt = decrypt)
        if (key.size != 16 || data.size !in 8..4096 || data.size % 8 != 0) {
            throw CardError.Protocol("Invalid ePass2003 cipher input")
        }
        val expanded = key + key.copyOf(8)
        try {
            @Suppress("kotlin:S5547") // The token's legacy transport protocol prescribes TDEA.
            val engine = Cipher.getInstance("DESede/CBC/NoPadding")
            engine.init(if (decrypt) Cipher.DECRYPT_MODE else Cipher.ENCRYPT_MODE,
                SecretKeySpec(expanded, "DESede"), IvParameterSpec(ByteArray(8)))
            return engine.doFinal(data)
        } finally { expanded.fill(0) }
    }

    fun cryptogram(message: ByteArray, key: ByteArray, cipher: EPass2003Cipher): ByteArray {
        val blocks = crypt(Iso9797.pad(message, cipher.blockSize), key, cipher)
        return blocks.copyOfRange(blocks.size - cipher.blockSize, blocks.size - cipher.blockSize + 8)
    }

    fun mac(message: ByteArray, key: ByteArray, counter: ByteArray, cipher: EPass2003Cipher): ByteArray {
        if (counter.size != cipher.blockSize) throw CardError.Protocol("Invalid ePass2003 counter")
        if (cipher == EPass2003Cipher.AES128) return mac(message, key, counter)
        val blocks = Iso9797.pad(message, 8)
        for (i in 0 until 8) blocks[i] = (blocks[i].toInt() xor counter[i].toInt()).toByte()
        val last = blocks.takeLast(8).toByteArray()
        if (blocks.size > 8) {
            val k1 = key.copyOf(8) + key.copyOf(8)
            val prior = try { crypt(blocks.copyOf(blocks.size - 8), k1, cipher) } finally { k1.fill(0) }
            for (i in 0 until 8) last[i] = (last[i].toInt() xor prior[prior.size - 8 + i].toInt()).toByte()
        }
        return crypt(last, key, cipher)
    }

    /** External-key authentication, reference 1. Consume the mutable PIN even on failure. */
    fun answer(challenge: ByteArray, pin: CharArray): ByteArray {
        val key = ByteArray(24)
        try {
            if (challenge.size != 8 || !EPass2003Card.acceptsPIN(pin)) {
                throw CardError.Protocol("Unsupported ePass2003 PIN or challenge format")
            }
            val ascii = ByteArray(pin.size) { pin[it].code.toByte() }
            val digest = try { Sha.sha1(ascii) } finally { ascii.fill(0) }
            try {
                if (digest.size != 20) throw CardError.Protocol("ePass2003 PIN digest unavailable")
                digest.copyInto(key)
            } finally {
                digest.fill(0)
            }
            key[23] = pin.size.toByte()
            return encryptEPass2003Challenge(challenge, key)
        } finally {
            pin.fill('\u0000')
            key.fill(0)
        }
    }

    /**
     * The 24-byte material the holder-change write (INS E5) carries for the new PIN: SHA-1 of the raw
     * value plus its big-endian byte count. Consume the mutable PIN and wipe the result after use.
     */
    fun pinHash(pin: CharArray): ByteArray {
        val output = ByteArray(24)
        try {
            if (!EPass2003Card.acceptsPIN(pin)) throw CardError.Protocol("Unsupported ePass2003 PIN format")
            val ascii = ByteArray(pin.size) { pin[it].code.toByte() }
            val digest = try { Sha.sha1(ascii) } finally { ascii.fill(0) }
            try {
                if (digest.size != 20) throw CardError.Protocol("ePass2003 PIN digest unavailable")
                digest.copyInto(output)
            } finally {
                digest.fill(0)
            }
            output[20] = (pin.size ushr 24).toByte()
            output[21] = (pin.size ushr 16).toByte()
            output[22] = (pin.size ushr 8).toByte()
            output[23] = pin.size.toByte()
            return output
        } finally {
            pin.fill('\u0000')
        }
    }
}

/** One command/response pair per counter. Any failure invalidates this channel. */
internal class EPass2003Channel(private val transport: ApduTransport) : Closeable {
    private val key: ByteArray
    private val cipher: EPass2003Cipher
    private val counter: ByteArray
    private var ready = false

    init {
        if (!EPass2003Card.matches(transport.answerToReset()) || !transport.supportsExtendedApdus()) {
            throw UnsupportedTokenException(TokenFamily.EPASS2003)
        }
        val profile = transport.transmit("00CA018600".decodeHex())
        cipher = cipherFor(profile) ?: throw CardError.Protocol("Unsupported ePass2003 secure messaging profile")
        if ((transport.answerToReset().contentEquals(EPass2003Card.ATR)) != (cipher == EPass2003Cipher.AES128)) {
            throw CardError.Protocol("Unsupported ePass2003 secure messaging profile")
        }
        counter = ByteArray(cipher.blockSize)

        val host = ByteArray(8).also { SecureRandom().nextBytes(it) }
        val setup = handshake(host, transport.transmit("8050000008".decodeHex() + host), cipher)
        key = setup.key
        try {
            if (!transport.transmit(setup.command).contentEquals(bytesOf(0x90, 0))) invalidMac()
            setup.command.copyInto(counter, startIndex = setup.command.size - 8)
            ready = true
        } finally {
            if (!ready) close()
        }
    }

    /**
     * [cla] is 0x0C for ISO commands; the proprietary key write (INS E5) uses 0x8C, as captured.
     * Empty data with no Le is the case-1 remaining probe. An authenticated card refusal (a verified
     * non-9000 status, e.g. the probe's 63Cx) leaves the session in sync and restores ready.
     */
    fun send(ins: Int, p1: Int, p2: Int, data: ByteArray = byteArrayOf(), le: Int? = null, cla: Int = 0x0C): ByteArray {
        if (!ready) throw CardError.CardNotResponding()
        ready = false
        try {
            for (i in counter.indices.reversed()) {
                counter[i]++
                if (counter[i].toInt() != 0) break
            }
            val command = wrap(bytesOf(cla, ins, p1, p2), data, le, key, counter, cipher)
            val result = try {
                unwrap(transport.transmit(command), key, counter, cipher)
            } catch (refusal: CardError.UnexpectedStatus) {
                // unwrap verifies the MAC and counter before reporting a card status, so an
                // authenticated refusal leaves the session in sync.
                ready = true
                throw refusal
            }
            ready = true
            return result
        } finally {
            if (!ready) close()
        }
    }

    override fun close() {
        ready = false
        key.fill(0)
        counter.fill(0)
    }

    internal class Handshake(val command: ByteArray, val key: ByteArray)

    companion object {
        private fun invalidMac(): Nothing = throw CardError.SmOutOfSync("Unauthenticated ePass2003 reply")

        fun cipherFor(profile: ByteArray): EPass2003Cipher? {
            if (profile.size < 19 || !profile.copyOfRange(3, 5).contentEquals("8102".decodeHex()) ||
                !profile.copyOfRange(7, 17).contentEquals("82010083020000840101".decodeHex()) ||
                !profile.takeLast(2).toByteArray().contentEquals(bytesOf(0x90, 0))) return null
            if (profile.size == 19 && profile.copyOf(3).contentEquals("800101".decodeHex())) return EPass2003Cipher.AES128
            if (profile.size == 37 && profile.copyOf(3).contentEquals("800100".decodeHex()) &&
                profile.copyOfRange(17, 19).contentEquals("850A".decodeHex()) &&
                profile.copyOfRange(29, 35).contentEquals("860100870101".decodeHex())) return EPass2003Cipher.TDEA
            return null
        }

        fun handshake(host: ByteArray, response: ByteArray, cipher: EPass2003Cipher = EPass2003Cipher.AES128): Handshake {
            if (host.size != 8 || response.size != 30 || response.u8(28) != 0x90 || response.u8(29) != 0) {
                throw CardError.CardNotResponding()
            }
            val card = response.copyOfRange(12, 20)
            val input = card.copyOfRange(4, 8) + host.copyOfRange(0, 4) +
                card.copyOfRange(0, 4) + host.copyOfRange(4, 8)
            // The ePass2003 public transport key authenticates the protocol, not the holder.
            val key = ByteArray(16)
            for (start in 0 until 16 step cipher.blockSize) {
                EPass2003Crypto.crypt(input.copyOfRange(start, start + cipher.blockSize),
                    ByteArray(16) { (it + 1).toByte() }, cipher).copyInto(key, start)
            }
            if (!MessageDigest.isEqual(response.copyOfRange(20, 28), EPass2003Crypto.cryptogram(host + card, key, cipher))) {
                key.fill(0)
                invalidMac()
            }
            val command = "8482030010".decodeHex() + EPass2003Crypto.cryptogram(card + host, key, cipher)
            return Handshake(command + EPass2003Crypto.cryptogram(command, key, cipher), key)
        }

        fun wrap(header: ByteArray, data: ByteArray, le: Int?, key: ByteArray, counter: ByteArray,
                 cipher: EPass2003Cipher = EPass2003Cipher.AES128): ByteArray {
            // Empty data with no Le is the case-1 remaining probe; it carries only the authenticated header.
            if (header.size != 4 || data.size > 256 || (le != null && le !in 0..65535)) {
                throw CardError.Protocol("Invalid ePass2003 command")
            }
            var objects = byteArrayOf()
            if (data.isNotEmpty()) {
                val padded = Iso9797.pad(data, cipher.blockSize)
                val encrypted = try { EPass2003Crypto.crypt(padded, key, cipher) } finally { padded.fill(0) }
                objects += Der.tlv(0x87, bytesOf(1) + encrypted)
            }
            val tail = when {
                le == null -> byteArrayOf()
                le > 255 -> bytesOf(le ushr 8, le)
                else -> bytesOf(le)
            }
            if (le != null) objects += Der.tlv(0x97, tail)
            val tag = EPass2003Crypto.mac(Iso9797.pad(header, cipher.blockSize) + objects, key, counter, cipher)
            objects += Der.tlv(0x8E, tag)
            // ISO 7816 requires Lc and outer Le to use the same short/extended format.
            // DO97 retains the original expected length and its authenticated encoding.
            val extended = objects.size > 255 || (le ?: 0) > 255
            val length = if (extended) bytesOf(0, objects.size ushr 8, objects.size) else bytesOf(objects.size)
            val outerLe = if (extended && tail.size == 1) bytesOf(0) + tail else tail
            return header + length + objects + outerLe
        }

        fun unwrap(response: ByteArray, key: ByteArray, counter: ByteArray,
                   cipher: EPass2003Cipher = EPass2003Cipher.AES128): ByteArray {
            if (response.size !in 16..2048) invalidMac()
            val end = response.size - 16
            // Require authenticated 99 02 SW, 8E 08 tag and a matching outer status, including on failure.
            if (response.u8(end) != 0x99 || response.u8(end + 1) != 2 ||
                response.u8(end + 4) != 0x8E || response.u8(end + 5) != 8 ||
                response[end + 2] != response[end + 14] || response[end + 3] != response[end + 15]
            ) invalidMac()
            val expected = EPass2003Crypto.mac(response.copyOf(end + 4), key, counter, cipher)
            if (!MessageDigest.isEqual(response.copyOfRange(end + 6, end + 14), expected)) invalidMac()
            val status = (response.u8(end + 2) shl 8) or response.u8(end + 3)
            if (status != 0x9000) throw CardError.UnexpectedStatus(status, "ePass2003")
            if (end == 0) return byteArrayOf()

            val field = try { Der.read(response.copyOf(end)) } catch (_: CardError.Format) { invalidMac() }
            if (field.tag != 0x87 || field.end != end || field.length < cipher.blockSize + 1 ||
                (field.length - 1) % cipher.blockSize != 0 || response.u8(field.contentOffset) != 1
            ) invalidMac()
            val encrypted = response.copyOfRange(field.contentOffset + 1, end)
            val plain = EPass2003Crypto.crypt(encrypted, key, cipher, decrypt = true)
            val marker = plain.indexOfLast { it.toInt() != 0 }
            if (marker < 0 || marker < plain.size - cipher.blockSize || plain.u8(marker) != 0x80) invalidMac()
            return plain.copyOf(marker)
        }
    }
}
