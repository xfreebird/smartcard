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
        /// Supplied by the same chip session or by a certificate-bound v1 payload.
        /// The document-only v2 payload remains unchanged.
        let certificateDER: Data?

        init(_ document: IdentityDocument, certificateDER: Data? = nil) {
            self.document = document
            self.account = document.documentReference
            self.certificateDER = certificateDER
        }

        // Copies saved by the first iPhone review can still be reopened and deleted.
        fileprivate init(legacy document: IdentityDocument, account: String, certificateDER: Data) {
            self.document = document
            self.account = account
            self.certificateDER = certificateDER
        }

        /// A document-only copy can be linked only by its exact document reference,
        /// or by the original certificate fingerprint used for v1 copies.
        func matchesSavedCopy(_ expected: String, markers: [String: String]) -> Bool {
            guard let reference = certificateReference, let marker = markers[expected],
                  marker.isEmpty || marker == reference else { return false }
            return expected == account || expected == reference
        }

        /// Reuse a verified v1 account rather than offering to save a second copy.
        func usingSavedAccount(in accounts: [String], preferred: String?) -> Copy {
            guard let der = certificateDER, let legacy = certificateReference, accounts.contains(legacy),
                  preferred == legacy || !accounts.contains(account) else { return self }
            return Copy(legacy: document, account: legacy, certificateDER: der)
        }

        var certificateReference: String? {
            guard let der = certificateDER, MobileIdentityVault.validCertificate(der),
                  document.matchesSigningCertificate(der) else { return nil }
            let reference = MobileIdentityVault.account(for: der)
            guard account == document.documentReference || account == reference else { return nil }
            return reference
        }

        /// The first format was keyed by certificate. Unlocking it can also
        /// identify the same document saved later under its document key.
        var registrationAccounts: [String] {
            guard certificateReference != nil else { return [] }
            let documentKey = document.documentReference
            return documentKey == account ? [account] : [account, documentKey]
        }

        /// A sensitive reader session can reset the slot before it returns.
        /// Accept the monitor's new public certificate only when it is identical
        /// to the one selected before reading this document on that reader.
        static func readerResult(_ document: IdentityDocument, selected: Data,
                                 chip: Data?, current: Data?) throws -> Copy {
            guard chip == nil || chip == selected, current == nil || current == selected,
                  document.matchesSigningCertificate(selected) else {
                throw TravelDocumentReader.Failure.wrongCard
            }
            return Copy(document, certificateDER: chip ?? current)
        }
    }
    enum Failure: Error { case invalidCopy, unavailable, alreadySaved, mismatch, certificateUnavailable, registrationFailed }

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
        return Copy(legacy: document, account: account, certificateDER: der)
    }

    /// Older markers do not contain a link. Unknown metadata must leave the
    /// document discoverable without allowing a new link to overwrite it.
    enum Marker: Equatable {
        case unlinked, linked(String), unknown

        init(_ metadata: Any?) {
            guard let metadata else { self = .unlinked; return }
            guard let bytes = metadata as? Data, bytes.count == 64,
                  let reference = String(data: bytes, encoding: .utf8), MobileIdentityVault.validAccount(reference)
            else { self = .unknown; return }
            self = .linked(reference)
        }

        func attach(_ reference: String, update: (Data) -> Bool) -> Bool {
            guard MobileIdentityVault.validAccount(reference) else { return false }
            switch self {
            case .linked(let existing): return existing == reference
            case .unknown: return false
            case .unlinked: return update(Data(reference.utf8))
            }
        }
    }

    static func cardIndex(markers: [[String: Any]]) -> [String: String] {
        var index = [String: String]()
        for marker in markers {
            guard let account = marker[kSecAttrAccount as String] as? String, validAccount(account) else { continue }
            if case let .linked(reference) = Marker(marker[kSecAttrGeneric as String]) {
                index[account] = reference
            } else {
                index[account] = ""
            }
        }
        return index
    }

    /// V1 used the certificate digest as the key. A V2 marker can hold
    /// the same digest explicitly, independently of PIN storage.
    static func hasRegistration(for der: Data, in index: [String: String]) -> Bool {
        let reference = account(for: der)
        return index[reference] == "" || index.values.contains(reference)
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
    func accounts() -> [String] { cardIndex().keys.sorted() }

    func cardIndex() -> [String: String] { (try? checkedCardIndex()) ?? [:] }

    /// A deletion must distinguish an empty index from an unavailable Keychain.
    func checkedCardIndex() throws -> [String: String] {
        var search = query(index: true)
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        search[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw Failure.unavailable }
        return Self.cardIndex(markers: items)
    }

    /// Link an older saved copy in place. Never read or rewrite the protected payload.
    @discardableResult
    func link(_ copy: Copy) -> Bool {
        guard let reference = copy.certificateReference else { return false }
        let accounts = copy.registrationAccounts
        return Self.mutations.withLock {
            guard attach(reference, to: copy.account) else { return false }
            for account in accounts where account != copy.account {
                _ = attach(reference, to: account)
            }
            return true
        }
    }

    /// Caller holds mutations. Only fill a missing attribute on an existing marker.
    private func attach(_ reference: String, to account: String) -> Bool {
        let marker = query(account, index: true)
        var search = marker
        search[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any] else { return false }
        return Marker(item[kSecAttrGeneric as String]).attach(reference) { bytes in
            let update = [kSecAttrGeneric as String: bytes]
            return SecItemUpdate(marker as CFDictionary, update as CFDictionary) == errSecSuccess
        }
    }

    func save(_ document: IdentityDocument, certificateDER: Data? = nil) throws {
        let payload = try Self.encode(document)
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                          .userPresence, nil) else { throw Failure.unavailable }
        let copy = Copy(document, certificateDER: certificateDER)
        let account = copy.account
        let reference = copy.certificateReference
        var item = query(account)
        item[kSecAttrAccessControl as String] = access
        item[kSecValueData as String] = payload

        // Create the marker first so an interrupted write cannot leave an undiscoverable copy.
        // A duplicate must never replace an existing protected item or remove its marker.
        var marker = query(account, index: true)
        marker[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        marker[kSecValueData as String] = Data([1])
        if let reference { marker[kSecAttrGeneric as String] = Data(reference.utf8) }
        try Self.mutations.withLock {
            let indexed = SecItemAdd(marker as CFDictionary, nil)
            guard indexed == errSecSuccess || indexed == errSecDuplicateItem else { throw Failure.unavailable }
            let status = SecItemAdd(item as CFDictionary, nil)
            if indexed == errSecDuplicateItem, let reference, status == errSecSuccess || status == errSecDuplicateItem {
                _ = attach(reference, to: account)
            }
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
