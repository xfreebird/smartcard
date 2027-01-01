import Foundation
import MoldSignKit

/// What the PIN dialog shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest {
    /// The PIN belongs to the approved certificate's key, even when the same
    /// SafeNet token also holds keys protected by a different PIN.
    enum TokenPIN {
        case ePass2003, safeNetUser, safeNetSignature, safeNetClient, cryptoMateClient, safeNetMPass, romanianSigning

        init?(_ certificate: SigningService.CertificateSummary) {
            if certificate.country == .romania { self = .romanianSigning; return }
            switch certificate.tokenFamily {
            case .ePass2003: self = .ePass2003
            case .idPrime: self = certificate.usesSignaturePIN ? .safeNetSignature : .safeNetUser
            case .safeNetJava: self = .safeNetClient
            case .cryptoMate64: self = .cryptoMateClient
            case nil: return nil
            }
        }

        var supportsSavedPIN: Bool {
            self != .romanianSigning
        }

        func enabled(in settings: AppSettings) -> Bool {
            switch self {
            case .romanianSigning: return settings.usesRomanianCEI
            case .safeNetClient: return settings.experimentalTokensEnabled && settings.safeNetClientEnabled
            case .cryptoMateClient: return settings.experimentalTokensEnabled && settings.cryptoMateClientEnabled
            case .safeNetMPass: return settings.nativeTokensEnabled && settings.safeNetMPassEnabled
            case .ePass2003, .safeNetUser, .safeNetSignature: return settings.nativeTokensEnabled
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
    /// A new value for the PIN already saved here: typed twice, and never sent to the card or token.
    var replacing = false
    /// Why the last attempt to save failed.
    var saveProblem: String?
    /// Hands over the way to withdraw the prompt, as if it had been cancelled.
    var presented: ((_ close: @escaping () -> Void) -> Void)?
    var fromBrowser = false
    var tokenPIN: TokenPIN?
    /// Public certificate identity for the native token approval. Never a PIN or vault account.
    var certificateFingerprint: String?

    func accepts(_ pin: String) -> Bool {
        switch tokenPIN {
        case .romanianSigning: return RomanianCEIProfile.PINRole.signing.accepts(pin)
        case .ePass2003: return ExperimentalTokens.acceptsPIN(pin)
        case .safeNetUser, .safeNetSignature, .safeNetMPass: return ExperimentalTokens.acceptsSafeNetPIN(pin)
        case .safeNetClient: return ExperimentalTokens.acceptsSafeNetClientPIN(pin)
        case .cryptoMateClient: return ExperimentalTokens.acceptsCryptoMatePIN(pin)
        case nil: return (4...8).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}
