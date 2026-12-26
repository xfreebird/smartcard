#if os(macOS)
import CryptoTokenKit
import Foundation
import LocalAuthentication
import Security

/// Original eToken Java profile only. macOS hosts the installed SAC extension out of process.
/// No provider path, token ID, key reference or authentication context survives an operation.
struct MacSafeNetClient: SafeNetClientProvider {
    // SAC 10.8 and 10.9 also ship IDPrime and Classic Client extensions. Neither is this driver.
    private static let driver = "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-Token:"
    private static let unavailable = UnsupportedTokenError(family: .safeNetJava)

    struct Token {
        let id: String
        let slot: String?
    }

    static func tokenID(reader: String, tokens: [Token]) throws -> String {
        let devices = tokens.filter { $0.id.hasPrefix(driver) }
        guard let device = devices.first else { throw unavailable }
        guard devices.count == 1, device.id != driver, !reader.isEmpty,
              let slot = device.slot, slot.utf8.elementsEqual(reader.utf8),
              tokens.filter({ $0.slot == reader }).count == 1 else { throw CardError.cardChanged }
        return device.id
    }

    private static func liveTokenID(reader: String) throws -> String {
        let watcher = TKTokenWatcher()
        let tokens = try watcher.tokenIDs.map { id -> Token in
            let info = watcher.tokenInfo(forTokenID: id)
            guard info?.tokenID == id else { throw CardError.cardChanged }
            return Token(id: id, slot: info?.slotName)
        }
        return try tokenID(reader: reader, tokens: tokens)
    }

    /// A software key, another smart card or a different key on the same token cannot stand in
    /// for this identity. CryptoTokenKit records the public key hash in the application label.
    static func isSigningKey(_ attributes: [String: Any], tokenID: String, publicKeyLabel: Data?) throws -> Bool {
        guard attributes[kSecAttrTokenID as String] as? String == tokenID else { throw CardError.cardChanged }
        let type = attributes[kSecAttrKeyType as String]
        let algorithm = type as? String ?? (type as? NSNumber)?.stringValue
        guard attributes[kSecAttrCanSign as String] as? Bool == true,
              algorithm == kSecAttrKeyTypeRSA as String else { return false }
        guard let publicKeyLabel, publicKeyLabel.count == 20,
              attributes[kSecAttrApplicationLabel as String] as? Data == publicKeyLabel else { throw CardError.cardChanged }
        return true
    }

    struct Identities<Key> {
        private var keys = [Data: Key]()
        private(set) var certificates = [Data]()

        mutating func add(_ key: Key, certificate: Data) throws {
            guard !certificate.isEmpty, keys[certificate] == nil else { throw CardError.cardChanged }
            certificates.append(certificate)
            keys[certificate] = key
        }

        func key(for certificate: Data) throws -> Key {
            guard let key = keys[certificate] else { throw CardError.cardChanged }
            return key
        }
    }

    private func withIdentities<T>(reader: String, _ operation: (Identities<SecKey>, LAContext) throws -> T) throws -> T {
        let tokenID = try Self.liveTokenID(reader: reader)
        let context = LAContext()
        context.interactionNotAllowed = true
        defer { context.invalidate() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrAccessGroup as String: kSecAttrAccessGroupToken,
            kSecAttrTokenID as String: tokenID,
            kSecUseDataProtectionKeychain as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else { throw Self.unavailable }
        var choices = Identities<SecKey>()
        for identity in identities {
            var cert: SecCertificate?, key: SecKey?
            guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert,
                  SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
                  let attributes = SecKeyCopyAttributes(key) as? [String: Any] else { throw CardError.cardChanged }
            let publicAttributes = SecCertificateCopyKey(cert).flatMap { SecKeyCopyAttributes($0) as? [String: Any] }
            guard try Self.isSigningKey(attributes, tokenID: tokenID,
                                        publicKeyLabel: publicAttributes?[kSecAttrApplicationLabel as String] as? Data),
                  SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureDigestPKCS1v15SHA256) else { continue }
            try choices.add(key, certificate: SecCertificateCopyData(cert) as Data)
        }
        guard !choices.certificates.isEmpty else { throw Self.unavailable }
        guard try Self.liveTokenID(reader: reader) == tokenID else { throw CardError.cardChanged }
        return try operation(choices, context)
    }

    func certificates(reader: String) throws -> [Data] {
        try withIdentities(reader: reader) { choices, _ in choices.certificates }
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
        guard PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha256,
              let digest = PhoneSignerDigestPolicy.digest(of: digestInfo) else {
            throw CardError.signFailed("SafeNet eToken requires SHA-256")
        }
        return try withIdentities(reader: reader) { choices, context in
            let key = try choices.key(for: certificate)
            try Task.checkCancellation()
            // Only now supply a PIN to the context bound to this exact token and signing key.
            var bytes = Data(pin.utf8)
            defer { bytes.resetBytes(in: bytes.indices) }
            guard !bytes.isEmpty, context.setCredential(bytes, type: .smartCardPIN) else { throw Self.unavailable }
            guard let signature = SecKeyCreateSignature(key, .rsaSignatureDigestPKCS1v15SHA256, digest as CFData, nil) else {
                throw CardError.signFailed("SafeNet PIN outcome unknown. Stop and check the token before another attempt.")
            }
            return signature as Data
        }
    }
}
#endif
