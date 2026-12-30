import Foundation

/// What the computer shows as a QR code and the phone opens as a link (spec/phone-signer.md §2).
/// It carries the computer's public key and a one-time secret; nothing in it is useful after pairing.
public struct PhoneSignerPairingOffer: Equatable, Sendable {
    public static let scheme = "esemnbun"
    public static let host = "pair"
    public static let secretBytes = 16
    /// A shown code stops working after this long.
    public static let lifetime: TimeInterval = 300

    /// Compressed P-256 point, 33 bytes.
    public let computerKey: Data
    public let secret: Data
    public let computerName: String

    public init(computerKey: Data, secret: Data, computerName: String) {
        self.computerKey = computerKey
        self.secret = secret
        self.computerName = PhoneSigner.deviceName(computerName)
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "v", value: String(PhoneSigner.protocolVersion)),
            URLQueryItem(name: "k", value: computerKey.base64URLEncodedString()),
            URLQueryItem(name: "s", value: secret.base64URLEncodedString()),
            URLQueryItem(name: "n", value: computerName),
        ]
        // Every component above is valid by construction.
        return components.url!
    }

    /// nil for anything that is not exactly a version-1 pairing link.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host?.lowercased() == Self.host,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("v") == String(PhoneSigner.protocolVersion),
              let key = value("k").flatMap(Data.init(base64URLEncoded:)), key.count == 33,
              let secret = value("s").flatMap(Data.init(base64URLEncoded:)), secret.count == Self.secretBytes,
              let name = value("n"), !name.isEmpty, name.count <= PhoneSigner.maxNameLength else { return nil }
        self.init(computerKey: key, secret: secret, computerName: name)
    }
}

/// The other device of a pairing, as each side stores it. Only public material.
public struct PhoneSignerPeer: Codable, Equatable, Identifiable, Sendable {
    /// Compressed P-256 public key, 33 bytes.
    public let key: Data
    public var name: String
    public var pairedAt: Date
    /// Computer side only: the last certificate this phone announced, so its card can be shown while away.
    public var certificate: Data?
    /// Computer side only: the `TokenFamily` identifier when that certificate is on a USB token. Text, so a
    /// family from a newer version cannot make the saved phones unreadable.
    public var token: String?

    public var id: String { key.base64EncodedString() }

    public init(key: Data, name: String, pairedAt: Date = Date(), certificate: Data? = nil,
                token: TokenFamily? = nil) {
        self.key = key
        self.name = name
        self.pairedAt = pairedAt
        self.certificate = certificate
        self.token = token?.rawValue
    }

    public var tokenFamily: TokenFamily? { certificate == nil ? nil : token.flatMap(TokenFamily.init(rawValue:)) }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded text: String) {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 { value.append("=") }
        self.init(base64Encoded: value)
    }
}

/// Length-prefixed records over a byte pipe that delivers arbitrary chunks in order (Bluetooth GATT writes
/// and notifications). Two-byte big-endian length, then the record.
public struct PhoneSignerRecordStream {
    public static let maxRecordBytes = 16 * 1024
    public enum Failure: Error { case oversized }

    private var buffer = Data()

    public init() {}

    public static func frame(_ record: Data) throws -> Data {
        guard !record.isEmpty, record.count <= maxRecordBytes else { throw Failure.oversized }
        return Data([UInt8(record.count >> 8), UInt8(record.count & 0xFF)]) + record
    }

    /// `frame(record)` cut into pieces of at most `size` bytes.
    public static func chunks(of record: Data, size: Int) throws -> [Data] {
        let framed = try frame(record)
        let step = max(1, size)
        return stride(from: 0, to: framed.count, by: step).map { start in
            Data(framed[(framed.startIndex + start)..<(framed.startIndex + min(start + step, framed.count))])
        }
    }

    /// Adds received bytes and returns every record they complete. Throws on a length the contract forbids;
    /// the link is then closed, because nothing after it can be trusted to line up.
    public mutating func append(_ chunk: Data) throws -> [Data] {
        buffer.append(chunk)
        var records: [Data] = []
        while buffer.count >= 2 {
            let bytes = [UInt8](buffer.prefix(2))
            let length = Int(bytes[0]) << 8 | Int(bytes[1])
            guard length > 0, length <= Self.maxRecordBytes else { buffer = Data(); throw Failure.oversized }
            guard buffer.count >= 2 + length else { break }
            records.append(Data(buffer.dropFirst(2).prefix(length)))
            buffer = Data(buffer.dropFirst(2 + length))
        }
        return records
    }
}
