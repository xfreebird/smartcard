import Foundation
import MoldSignKit
import Security

/// This device's phone-signer identity and the devices it is paired with.
///
/// The private key authenticates the device to its peers; it never signs documents and gives no access to
/// a card or a PIN. It stays in the Keychain of this device only. Peers are public material (key, name,
/// last announced certificate) and live in preferences.
struct PhoneSignerKeyStore {
    private let service = "md.esemnbun.phone-signer"
    private let account = "identity"
    private let peersKey = "phoneSignerPeers"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferencesStore.defaults) { self.defaults = defaults }

    /// The stored identity, created on first use. Nil when the Keychain refuses to keep one, or holds
    /// one it will not hand over right now: pairing is then unavailable. A key that exists is never
    /// replaced because it could not be read; that would silently undo every pairing.
    func identity() -> PhoneSignerIdentityKey? {
        switch load() {
        case .found(let stored):
            if let key = try? PhoneSignerIdentityKey(rawRepresentation: stored) { return key }
        case .unavailable:
            return nil
        case .missing:
            break
        }
        let key = PhoneSignerIdentityKey()
        return save(key.rawRepresentation) ? key : nil
    }

    var peers: [PhoneSignerPeer] {
        guard let data = defaults.data(forKey: peersKey) else { return [] }
        return (try? JSONDecoder().decode([PhoneSignerPeer].self, from: data)) ?? []
    }

    func save(_ peers: [PhoneSignerPeer]) {
        guard let data = try? JSONEncoder().encode(peers) else { return }
        defaults.set(data, forKey: peersKey)
    }

    /// Forgetting the last peer also drops the identity, so a later pairing starts from a fresh key.
    func reset() {
        defaults.removeObject(forKey: peersKey)
        for dataProtection in [true, false] { SecItemDelete(query(dataProtection: dataProtection) as CFDictionary) }
    }

    private func query(dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: account]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    private enum Stored { case found(Data), missing, unavailable }

    private func load() -> Stored {
        var refused = false
        for dataProtection in stores {
            var query = query(dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data { return .found(data) }
            // "No such item" and "this build has no such keychain" mean there is nothing to lose.
            if status != errSecItemNotFound && status != errSecMissingEntitlement { refused = true }
        }
        return refused ? .unavailable : .missing
    }

    private func save(_ key: Data) -> Bool {
        for dataProtection in stores {
            var item = query(dataProtection: dataProtection)
            SecItemDelete(item as CFDictionary)
            item[kSecValueData as String] = key
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return true }
        }
        return false
    }

    /// Unsigned Debug builds have no data-protection keychain (-34018), same fallback as `PinVault`.
    private var stores: [Bool] {
        #if DEBUG
        [true, false]
        #else
        [true]
        #endif
    }
}
