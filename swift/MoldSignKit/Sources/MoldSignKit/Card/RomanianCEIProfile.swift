import Foundation

public enum CardCountry: String, CaseIterable, Hashable, Sendable {
    case moldova = "MD", romania = "RO"
}

public enum RomanianCEIError: Error, Equatable, LocalizedError {
    case invalidInput, invalidResponse, unsupportedPACE, cryptographyFailed, identityMismatch
    case consumed, unavailable
    /// Asked through a reader, the card refused the way to its photo and handwritten signature before the
    /// access number was judged: it keeps them for the contactless channel.
    case contactlessOnly
    public var errorDescription: String? {
        switch self {
        case .invalidInput: return "Invalid Romanian identity-card input"
        case .invalidResponse: return "The Romanian identity card returned an invalid response"
        case .unsupportedPACE: return "This card's PACE mechanism is not supported"
        case .cryptographyFailed: return "The Romanian identity-card secure channel failed"
        case .identityMismatch: return "The Romanian identity card does not match the selected certificate"
        case .consumed: return "This card operation has already ended"
        case .unavailable: return "This Romanian identity-card operation is not available"
        case .contactlessOnly: return "This card does not give its photo and handwritten signature through the reader"
        }
    }
}

/// RO CEI issued from 2025. Shared application identifiers are not country identification.
public enum RomanianCEIProfile {
    public enum Access: Equatable, Sendable { case contact, nfc }
    /// The card's two PINs. The signing PIN is set as six digits when the card is handed over and can be
    /// changed to as many as twelve characters, letters and signs included; the card PIN is four to twelve
    /// digits. Both go to the card as ASCII filled to twelve bytes with FF (docs/18, "What ID Signer does").
    public enum PINRole: Equatable, Sendable {
        case signing, authentication
        public var minimumLength: Int { self == .signing ? 6 : 4 }
        public static let maximumLength = 12
        var reference: UInt8 { self == .signing ? 0x05 : 0x03 }
        public func accepts(_ pin: String) -> Bool {
            let bytes = pin.utf8
            guard (minimumLength...Self.maximumLength).contains(bytes.count) else { return false }
            return bytes.allSatisfy { self == .signing ? (0x20...0x7E).contains($0) : (48...57).contains($0) }
        }
    }
    public static let identifier = "ro.cei.2025"
    static let nationalAID = Data(hex: "A000000077030C60000000FE00000500")
    static let genericAID = Data(hex: "E828BD080FD25047656E65726963")
    /// The six digits printed on the card. Not a PIN: it opens the NFC channel only.
    public static func acceptsCAN(_ can: String) -> Bool {
        can.utf8.count == 6 && can.utf8.allSatisfy { (48...57).contains($0) }
    }

    /// Whether a signing certificate has the key of this profile (P-384). Says nothing about who issued it.
    public static func issued(_ certificate: Data) -> Bool {
        (try? CEISignature.requireP384Certificate(certificate)) != nil
    }

    /// "WMDA_ASP" in the historical bytes of the Moldovan CosmoX ID-A card. A card that says so is
    /// never asked whether it is another country's: its proven session starts untouched.
    static let moldovanMarker = Data(hex: "574D44415F415350")
    static func isMoldovan(atr: Data?) -> Bool {
        guard let atr, atr.count <= 33 else { return false }
        return Data(atr).range(of: moldovanMarker) != nil
    }

    /// The fifteen historical bytes of the CEI, the same in a reader and over NFC. Cards of other
    /// countries share the first five, so all fifteen are compared (docs/18 names the public lists).
    static let romanianHistory = Data(hex: "80738421E05569780000808307" + "9000")
    static func isRomanian(atr: Data?) -> Bool {
        guard let atr, atr.count <= 33 else { return false }
        return Data(atr).range(of: romanianHistory) != nil
    }

    /// New accounts have both a profile and a credential role; existing MD accounts stay unchanged.
    public static func account(certificate: Data, role: PINRole) -> String {
        identifier + (role == .signing ? ".signing:" : ".authentication:") + certificate.sha256().hexString.lowercased()
    }
}

enum CEIAPDU {
    static func exchange(_ command: Data, on transport: CardTransport, limit: Int = 4096) throws -> (Data, UInt16) {
        var request = command, output = Data()
        for _ in 0..<16 {
            try Task.checkCancellation()
            let response = try transport.transmit(request)
            guard response.count >= 2, response.count - 2 <= limit - output.count else { throw RomanianCEIError.invalidResponse }
            output += response.dropLast(2)
            let bytes = [UInt8](response.suffix(2))
            let status = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            if bytes[0] != 0x61 { return (output, status) }
            request = Data([0, 0xC0, 0, 0, bytes[1]])
        }
        throw RomanianCEIError.invalidResponse
    }

    static func checked(_ command: Data, on transport: CardTransport) throws -> Data {
        let (response, status) = try exchange(command, on: transport)
        guard status == 0x9000 else { throw CardError.apduError(status) }
        return response
    }

    static func select(_ aid: Data, on transport: CardTransport, p2: UInt8 = 0x0C) throws {
        _ = try checked(Data([0, 0xA4, 4, p2, UInt8(aid.count)]) + aid, on: transport)
    }

    /// Read one complete, canonical DER object. Never return a partial certificate/CardAccess file.
    /// `limit`: stop after that many bytes (a probe needs the first two only).
    static func file(_ identifier: UInt16, tag: UInt8, on transport: CardTransport, limit: Int? = nil) throws -> Data {
        _ = try checked(Data([0, 0xA4, 2, 0x0C, 2, UInt8(identifier >> 8), UInt8(identifier & 255)]), on: transport)
        var bytes = Data()
        func read(_ count: Int) throws {
            let offset = bytes.count
            let part = try checked(Data([0, 0xB0, UInt8(offset >> 8), UInt8(offset & 255), UInt8(count)]), on: transport)
            guard part.count == count else { throw RomanianCEIError.invalidResponse }
            bytes += part
        }
        try read(2)
        guard bytes[0] == tag else { throw RomanianCEIError.invalidResponse }
        if let limit, limit <= 2 { return bytes }
        let payload: Int
        if bytes[1] < 128 { payload = Int(bytes[1]) }
        else {
            let lengthBytes = Int(bytes[1] & 127)
            guard (1...2).contains(lengthBytes) else { throw RomanianCEIError.invalidResponse }
            try read(lengthBytes)
            let encoded = Data(bytes.dropFirst(2))
            guard encoded.first != 0 else { throw RomanianCEIError.invalidResponse }
            payload = encoded.reduce(0) { $0 * 256 + Int($1) }
            guard payload >= 128, lengthBytes != 2 || payload >= 256 else { throw RomanianCEIError.invalidResponse }
        }
        guard payload > 0, payload <= 4096 - bytes.count else { throw RomanianCEIError.invalidResponse }
        let total = bytes.count + payload
        while bytes.count < total { try read(min(192, total - bytes.count)) }
        return bytes
    }
}
