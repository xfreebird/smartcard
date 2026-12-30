import Foundation
import MoldSignKit

/// Public display metadata only. Token accounts never enter the eID/NFC identity directory.
/// The PIN itself remains in Secret Service under an exact native or provider-specific account.
struct SavedTokenPIN: Codable, Equatable {
    let id: String
    var holder: String?
    var notAfter: Date?

    init?(id: String, holder: String? = nil, notAfter: Date? = nil) {
        guard Self.parts(id) != nil else { return nil }
        self.id = id
        self.holder = holder
        self.notAfter = notAfter
    }

    init?(_ certificate: SigningService.CertificateSummary) {
        self.init(certificate, account: certificate.linuxPINCredentialID)
    }

    init?(_ certificate: SigningService.CertificateSummary, account: String?) {
        guard certificate.isUSBToken, let id = account ?? certificate.linuxPINCredentialID,
              certificate.linuxPINCredentialIDs.contains(id) else { return nil }
        self.init(id: id, holder: certificate.holder, notAfter: certificate.notAfter)
    }

    private static func parts(_ id: String) -> [Substring]? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "token-v1",
              ["epass2003", "idprime", "sac-mpass", "safenet-client", "cryptomate-client"].contains(String(parts[1])),
              parts[2] == "user" || (parts[1] == "idprime" && parts[2] == "signature"),
              parts[3].utf8.count == 64,
              parts[3].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return parts
    }

    var valid: Bool { Self.parts(id) != nil }
    var provider: String { String(Self.parts(id)?[1] ?? "") }
    var family: TokenFamily {
        switch provider {
        case "epass2003": return .ePass2003
        case "safenet-client": return .safeNetJava
        case "cryptomate-client": return .cryptoMate64
        default: return .idPrime
        }
    }
    var displayName: String {
        switch provider {
        case "sac-mpass": return L10n.text(.token_saved_mpass_title)
        case "safenet-client": return L10n.text(.token_saved_safenet_client_title)
        case "cryptomate-client": return L10n.text(.token_saved_cryptomate_client_title)
        default: return family.signingDeviceName
        }
    }
    var roleLabel: L10n.Key {
        switch provider {
        case "sac-mpass": return .token_mpass_sac_pin_label
        case "safenet-client": return .token_safenet_client_pin_label
        default: return signaturePIN ? .token_pin_role_signature : .token_pin_role_user
        }
    }
    func matches(_ certificate: SigningService.CertificateSummary) -> Bool {
        certificate.linuxPINCredentialIDs.contains(id)
    }
    /// A token the app drives itself, not an installed client's or provider's account.
    var isNative: Bool { ["epass2003", "idprime"].contains(provider) }
    /// The account of a native token's user PIN: the one PIN that can be changed here.
    var isNativeUserPIN: Bool { isNative && !signaturePIN }
    var signaturePIN: Bool { Self.parts(id)?[2] == "signature" }
    var fingerprint: String { String(Self.parts(id)?.last ?? "") }
}

extension SigningService.CertificateSummary {
    /// Installed-client credentials never share the native SafeNet user's account.
    var linuxPINCredentialID: String? {
        if let native = savedPINCredentialID { return native }
        guard !der.isEmpty, !usesSignaturePIN,
              [isEPass2003, isIDPrime, isSafeNetClient, isCryptoMateClient].filter({ $0 }).count == 1 else { return nil }
        let provider: String
        if isSafeNetClient { provider = "safenet-client" }
        else if isCryptoMateClient { provider = "cryptomate-client" }
        else { return nil }
        return "token-v1:\(provider):user:\(der.sha256().hexString.lowercased())"
    }

    func linuxPINCredentialID(mpass: Bool) -> String? {
        guard mpass else { return linuxPINCredentialID }
        guard isIDPrime, !usesSignaturePIN, !isEPass2003, !isSafeNetClient, !isCryptoMateClient,
              savedPINCredentialID != nil else { return nil }
        return "token-v1:sac-mpass:user:\(der.sha256().hexString.lowercased())"
    }

    var linuxPINCredentialIDs: [String] {
        [linuxPINCredentialID, isIDPrime ? linuxPINCredentialID(mpass: true) : nil].compactMap { $0 }
    }
    var supportsLinuxSavedPIN: Bool { linuxPINCredentialID != nil }
}

/// A refused or uncertain authentication must not silently reuse the same saved credential.
/// These messages originate in the native drivers after their single PIN command.
enum SavedPINFailure {
    static func invalidates(_ error: Error) -> Bool {
        switch error {
        case CardError.wrongPIN, CardError.pinBlocked: return true
        case IDPrimeMPassError.outcomeUnknown, IDPrimeMPassError.invalidSignature: return true
        case CardError.signFailed(let message):
            return message.hasPrefix("ePass2003 PIN outcome unknown") || message.hasPrefix("SafeNet PIN outcome unknown") ||
                message.hasPrefix("CryptoMate64 PIN outcome unknown") || message == "SafeNet PIN rejected" ||
                message == "CryptoMate64 PIN rejected" || message.hasSuffix("signature did not verify")
        default: return false
        }
    }
}
