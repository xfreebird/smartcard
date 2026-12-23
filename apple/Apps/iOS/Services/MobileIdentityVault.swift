import CryptoKit
import Foundation
import MoldSignKit
import Security
#if os(iOS)
import LocalAuthentication
#endif

/// One optional offline copy per document, regardless of the transport used to read it.
/// A copy never supplies a PIN, authorizes signing, or indicates that the chip is present.
struct MobileIdentityVault: Sendable {
    struct Copy: Sendable {
        let document: IdentityDocument
        let account: String

        init(_ document: IdentityDocument) {
            self.document = document
            self.account = document.documentReference
        }

        // Copies saved by the first iPhone review can still be reopened and deleted.
        fileprivate init(legacy document: IdentityDocument, account: String) {
            self.document = document
            self.account = account
        }
    }
    enum Failure: Error { case invalidCopy, unavailable, alreadySaved }

    static func account(for certificateDER: Data) -> String {
        SHA256.hash(data: certificateDER).map { String(format: "%02x", $0) }.joined()
    }

    static func validAccount(_ account: String) -> Bool {
        account.utf8.count == 64 && account.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // Version 1 included a public certificate. Version 2 binds to the document itself.
    private static let certificateLimit = 4096
    private static let payloadLimit = 3 + certificateLimit + 257 * 1024

    private static func validCertificate(_ der: Data) -> Bool {
        guard (1...certificateLimit).contains(der.count),
              let certificate = SecCertificateCreateWithData(nil, der as CFData) else { return false }
        return SecCertificateCopyData(certificate) as Data == der
    }

    static func encode(_ document: IdentityDocument) throws -> Data {
        try Data([2]) + document.mobilePreview()
    }

    static func decode(_ payload: Data, account: String) throws -> Copy {
        guard validAccount(account), (4...payloadLimit).contains(payload.count) else { throw Failure.invalidCopy }
        if payload.first == 2 {
            return Copy(try IdentityDocument(mobilePreview: Data(payload.dropFirst()), reference: account))
        }
        guard payload.first == 1 else { throw Failure.invalidCopy }
        let count = payload.dropFirst().prefix(2).reduce(0) { $0 << 8 | Int($1) }
        guard (1...certificateLimit).contains(count), count < payload.count - 3 else { throw Failure.invalidCopy }
        let der = Data(payload.dropFirst(3).prefix(count))
        guard Self.account(for: der) == account, validCertificate(der),
              let document = try? IdentityDocument(savedPreview: Data(payload.dropFirst(3 + count)), certificateDER: der)
        else { throw Failure.invalidCopy }
        return Copy(legacy: document, account: account)
    }

    #if os(iOS)
    private static let service = "md.moldsign.ios.document-copy"
    private static let mutations = NSLock()

    private func query(_ account: String? = nil, index: Bool = false) -> [String: Any] {
        var result: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: index ? Self.service + ".accounts" : Self.service,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true
        ]
        if let account { result[kSecAttrAccount as String] = account }
        return result
    }

    /// Presence-protected items can reject even an attributes-only query. The device-only
    /// index contains just the fingerprints and a constant marker. Listing never requests data.
    func accounts() -> [String] {
        var search = query(index: true)
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        search[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.filter(Self.validAccount).sorted()
    }

    func save(_ document: IdentityDocument) throws {
        let payload = try Self.encode(document)
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                          .userPresence, nil) else { throw Failure.unavailable }
        let account = document.documentReference
        var item = query(account)
        item[kSecAttrAccessControl as String] = access
        item[kSecValueData as String] = payload

        // Create the marker first so an interrupted write cannot leave an undiscoverable copy.
        // A duplicate must never replace an existing protected item or remove its marker.
        var marker = query(account, index: true)
        marker[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        marker[kSecValueData as String] = Data([1])
        try Self.mutations.withLock {
            let indexed = SecItemAdd(marker as CFDictionary, nil)
            guard indexed == errSecSuccess || indexed == errSecDuplicateItem else { throw Failure.unavailable }
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem { throw Failure.alreadySaved }
            guard status == errSecSuccess else {
                if indexed == errSecSuccess { SecItemDelete(query(account, index: true) as CFDictionary) }
                throw Failure.unavailable
            }
        }
    }

    /// Each explicit unlock gets a fresh context. Cancellation must also dismiss the system prompt.
    func load(account: String, reason: String) async throws -> Copy? {
        try Task.checkCancellation()
        guard Self.validAccount(account), !reason.isEmpty else { throw Failure.invalidCopy }
        let indexed = SecItemCopyMatching(query(account, index: true) as CFDictionary, nil)
        if indexed == errSecItemNotFound { return nil }
        guard indexed == errSecSuccess else { throw Failure.unavailable }
        let context = LAContext()
        defer { context.invalidate() }
        do {
            let unlocked = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            } onCancel: { context.invalidate() }
            guard unlocked else { throw Failure.unavailable }
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        context.interactionNotAllowed = true
        var search = query(account)
        search[kSecUseAuthenticationContext as String] = context
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        try Task.checkCancellation()
        if status == errSecItemNotFound { return nil }
        if status == errSecUserCanceled { throw CancellationError() }
        guard status == errSecSuccess, let payload = result as? Data else { throw Failure.unavailable }
        let copy = try Self.decode(payload, account: account)
        try Task.checkCancellation()
        return copy
    }

    @discardableResult
    func delete(account: String) -> Bool {
        guard Self.validAccount(account) else { return false }
        return Self.mutations.withLock {
            let status = SecItemDelete(query(account) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { return false }
            let index = SecItemDelete(query(account, index: true) as CFDictionary)
            return index == errSecSuccess || index == errSecItemNotFound
        }
    }
    #endif
}
