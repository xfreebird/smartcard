import Foundation
import MoldSignKit

/// What the PIN dialog shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest {
    /// The PIN belongs to the approved certificate's key, even when the same
    /// SafeNet token also holds keys protected by a different PIN.
    enum TokenPIN {
        case ePass2003, safeNetUser, safeNetSignature, safeNetClient, cryptoMateClient

        init?(_ certificate: SigningService.CertificateSummary) {
            switch certificate.tokenFamily {
            case .ePass2003: self = .ePass2003
            case .idPrime: self = certificate.usesSignaturePIN ? .safeNetSignature : .safeNetUser
            case .safeNetJava: self = .safeNetClient
            case .cryptoMate64: self = .cryptoMateClient
            case nil: return nil
            }
        }

        func enabled(in settings: AppSettings) -> Bool {
            guard settings.experimentalTokensEnabled else { return false }
            switch self {
            case .safeNetClient: return settings.safeNetClientEnabled
            case .cryptoMateClient: return settings.cryptoMateClientEnabled
            case .ePass2003, .safeNetUser, .safeNetSignature: return true
            }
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
        case .cryptoMateClient: return ExperimentalTokens.acceptsCryptoMatePIN(pin)
        case nil: return (4...8).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}
