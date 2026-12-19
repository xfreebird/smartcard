import XCTest
@testable import MoldSignKit

/// RSA PKCS#1 v1.5 checks of a precomputed digest, the way every platform's build does them: Security.framework
/// on Apple, OpenSSL on Linux and in the portable build. The vectors were made once with a throwaway key
/// (`openssl dgst -sha1|-sha256 -sign`); only its self-signed certificate is kept.
final class RSAVerifierTests: XCTestCase {
    private static let message = Data("eSemnBun signature check".utf8)
    private static let certificate = Data(base64Encoded: """
        MIIDADCCAeigAwIBAgIUIFc5ChBQIPBVRR1tHszdxcaHJMUwDQYJKoZIhvcNAQELBQAwHzEdMBsGA1UEAwwUZVNlbW5CdW4gdGVzdCBzaWdu
        ZXIwIBcNMjYxMjE5MDAwOTA3WhgPMjEyNjExMjUwMDA5MDdaMB8xHTAbBgNVBAMMFGVTZW1uQnVuIHRlc3Qgc2lnbmVyMIIBIjANBgkqhkiG
        9w0BAQEFAAOCAQ8AMIIBCgKCAQEAueBe7K71wIVz3p77DvRNZOmGhm2IL49Geu2sswBqEglq87Fcj45GFlycCijH+N8UeZnYY5cs4Tk1je6G
        B2U0rprpMsgzT3jY+plfe5FC/0oYWJRe//wNmm8GNYQRs9R7CsnWUlTfuYevElzd6XdN5WYS4eMl+0beTzi78b4+wXr+mD7t5A/Z/9IvvIL6
        Vlwd5l7gjWnH9Wy4whDOaNWskZ4J4crWD3O2nUmwTHK2+MZEhMYSwNWC3VBgBEzK3lw0/W3BU/ZACCKGNoT4jm7xA9re+jPDVE9B1OPsxg/X
        scDZZeIrYpqD2o7D7e8rp7Nm80Pm0DdJRavdqabbzs+08QIDAQABozIwMDAdBgNVHQ4EFgQUlWudcp+XW6fUmE/z8isjWE1JNVAwDwYDVR0T
        AQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAAOCAQEAp5RYEKg9q/j+RK5GaRtVRCCYxxAfkhiVRLp4sSFBA+u6PXTxIYSGjpHEReo18W2yYaMM
        PTgGHNZhB3MHxI++STzL9PEx86z2tanhmQGAWS1yEVQAw2xhWIMfN94ZTHoQWHIi6z7pLtZNzTbzNUn17eanIu2/xmFgLd4OIxA4+JmxxXfw
        L8Wq6ZDAcVOzNVQHc3hQHe17U0IEJHqQlPPF082qacfqECOBcyK4z2xnBBESWQk8FtjIqSG7X5zkbuaR77E64h5AwnYl7nf9zxTCekUwejoJ
        TdqgNsMcYE8er5xV2Q1Flgi/wA/8zo2W0fUAM7WhLS696dwKacr0EsZ3Og==
        """, options: .ignoreUnknownCharacters)!
    private static let sha1Signature = Data(base64Encoded: """
        Aue3QBDx0iFA73NVTDVSg1Dvisndx0+CZ04FNPDdiUe+58rJvLuVGMUAFEaeHzN5+oava6/4fbtmLkkP/8z/hyZ29GE3+IfKQEH3ogWWNcsc
        BPlr2J4rsUgRwZPdSdRaFjZ4ZuzXD5k8mJs0sDT9Wwvb7ZO9GKczYtZi/fqBGWErM+KQgDbPigpNiw+ud5C/yzgLx4GD+MGc6dGd6RjyiwpT
        XkETL0u/25imeXkpELEgNaDHA2oWcjnt8O2l6v8QDByGYpAXoblbd7UFoqtlkGrbMINaXzwuiqJcFHEV0Rt6ILiJq18ZDLKY4kB2EW+1VZ6a
        gatgP4cBd+7oi+dPvg==
        """, options: .ignoreUnknownCharacters)!
    private static let sha256Signature = Data(base64Encoded: """
        uC15wqKaPVBxwLJy3KxcwcR05yzFIt/imtDKBh1lXd5NbRmrDX3jmUmpzmL1pgvnIJnd8QB85umf9lggN6RS9zrkxhgCFxxwC3ssDIlcZ7Kw
        y2sPngrvv07ggOn2qdyjtF4lxetHXofWvsEbTH1dmbNXdJ1pcxYT7aJ7N2XrDhmlOWBBvx6CBtYl26MGy4OUARueYVt3epMV/9yTIIkv2Mme
        f8CbBRK3D7niQ6Ii6yI6E52sl1v/yTAvbQRp37kCe46eJaGZwGIirBJHr2OoHPmFeEEr2ZMZa+WddCZ9rPPpgooOzKs7mwu/X4BUr7rtiZBw
        NX/J+wDBklIv97Jc7A==
        """, options: .ignoreUnknownCharacters)!

    func testASHA256SignatureIsAccepted() {
        XCTAssertTrue(RSAVerifier.verify(certDER: Self.certificate, digest: Self.message.sha256(), signature: Self.sha256Signature))
    }

    /// The portals ask for SHA-1 in XAdES (R-11). Fedora's OpenSSL refuses SHA-1 wherever a signature names it,
    /// also for a check: a phone's signature for the MPass sign-in was thrown away there until the Linux build
    /// compared the recovered block itself.
    func testASHA1SignatureIsAcceptedWhateverTheSystemsDigestPolicy() {
        XCTAssertTrue(RSAVerifier.verify(certDER: Self.certificate, digest: Self.message.sha1(), signature: Self.sha1Signature,
                                         algorithm: .sha1))
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Self.message)
        XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: Self.sha1Signature, digestInfo: info, certificateDER: Self.certificate))
    }

    func testASignatureCountsOnlyForItsOwnDigestAndAlgorithm() {
        let sha1 = Self.message.sha1(), sha256 = Self.message.sha256()
        // Another document.
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: Data("other".utf8).sha1(), signature: Self.sha1Signature,
                                          algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: Data("other".utf8).sha256(), signature: Self.sha256Signature))
        // The other algorithm's signature, and a digest of the wrong length for the algorithm named.
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: Self.sha256Signature, algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha256, signature: Self.sha1Signature))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: Self.sha1Signature))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha256, signature: Self.sha256Signature, algorithm: .sha1))
        // A changed, shortened, lengthened or missing signature.
        var changed = Self.sha1Signature
        changed[changed.count - 1] ^= 1
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: changed, algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: Data(Self.sha1Signature.dropLast()),
                                          algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: Self.sha1Signature + Data([0]),
                                          algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha1, signature: Data(), algorithm: .sha1))
        XCTAssertFalse(RSAVerifier.verify(certDER: Self.certificate, digest: sha256, signature: Data(count: 256)))
        // Not a certificate.
        XCTAssertFalse(RSAVerifier.verify(certDER: Data("certificate".utf8), digest: sha256, signature: Self.sha256Signature))
        XCTAssertFalse(RSAVerifier.verify(certDER: Data(), digest: sha1, signature: Self.sha1Signature, algorithm: .sha1))
    }
}
