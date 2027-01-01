import Foundation
import LocalAuthentication
import Security

/// Stored PIN: eIDs retain the certificate SHA-1 account; supported native USB tokens use
/// a versioned complete-certificate SHA-256, family and PIN-role account.
///
/// Signing PINs always use a fresh device-owner authentication context. Only document
/// previews can reuse an authentication context within one unlock action.
/// Signed builds also get `SecAccessControl(.userPresence)` on a data-protection keychain item.
/// Mac builds require a protected Keychain item even during development. iOS DEBUG retains its development fallback.
/// Release reads only the protected store; legacy records require manual PIN entry and saving again.
protocol PinStoring {
    func savedAccounts() -> [String]
    func hasPIN(certID: String) -> Bool
    func save(_ pin: String, certID: String) throws
    func load(certID: String, reason: String) async throws -> String?
    @discardableResult func delete(certID: String) -> Bool
}

#if DEBUG && os(macOS)
/// Offline tests may inject an in-memory vault with explicit cancellation and failure controls.
protocol OfflinePINFixture: PinStoring {}
#endif

struct PinVault: PinStoring {
    private let service: String

    init() { self.init(service: "md.moldsign.pin") }

    private init(service: String) {
        #if DEBUG && os(macOS)
        // Review builds must not change credentials belonging to an installed release.
        self.service = service + ".development"
        #else
        self.service = service
        #endif
    }

    static let romanianPreview = PinVault(service: "md.moldsign.cei-preview")

    #if os(macOS)
    /// Each purpose has its own protected items and account index, keyed by certificate.
    static let documentAccess = PinVault(service: "md.moldsign.document-access")
    static let documentPreview = PinVault(service: "md.moldsign.document-preview")
    #endif

    // Production must not discover or release legacy records without a Keychain presence ACL.
    private var readableStores: [Bool] {
        #if DEBUG && !os(macOS)
        [true, false]
        #else
        [true]
        #endif
    }

    #if os(macOS)
    // A .userPresence item can reject even an attributes-only list while locked.
    // Index only the existing certificate identifier. No name, certificate or secret.
    private func indexQuery(_ certID: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service + ".accounts",
                                    kSecUseDataProtectionKeychain as String: true]
        if let certID { query[kSecAttrAccount as String] = certID }
        return query
    }
    #endif

    /// Metadata only, including cards that are currently disconnected.
    func savedAccounts() -> [String] {
        var accounts = Set<String>()
        #if os(macOS)
        var query = indexQuery()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let items = result as? [[String: Any]] {
            for item in items {
                if let id = item[kSecAttrAccount as String] as? String, hasPIN(certID: id) { accounts.insert(id) }
            }
        }
        // Older releases wrote protected PINs without an index. A silent
        // attributes query may discover those accounts while unlocked.
        guard service == PinVault().service else { return accounts.sorted() }
        #endif
        for dataProtection in readableStores {
            var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitAll]
            if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
            let silent = LAContext()
            silent.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = silent
            var result: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
               let items = result as? [[String: Any]] {
                for item in items {
                    if let account = item[kSecAttrAccount as String] as? String { accounts.insert(account) }
                }
            }
        }
        return accounts.sorted()
    }

    func hasPIN(certID: String) -> Bool {
        let silent = LAContext()
        silent.interactionNotAllowed = true
        return readableStores.contains { dataProtection in
            var query = baseQuery(certID, dataProtection: dataProtection)
            query[kSecUseAuthenticationContext as String] = silent
            let status = SecItemCopyMatching(query as CFDictionary, nil)
            return status == errSecSuccess || status == errSecInteractionNotAllowed
        }
    }

    func save(_ pin: String, certID: String) throws {
        #if !os(macOS)
        delete(certID: certID)
        #endif
        try insert(pin, certID: certID, allowDevelopmentFallback: true)
    }

    /// Manual setup must never overwrite a PIN or fall back to an unprotected item.
    func saveNewPIN(_ pin: String, certID: String) throws {
        try insert(pin, certID: certID, allowDevelopmentFallback: false)
    }

    private func insert(_ pin: String, certID: String, allowDevelopmentFallback: Bool) throws {
        if let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) {
            var item = baseQuery(certID, dataProtection: true)
            item[kSecValueData as String] = Data(pin.utf8)
            item[kSecAttrAccessControl as String] = access
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecSuccess {
                #if os(macOS)
                var index = indexQuery(certID)
                index[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                index[kSecValueData as String] = Data([1])
                let indexed = SecItemAdd(index as CFDictionary, nil)
                guard indexed == errSecSuccess || indexed == errSecDuplicateItem else {
                    SecItemDelete(baseQuery(certID, dataProtection: true) as CFDictionary)
                    throw VaultError.keychain(indexed)
                }
                #endif
                return
            }
            #if DEBUG && !os(macOS)
            guard allowDevelopmentFallback, status == errSecMissingEntitlement else { throw VaultError.keychain(status) }
            #else
            throw VaultError.keychain(status)
            #endif
        }
        #if DEBUG && !os(macOS)
        guard allowDevelopmentFallback else { throw VaultError.keychain(errSecParam) }
        var item = baseQuery(certID, dataProtection: false)
        item[kSecValueData as String] = Data(pin.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
        #else
        throw VaultError.keychain(errSecParam)
        #endif
    }

    /// An explicit cancellation returns nil. Missing or inaccessible data is an error.
    @MainActor func load(certID: String, reason: String) async throws -> String? {
        let context = LAContext()
        defer { context.invalidate() }
        return try await authenticateAndRead(certID: certID, reason: reason, context: context)
    }

    @MainActor func loadRomanianPreview(certID: String, reason: String, context: LAContext,
                                        authenticated: Bool) async throws -> String? {
        guard service == Self.romanianPreview.service else { throw VaultError.keychain(errSecParam) }
        if authenticated { return try readValue(certID: certID, context: context) }
        return try await authenticateAndRead(certID: certID, reason: reason, context: context)
    }

    #if os(macOS)
    @MainActor func loadDocumentPreview(certID: String, reason: String, context: LAContext,
                                        authenticated: Bool) async throws -> String? {
        guard service == Self.documentPreview.service else { throw VaultError.keychain(errSecParam) }
        if authenticated { return try readValue(certID: certID, context: context) }
        return try await authenticateAndRead(certID: certID, reason: reason, context: context)
    }
    #endif

    @MainActor private func authenticateAndRead(certID: String, reason: String, context: LAContext) async throws -> String? {
        guard hasPIN(certID: certID) else { throw VaultError.keychain(errSecItemNotFound) }
        try Task.checkCancellation()
        context.localizedCancelTitle = L10n.text(.ui_cancel)
        let cancel: @MainActor @Sendable () -> Void = { context.invalidate() }
        do {
            let unlocked: Bool = try await withTaskCancellationHandler {
                try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            } onCancel: { Task { @MainActor in cancel() } }
            guard unlocked else { throw VaultError.keychain(errSecAuthFailed) }
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel {
            return nil
        }
        return try readValue(certID: certID, context: context)
    }

    private func readValue(certID: String, context: LAContext) throws -> String {
        try Task.checkCancellation()
        context.interactionNotAllowed = true
        var status = errSecItemNotFound
        for dataProtection in readableStores {
            var query = baseQuery(certID, dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecUseAuthenticationContext as String] = context
            var out: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &out)
            if status == errSecSuccess {
                guard let data = out as? Data, let value = String(data: data, encoding: .utf8) else {
                    throw VaultError.keychain(errSecDecode)
                }
                try Task.checkCancellation()
                return value
            }
        }
        throw VaultError.keychain(status)
    }

    @discardableResult func delete(certID: String) -> Bool {
        let status = SecItemDelete(baseQuery(certID, dataProtection: true) as CFDictionary)
        #if os(macOS)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        let index = SecItemDelete(indexQuery(certID) as CFDictionary)
        return index == errSecSuccess || index == errSecItemNotFound
        #else
        let legacy = SecItemDelete(baseQuery(certID, dataProtection: false) as CFDictionary)
        return [status, legacy].allSatisfy { $0 == errSecSuccess || $0 == errSecItemNotFound }
        #endif
    }

    private func baseQuery(_ certID: String, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: certID]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    enum VaultError: Error { case keychain(OSStatus) }
}
