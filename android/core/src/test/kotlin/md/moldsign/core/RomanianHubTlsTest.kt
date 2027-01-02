package md.moldsign.core

import java.math.BigInteger
import java.net.InetAddress
import java.net.Socket
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PublicKey
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import javax.net.ssl.*
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.*
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.junit.Assert.*
import org.junit.Test

/** A loopback server requests the card only after reading the HTTP request. No public network or trust roots. */
class RomanianHubTlsTest {
    @Test fun hubRequestsTheAuthenticationSignatureOnlyAfterGet() {
        val keys = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp384r1")) }
        val authority = keys.generateKeyPair()
        val server = keys.generateKeyPair()
        val issuer = X500Name("CN=Test authority")
        val now = System.currentTimeMillis()
        fun issue(serial: Long, subject: X500Name, publicKey: PublicKey): X509Certificate {
            val builder = JcaX509v3CertificateBuilder(issuer, BigInteger.valueOf(serial),
                Date(now - 60000), Date(now + 3600000), subject, publicKey)
            builder.addExtension(Extension.basicConstraints, true, BasicConstraints(serial == 1L))
            if (serial == 2L) builder.addExtension(Extension.subjectAlternativeName, false,
                GeneralNames(GeneralName(GeneralName.dNSName, RomanianHub.HOST)))
            return JcaX509CertificateConverter().getCertificate(
                builder.build(JcaContentSignerBuilder("SHA384withECDSA").build(authority.private)))
        }
        val ca = issue(1, issuer, authority.public)
        val website = issue(2, X500Name("CN=Test server"), server.public)
        val publicKey = CertificateFactory.getInstance("X.509").generateCertificate(TestCeiCard.certificate.inputStream()).publicKey
        val card = issue(3, X500Name("CN=Test holder"), publicKey)
        val password = CharArray(0)
        val store = KeyStore.getInstance("JKS").apply { load(null, null); setCertificateEntry("ca", ca) }
        val trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(store) }
        store.setKeyEntry("site", server.private, password, arrayOf(website, ca))
        val credentials = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, password) }
        val context = SSLContext.getInstance("TLSv1.2").apply { init(credentials.keyManagers, trust.trustManagers, null) }
        val address = InetAddress.getLoopbackAddress()
        val destination = "https://hub.mai.gov.ro/return"
        context.serverSocketFactory.createServerSocket(0, 1, address).use { listener ->
            listener.soTimeout = 10000
            val response = CompletableFuture.runAsync {
                (listener.accept() as SSLSocket).use { socket ->
                    socket.soTimeout = 10000
                    socket.enabledProtocols = arrayOf("TLSv1.2")
                    val reader = socket.inputStream.bufferedReader()
                    assertEquals("GET /site/autentificare-cei HTTP/1.1", reader.readLine())
                    while (requireNotNull(reader.readLine()).isNotEmpty()) { /* consume request headers */ }
                    // JSSE sends HelloRequest here and processes the new handshake on the next read.
                    val authenticated = CompletableFuture<X509Certificate>()
                    socket.addHandshakeCompletedListener { event ->
                        runCatching {
                            val peer = event.peerCertificates.first() as X509Certificate
                            socket.outputStream.write("HTTP/1.1 302 Found\r\nLocation: $destination\r\n\r\n".encodeToByteArray())
                            peer
                        }.fold(authenticated::complete, authenticated::completeExceptionally)
                    }
                    socket.needClientAuth = true
                    socket.startHandshake()
                    assertEquals(-1, socket.inputStream.read())
                    assertEquals(card, authenticated.get(5, TimeUnit.SECONDS))
                }
            }
            val fixture = TestCeiCard()
            var count = 0
            val result = runCatching {
                Socket(address, listener.localPort).use {
                    it.soTimeout = 10000
                    RomanianHub.exchange(it, card.encoded, ca.encoded, trust.trustManagers.single() as X509TrustManager, {}) { hash ->
                        count++
                        CeiSignature.der(fixture.signer(hash))
                    }
                }
            }.onFailure { failure ->
                runCatching { response.get(15, TimeUnit.SECONDS) }.exceptionOrNull()?.let(failure::addSuppressed)
            }.getOrThrow()
            response.get(15, TimeUnit.SECONDS)
            assertEquals(destination, result)
            assertEquals(1, count)
        }
    }
}
