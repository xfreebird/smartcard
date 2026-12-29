import Foundation
import CryptoKit

/// Public metadata for a saved USB-token credential. It never joins the eID/NFC picker.
struct SavedTokenIdentityStore {
    struct Entry: Identifiable, Equatable {
        enum Family: String {
            case ePass2003 = "epass2003", idPrime = "idprime"
            case sacMPass = "sac-mpass", safeNetClient = "safenet-client", cryptoMateClient = "cryptomate-client"
        }

        let certificateDER: Data
        let family: Family
        let signaturePIN: Bool
        let verified: Bool
        init(certificateDER: Data, family: Family, signaturePIN: Bool, verified: Bool = false) {
            self.certificateDER = certificateDER
            self.family = family
            self.signaturePIN = signaturePIN
            self.verified = verified
        }
        var id: String {
            let digest = SHA256.hash(data: certificateDER).map { String(format: "%02x", $0) }.joined()
            return "token-v1:\(family.rawValue):\(signaturePIN ? "signature" : "user"):\(digest)"
        }
    }

    private let defaults: UserDefaults
    private let key = "savedNativeTokenCertificates.v1"

    init(defaults: UserDefaults) { self.defaults = defaults }

    func entries(hasPIN: (String) -> Bool) -> [Entry] {
        (records ?? [:]).compactMap { account, value in
            guard let value = value as? [String: Any], let der = value["certificate"] as? Data, !der.isEmpty,
                  let familyValue = value["family"] as? String, let family = Entry.Family(rawValue: familyValue),
                  let signaturePIN = value["signaturePIN"] as? Bool,
                  !signaturePIN || family == .idPrime else { return nil }
            let entry = Entry(certificateDER: der, family: family, signaturePIN: signaturePIN,
                              verified: value["verified"] as? Bool ?? false)
            return entry.id == account && hasPIN(account) ? entry : nil
        }.sorted { $0.id < $1.id }
    }

    @discardableResult func remember(_ entry: Entry) -> Bool {
        guard !entry.certificateDER.isEmpty, !entry.signaturePIN || entry.family == .idPrime,
              var next = records else { return false }
        next[entry.id] = ["certificate": entry.certificateDER, "family": entry.family.rawValue,
                          "signaturePIN": entry.signaturePIN, "verified": entry.verified]
        defaults.set(next, forKey: key)
        return entries(hasPIN: { _ in true }).contains(entry)
    }

    @discardableResult func remove(account: String) -> Bool {
        guard var next = records else { return false }
        next.removeValue(forKey: account)
        defaults.set(next, forKey: key)
        return records?[account] == nil
    }

    private var records: [String: Any]? {
        guard let value = defaults.object(forKey: key) else { return [:] }
        return value as? [String: Any]
    }
}
