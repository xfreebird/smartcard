package md.moldsign.core.phonesigner

import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Base64

/**
 * What the computer shows as a QR code and the phone scans (spec/phone-signer.md §2). It carries the
 * computer's public key and a one-time secret; nothing in it is useful after pairing.
 */
class PhoneSignerPairingOffer(
    /** Compressed P-256 point, 33 bytes. */
    val computerKey: ByteArray,
    val secret: ByteArray,
    computerName: String,
) {
    val computerName: String = PhoneSigner.deviceName(computerName)

    companion object {
        const val SCHEME = "esemnbun"
        const val HOST = "pair"
        const val SECRET_BYTES = 16

        /** A shown code stops working after this long. */
        const val LIFETIME_MS = 300_000L

        /** True for any link of the pairing kind, valid or not: the app answers it instead of ignoring it. */
        fun isPairingLink(url: String): Boolean = query(url) != null

        /** Null for anything that is not exactly a version-1 pairing link. */
        fun parse(url: String): PhoneSignerPairingOffer? {
            val items = query(url)?.split('&')?.mapNotNull { item ->
                val name = percentDecode(item.substringBefore('=')) ?: return null
                val value = if ('=' in item) percentDecode(item.substringAfter('=')) ?: return null else return@mapNotNull null
                name to value
            } ?: return null
            fun value(name: String): String? = items.firstOrNull { it.first == name }?.second
            if (value("v") != PhoneSigner.PROTOCOL_VERSION.toString()) return null
            val key = value("k")?.let(::base64Url)?.takeIf(PhoneSignerPrimitives::isPoint) ?: return null
            val secret = value("s")?.let(::base64Url)?.takeIf { it.size == SECRET_BYTES } ?: return null
            val name = value("n")?.takeIf { it.isNotEmpty() && PhoneSigner.scalarCount(it) <= PhoneSigner.MAX_NAME_LENGTH }
                ?: return null
            return PhoneSignerPairingOffer(key, secret, name)
        }

        /** The part after `esemnbun://pair?`, without a fragment. */
        private fun query(url: String): String? {
            val prefix = "$SCHEME://$HOST"
            if (!url.regionMatches(0, prefix, 0, prefix.length, ignoreCase = true)) return null
            val rest = url.substring(prefix.length).removePrefix("/")
            return if (rest.startsWith("?")) rest.substring(1).substringBefore('#') else null
        }

        /** `%XX` sequences as UTF-8; a plus sign stays a plus sign, as in the links the computers write. */
        private fun percentDecode(text: String): String? {
            val bytes = java.io.ByteArrayOutputStream(text.length)
            var index = 0
            while (index < text.length) {
                val character = text[index]
                if (character == '%') {
                    if (index + 2 >= text.length) return null
                    val high = Character.digit(text[index + 1], 16)
                    val low = Character.digit(text[index + 2], 16)
                    if (high < 0 || low < 0) return null
                    bytes.write(high shl 4 or low)
                    index += 3
                } else {
                    val scalar = text.codePointAt(index)
                    bytes.write(String(Character.toChars(scalar)).toByteArray(Charsets.UTF_8))
                    index += Character.charCount(scalar)
                }
            }
            return try {
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
            } catch (_: Exception) {
                null
            }
        }

        private fun base64Url(text: String): ByteArray? {
            var value = text.replace('-', '+').replace('_', '/')
            while (value.length % 4 != 0) value += "="
            return try { Base64.getDecoder().decode(value) } catch (_: IllegalArgumentException) { null }
        }
    }
}

/** A paired computer, as the phone stores it. Only public material. */
class PhoneSignerPeer(
    /** Compressed P-256 public key, 33 bytes. */
    val key: ByteArray,
    val name: String,
    /** Milliseconds since the epoch. */
    val pairedAt: Long = System.currentTimeMillis(),
) {
    val id: String get() = Base64.getEncoder().encodeToString(key)

    fun named(name: String) = PhoneSignerPeer(key, name, pairedAt)

    override fun equals(other: Any?): Boolean =
        other is PhoneSignerPeer && key.contentEquals(other.key) && name == other.name && pairedAt == other.pairedAt

    override fun hashCode(): Int = key.contentHashCode()
}

/**
 * Length-prefixed records over a byte pipe that delivers arbitrary chunks in order (Bluetooth GATT writes and
 * notifications). Two-byte big-endian length, then the record.
 */
class PhoneSignerRecordStream {
    class Oversized : Exception("Record length outside the contract")

    private var buffer = ByteArray(0)

    /**
     * Adds received bytes and returns every record they complete. Throws on a length the contract forbids; the
     * link is then closed, because nothing after it can be trusted to line up.
     */
    fun append(chunk: ByteArray): List<ByteArray> {
        buffer += chunk
        val records = mutableListOf<ByteArray>()
        while (buffer.size >= 2) {
            val length = (buffer[0].toInt() and 0xFF shl 8) or (buffer[1].toInt() and 0xFF)
            if (length == 0 || length > MAX_RECORD_BYTES) { buffer = ByteArray(0); throw Oversized() }
            if (buffer.size < 2 + length) break
            records += buffer.copyOfRange(2, 2 + length)
            buffer = buffer.copyOfRange(2 + length, buffer.size)
        }
        return records
    }

    companion object {
        const val MAX_RECORD_BYTES = 16 * 1024

        fun frame(record: ByteArray): ByteArray {
            if (record.isEmpty() || record.size > MAX_RECORD_BYTES) throw Oversized()
            return byteArrayOf((record.size shr 8).toByte(), (record.size and 0xFF).toByte()) + record
        }

        /** [frame] of [record] cut into pieces of at most [size] bytes. */
        fun chunks(record: ByteArray, size: Int): List<ByteArray> {
            val framed = frame(record)
            val step = maxOf(1, size)
            return (framed.indices step step).map { start -> framed.copyOfRange(start, minOf(start + step, framed.size)) }
        }
    }
}
