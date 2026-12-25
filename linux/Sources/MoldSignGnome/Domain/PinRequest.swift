import Foundation
import MoldSignKit

/// What the PIN dialog shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest {
    /// The PIN belongs to the approved certificate's key, even when the same
    /// SafeNet token also holds keys protected by a different PIN.
    enum TokenPIN {
        case ePass2003, safeNetUser, safeNetSignature, safeNetClient

        init?(_ certificate: SigningService.CertificateSummary) {
            guard certificate.isUSBToken else { return nil }
            if certificate.isSafeNetClient {
                self = .safeNetClient
            } else if certificate.isIDPrime {
                self = certificate.usesSignaturePIN ? .safeNetSignature : .safeNetUser
            } else {
                self = .ePass2003
            }
        }

        func enabled(in settings: AppSettings) -> Bool {
            settings.experimentalTokensEnabled && (self != .safeNetClient || settings.safeNetClientEnabled)
        }
    }

    let holder: String
    /// One line about what is being signed ("2 documente", "msign.gov.md · cerere.pdf").
    let purpose: String
    let attemptsLeft: Int?
    let canRemember: Bool
    /// nil when the vault works; otherwise why "remember" is unavailable.
    let vaultProblem: String?
    var saveOnly = false
    var fromBrowser = false
    var tokenPIN: TokenPIN?

    func accepts(_ pin: String) -> Bool {
        switch tokenPIN {
        case .ePass2003: return ExperimentalTokens.acceptsPIN(pin)
        case .safeNetUser, .safeNetSignature: return ExperimentalTokens.acceptsSafeNetPIN(pin)
        case .safeNetClient: return ExperimentalTokens.acceptsSafeNetClientPIN(pin)
        case nil: return (4...8).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}
