import Foundation

/// USB signing tokens that the vendor suite supports and we recognize by ATR (Phase TOK, experimental).
///
/// Only the exact supported STISC profile can open a signing session. Other recognized
/// tokens are refused before any IAS/ECC command when the setting is on.
/// The table mirrors `spec/tokens/token-families.json`, including one field-confirmed ePass2003 ATR.
public enum TokenFamily: String, CaseIterable, Sendable {
    case ePass2003 = "epass2003"
    case safeNetJava = "safenet-etoken-java"
    case idPrime = "idprime"

    /// Product name for the UI (not translated).
    public var displayName: String {
        switch self {
        case .ePass2003: return "Feitian ePass2003"
        case .safeNetJava: return "SafeNet eToken"
        case .idPrime: return "SafeNet IDPrime"
        }
    }
}

/// An ATR with a mask: a candidate of the same length matches when `(candidate & mask) == (atr & mask)`.
public struct ATRPattern: Equatable, Sendable {
    public let atr: Data
    public let mask: Data

    public init(atr: String, mask: String) {
        self.atr = Data(hex: atr)
        self.mask = Data(hex: mask)
    }

    public func matches(_ candidate: Data) -> Bool {
        guard candidate.count == atr.count, mask.count == atr.count else { return false }
        return zip(zip(candidate, atr), mask).allSatisfy { bytes, mask in bytes.0 & mask == bytes.1 & mask }
    }
}

public enum TokenRecognizer {
    /// Order matters only if two patterns overlap (none do today). Keep in sync with the spec file.
    public static let patterns: [(family: TokenFamily, pattern: ATRPattern)] = [
        (.ePass2003, ATRPattern(atr: "3B9F958131FE9F006646530500000071DF000000000000",
                                mask: "FFFFFFFFFFFFFFFFFFFFFFFF000000FFFFFFFFFFFFFF00")),
        (.safeNetJava, ATRPattern(atr: "3BD518008131FE7D8073C82110F4", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD5180081313A7D8073C8211030", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD518008131FE7D68BF81AA4547", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD5180081313A7D68BF81AA4583", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD518008131FE7DDE2D8E7400F7", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD5180081313A7DDE2D8E740033", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD518008131FE7D9DAB4639D661", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.safeNetJava, ATRPattern(atr: "3BD5180081313A7D9DAB4639D6A5", mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.idPrime, ATRPattern(atr: "3BFF9600008131FE4380318065B00000000012917882900069",
                              mask: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.idPrime, ATRPattern(atr: "3BFF0000008131004380318065B00000000012021082900000",
                              mask: "FFFF00FFFFFFFF00FFFFFFFFFFFF00000000FFFFFFFFFFFF00")),
    ]

    /// The token family for this ATR, or nil (an eID card, another card, or no ATR).
    public static func family(atr: Data?) -> TokenFamily? {
        guard let atr, !atr.isEmpty else { return nil }
        return patterns.first { $0.pattern.matches(atr) }?.family
    }

    /// The IDPrime ATR can include a chip serial. Preserve other families' diagnostic bytes, including ePass COS.
    public static func diagnosticATR(atr: Data) -> Data {
        guard let match = patterns.first(where: { $0.family == .idPrime && $0.pattern.matches(atr) }) else { return atr }
        return Data(zip(atr, match.pattern.mask).map { $0.0 & $0.1 })
    }
}

/// The experimental switch's shared rules: apps pass their setting, the CLI its flag or environment variable.
public enum ExperimentalTokens {
    /// Conservative limits for this ePass2003 profile, independent of the eID PIN policy.
    public static func acceptsPIN(_ pin: String) -> Bool {
        (4...16).contains(pin.utf8.count) && pin.utf8.allSatisfy { (0x20...0x7E).contains($0) }
    }

    public static let argument = "--experimental-tokens"
    public static let environmentVariable = "MSIGN_EXPERIMENTAL_TOKENS"

    /// Removes `--experimental-tokens` from `arguments`; on when it was there or MSIGN_EXPERIMENTAL_TOKENS=1.
    public static func enabled(arguments: inout [String], environment: [String: String]) -> Bool {
        let flag = arguments.contains(argument)
        arguments.removeAll { $0 == argument }
        return flag || environment[environmentVariable] == "1"
    }

    /// Keep the supported USB profile off eID-only paths, including while opted out.
    /// The experimental switch extends this protection to the other recognized families.
    public static func refuseRecognizedToken(on transport: CardTransport, enabled: Bool) throws {
        let atr = transport.atr
        guard enabled || atr == EPass2003Channel.atr, let family = TokenRecognizer.family(atr: atr) else { return }
        transport.disconnect()
        throw UnsupportedTokenError(family: family)
    }

    /// The CLI `readers` state of a reader that holds a card.
    public static func cardState(atr: Data?, enabled: Bool) -> String {
        guard enabled, let family = TokenRecognizer.family(atr: atr) else { return "card present" }
        if atr == EPass2003Channel.atr { return "card present — USB token Feitian ePass2003, try cert --epass2003" }
        return "card present — USB token \(family.displayName), not supported yet"
    }
}

/// The requested operation is unavailable for a recognized USB token.
public struct UnsupportedTokenError: Error, LocalizedError, Equatable {
    public let family: TokenFamily
    public init(family: TokenFamily) { self.family = family }
    public var errorDescription: String? { "\(family.displayName) recognized. This operation is unavailable for this token." }
}
