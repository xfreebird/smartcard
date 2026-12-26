import Foundation

/// Explicit automation mode. Only a digest of each installation-specific client
/// credential is configured. Session ownership is a private, per-process identifier.
final class UnattendedBridge {
    struct InvalidCredentials: Error {}
    private let clients: [String: String]
    let card: SigningService.CertificateSummary
    private let pin: String
    // Accessed only by the server's serial card worker, including queued requests.
    private var suspended = false

    init(clients: Data, pin: Data, certificate: Data) throws {
        guard (1...65536).contains(clients.count), (4...64).contains(pin.count),
              (1...16384).contains(certificate.count),
              let list = String(data: clients, encoding: .ascii),
              let outer = try? DER.element(Data(certificate), at: 0), outer.range.count == certificate.count,
              (try? CertFields(certificate)) != nil else { throw InvalidCredentials() }
        var entries = list.split(separator: "\n", omittingEmptySubsequences: false)
        if entries.last?.isEmpty == true { entries.removeLast() }
        guard (1...128).contains(entries.count) else { throw InvalidCredentials() }
        var ids: [String: String] = [:]
        for digest in entries {
            guard Self.hex64(digest), ids[String(digest)] == nil else { throw InvalidCredentials() }
            ids[String(digest)] = UUID().uuidString
        }
        let bytes = pin.last == 10 ? pin.dropLast() : pin[...]
        guard (4...8).contains(bytes.count), bytes.allSatisfy({ (0x20...0x7e).contains($0) }) else {
            throw InvalidCredentials()
        }
        self.clients = ids
        self.pin = String(decoding: bytes, as: UTF8.self)
        self.card = SigningService.CertificateSummary(der: Data(certificate))
    }

    private static func hex64(_ value: Substring) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func client(headers: ArraySlice<Substring>) -> String? {
        var bearer: Substring?
        for line in headers {
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "authorization" else { continue }
            let field = line[line.index(after: colon)...].drop(while: { $0 == " " || $0 == "\t" })
            guard bearer == nil, field.prefix(7).lowercased() == "bearer " else { return nil }
            bearer = field.dropFirst(7)
        }
        guard let bearer, Self.hex64(bearer) else { return nil }
        return clients[Data(bearer.utf8).sha256().hexString.lowercased()]
    }

    /// A client can only supply document bytes and signing options. A certificate,
    /// when present, must be the configured one. Never accept PINs or file paths.
    func accepts(_ fields: [String: Any]) -> Bool {
        let allowed: Set<String> = ["data", "contentType", "signatureType", "signFormat", "algorithm", "certificate"]
        guard fields.keys.allSatisfy(allowed.contains) else { return false }
        return fields["certificate"] == nil || (try? BridgeWireFormat.signingCertificate(json: fields)) == card.der
    }

    func authorization() throws -> MoldSignServer.Authorization {
        guard !suspended else { throw CardError.signFailed("Service credential suspended. Check the card and restart the service.") }
        return MoldSignServer.Authorization(pin: pin, certificateSHA1: card.sha1Hex, approvedDER: card.der)
    }

    /// An interrupted verification has an unknown outcome. Never spend another
    /// attempt with a stored credential until the operator has intervened.
    func prepare(_ card: CosmoXCard) throws -> Data {
        guard !suspended else { throw MoldSignServer.Denied() }
        suspended = true
        let result = try card.prepareForSigning(pin: pin, expectedCertificateSHA1: nil, expectedCertificateDER: self.card.der)
        suspended = false
        return result
    }
}
