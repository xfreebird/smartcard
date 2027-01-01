import Foundation
import CryptoKit

/// A card assembled from the existing accounts. Only the public certificate can
/// identify a signing card. The other fields describe what is available to unlock.
struct CardRecord: Identifiable, Equatable {
    let id: String
    let certificateDER: Data?
    let hasPIN: Bool
    let hasAccess: Bool
    let hasPreview: Bool
    let documentAccounts: [String]

    /// Reading the indexes in place preserves older PIN-only, Mac preview-only
    /// and iPhone document-only accounts even when no certificate was saved.
    static func aggregate(certificates: [Data], pins: [String], access: [String], previews: [String],
                          documents: [String: String], knownAccounts: [String] = []) -> [CardRecord] {
        let pins = Set(pins), access = Set(access), previews = Set(previews)
        // Repeated encounters over different interfaces must agree on the entire DER.
        let byID = Dictionary(grouping: Set(certificates).filter { !$0.isEmpty },
                              by: SavedCardIdentityStore.account(for:))
            .compactMapValues { $0.count == 1 ? $0.first : nil }
        let byFingerprint = Dictionary(grouping: byID) { entry in
            SHA256.hash(data: entry.value).map { String(format: "%02x", $0) }.joined()
        }.compactMapValues { $0.count == 1 ? $0.first?.key : nil }

        var ids = Set(byID.keys).union(pins).union(access).union(previews).union(knownAccounts)
        var copies: [String: [String]] = [:]
        for (account, link) in documents {
            // iPhone v1 used the certificate fingerprint as its account. v2
            // uses a document reference and may have no confirmed link yet.
            let fingerprint = link.isEmpty ? account : link
            let conflict = byFingerprint[account] != nil && fingerprint != account
            let id = conflict ? account : (byFingerprint[fingerprint] ?? account)
            ids.insert(id)
            copies[id, default: []].append(account)
        }
        return ids.sorted().map { id in
            CardRecord(id: id, certificateDER: byID[id], hasPIN: pins.contains(id), hasAccess: access.contains(id),
                       hasPreview: previews.contains(id) || copies[id] != nil, documentAccounts: copies[id]?.sorted() ?? [])
        }
    }
}

/// Only public signing certificates live here. PINs and optional details stay
/// in their existing Keychain services under the original account identifiers.
struct SavedCardIdentityStore {
    private let defaults: UserDefaults
    private let legacyKey = "savedPINCardCertificates"
    private let key = "registeredCardCertificates.v2"
    enum Profile: String { case moldova = "md.cosmox", romania = "ro.cei.2025" }
    private let profileKey = "registeredCardProfiles.v1"
    private let nfcDefaultKey = "defaultNFCCard.v1"
    // Keep the previous iOS browser choice across upgrades. Sign and Browser now share it.
    private let methodKey = "browserAuthenticationNFC"

    init(defaults: UserDefaults) { self.defaults = defaults }

    func prefersNFC(available: Bool, demo: Bool) -> Bool {
        available && (demo || (defaults.object(forKey: methodKey) as? Bool ?? true))
    }

    func saveSigningMethod(nfc: Bool, available: Bool, demo: Bool) {
        // A device with no choice must not erase the owner's preference.
        guard available, !demo else { return }
        defaults.set(nfc, forKey: methodKey)
    }

    /// Legacy metadata could outlive its protected item. Let the caller promote
    /// a validated entry with remember(_:) and retry on any later launch if the
    /// Keychain is temporarily unavailable. Never discard unconfirmed entries.
    func registeredCertificates(linkedDocuments: Set<String> = [], hasLegacyItem: (String) -> Bool) -> [Data] {
        var restored = certificates(for: key)
        for (account, der) in certificates(for: legacyKey) where restored[account] == nil {
            if hasLegacyItem(account) || (!linkedDocuments.isEmpty && linkedDocuments.contains(
                SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
            )) { restored[account] = der }
        }
        return restored.sorted { $0.key < $1.key }.map(\.value)
    }

    func certificates(hasSavedPIN: (String) -> Bool) -> [Data] {
        registeredCertificates(hasLegacyItem: hasSavedPIN).filter { hasSavedPIN(Self.account(for: $0)) }
    }

    private func certificates(for key: String) -> [String: Data] {
        var valid: [String: Data] = [:]
        for (account, value) in records(for: key) ?? [:] {
            guard let der = value as? Data, !der.isEmpty, Self.account(for: der) == account else { continue }
            valid[account] = der
        }
        return valid
    }

    /// The profile is recorded only after a card operation. Legacy registrations have no tag.
    func profile(for certificate: Data) -> Profile? {
        guard isRegistered(certificate),
              let raw = records(for: profileKey)?[Self.account(for: certificate)] as? String else { return nil }
        return Profile(rawValue: raw)
    }

    /// Publish a registration only after the exact certificate is readable.
    @discardableResult func remember(_ certificate: Data, profile: Profile? = nil) -> Bool {
        guard !certificate.isEmpty, var next = records(for: key) else { return false }
        let account = Self.account(for: certificate)
        // A verified reread can repair a broken value at this same key. Never
        // overwrite another correctly keyed identity.
        if let old = next[account] as? Data, Self.account(for: old) == account {
            guard old == certificate else { return false }
        } else {
            next[account] = certificate
            defaults.set(next, forKey: key)
        }
        if let profile, var profiles = records(for: profileKey), profiles[account] as? String != profile.rawValue {
            profiles[account] = profile.rawValue
            defaults.set(profiles, forKey: profileKey)
        }
        return isRegistered(certificate)
    }

    func isRegistered(_ certificate: Data) -> Bool {
        !certificate.isEmpty && (records(for: key)?[Self.account(for: certificate)] as? Data) == certificate
    }

    func setDefaultSigningCard(_ certificate: Data) -> Bool {
        guard isRegistered(certificate) else { return false }
        let account = Self.account(for: certificate)
        defaults.set(account, forKey: nfcDefaultKey)
        return defaults.string(forKey: nfcDefaultKey) == account
    }

    /// Called after a new registration or a complete restore, never halfway through
    /// migration. A pre-existing collection has no reliable insertion order.
    func defaultNFCAccount(among certificates: [Data]) -> String? {
        guard let registered = records(for: key) else { return nil }
        if let account = defaults.string(forKey: nfcDefaultKey) {
            guard let der = registered[account] as? Data, !der.isEmpty,
                  Self.account(for: der) == account, certificates.contains(der) else { return nil }
            return account
        }
        guard registered.count == 1, certificates.count == 1,
              let der = certificates.first, isRegistered(der) else { return nil }
        let account = Self.account(for: der)
        defaults.set(account, forKey: nfcDefaultKey)
        return account
    }

    @discardableResult func remove(account: String) -> Bool {
        for namespace in [profileKey, legacyKey, key] {
            guard var next = records(for: namespace), next.removeValue(forKey: account) != nil else { continue }
            defaults.set(next, forKey: namespace)
        }
        let removed = [legacyKey, key].allSatisfy { namespace in
            guard let remaining = records(for: namespace) else { return false }
            return remaining[account] == nil
        }
        if removed, defaults.string(forKey: nfcDefaultKey) == account {
            defaults.removeObject(forKey: nfcDefaultKey)
        }
        return removed
    }

    // Preserve unknown entries on updates. One malformed value must never turn
    // the whole dictionary into an empty one and lose the remaining cards.
    private func records(for key: String) -> [String: Any]? {
        guard let value = defaults.object(forKey: key) else { return [:] }
        return value as? [String: Any]
    }

    static func account(for certificate: Data) -> String {
        Insecure.SHA1.hash(data: certificate).map { String(format: "%02x", $0) }.joined()
    }
}
