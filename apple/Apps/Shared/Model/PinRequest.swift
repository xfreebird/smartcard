import SwiftUI
import MoldSignKit

/// Distinct PINs on the same token have separate retry counters.
enum USBTokenPIN: Hashable, CaseIterable {
    case ePass2003, safeNetUser, safeNetSignature
    #if os(macOS)
    case safeNetClient
    #endif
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

/// What the PIN sheet shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest: Identifiable {
    let id = UUID()
    let holder: String
    let attemptsLeft: Int?
    let canRemember: Bool
    let tokenPIN: USBTokenPIN?
    var isUSBToken: Bool { tokenPIN != nil }
    let documentNames: [String]
    let origin: String?

    init(holder: String, attemptsLeft: Int?, canRemember: Bool, documentNames: [String] = [],
         tokenPIN: USBTokenPIN? = nil, origin: String? = nil) {
        self.holder = holder
        self.attemptsLeft = attemptsLeft
        self.tokenPIN = tokenPIN
        self.canRemember = canRemember && tokenPIN == nil
        self.documentNames = documentNames
        self.origin = origin
    }

    func accepts(_ pin: String) -> Bool {
        if let tokenPIN { return tokenPIN.accepts(pin) }
        return (4...8).contains(pin.count) && pin.allSatisfy(\.isNumber)
    }
}
