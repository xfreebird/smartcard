package md.moldsign.core

import java.security.cert.X509Certificate
import java.security.interfaces.RSAPublicKey
import java.util.zip.DataFormatException
import java.util.zip.Inflater

/**
 * Public IDPrime minidriver objects. Join file name, container slot and key map explicitly.
 * The directory order, holder name and subject key are never used to infer a key or a PIN.
 */
internal object IDPrimeObjects {
    private const val SLOT_SIZE = 86
    private const val ENTRY_SIZE = 21
    private const val CERT_LIMIT = 8192
    private const val MAX_CERTS = 32
    private val reserved = setOf(0, 5, 0x0101, 0x0201, 0x0202, 0x0203, 0x0204, 0x3F00, 0x3FFF, 0xFFFF)

    data class Key(val reference: Int, val pin: Int)
    data class Binding(val slot: Int, val exchange: Boolean, val fid: Int, val key: Key)
    class Identity(val binding: Binding, val leaf: X509Certificate, val bits: Int, private val container: ByteArray) {
        fun sameBinding(other: Identity) = binding == other.binding && container.contentEquals(other.container)
    }
    private class Entry(val slot: Int, val exchange: Boolean, val fid: Int, val size: Int)

    private fun invalid(): Nothing = throw CardError.Protocol("Invalid or ambiguous SafeNet signing objects")
    private fun ByteArray.be16(i: Int): Int = (u8(i) shl 8) or u8(i + 1)
    private fun ByteArray.le16(i: Int): Int = u8(i) or (u8(i + 1) shl 8)

    fun read(profile: IDPrimeProfile, file: (fid: Int, byPath: Boolean, limit: Int) -> ByteArray): List<Identity> {
        // The map preserves deleted slots. A certificate number is an absolute slot number.
        val slots = file(0x0204, true, SLOT_SIZE * 100)
        if (slots.size % SLOT_SIZE != 0) invalid()
        val mapped = if (profile == IDPrimeProfile.MD940) keyMap(file(5, true, 8 * 256)) else emptyMap()
        val entries = directory(file(0x0101, true, 8192))
        val references = mutableSetOf<Int>()
        val certificates = mutableSetOf<String>()
        return entries.mapNotNull { entry ->
            val slot = entry.slot * SLOT_SIZE
            if (slot >= slots.size || slots.u8(slot) == 0 || slots.u8(slot + 80) and 1 == 0)
                return@mapNotNull null
            val key = when (profile) {
                IDPrimeProfile.MD930 -> Key((if (entry.exchange) 0x10 else 0x11) + 2 * entry.slot, 0x11)
                IDPrimeProfile.MD930_PLUS -> Key(0x10 + 2 * entry.slot, 0x11)
                IDPrimeProfile.MD940 -> mapped[entry.slot] ?: return@mapNotNull null
            }
            if (!references.add(key.reference)) invalid()
            val bytes = file(entry.fid, false, CERT_LIMIT)
            val der = uncompress(bytes)
            if (entry.size != 0 && entry.size != bytes.size && entry.size != der.size) invalid()
            if (!certificates.add(Sha.sha256(der).toHex())) invalid()
            val leaf = UsbTokenTrust.certificate(der)
            val publicKey = leaf.publicKey as? RSAPublicKey ?: return@mapNotNull null
            val bits = publicKey.modulus.bitLength()
            val usage = leaf.keyUsage
            val supported = bits == 2048 || bits == 4096 || (bits == 3072 && profile != IDPrimeProfile.MD930)
            if (!supported || leaf.version != 3 || leaf.basicConstraints >= 0 ||
                (usage?.getOrNull(0) != true && usage?.getOrNull(1) != true)) return@mapNotNull null
            // Pin rsaEncryption with exponent 65537. An RSA-PSS certificate cannot authorize PKCS#1 v1.5.
            val rsa = Der.seq(Der.tlv(2, publicKey.modulus.toByteArray()), Der.tlv(2, bytesOf(1, 0, 1)))
            val spki = Der.seq("300D06092A864886F70D0101010500".decodeHex(), Der.tlv(3, bytesOf(0) + rsa))
            if (!publicKey.encoded.contentEquals(spki)) return@mapNotNull null
            val declared = slots.le16(slot + if (entry.exchange) 84 else 82)
            if (declared != 0 && declared != bits) invalid()
            Identity(Binding(entry.slot, entry.exchange, entry.fid, key), leaf, bits,
                slots.copyOfRange(slot, slot + SLOT_SIZE))
        }
    }

    private fun keyMap(bytes: ByteArray): Map<Int, Key> {
        if (bytes.size % 8 != 0) invalid()
        val keys = mutableMapOf<Int, Key>()
        val references = mutableSetOf<Int>()
        for (start in bytes.indices step 8) {
            if (bytes.u8(start) == 0) continue
            val reference = bytes.u8(start + 1)
            val slot = bytes.u8(start + 2)
            val pin = when (bytes.u8(start + 7)) {
                1 -> 0x11
                3 -> 0x83
                else -> invalid()
            }
            if (reference !in 1..254 || !references.add(reference) || keys.put(slot, Key(reference, pin)) != null)
                invalid()
        }
        return keys
    }

    private fun directory(bytes: ByteArray): List<Entry> {
        val count = bytes.u8(0)
        val end = 1 + count * ENTRY_SIZE
        if (count == 0 || end > bytes.size || (end until bytes.size).any { bytes.u8(it) != 0 }) invalid()
        val entries = mutableListOf<Entry>()
        val files = mutableSetOf<Int>()
        val names = mutableSetOf<Pair<Int, Boolean>>()
        for (i in 1 until end step ENTRY_SIZE) {
            val fid = bytes.be16(i)
            if (!files.add(fid)) invalid()
            if (String(bytes, i + 12, 4, Charsets.US_ASCII) != "mscp") continue
            val exchange = when (String(bytes, i + 4, 3, Charsets.US_ASCII)) {
                "kxc" -> true
                "ksc" -> false
                else -> continue
            }
            val tens = bytes.u8(i + 7) - '0'.code
            val units = bytes.u8(i + 8) - '0'.code
            if (tens !in 0..9 || units !in 0..9 || bytes.be16(i + 2) > CERT_LIMIT ||
                (9..11).any { bytes.u8(i + it) != 0 } || (16..19).any { bytes.u8(i + it) != 0 }) invalid()
            val slot = 10 * tens + units
            if (fid in reserved || entries.size == MAX_CERTS || !names.add(slot to exchange)) invalid()
            entries += Entry(slot, exchange, fid, bytes.be16(i + 2))
        }
        return entries
    }

    /** 01 00, uncompressed little-endian length, then one complete zlib stream. */
    private fun uncompress(bytes: ByteArray): ByteArray {
        if (bytes.size < 2 || bytes.be16(0) != 0x0100) return bytes
        if (bytes.size <= 4) invalid()
        val expected = bytes.le16(2)
        if (expected !in 1..CERT_LIMIT) invalid()
        val inflater = Inflater()
        try {
            inflater.setInput(bytes, 4, bytes.size - 4)
            val expanded = ByteArray(expected + 1)
            val length = inflater.inflate(expanded)
            if (length != expected || !inflater.finished() || inflater.remaining != 0) invalid()
            return expanded.copyOf(expected)
        } catch (_: DataFormatException) {
            invalid()
        } finally {
            inflater.end()
        }
    }
}
