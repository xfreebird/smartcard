import SwiftUI
import MoldSignKit

/// Distinct PINs on the same token have separate retry counters.
enum USBTokenPIN: Hashable, CaseIterable {
    case ePass2003, safeNetUser, safeNetSignature
    #if os(macOS)
    case safeNetClient
    #endif

    var isNative: Bool {
        switch self {
        case .ePass2003, .safeNetUser, .safeNetSignature: return true
        default: return false
        }
    }

    /// A token cannot read the old certificate-only eID account or another token/PIN role.
    func acceptsCredentialID(_ account: String, mpass: Bool = false) -> Bool {
        guard !mpass || self == .safeNetUser else { return false }
        let prefix: String
        switch self {
        case .ePass2003: prefix = "token-v1:epass2003:user:"
        case .safeNetUser: prefix = mpass ? "token-v1:sac-mpass:user:" : "token-v1:idprime:user:"
        case .safeNetSignature: prefix = "token-v1:idprime:signature:"
        #if os(macOS)
        case .safeNetClient: prefix = "token-v1:safenet-client:user:"
        #if !APP_STORE
        case .cryptoMateClient: prefix = "token-v1:cryptomate-client:user:"
        #endif
        #endif
        }
        let digest = account.dropFirst(prefix.count)
        return account.hasPrefix(prefix) && digest.count == 64 && digest.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
    #if os(macOS) && !APP_STORE
    case cryptoMateClient
    #endif

    var hint: L10n.Key {
        switch self {
        case .ePass2003: return .token_epass_pin_hint
        case .safeNetUser: return .token_safenet_pin_hint
        case .safeNetSignature: return .token_safenet_signature_pin_hint
        #if os(macOS)
        case .safeNetClient: return .token_safenet_client_pin_hint
        #endif
        #if os(macOS) && !APP_STORE
        case .cryptoMateClient: return .token_cryptomate_client_pin_hint
        #endif
        }
    }

    /// Compact field/identity labels keep policy ranges in help and accessibility context.
    var label: L10n.Key {
        switch self {
        case .ePass2003: return .token_epass_pin_label
        case .safeNetUser: return .token_safenet_pin_label
        case .safeNetSignature: return .token_safenet_signature_pin_label
        default: return hint
        }
    }

    var instructions: L10n.Key {
        switch self {
        case .ePass2003: return .token_epass_pin_description
        case .safeNetUser: return .token_safenet_pin_description
        case .safeNetSignature: return .token_safenet_signature_pin_description
        #if os(macOS)
        case .safeNetClient: return .token_safenet_client_pin_description
        #endif
        #if os(macOS) && !APP_STORE
        case .cryptoMateClient: return .token_cryptomate_client_pin_description
        #endif
        }
    }

    func accepts(_ pin: String) -> Bool {
        switch self {
        case .ePass2003: return ExperimentalTokens.acceptsPIN(pin)
        case .safeNetUser, .safeNetSignature: return ExperimentalTokens.acceptsSafeNetPIN(pin)
        #if os(macOS)
        case .safeNetClient: return ExperimentalTokens.acceptsSafeNetClientPIN(pin)
        #endif
        #if os(macOS) && !APP_STORE
        case .cryptoMateClient: return ExperimentalTokens.acceptsCryptoMatePIN(pin)
        #endif
        }
    }
}

/// Display the exact identity selected by the coordinator without parsing a localized
/// summary (holder and organization names can contain the summary separator).
struct PINPromptIdentity: Equatable {
    let holder: String
    let organization: String?
    let expiry: String
    let fingerprint: String
}

extension SigningService.CertificateSummary {
    var pinPromptIdentity: PINPromptIdentity {
        PINPromptIdentity(holder: holder, organization: organizationName, expiry: signingExpiry,
                          fingerprint: fullFingerprint)
    }
}

extension USBTokenPIN {
    var entryLabel: L10n.Key {
        #if os(macOS)
        if self == .safeNetClient { return .pin_token_password }
        #endif
        return label
    }

    var formatLabel: L10n.Key {
        switch self {
        case .safeNetUser, .safeNetSignature: .pin_digits_4_16
        case .ePass2003: .pin_ascii_4_16
        #if os(macOS)
        case .safeNetClient: .pin_ascii_4_64
        #if !APP_STORE
        case .cryptoMateClient: .pin_ascii_4_64
        #endif
        #endif
        }
    }

    /// Do not trim, convert digits or truncate. A partially typed value only needs
    /// feedback after leaving the field, unless it already breaks the format.
    func formatError(_ value: String, editing: Bool) -> L10n.Key? {
        guard !value.isEmpty, !accepts(value) else { return nil }
        if self == .safeNetUser || self == .safeNetSignature {
            if !value.utf8.allSatisfy({ (48...57).contains($0) }) { return .pin_digits_only }
        } else if !value.utf8.allSatisfy({ (32...126).contains($0) }) {
            return .pin_ascii_only
        }
        return editing && value.utf8.count < 4 ? nil : .pin_wrong_length
    }
}

/// What the PIN sheet shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest: Identifiable {
    let id = UUID()
    let holder: String
    let identity: PINPromptIdentity?
    let attemptsLeft: Int?
    let canRemember: Bool
    let tokenPIN: USBTokenPIN?
    /// The installed provider has a distinct PIN account and always needs fresh consent.
    let usesIDPrimeMPassProvider: Bool
    var isUSBToken: Bool { tokenPIN != nil }
    let documentNames: [String]
    let origin: String?
    /// A new native token PIN is retained only after an explicit choice on this prompt.
    var savePINSelectedByDefault: Bool { !isUSBToken }
    /// The card's own PIN rule: the Romanian CEI signs with six to twelve characters, six digits as issued.
    let country: CardCountry
    /// Over NFC a CEI opens only with the six digits printed on it. Asked here when this device does not keep them.
    let asksAccessNumber: Bool
    /// A Romanian signing PIN may hold letters and signs, when the holder changed the six digits it came with.
    var takesLetters: Bool { country == .romania && tokenPIN == nil }
    /// How many boxes show for what was typed so far: the usual number, and one more for each
    /// further character of a longer Romanian PIN.
    func boxes(typed: Int) -> Int {
        guard takesLetters else { return 8 }
        return min(max(typed, RomanianCEIProfile.PINRole.signing.minimumLength), RomanianCEIProfile.PINRole.maximumLength)
    }

    init(holder: String, attemptsLeft: Int?, canRemember: Bool, documentNames: [String] = [],
         tokenPIN: USBTokenPIN? = nil, origin: String? = nil, usesIDPrimeMPassProvider: Bool = false,
         identity: PINPromptIdentity? = nil, country: CardCountry = .moldova, asksAccessNumber: Bool = false) {
        self.country = tokenPIN == nil ? country : .moldova
        self.asksAccessNumber = asksAccessNumber && tokenPIN == nil && country == .romania
        self.holder = holder
        self.identity = tokenPIN == nil ? nil : identity
        self.attemptsLeft = attemptsLeft
        self.tokenPIN = tokenPIN
        self.usesIDPrimeMPassProvider = usesIDPrimeMPassProvider
        self.canRemember = canRemember && (!usesIDPrimeMPassProvider || tokenPIN == .safeNetUser)
        self.documentNames = documentNames
        self.origin = origin
    }

    func accepts(_ pin: String) -> Bool {
        if usesIDPrimeMPassProvider && tokenPIN != .safeNetUser { return false }
        if let tokenPIN { return tokenPIN.accepts(pin) }
        if country == .romania { return RomanianCEIProfile.PINRole.signing.accepts(pin) }
        return (4...8).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }
}
