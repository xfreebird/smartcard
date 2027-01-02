package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URI
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Vector
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.tls.*
import org.bouncycastle.tls.crypto.impl.bc.BcTlsCrypto

/** Fixed HUB endpoint. No browser-provided digest, key, hostname or TLS options. */
object RomanianHub {
    const val HOST = "cei-auth-hub.mai.gov.ro"
    const val LOGIN = "https://hub.mai.gov.ro/site/login"
    fun offers(url: String?) = url == LOGIN || url == "https://hub.mai.gov.ro/site/about-cei" ||
        url == "https://$HOST/index.php/site/about-cei"

    fun acceptsPin(pin: CharArray) = pin.size in 4..12 && pin.all { it in '0'..'9' }

    fun destination(url: String): Boolean = url.length <= 32768 && url.all { it in '!'..'~' && it != '\\' } &&
        (url.startsWith("https://hub.mai.gov.ro/") || url.startsWith("https://hub.mai.gov.ro:443/")) &&
        runCatching { URI(url).host == "hub.mai.gov.ro" }.getOrDefault(false)

    internal fun redirect(bytes: ByteArray): String {
        require(bytes.size <= 32768 && bytes.all { it >= 0 })
        val headers = bytes.toString(Charsets.US_ASCII)
        require(headers.endsWith("\r\n\r\n"))
        val lines = headers.dropLast(4).split("\r\n")
        require(lines.first().matches(Regex("HTTP/1\\.1 30[23]( [ -~]*)?")))
        require(lines.drop(1).all { it.isNotEmpty() && !it.first().isWhitespace() && '\n' !in it && '\r' !in it })
        val url = lines.single { it.startsWith("Location:", true) }.substring(9).trim(' ', '\t')
        require(destination(url))
        return url
    }

    private fun x509(data: ByteArray) = CertificateFactory.getInstance("X.509")
        .generateCertificate(data.inputStream()) as X509Certificate

    internal fun validateClient(der: ByteArray) {
        require(RomanianTrust.isTrusted(der))
        val leaf = x509(der)
        leaf.checkValidity()
        x509(requireNotNull(RomanianTrust.subordinate)).checkValidity()
        x509(requireNotNull(RomanianTrust.root)).checkValidity()
        require(leaf.basicConstraints < 0 && leaf.keyUsage?.firstOrNull() == true &&
            leaf.extendedKeyUsage?.contains("1.3.6.1.5.5.7.3.2") == true)
    }

    internal fun <T> withCard(transport: ApduTransport, can: String?, action: (RomanianCeiCard) -> T): T {
        require(TokenRecognizer.family(transport.answerToReset()) == null && !RomanianCEI.isMoldovan(transport.answerToReset()))
        val channel = if (can == null) {
            require(transport is LocalReaderTransport)
            CeiFiles(transport).select(RomanianCEI.national)
            null
        } else {
            require(transport !is LocalReaderTransport && RomanianCEI.accepts(can))
            CeiPace.open(transport, can, national = true)
        }
        try {
            val files = CeiFiles(channel ?: transport)
            files.select(RomanianCEI.generic)
            return action(RomanianCeiCard(files))
        } finally { channel?.close() }
    }

    fun identify(transport: ApduTransport, can: String?): CertificateSummary = withCard(transport, can) { card ->
        CertificateSummary.eid(card.readHubCertificate().also(::validateClient))
    }

    fun login(transport: ApduTransport, can: String?, approved: CertificateSummary,
              pin: CharArray, checkActive: () -> Unit): String {
        val certificate = requireNotNull(approved.der)
        require(acceptsPin(pin))
        validateClient(certificate)
        return withCard(transport, can) { card ->
            require(card.readHubCertificate().contentEquals(certificate))
            checkActive()
            val manager = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
                .apply { init(null as KeyStore?) }.trustManagers.filterIsInstance<X509TrustManager>().single()
            Socket().use { socket ->
                socket.connect(InetSocketAddress(HOST, 443), 10000)
                socket.soTimeout = 15000
                exchange(socket, certificate, requireNotNull(RomanianTrust.subordinate), manager, checkActive) {
                    card.authenticateHub(it, certificate, pin, checkActive)
                }
            }
        }
    }

    internal fun exchange(socket: Socket, leaf: ByteArray, issuer: ByteArray, trust: X509TrustManager,
                          checkActive: () -> Unit, sign: (ByteArray) -> ByteArray): String {
        val crypto = BcTlsCrypto(SecureRandom())
        val algorithm = SignatureAndHashAlgorithm(HashAlgorithm.sha384, SignatureAlgorithm.ecdsa)
        var verified = false
        var requested = false
        var signed = false
        var sent = false
        var failure: Exception? = null
        val deadline = System.nanoTime() + 45_000_000_000L
        fun checkLive() { checkActive(); check(System.nanoTime() - deadline < 0) }
        // The protocol handles HelloRequest itself. Permit just one secure renegotiation after the GET.
        val tls = object : TlsClientProtocol(socket.getInputStream(), socket.getOutputStream()) {
            private var accepted = false
            override fun getRenegotiationPolicy(): Int {
                if (!sent || !verified || requested || accepted) return RenegotiationPolicy.DENY
                accepted = true
                return RenegotiationPolicy.ACCEPT
            }
        }
        val client = object : DefaultTlsClient(crypto) {
            override fun getSupportedCipherSuites() = intArrayOf(
                CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, CipherSuite.TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384,
                CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, CipherSuite.TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256)
            override fun getSupportedVersions() = arrayOf(ProtocolVersion.TLSv12)
            override fun getSNIServerNames() = Vector(listOf(ServerName(NameType.host_name, HOST.encodeToByteArray())))
            override fun notifySecureRenegotiation(secureRenegotiation: Boolean) { require(secureRenegotiation) }
            override fun notifyHandshakeBeginning() {
                super.notifyHandshakeBeginning()
                verified = false
                checkLive()
            }
            override fun getAuthentication() = object : TlsAuthentication {
                override fun notifyServerCertificate(server: TlsServerCertificate) {
                    val raw = server.certificate.certificateList
                    require(raw.size in 1..10)
                    val chain = raw.map { x509(it.encoded.also { bytes -> require(bytes.size <= 16384) }) }.toTypedArray()
                    val authentication = when (chain.first().publicKey.algorithm) {
                        "EC" -> "ECDHE_ECDSA"
                        "RSA" -> "ECDHE_RSA"
                        else -> error("Unsupported server key")
                    }
                    trust.checkServerTrusted(chain, authentication)
                    require(chain.first().subjectAlternativeNames.orEmpty().any {
                        it[0] == 2 && (it[1] as? String)?.lowercase() in setOf(HOST, "*.mai.gov.ro")
                    })
                    verified = true
                }
                override fun getClientCredentials(request: CertificateRequest): TlsCredentials {
                    checkLive()
                    require(sent && verified && !requested && request.supportedSignatureAlgorithms.contains(algorithm))
                    val authority = X500Name.getInstance(x509(leaf).issuerX500Principal.encoded)
                    require(request.certificateAuthorities.contains(authority))
                    requested = true
                    return object : TlsCredentialedSigner {
                        override fun getCertificate() = Certificate(arrayOf(crypto.createCertificate(leaf), crypto.createCertificate(issuer)))
                        override fun getSignatureAndHashAlgorithm() = algorithm
                        override fun getStreamSigner() = null
                        override fun generateRawSignature(hash: ByteArray): ByteArray {
                            checkLive()
                            require(verified && !signed && hash.size == 48)
                            signed = true
                            return try { sign(hash) } catch (e: Exception) { failure = e; throw e }
                        }
                    }
                }
            }
        }
        try {
            tls.connect(client)
            check(verified)
            sent = true
            tls.outputStream.write("GET /site/autentificare-cei HTTP/1.1\r\nHost: $HOST\r\nConnection: close\r\nAccept: text/html\r\n\r\n".encodeToByteArray())
            tls.outputStream.flush()
            val bytes = ByteArrayOutputStream()
            var end = 0
            while (bytes.size() < 32768) {
                checkLive()
                val b = tls.inputStream.read()
                require(b >= 0)
                bytes.write(b)
                end = (end shl 8) or b
                if (end == 0x0D0A0D0A) break
            }
            checkLive()
            check(verified && signed)
            return redirect(bytes.toByteArray())
        } catch (error: Exception) { throw failure ?: error }
    }
}
