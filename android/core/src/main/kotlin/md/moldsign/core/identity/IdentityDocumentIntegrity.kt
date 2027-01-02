package md.moldsign.core

import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

/** Checks the EF.SOD signature and hashes over the complete original data groups.
 * The embedded document signer provides consistency, not a trusted national certificate chain.
 */
internal object IdentityDocumentIntegrity {
    private val ldsOID = "678108010101".decodeHex()
    private val rsa = "2A864886F70D010101".decodeHex()

    private val sha384 = "608648016503040202".decodeHex()
    private val ec256 = "2A8648CE3D040302".decodeHex()
    private val ec384 = "2A8648CE3D040303".decodeHex()

    fun verify(sod: ByteArray, dg1: ByteArray, dg2: ByteArray, dg11: ByteArray?, dg7: ByteArray? = null, romanian: Boolean = false) {
        require(sod.size <= 65536)
        val info = ChipReader(sod).onlyChild(0x77).onlyChild(0x30)
        require(info.read(6).contentEquals(PadesCmsSigner.OID_ID_SIGNED_DATA))
        val signed = info.onlyChild(0xA0).onlyChild(0x30)
        require(signed.smallNumber() == 3)
        val digests = signed.child(0x31)
        val digest = digests.digestAlgorithm(romanian)
        digests.finish()
        val content = signed.child(0x30)
        require(content.read(6).contentEquals(ldsOID))
        val lds = content.onlyChild(0xA0).only(4)
        val certificates = signed.child(0xA0)
        val signer = signed.onlyChild(0x31).onlyChild(0x30)
        val certificate = matchingCertificate(signer, certificates)
        require(signer.digestAlgorithm(romanian) == digest)
        val attrs = signer.read(0xA0)
        verifyAttributes(attrs, java.security.MessageDigest.getInstance(digest).digest(lds))
        val algorithm = signer.algorithm()
        val mechanism = when {
            romanian && algorithm.contentEquals(if (digest == "SHA-384") ec384 else ec256) ->
                if (digest == "SHA-384") "SHA384withECDSA" else "SHA256withECDSA"
            digest == "SHA-256" && (algorithm.contentEquals(rsa) || algorithm.contentEquals(PadesCmsSigner.OID_SHA256_WITH_RSA)) ->
                "SHA256withRSA"
            else -> throw IllegalArgumentException("Unsupported SOD signature")
        }
        val signature = signer.only(4)
        // RFC 5652 §5.4. Replace the implicit [0] tag with SET for verification.
        val verifier = Signature.getInstance(mechanism)
        verifier.initVerify(certificate.publicKey)
        verifier.update(Der.set(attrs))
        require(verifier.verify(signature))
        val hashes = groupHashes(lds, romanian)
        fun check(file: BacSession.File, bytes: ByteArray) {
            require(bytes.size <= file.limit && ChipReader(bytes).only(file.tag).isNotEmpty())
            val hash = requireNotNull(hashes[file.id])
            val name = if (hash.size == 48) "SHA-384" else "SHA-256"
            require(java.security.MessageDigest.getInstance(name).digest(bytes).contentEquals(hash))
        }
        check(BacSession.File.DG1, dg1)
        check(BacSession.File.DG2, dg2)
        if (dg11 != null) check(BacSession.File.DG11, dg11)
        if (dg7 != null) check(BacSession.File.DG7, dg7)
        if (romanian && dg7 == null) require(7 !in hashes)
    }

    private fun ChipReader.digestAlgorithm(romanian: Boolean): String {
        val oid = algorithm()
        if (romanian && oid.contentEquals(sha384)) return "SHA-384"
        require(oid.contentEquals(PadesCmsSigner.OID_SHA256))
        return "SHA-256"
    }

    private fun ChipReader.algorithm(): ByteArray {
        val algorithm = child(0x30)
        val oid = algorithm.read(6)

        if (!algorithm.done) require(algorithm.only(5).isEmpty())
        return oid
    }

    private fun matchingCertificate(info: ChipReader, certificates: ChipReader): X509Certificate {
        val version = info.smallNumber()
        require(version == 1 || version == 3)
        val sid = info.read(if (version == 1) 0x30 else 0x80)
        require(sid.isNotEmpty())
        val factory = CertificateFactory.getInstance("X.509")
        var found: X509Certificate? = null
        while (!certificates.done) {
            val bytes = certificates.encoded(0x30)
            val certificate = factory.generateCertificate(bytes.inputStream()) as X509Certificate
            require(certificate.encoded.contentEquals(bytes))
            val candidate = if (version == 1) {
                certificate.issuerX500Principal.encoded + Der.tlv(2, certificate.serialNumber.toByteArray())
            } else {
                val extension = certificate.getExtensionValue("2.5.29.14") ?: continue
                ChipReader(extension).onlyChild(4).only(4)
            }
            if (sid.contentEquals(candidate)) {
                require(found == null)
                found = certificate
            }
        }
        return requireNotNull(found)
    }

    private fun precedes(a: ByteArray, b: ByteArray): Boolean {
        for (i in 0 until minOf(a.size, b.size)) {
            if (a[i] != b[i]) return a.u8(i) < b.u8(i)
        }
        return a.size < b.size
    }

    private fun verifyAttributes(bytes: ByteArray, digest: ByteArray) {
        val reader = ChipReader(bytes)
        val seen = mutableSetOf<String>()
        var previous = ByteArray(0)
        val type = PadesCmsSigner.OID_CONTENT_TYPE.toHex()
        val hash = PadesCmsSigner.OID_MESSAGE_DIGEST.toHex()
        while (!reader.done) {
            val raw = reader.encoded(0x30)
            require(precedes(previous, raw))
            previous = raw
            val attribute = ChipReader(raw).onlyChild(0x30)
            val oid = attribute.read(6).toHex()
            require(oid.isNotEmpty() && seen.add(oid))
            val values = attribute.onlyChild(0x31)
            require(!values.done)
            when (oid) {
                type -> require(values.only(6).contentEquals(ldsOID))
                hash -> require(values.only(4).contentEquals(digest))
                else -> while (!values.done) {
                    values.tag()
                    values.value()
                }
            }
        }
        require(type in seen && hash in seen)
    }

    private fun groupHashes(bytes: ByteArray, romanian: Boolean): Map<Int, ByteArray> {
        val lds = ChipReader(bytes).onlyChild(0x30)
        val version = lds.smallNumber()
        require(version in 0..1)
        val size = if (lds.digestAlgorithm(romanian) == "SHA-384") 48 else 32
        val groups = lds.child(0x30)
        val hashes = mutableMapOf<Int, ByteArray>()
        while (!groups.done) {
            val pair = groups.child(0x30)
            val number = pair.smallNumber()
            val digest = pair.only(4)
            require(number in 1..16 && digest.size == size && hashes.put(number, digest) == null)
        }
        if (version == 1) {
            val versions = lds.child(0x30)
            for (length in listOf(4, 6)) {
                val value = versions.read(0x13)
                require(value.size == length && value.all { it.toInt() in 48..57 })
            }
            versions.finish()
        }
        lds.finish()
        return hashes
    }
}
