package md.moldsign.core

import java.io.Closeable
import java.security.GeneralSecurityException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Date

/** A single signing operation. The reader service owns the transport and confirms power-off. */
internal interface UsbSigningToken : Closeable {
    val family: TokenFamily
    val certificates: List<ByteArray>
    fun summary(der: ByteArray): CertificateSummary
    fun sign(digestInfo: ByteArray, expectedCertificateDER: ByteArray, pin: CharArray,
             enabled: () -> Boolean = { true }): ByteArray
}

/** Only the bundled MDQSign chain can authorize a token. Card-provided issuers are never trusted. */
internal class UsbTokenTrust(issuerDER: ByteArray, rootDER: ByteArray?) {
    private val issuer = certificate(issuerDER)
    private val root = rootDER?.let(::certificate)

    fun <T> eligible(candidates: List<T>, leaf: (T) -> X509Certificate): List<T> {
        if (root != null) verifyIssuer(issuer, root)
        val now = Date()
        val identities = candidates.filter { candidate ->
            val cert = leaf(candidate)
            if (cert.issuerX500Principal != issuer.subjectX500Principal ||
                now.before(cert.notBefore) || now.after(cert.notAfter)
            ) return@filter false
            verifyIssuer(cert, issuer)
            true
        }
        if (identities.isEmpty()) throw CardError.Protocol("No current MDQSign signing certificate")
        if (identities.distinctBy { Sha.sha1(leaf(it).encoded).toHex() }.size != identities.size)
            throw CardError.Protocol("Ambiguous USB token certificate identity")
        return identities
    }

    private fun verifyIssuer(subject: X509Certificate, issuer: X509Certificate) {
        if (subject.issuerX500Principal != issuer.subjectX500Principal)
            throw CardError.Protocol("Unexpected USB token certificate issuer")
        try {
            subject.checkValidity()
            issuer.checkValidity()
            subject.verify(issuer.publicKey)
        } catch (_: GeneralSecurityException) {
            throw CardError.Protocol("Invalid or expired USB token certificate chain")
        }
    }

    companion object {
        /** CertificateFactory also accepts PEM, concatenated certificates and trailing bytes. Require exact DER. */
        fun certificate(der: ByteArray): X509Certificate {
            val certificate = try {
                CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream()) as X509Certificate
            } catch (_: Exception) {
                throw CardError.Protocol("Malformed USB token certificate")
            }
            if (!certificate.encoded.contentEquals(der)) throw CardError.Protocol("Malformed USB token certificate")
            return certificate
        }
    }
}
