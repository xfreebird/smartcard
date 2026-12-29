import MoldSignKit

/// Public display context only. This guidance cannot authorize a token operation.
struct TokenPINHelpContext: Identifiable {
    let certificate: SigningService.CertificateSummary
    let id: String
    let role: USBTokenPIN

    init?(certificate: SigningService.CertificateSummary) {
        guard certificate.isUSBToken, let account = certificate.savedPINCredentialID,
              let role = certificate.tokenPIN, role.isNative else { return nil }
        self.certificate = certificate
        self.id = account
        self.role = role
    }

    var warnsAboutLinkedPINs: Bool { certificate.isIDPrime }
    var detail: L10n.Key {
        switch role {
        case .ePass2003: .token_pin_change_help_epass
        case .safeNetUser: .token_pin_change_help_safenet_user
        case .safeNetSignature: .token_pin_change_help_safenet_signature
        default: .token_pin_change_help_detail
        }
    }
}
