import Foundation
import Security
import MoldSignKit

/// The card access number (CAN) of a Romanian CEI: six digits printed on the card, which open its NFC
/// channel and nothing else. Kept with the saved card so that the next signature asks for the PIN only.
/// It is not a PIN: anyone holding the card can read it. This device only, never in a backup.
final class CardAccessNumberStore {
    private let service: String
    private var memory: [String: String] = [:]
    private let persistent: Bool

    init(persistent: Bool = true) {
        #if DEBUG && os(macOS)
        service = "md.moldsign.cei-access.development"
        #else
        service = "md.moldsign.cei-access"
        #endif
        let environment = ProcessInfo.processInfo.environment
        self.persistent = persistent && environment["MSIGN_DEMO_CARDS"] == nil && environment["MSIGN_QA_NO_HARDWARE"] == nil
    }

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
         kSecUseDataProtectionKeychain: true]
    }

    func number(for certificate: Data) -> String? {
        let account = SavedCardIdentityStore.account(for: certificate)
        if let value = memory[account] { return value }
        guard persistent else { return nil }
        var request = query(account)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), RomanianCEIProfile.acceptsCAN(value) else { return nil }
        return value
    }

    func save(_ number: String, for certificate: Data) {
        guard RomanianCEIProfile.acceptsCAN(number), !certificate.isEmpty else { return }
        let account = SavedCardIdentityStore.account(for: certificate)
        guard persistent else { memory[account] = number; return }
        SecItemDelete(query(account) as CFDictionary)
        var item = query(account)
        item[kSecValueData] = Data(number.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        if SecItemAdd(item as CFDictionary, nil) != errSecSuccess { memory[account] = number }
    }

    @discardableResult func forget(_ certificate: Data) -> Bool {
        let account = SavedCardIdentityStore.account(for: certificate)
        memory[account] = nil
        guard persistent else { return true }
        let status = SecItemDelete(query(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
