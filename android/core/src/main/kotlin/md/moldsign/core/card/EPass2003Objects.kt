package md.moldsign.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

private typealias CastleAttributes = Map<Int, ByteArray>

/** A certificate and its verified Castle key pair. Handles are never followed as file identifiers. */
internal class EPass2003Objects private constructor(
    val leaf: X509Certificate,
    val privateHandle: Int,
    private val publicHandle: Int,
    private val canSign: Boolean,
) {
    val certificate: ByteArray = leaf.encoded

    private enum class Kind(val prefix: String, val firstFID: Int, val objectClass: Int) {
        CERTIFICATE("cert", 0x24C0, 1), PUBLIC("pubk", 0x2480, 2), PRIVATE("prvk", 0x24A0, 3),
    }

    private class File(val fid: Int, val size: Int)

    private class Directory {
        val files = Kind.entries.associateWith { mutableListOf<File>() }
        var containerMap: File? = null
    }

    companion object {
        private const val MAP_FID = 0x2420
        // There are seven supported private key handles, A020 through A0E0 in steps of 20 hex.
        private const val MAX_CONTAINERS = 7
        private const val CLASS = 0
        private const val VALUE = 0x11
        private const val CERTIFICATE_TYPE = 0x80
        private const val KEY_TYPE = 0x100
        private const val ID = 0x102
        private const val SIGN = 0x108
        private const val MODULUS = 0x120
        private const val MODULUS_BITS = 0x121
        private const val EXPONENT = 0x122
        private const val ALWAYS_AUTHENTICATE = 0x202
        private const val HANDLE = 0x80000100.toInt()

        private fun invalidDirectory(): Nothing = throw CardError.Protocol("Unsupported ePass2003 directory layout")
        private fun invalidObject(): Nothing = throw CardError.Protocol("Invalid ePass2003 object metadata")
        private fun invalidIdentity(): Nothing = throw CardError.Protocol("No matching ePass2003 signing certificate and RSA key")

        /** Validate the complete directory before using any FID or file length. */
        private fun parseDirectory(bytes: ByteArray): Directory {
            if (bytes.size != 1500) invalidDirectory()
            val table = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            fun word(i: Int) = table.getShort(i).toInt() and 0xFFFF
            val prefix = "pkcs11".toByteArray()
            val internalFolder = "internal".toByteArray()
            val mapName = "containermap".toByteArray()
            val result = Directory()
            val names = mutableSetOf<String>()
            val ids = mutableSetOf<Int>()
            for (i in bytes.indices step 30) {
                val fid = word(i)
                if (fid == 0xFFFF) continue // directory label
                val folder = bytes.copyOfRange(i + 2, i + 12)
                val name = bytes.copyOfRange(i + 12, i + 25)
                val kind = Kind.entries.firstOrNull { fid in it.firstFID until it.firstFID + 32 }
                val map = folder.copyOf(8).contentEquals(internalFolder) && name.copyOf(12).contentEquals(mapName)
                if (kind == null && fid != MAP_FID && !map && !folder.copyOf(6).contentEquals(prefix)) continue
                val used = word(i + 26)
                if (!ids.add(fid) || used !in 1..4096 || used > word(i + 28)) invalidDirectory()
                val file = File(fid, used)
                if (fid == MAP_FID || map) {
                    if (fid != MAP_FID || !folder.contentEquals(internalFolder.copyOf(10)) || !name.contentEquals(mapName.copyOf(13))) {
                        invalidDirectory()
                    }
                    result.containerMap = file
                } else {
                    if (kind == null || !folder.contentEquals(prefix.copyOf(10)) ||
                        !name.copyOf(4).contentEquals(kind.prefix.toByteArray()) ||
                        (4..7).any { name.u8(it) !in 0x30..0x39 } || (8..12).any { name.u8(it) != 0 } ||
                        !names.add(String(name, 0, 8, Charsets.US_ASCII))
                    ) invalidDirectory()
                    result.files.getValue(kind) += file
                }
            }
            val count = result.files.getValue(Kind.CERTIFICATE).size
            if (count !in 1..MAX_CONTAINERS || result.files.values.any { it.size != count }) invalidDirectory()
            return result
        }

        /** CKA_CLASS is the first attribute. Reject duplicate and truncated values even for unknown types. */
        private fun attributes(data: ByteArray): CastleAttributes {
            val input = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
            val attributes = mutableMapOf<Int, ByteArray>()
            while (input.hasRemaining()) {
                if (input.remaining() < 8) invalidObject()
                val type = input.int
                val length = input.int
                if ((attributes.isEmpty() && type != CLASS) || type in attributes || length !in 0..input.remaining()) {
                    invalidObject()
                }
                attributes[type] = ByteArray(length).also { input.get(it) }
            }
            return attributes
        }

        private fun CastleAttributes.number(type: Int): Int {
            val value = get(type)?.takeIf { it.size == 4 } ?: invalidObject()
            return ByteBuffer.wrap(value).order(ByteOrder.LITTLE_ENDIAN).int
        }

        private fun CastleAttributes.flag(type: Int): Boolean = when (get(type)?.singleOrNull()?.toInt()) {
            0 -> false
            1 -> true
            else -> invalidObject()
        }

        /** File order and numeric suffixes do not identify a key. Use each CKA_ID exactly once per class. */
        fun load(directory: ByteArray, read: (Int, Int) -> ByteArray): List<EPass2003Objects> {
            val index = parseDirectory(directory)
            fun contents(file: File) = read(file.fid, file.size).also { if (it.size != file.size) invalidObject() }
            fun byId(kind: Kind): Map<ByteBuffer, CastleAttributes> {
                val objects = mutableMapOf<ByteBuffer, CastleAttributes>()
                for (file in index.files.getValue(kind).sortedBy { it.fid }) {
                    val attributes = attributes(contents(file))
                    val id = attributes[ID] ?: invalidIdentity()
                    if (attributes.number(CLASS) != kind.objectClass || id.size !in 1..64 || id.all { it.toInt() == 0 } ||
                        objects.put(ByteBuffer.wrap(id), attributes) != null
                    ) invalidIdentity()
                }
                return objects
            }
            val certificates = byId(Kind.CERTIFICATE)
            val publicKeys = byId(Kind.PUBLIC)
            val privateKeys = byId(Kind.PRIVATE)
            if (certificates.keys != publicKeys.keys || certificates.keys != privateKeys.keys) invalidIdentity()
            val pairs = certificates.map { (id, cert) -> pair(cert, publicKeys.getValue(id), privateKeys.getValue(id)) }
            if (pairs.distinctBy { it.privateHandle }.size != pairs.size ||
                pairs.distinctBy { it.publicHandle }.size != pairs.size ||
                pairs.distinctBy { ByteBuffer.wrap(it.certificate) }.size != pairs.size
            ) invalidIdentity()
            // Keep the original single-container exchange unchanged. A map can only confirm direct handles.
            if (pairs.size > 1) index.containerMap?.let { verifyMap(contents(it), pairs) }
            return pairs.filter { it.canSign }.ifEmpty { invalidIdentity() }
        }

        private fun pair(cert: CastleAttributes, pub: CastleAttributes, priv: CastleAttributes): EPass2003Objects {
            val publicHandle = pub.number(HANDLE)
            val privateHandle = priv.number(HANDLE)
            if (cert.number(CERTIFICATE_TYPE) != 0 || pub.number(KEY_TYPE) != 0 || priv.number(KEY_TYPE) != 0 ||
                publicHandle !in 0x8000..0x8FFF || privateHandle !in 0xA020..0xA0FF ||
                publicHandle % 0x20 != 0 || privateHandle % 0x20 != 0
            ) invalidIdentity()
            val modulus = pub[MODULUS] ?: invalidIdentity()
            val exponent = bytesOf(1, 0, 1)
            if (modulus.size != 256 || modulus.u8(0) < 0x80 || !priv[MODULUS].contentEquals(modulus) ||
                pub.number(MODULUS_BITS) != 2048 || !pub[EXPONENT].contentEquals(exponent) ||
                (EXPONENT in priv && !priv[EXPONENT].contentEquals(exponent))
            ) invalidIdentity()

            val leaf = parseCertificate(cert[VALUE] ?: invalidIdentity())
            val rsaKey = Der.seq(Der.tlv(2, bytesOf(0) + modulus), Der.tlv(2, exponent))
            val expectedKey = Der.seq("300D06092A864886F70D0101010500".decodeHex(), Der.tlv(3, bytesOf(0) + rsaKey))
            if (leaf.version != 3 || !leaf.publicKey.encoded.contentEquals(expectedKey)) {
                invalidIdentity()
            }
            val usage = leaf.keyUsage
            val sign = priv.flag(SIGN)
            val alwaysAuthenticate = priv.flag(ALWAYS_AUTHENTICATE)
            val canSign = sign && !alwaysAuthenticate && leaf.basicConstraints < 0 &&
                (usage == null || usage.getOrNull(0) == true || usage.getOrNull(1) == true)
            return EPass2003Objects(leaf, privateHandle, publicHandle, canSign)
        }

        /** 32-byte header, then 24-byte records containing little-endian private and public handles. */
        private fun verifyMap(bytes: ByteArray, pairs: List<EPass2003Objects>) {
            if (bytes.size < 56) invalidDirectory()
            val records = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val remaining = pairs.associate { it.privateHandle to it.publicHandle }.toMutableMap()
            var pos = 32
            while (pos + 24 <= bytes.size) {
                val privateHandle = records.getInt(pos)
                val publicHandle = records.getInt(pos + 4)
                if (privateHandle == 0 && publicHandle == 0) break
                if (remaining.remove(privateHandle) != publicHandle) invalidIdentity()
                pos += 24
            }
            if (remaining.isNotEmpty() || (pos until bytes.size).any { bytes[it].toInt() != 0 }) invalidIdentity()
        }

        fun parseCertificate(der: ByteArray): X509Certificate {
            val certificate = try {
                CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream()) as X509Certificate
            } catch (_: Exception) {
                invalidIdentity()
            }
            if (!certificate.encoded.contentEquals(der)) invalidIdentity()
            return certificate
        }
    }
}
