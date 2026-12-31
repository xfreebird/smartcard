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

/// MPass-only IDPrime adapter. The installed, signed SAC extension owns the provider and card.
/// This never loads a vendor library into eSemnBun or changes the native IDPrime algorithm guard.
struct MacIDPrimeMPassProvider: IDPrimeMPassProvider {
    private static let driver = "com.gemalto.Gemalto-Smart-Card-Token.PKCS11-IDP:"
    private static let unavailable = IDPrimeMPassError.unavailable

    /// The production backend resolves a fresh SecKey/LAContext per call. Fixtures replace every
    /// system operation, so tests never enumerate tokens, query the Keychain or authenticate.
    struct Backend {
        let tokens: () throws -> [MacSafeNetClient.Token]
        let open: (String, Data) throws -> Session
    }

    final class Session {
        let tokenID: String
        let certificate: Data
        let supportsSHA1: () -> Bool
        let setCredential: (Data) -> Bool
        let createSignature: (Data) throws -> Data?
        private var cleanup: (() -> Void)?

        init(tokenID: String, certificate: Data, supportsSHA1: @escaping () -> Bool,
             setCredential: @escaping (Data) -> Bool, createSignature: @escaping (Data) throws -> Data?,
             cleanup: @escaping () -> Void) {
            self.tokenID = tokenID; self.certificate = certificate; self.supportsSHA1 = supportsSHA1
            self.setCredential = setCredential; self.createSignature = createSignature; self.cleanup = cleanup
        }

        func close() { let action = cleanup; cleanup = nil; action?() }
        deinit { close() }
    }

    private let backend: Backend

    init() { backend = Backend(tokens: Self.systemTokens, open: Self.systemSession) }
    init(backend: Backend) { self.backend = backend }

    static func tokenID(reader: String, tokens: [MacSafeNetClient.Token]) throws -> String {
        guard !reader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reader.utf8.count <= 4096, !reader.utf8.contains(0) else { throw CardError.cardChanged }
        let onReader = tokens.filter { $0.slot?.utf8.elementsEqual(reader.utf8) == true }
        guard !onReader.isEmpty else { throw unavailable }
        guard onReader.count == 1, let token = onReader.first else { throw CardError.cardChanged }
        guard token.id.hasPrefix(driver), token.id != driver else { throw unavailable }
        guard token.id.utf8.count <= 8192, !token.id.utf8.contains(0) else { throw CardError.cardChanged }
        return token.id
    }

    private static func comparison(tokenID: String, reader: String, certificate: Data) -> Data {
        // Process-local comparison only. Neither this value nor the underlying token ID is logged.
        var data = Data("IDPrime-MPass-CTK-v1\0".utf8)
        data.append(contentsOf: tokenID.utf8); data.append(0)
        data.append(contentsOf: reader.utf8); data.append(0)
        data.append(certificate.sha256())
        return data.sha256()
    }

    private func currentToken(reader: String) throws -> String {
        try Self.tokenID(reader: reader, tokens: backend.tokens())
    }

    private static func check(_ session: Session, tokenID: String, certificate: Data) throws {
        guard session.tokenID == tokenID, session.certificate == certificate else { throw CardError.cardChanged }
        guard session.supportsSHA1() else { throw unavailable }
    }

    func binding(reader: String, certificate: Data) throws -> Data {
        try Task.checkCancellation()
        guard (1...8192).contains(certificate.count) else { throw CardError.cardChanged }
        let tokenID = try currentToken(reader: reader)
        let session = try backend.open(tokenID, certificate)
        defer { session.close() }
        try Self.check(session, tokenID: tokenID, certificate: certificate)
        guard try currentToken(reader: reader) == tokenID else { throw CardError.cardChanged }
        try Task.checkCancellation()
        return Self.comparison(tokenID: tokenID, reader: reader, certificate: certificate)
    }

    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String, binding: Data,
              stillAuthorized: () -> Bool) throws -> Data {
        guard PhoneSignerDigestPolicy.algorithm(of: digestInfo) == .sha1,
              let digest = PhoneSignerDigestPolicy.digest(of: digestInfo), digest.count == 20,
              ExperimentalTokens.acceptsSafeNetPIN(pin), (1...8192).contains(certificate.count) else {
            throw CardError.cardChanged
        }
        func authorized() throws {
            try Task.checkCancellation()
            guard stillAuthorized() else { throw CardError.cardChanged }
        }
        try authorized()
        let tokenID = try currentToken(reader: reader)
        guard !binding.isEmpty, binding == Self.comparison(tokenID: tokenID, reader: reader, certificate: certificate) else {
            throw CardError.cardChanged
        }
        let session = try backend.open(tokenID, certificate)
        defer { session.close() }
        try Self.check(session, tokenID: tokenID, certificate: certificate)
        guard try currentToken(reader: reader) == tokenID else { throw CardError.cardChanged }
        try authorized()
        var bytes = Data(pin.utf8)
        defer { bytes.resetBytes(in: bytes.indices) }
        guard session.setCredential(bytes) else { throw Self.unavailable }

        // Supplying an LAContext credential does not authorize a later, changed selection.
        // Recheck the exact token, algorithm and approval immediately before the sole call.
        try authorized()
        guard try currentToken(reader: reader) == tokenID else { throw CardError.cardChanged }
        try Self.check(session, tokenID: tokenID, certificate: certificate)
        try authorized()
        let signature: Data?
        do { signature = try session.createSignature(digest) }
        catch { throw Self.signingError(error as NSError) }
        guard let signature, !signature.isEmpty else { throw IDPrimeMPassError.outcomeUnknown }
        return signature
    }

    /// A CTK authentication refusal doesn't tell us the PIN role, counter or
    /// reason. Never pass native error text, retry suggestions or userInfo to the site.
    static func signingError(_ error: NSError) -> IDPrimeMPassError {
        var cause = error
        for _ in 0..<4 {
            if cause.domain == TKError.errorDomain,
               cause.code == TKError.Code.authenticationFailed.rawValue {
                return .authenticationFailed
            }
            guard let inner = cause.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            cause = inner
        }
        return .outcomeUnknown
    }

    private static func systemTokens() throws -> [MacSafeNetClient.Token] {
        let watcher = TKTokenWatcher()
        return try watcher.tokenIDs.map { id in
            guard let info = watcher.tokenInfo(forTokenID: id), info.tokenID == id else { throw CardError.cardChanged }
            return MacSafeNetClient.Token(id: id, slot: info.slotName)
        }
    }

    private static func systemSession(tokenID: String, certificate: Data) throws -> Session {
        let context = LAContext()
        context.interactionNotAllowed = true
        do {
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
                  let identities = result as? [SecIdentity], identities.count <= 32 else { throw unavailable }
            var selected: SecKey?
            for identity in identities {
                var cert: SecCertificate?
                guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { throw CardError.cardChanged }
                guard SecCertificateCopyData(cert) as Data == certificate else { continue }
                guard selected == nil else { throw CardError.cardChanged }
                var key: SecKey?
                guard SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
                      let attributes = SecKeyCopyAttributes(key) as? [String: Any] else { throw CardError.cardChanged }
                let publicAttributes = SecCertificateCopyKey(cert).flatMap { SecKeyCopyAttributes($0) as? [String: Any] }
                guard try MacSafeNetClient.isSigningKey(attributes, tokenID: tokenID,
                    publicKeyLabel: publicAttributes?[kSecAttrApplicationLabel as String] as? Data) else { throw unavailable }
                selected = key
            }
            guard let key = selected else { throw CardError.cardChanged }
            return Session(tokenID: tokenID, certificate: certificate,
                supportsSHA1: { SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureDigestPKCS1v15SHA1) },
                setCredential: { context.setCredential($0, type: .smartCardPIN) },
                createSignature: {
                    var error: Unmanaged<CFError>?
                    guard let signature = SecKeyCreateSignature(key, .rsaSignatureDigestPKCS1v15SHA1, $0 as CFData, &error) else {
                        if let error { throw error.takeRetainedValue() as Error }
                        return nil
                    }
                    return signature as Data
                },
                cleanup: { context.invalidate() })
        } catch {
            context.invalidate()
            throw error
        }
    }
}
#endif
