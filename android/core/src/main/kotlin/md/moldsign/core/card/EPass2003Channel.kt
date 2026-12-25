package md.moldsign.core

import java.io.Closeable
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** AES-128 transport profile used by the STISC ePass2003. See docs/epass2003.md. */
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

    /** External-key authentication, reference 1. Keep the PIN out of immutable strings. */
    fun answer(challenge: ByteArray, pin: CharArray): ByteArray {
        if (challenge.size != 8 || !EPass2003Card.acceptsPIN(pin)) {
            throw CardError.Protocol("Unsupported ePass2003 PIN or challenge format")
        }
        val ascii = ByteArray(pin.size) { pin[it].code.toByte() }
        val key = ByteArray(24)
        try {
            val digest = MessageDigest.getInstance("SHA-1")
            digest.update(ascii)
            if (digest.digest(key, 0, 20) != 20) throw CardError.Protocol("ePass2003 PIN digest unavailable")
            key[23] = ascii.size.toByte()
            val cipher = Cipher.getInstance("DESede/CBC/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "DESede"), IvParameterSpec(ByteArray(8)))
            return cipher.doFinal(challenge)
        } finally {
            ascii.fill(0)
            key.fill(0)
        }
    }
}

/** One command/response pair per counter. Any failure invalidates this channel. */
internal class EPass2003Channel(private val transport: ApduTransport) : Closeable {
    private val key: ByteArray
    private val counter = ByteArray(16)
    private var ready = false

    init {
        if (!EPass2003Card.matches(transport.answerToReset()) || !transport.supportsExtendedApdus()) {
            throw UnsupportedTokenException(TokenFamily.EPASS2003)
        }
        val profile = transport.transmit("00CA018600".decodeHex())
        if (profile.size != 19 || !profile.copyOfRange(0, 5).contentEquals("8001018102".decodeHex()) ||
            !profile.copyOfRange(7, 19).contentEquals("820100830200008401019000".decodeHex())
        ) throw CardError.Protocol("Unsupported ePass2003 secure messaging profile")

        val host = ByteArray(8).also { SecureRandom().nextBytes(it) }
        val setup = handshake(host, transport.transmit("8050000008".decodeHex() + host))
        key = setup.key
        try {
            if (!transport.transmit(setup.command).contentEquals(bytesOf(0x90, 0))) invalidMac()
            setup.command.copyInto(counter, startIndex = setup.command.size - 8)
            ready = true
        } finally {
            if (!ready) close()
        }
    }

    fun send(ins: Int, p1: Int, p2: Int, data: ByteArray = byteArrayOf(), le: Int? = null): ByteArray {
        if (!ready) throw CardError.CardNotResponding()
        ready = false
        try {
            for (i in counter.indices.reversed()) {
                counter[i]++
                if (counter[i].toInt() != 0) break
            }
            val command = wrap(bytesOf(0x0C, ins, p1, p2), data, le, key, counter)
            val result = unwrap(transport.transmit(command), key, counter)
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

        fun handshake(host: ByteArray, response: ByteArray): Handshake {
            if (host.size != 8 || response.size != 30 || response.u8(28) != 0x90 || response.u8(29) != 0) {
                throw CardError.CardNotResponding()
            }
            val card = response.copyOfRange(12, 20)
            val input = card.copyOfRange(4, 8) + host.copyOfRange(0, 4) +
                card.copyOfRange(0, 4) + host.copyOfRange(4, 8)
            // The ePass2003 public transport key authenticates the protocol, not the holder.
            val key = EPass2003Crypto.crypt(input, ByteArray(16) { (it + 1).toByte() })
            if (!MessageDigest.isEqual(response.copyOfRange(20, 28), EPass2003Crypto.mac(host + card, key))) {
                key.fill(0)
                invalidMac()
            }
            val command = "8482030010".decodeHex() + EPass2003Crypto.mac(card + host, key)
            return Handshake(command + EPass2003Crypto.mac(command, key), key)
        }

        fun wrap(header: ByteArray, data: ByteArray, le: Int?, key: ByteArray, counter: ByteArray): ByteArray {
            if (header.size != 4 || data.size > 256 || (data.isEmpty() && le == null) || (le != null && le !in 0..65535)) {
                throw CardError.Protocol("Invalid ePass2003 command")
            }
            var objects = byteArrayOf()
            if (data.isNotEmpty()) {
                val padded = Iso9797.pad(data)
                val cipher = try { EPass2003Crypto.crypt(padded, key) } finally { padded.fill(0) }
                objects += Der.tlv(0x87, bytesOf(1) + cipher)
            }
            val tail = when {
                le == null -> byteArrayOf()
                le > 255 -> bytesOf(le ushr 8, le)
                else -> bytesOf(le)
            }
            if (le != null) objects += Der.tlv(0x97, tail)
            val tag = EPass2003Crypto.mac(Iso9797.pad(header) + objects, key, counter)
            objects += Der.tlv(0x8E, tag)
            val length = if (objects.size > 255) bytesOf(0, objects.size ushr 8, objects.size) else bytesOf(objects.size)
            return header + length + objects + tail
        }

        fun unwrap(response: ByteArray, key: ByteArray, counter: ByteArray): ByteArray {
            if (response.size !in 16..2048) invalidMac()
            val end = response.size - 16
            // Require authenticated 99 02 SW, 8E 08 tag and a matching outer status, including on failure.
            if (response.u8(end) != 0x99 || response.u8(end + 1) != 2 ||
                response.u8(end + 4) != 0x8E || response.u8(end + 5) != 8 ||
                response[end + 2] != response[end + 14] || response[end + 3] != response[end + 15]
            ) invalidMac()
            val expected = EPass2003Crypto.mac(response.copyOf(end + 4), key, counter)
            if (!MessageDigest.isEqual(response.copyOfRange(end + 6, end + 14), expected)) invalidMac()
            val status = (response.u8(end + 2) shl 8) or response.u8(end + 3)
            if (status != 0x9000) throw CardError.UnexpectedStatus(status, "ePass2003")
            if (end == 0) return byteArrayOf()

            val field = try { Der.read(response.copyOf(end)) } catch (_: CardError.Format) { invalidMac() }
            if (field.tag != 0x87 || field.end != end || field.length < 17 ||
                (field.length - 1) % 16 != 0 || response.u8(field.contentOffset) != 1
            ) invalidMac()
            val cipher = response.copyOfRange(field.contentOffset + 1, end)
            val plain = EPass2003Crypto.crypt(cipher, key, decrypt = true)
            val marker = plain.indexOfLast { it.toInt() != 0 }
            if (marker < plain.size - 16 || plain.u8(marker) != 0x80) invalidMac()
            return plain.copyOf(marker)
        }
    }
}
