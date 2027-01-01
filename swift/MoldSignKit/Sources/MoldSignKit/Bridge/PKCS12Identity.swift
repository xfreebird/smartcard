#if canImport(Network) && !MOLDSIGN_PORTABLE
import CPCSC
import CommonCrypto
import Foundation
import Security

/// The bridge's TLS identity read from a PKCS#12 file without `SecPKCS12Import` (MAC-28).
///
/// macOS 14 refuses `localhost.p12`: its importer does not know the file's SHA-256 integrity check, and would store
/// the key in the login keychain. This reader knows the one form in use today (PBES2: PBKDF2-HMAC-SHA256 and
/// AES-256-CBC) and keeps the key in memory. It does not check the file's MAC: a wrong password or a damaged file
/// yields no RSA key that belongs to one of the certificates, which is required here.
enum PKCS12Identity {
    struct Contents {
        let identity: SecIdentity
        /// The issuers of the identity's certificate, nearest first.
        let issuers: [SecCertificate]
    }

    static func read(_ file: Data, password: String) -> Contents? {
        guard let (keyData, certificates) = try? bags(Data(file), password: password), let keyData,
              let key = SecKeyCreateWithData(keyData as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
              ] as CFDictionary, nil),
              let publicKey = SecKeyCopyPublicKey(key).flatMap({ SecKeyCopyExternalRepresentation($0, nil) }),
              let leaf = certificates.first(where: {
                  SecCertificateCopyKey($0).flatMap { SecKeyCopyExternalRepresentation($0, nil) } == publicKey
              }),
              let identity = identity(leaf, key) else { return nil }
        var issuers: [SecCertificate] = [], current = leaf
        while issuers.count < certificates.count,
              let name = SecCertificateCopyNormalizedIssuerSequence(current) as Data?,
              name != SecCertificateCopyNormalizedSubjectSequence(current) as Data?,
              let issuer = certificates.first(where: { SecCertificateCopyNormalizedSubjectSequence($0) as Data? == name }) {
            issuers.append(issuer)
            current = issuer
        }
        return Contents(identity: identity, issuers: issuers)
    }

    private static func identity(_ certificate: SecCertificate, _ key: SecKey) -> SecIdentity? {
        withExtendedLifetime((certificate, key)) {
            c_identity_create(Unmanaged.passUnretained(certificate).toOpaque(), Unmanaged.passUnretained(key).toOpaque())
                .map { Unmanaged<SecIdentity>.fromOpaque($0).takeRetainedValue() }
        }
    }

    // MARK: - Structure (RFC 7292)

    private struct Unsupported: Error {}

    private static let data = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01)
    private static let encryptedData = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x06)
    private static let shroudedKeyBag = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x02)
    private static let certificateBag = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x0C, 0x0A, 0x01, 0x03)
    private static let pbes2 = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0D)
    private static let pbkdf2 = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x05, 0x0C)
    private static let hmacSHA256 = oid(0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x02, 0x09)
    private static let aes256CBC = oid(0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x01, 0x2A)

    private static func oid(_ bytes: UInt8...) -> Data { Data(bytes) }

    private struct Node {
        let tag: UInt8
        let content: Data

        /// The elements inside a constructed value.
        func children() throws -> [Node] { try PKCS12Identity.nodes(content) }
    }

    private static func nodes(_ bytes: Data) throws -> [Node] {
        var result: [Node] = [], offset = 0
        while offset < bytes.count {
            let element = try DER.element(bytes, at: offset)
            result.append(Node(tag: element.tag, content: Data(bytes[element.content])))
            offset = element.range.upperBound
        }
        return result
    }

    /// The children of `node`, at least `count` of them.
    private static func fields(_ node: Node, _ count: Int) throws -> [Node] {
        let children = try node.children()
        guard children.count >= count else { throw Unsupported() }
        return children
    }

    private static func only(_ bytes: Data) throws -> Node {
        guard let node = try nodes(bytes).first else { throw Unsupported() }
        return node
    }

    private static func bags(_ file: Data, password: String) throws -> (key: Data?, certificates: [SecCertificate]) {
        let authenticated = try fields(fields(only(file), 2)[1], 2)          // PFX, authSafe
        guard authenticated[0].content == data else { throw Unsupported() }
        var key: Data?, certificates: [SecCertificate] = []
        for part in try only(only(authenticated[1].content).content).children() {
            let info = try fields(part, 2)
            let safe: Data
            if info[0].content == data {
                safe = try only(info[1].content).content
            } else if info[0].content == encryptedData {
                let encrypted = try fields(fields(only(info[1].content), 2)[1], 3)
                safe = try decrypt(encrypted[2].content, algorithm: encrypted[1], password: password)
            } else {
                throw Unsupported()
            }
            for bag in try only(safe).children() {
                let bagFields = try fields(bag, 2)
                let value = try only(bagFields[1].content)
                if bagFields[0].content == shroudedKeyBag, key == nil {
                    let shrouded = try fields(value, 2)
                    let info = try decrypt(shrouded[1].content, algorithm: shrouded[0], password: password)
                    key = try fields(only(info), 3)[2].content               // PrivateKeyInfo → RSAPrivateKey
                } else if bagFields[0].content == certificateBag {
                    let der = try only(fields(value, 2)[1].content).content
                    if let certificate = SecCertificateCreateWithData(nil, der as CFData) { certificates.append(certificate) }
                }
            }
        }
        return (key, certificates)
    }

    // MARK: - PBES2 (RFC 8018)

    private static func decrypt(_ ciphertext: Data, algorithm: Node, password: String) throws -> Data {
        let scheme = try fields(algorithm, 2)
        guard scheme[0].content == pbes2 else { throw Unsupported() }
        let parameters = try fields(scheme[1], 2)
        let derivation = try fields(parameters[0], 2), cipher = try fields(parameters[1], 2)
        let options = try fields(derivation[1], 3)                          // salt, iterations, [key length], PRF
        let salt = options[0].content, iv = cipher[1].content
        guard derivation[0].content == pbkdf2, cipher[0].content == aes256CBC, iv.count == kCCBlockSizeAES128,
              let prf = options.last, prf.tag == 0x30, try fields(prf, 1)[0].content == hmacSHA256,
              options[1].content.count <= 4 else { throw Unsupported() }
        let iterations = options[1].content.reduce(0) { $0 << 8 | Int($1) }
        guard (1...1_000_000).contains(iterations) else { throw Unsupported() }

        var key = [UInt8](repeating: 0, count: kCCKeySizeAES256)
        defer { key.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
        guard CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, [UInt8](salt), salt.count,
                                   CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                   &key, key.count) == kCCSuccess else { throw Unsupported() }
        var plain = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128), written = 0
        // The PKCS#12 file prescribes AES-CBC. Only the app's own file is decrypted, and `read` takes the key only if it
        // belongs to the certificate.
        guard CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), // NOSONAR S5542: file format
                      key, key.count, [UInt8](iv), [UInt8](ciphertext), ciphertext.count,
                      &plain, plain.count, &written) == kCCSuccess else { throw Unsupported() }
        return Data(plain.prefix(written))
    }
}
#endif
