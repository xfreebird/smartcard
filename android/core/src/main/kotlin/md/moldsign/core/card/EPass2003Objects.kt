package md.moldsign.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

/** Single-container STISC CardFS profile. Only metadata files are read, never key handles. */
internal class EPass2003Objects private constructor(val leaf: X509Certificate, val privateHandle: Int) {
    val certificate: ByteArray = leaf.encoded

    private enum class File(val fid: Int, val fileName: String) {
        CERTIFICATE(0x24C0, "cert0001"), PUBLIC(0x2480, "pubk0001"), PRIVATE(0x24A0, "prvk0001"),
    }

    companion object {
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

        /** Check the entire directory before following any reference. A second container is ambiguous. */
        private fun sizes(directory: ByteArray): Map<File, Int> {
            if (directory.size != 1500) invalidDirectory()
            val table = ByteBuffer.wrap(directory).order(ByteOrder.LITTLE_ENDIAN)
            fun word(i: Int) = table.getShort(i).toInt() and 0xFFFF
            val prefix = "pkcs11".toByteArray()
            val sizes = mutableMapOf<File, Int>()
            for (i in directory.indices step 30) {
                val fid = word(i)
                if (fid == 0xFFFF) continue
                val file = File.entries.firstOrNull { it.fid == fid }
                val folder = directory.copyOfRange(i + 2, i + 12)
                if (file == null && !folder.copyOf(6).contentEquals(prefix)) continue
                val used = word(i + 26)
                if (file == null || file in sizes || !folder.contentEquals(prefix.copyOf(10)) ||
                    !directory.copyOfRange(i + 12, i + 25).contentEquals(file.fileName.toByteArray().copyOf(13)) ||
                    used !in 1..4096 || used > word(i + 28)
                ) invalidDirectory()
                sizes[file] = used
            }
            if (sizes.size != File.entries.size) invalidDirectory()
            return sizes
        }

        /** CKA_CLASS is the first attribute. Reject duplicate and truncated values even for unknown types. */
        private fun attributes(data: ByteArray): Map<Int, ByteArray> {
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

        fun load(directory: ByteArray, read: (Int, Int) -> ByteArray): EPass2003Objects {
            val sizes = sizes(directory)
            fun loadFile(file: File): Map<Int, ByteArray> {
                val size = sizes.getValue(file)
                val data = read(file.fid, size)
                if (data.size != size) invalidObject()
                return attributes(data)
            }
            val cert = loadFile(File.CERTIFICATE)
            val pub = loadFile(File.PUBLIC)
            val priv = loadFile(File.PRIVATE)
            fun word(value: Int) = bytesOf(value, value ushr 8, value ushr 16, value ushr 24)
            if (!cert[CLASS].contentEquals(word(1)) || !cert[CERTIFICATE_TYPE].contentEquals(word(0)) ||
                !pub[CLASS].contentEquals(word(2)) || !priv[CLASS].contentEquals(word(3)) ||
                !pub[KEY_TYPE].contentEquals(word(0)) || !priv[KEY_TYPE].contentEquals(word(0))
            ) invalidIdentity()
            val id = cert[ID] ?: invalidIdentity()
            if (id.size != 20 || id.all { it.toInt() == 0 } || !pub[ID].contentEquals(id) || !priv[ID].contentEquals(id) ||
                !priv[SIGN].contentEquals(bytesOf(1)) || !priv[ALWAYS_AUTHENTICATE].contentEquals(bytesOf(0)) ||
                !pub[HANDLE].contentEquals(word(0x8000)) || !priv[HANDLE].contentEquals(word(0xA020))
            ) invalidIdentity()

            val modulus = pub[MODULUS] ?: invalidIdentity()
            val exponent = bytesOf(1, 0, 1)
            if (modulus.size != 256 || modulus.u8(0) < 0x80 || !priv[MODULUS].contentEquals(modulus) ||
                !pub[MODULUS_BITS].contentEquals(word(2048)) || !pub[EXPONENT].contentEquals(exponent) ||
                (EXPONENT in priv && !priv[EXPONENT].contentEquals(exponent))
            ) invalidIdentity()

            val der = cert[VALUE] ?: invalidIdentity()
            val leaf = parseCertificate(der)
            val rsaKey = Der.seq(Der.tlv(2, bytesOf(0) + modulus), Der.tlv(2, exponent))
            val expectedKey = Der.seq("300D06092A864886F70D0101010500".decodeHex(), Der.tlv(3, bytesOf(0) + rsaKey))
            if (leaf.version != 3 || leaf.basicConstraints >= 0 || !leaf.publicKey.encoded.contentEquals(expectedKey)) {
                invalidIdentity()
            }
            // The issuer may indicate digitalSignature or contentCommitment.
            val usage = leaf.keyUsage
            if (usage != null && usage.getOrNull(0) != true && usage.getOrNull(1) != true) invalidIdentity()
            return EPass2003Objects(leaf, 0xA020)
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
