import Foundation

/// USB signing tokens that the vendor suite supports and we recognize by ATR (Phase TOK, experimental).
///
/// Native drivers support the STISC ePass2003 and compatible IDPrime profiles. On desktop,
/// the installed SafeNet and ACS clients each require separate authorization.
/// The table mirrors `spec/tokens/token-families.json`, including one field-confirmed ePass2003 ATR.
public enum TokenFamily: String, CaseIterable, Sendable {
    case ePass2003 = "epass2003"
    case safeNetJava = "safenet-etoken-java"
    case idPrime = "idprime"
    case cryptoMate64 = "cryptomate64"

    var usesInstalledClient: Bool { self == .safeNetJava || self == .cryptoMate64 }

    func acceptsPIN(_ pin: String) -> Bool {
        switch self {
        case .ePass2003: return ExperimentalTokens.acceptsPIN(pin)
        case .idPrime: return ExperimentalTokens.acceptsSafeNetPIN(pin)
        case .safeNetJava: return ExperimentalTokens.acceptsSafeNetClientPIN(pin)
        case .cryptoMate64: return ExperimentalTokens.acceptsCryptoMatePIN(pin)
        }
    }

    /// Product name for the UI (not translated).
    public var displayName: String {
        switch self {
        case .ePass2003: return "Feitian ePass2003"
        case .safeNetJava: return "SafeNet eToken"
        case .idPrime: return "SafeNet IDPrime"
        case .cryptoMate64: return "ACS CryptoMate64"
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

enum IDPrimeProfile: String { case md930, md930Plus, md940 }

public enum TokenRecognizer {
    private static let idPrimeProfiles: [(IDPrimeProfile, ATRPattern)] = [
        (.md930, ATRPattern(atr: "3B7F00000080318065B0846160FB120FFD829000", mask: "FFFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.md930, ATRPattern(atr: "3B7F00000080318065B0846160FB120FFE829000", mask: "FFFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (.md930Plus, ATRPattern(atr: "3BFF0000008131004380318065B08400000012017882900000", mask: "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
        (.md940, ATRPattern(atr: "3B7F00000080318065B085000000120FFE829000", mask: "FFFF00FFFFFFFFFFFFFFFF000000FFFFFFFFFFFF")),
        (.md940, ATRPattern(atr: "3BFF0000008131004380318065B085000000120FFE82900000", mask: "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
        (.md940, ATRPattern(atr: "3BFF0000008131004380318065B08500000012017882900000", mask: "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
    ]

    /// An ATR admits a profile to discovery only. MD 840 uses different key references.
    static func idPrimeProfile(atr: Data?) -> IDPrimeProfile? {
        guard let atr, let (profile, _) = idPrimeProfiles.first(where: { $0.1.matches(atr) }) else { return nil }
        if profile == .md940 {
            let marker = atr.count == 20 ? 11 : 15
            guard !atr.dropFirst(marker).starts(with: [0x03, 0x00, 0xef]) else { return nil }
        }
        return profile
    }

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
    ] + idPrimeProfiles.map { (.idPrime, $0.1) } + [
        (.cryptoMate64, ATRPattern(atr: "3BBE9600004105200000000000000000009000",
                                   mask: "FFFF00FFFFFFFFFFFF000000000000FFFFFFFF")),
    ]

    /// The token family for this ATR, or nil (an eID card, another card, or no ATR).
    public static func family(atr: Data?) -> TokenFamily? {
        guard let atr, !atr.isEmpty else { return nil }
        return patterns.first { $0.pattern.matches(atr) }?.family
    }

    /// IDPrime and CryptoMate ATRs can include device identifiers. Preserve ePass COS bytes.
    public static func diagnosticATR(atr: Data) -> Data {
        guard let match = patterns.first(where: { $0.pattern.matches(atr) }),
              match.family == .idPrime || match.family == .cryptoMate64 else { return atr }
        return Data(zip(atr, match.pattern.mask).map { $0.0 & $0.1 })
    }
}

/// The experimental switch's shared rules: apps pass their setting, the CLI its flag or environment variable.
public enum ExperimentalTokens {
    /// Conservative limits for this ePass2003 profile, independent of the eID PIN policy.
    public static func acceptsPIN(_ pin: String) -> Bool {
        (4...16).contains(pin.utf8.count) && pin.utf8.allSatisfy { (0x20...0x7E).contains($0) }
    }

    /// The supported IDPrime user and signature PIN profiles both use decimal ASCII.
    public static func acceptsSafeNetPIN(_ pin: String) -> Bool {
        (4...16).contains(pin.utf8.count) && pin.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }

    /// The optional desktop client accepts a SafeNet user PIN (Token Password).
    public static func acceptsSafeNetClientPIN(_ pin: String) -> Bool {
        acceptsClientPIN(pin)
    }

    public static func acceptsCryptoMatePIN(_ pin: String) -> Bool {
        acceptsClientPIN(pin)
    }

    private static func acceptsClientPIN(_ pin: String) -> Bool {
        (4...64).contains(pin.utf8.count) && pin.utf8.allSatisfy { (0x20...0x7E).contains($0) }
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
        guard let family = TokenRecognizer.family(atr: atr),
              enabled || family.usesInstalledClient || EPass2003Channel.supports(atr: atr) || TokenRecognizer.idPrimeProfile(atr: atr) != nil else { return }
        transport.disconnect()
        throw UnsupportedTokenError(family: family)
    }

    /// The CLI `readers` state of a reader that holds a card.
    public static func cardState(atr: Data?, enabled: Bool) -> String {
        guard enabled, let family = TokenRecognizer.family(atr: atr) else { return "card present" }
        if TokenRecognizer.idPrimeProfile(atr: atr) != nil {
            return "card present — USB token SafeNet IDPrime, try cert --safenet"
        }
        #if os(macOS) || os(Linux)
        if family == .safeNetJava { return "card present — USB token SafeNet eToken, try cert --safenet-client" }
        if family == .cryptoMate64 { return "card present — USB token ACS CryptoMate64, try cert --cryptomate-client" }
        #endif
        if EPass2003Channel.supports(atr: atr) { return "card present — USB token Feitian ePass2003, try cert --epass2003" }
        return "card present — USB token \(family.displayName), not supported yet"
    }
}

/// The requested operation is unavailable for a recognized USB token.
public struct UnsupportedTokenError: Error, LocalizedError, Equatable {
    public let family: TokenFamily
    public init(family: TokenFamily) { self.family = family }
    public var errorDescription: String? { "\(family.displayName) recognized. This operation is unavailable for this token." }
}
