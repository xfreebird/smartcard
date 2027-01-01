package md.moldsign.core

import java.security.MessageDigest

/**
 * The authorities that issue the certificates of the Romanian CEI, as published by the Ministry of Internal
 * Affairs (docs/18 lists where they come from and their digests). They say who issued a certificate. Revocation,
 * the time of signing and qualified status are separate questions.
 */
internal object RomanianTrust {
    private fun authority(name: String): ByteArray? =
        RomanianTrust::class.java.getResourceAsStream("/md/moldsign/core/cei/RO-CEI-$name.der")?.use { it.readBytes() }

    val subordinate: ByteArray? = authority("sub")
    val root: ByteArray? = authority("root")

    private val chainHolds: Boolean by lazy {
        val sub = subordinate
        val top = root
        sub != null && top != null && verifies(sub, top) && verifies(top, top)
    }

    // SEQUENCE { OID ecdsa-with-SHA384 }
    private val ecdsaSha384 = Der.seq(Der.oid(PadesCmsSigner.OID_ECDSA_SHA384))

    /** The issuer's name, and its P-384 signature over the certificate (ecdsa-with-SHA384 only). */
    fun verifies(certificate: ByteArray, issuedBy: ByteArray): Boolean = try {
        val outer = Der.read(certificate)
        val parts = outer.children()
        val names = CertParts.parse(certificate)
        val bits = parts.getOrNull(2)
        certificate.size <= 4096 && outer.tag == 0x30 && outer.end == certificate.size && parts.size == 3 &&
            parts[0].tag == 0x30 && parts[1].encoded.contentEquals(ecdsaSha384) &&
            bits != null && bits.tag == 0x03 && bits.length > 1 && bits.content[0].toInt() == 0 &&
            names.issuer.isNotEmpty() && names.issuer.contentEquals(CertParts.parse(issuedBy).subject) &&
            CeiSignature.verify(bits.content.copyOfRange(1, bits.length),
                MessageDigest.getInstance("SHA-384").digest(parts[0].encoded), issuedBy)
    } catch (error: Exception) {
        false
    }

    /** Issued by the CEI subordinate authority, which the CEI root issued. */
    fun isTrusted(leaf: ByteArray): Boolean {
        val sub = subordinate ?: return false
        return chainHolds && verifies(leaf, sub)
    }

    /** The certificates a signature carries next to its signer: the two authorities, when they issued it. */
    fun issuers(leaf: ByteArray): List<ByteArray> {
        val sub = subordinate
        val top = root
        return if (sub != null && top != null && isTrusted(leaf)) listOf(sub, top) else emptyList()
    }
}
