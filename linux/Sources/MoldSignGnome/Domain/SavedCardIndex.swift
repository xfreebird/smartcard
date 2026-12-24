import Foundation
import MoldSignKit

/// The on-disk directory contains public account identifiers and preferences only.
/// A PIN and a photo can exist independently under the same certificate account.
struct SavedCardIndex: Codable, Equatable {
    struct Card: Codable, Equatable {
        let id: String
        var pin = false
        var preview = false
    }

    private(set) var cards = [Card]()
    private(set) var preferred: String?
    var minutes = 15

    static func valid(_ id: String) -> Bool {
        id.utf8.count == 40 && id.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    mutating func register(_ account: String, pin: Bool? = nil, preview: Bool? = nil) {
        let id = account.lowercased()
        guard Self.valid(id) else { return }
        let index = cards.firstIndex { $0.id == id } ?? cards.count
        if index == cards.count { cards.append(Card(id: id)) }
        if let pin { cards[index].pin = pin }
        if let preview { cards[index].preview = preview }
        if preferred == nil { preferred = cards.first?.id }
    }

    /// Reconcile with the existing Secret Service accounts, including disconnected
    /// cards. An unavailable collection must never be interpreted as an empty one.
    mutating func reconcile(pins: [String]?, previews: [String]?) {
        // Some providers omit locked items from a successful search. Only a
        // confirmed deletion should clear a previously discovered association.
        for id in (pins ?? []).sorted() { register(id, pin: true) }
        for id in (previews ?? []).sorted() { register(id, preview: true) }
    }

    mutating func prefer(_ id: String) {
        if cards.contains(where: { $0.id == id }) { preferred = id }
    }

    mutating func forget(_ id: String) {
        cards.removeAll { $0.id == id }
        if preferred == id { preferred = cards.first?.id }
    }
}

enum CardDates {
    static func display(_ value: String, birth: Bool, now: Date = Date()) -> String {
        guard value.count == 6 || value.count == 8, value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return "" }
        var date = value
        if value.count == 6 {
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
            let today = String(format: "%04d%02d%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
            date = (birth && "20" + value > today ? "19" : "20") + value
        }
        return "\(date.suffix(2)) \(date.suffix(4).prefix(2)) \(date.prefix(4))"
    }

    static func mrz(_ date: String, birth: Bool, now: Date = Date()) -> String? {
        let digits = date.filter { !" ./-".contains($0) }
        guard digits.count == 8, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let mrz = String(digits.suffix(2)) + digits.dropFirst(2).prefix(2) + digits.prefix(2)
        guard display(mrz, birth: birth, now: now).replacingOccurrences(of: " ", with: "") == digits else { return nil }
        return mrz
    }
}

/// The archive itself lives only in Secret Service. Binding the copy to the exact
/// DER lets the user open a saved preview without an inserted card or a PIN.
struct SavedIdentity: Codable {
    private let der: Data
    private let data: Data

    init(document: IdentityDocument, certificate: SigningService.CertificateSummary) throws {
        der = certificate.der
        data = try document.savedPreview(certificateDER: der)
    }

    func encode() throws -> String {
        try PropertyListEncoder().encode(self).base64EncodedString()
    }

    static func open(_ secret: String, id: String, matching certificate: Data?) throws -> (IdentityDocument, SigningService.CertificateSummary) {
        guard secret.utf8.count <= 512 * 1024, let bytes = Data(base64Encoded: secret) else {
            throw TravelDocumentReader.Failure.invalidDocument
        }
        let item = try PropertyListDecoder().decode(Self.self, from: bytes)
        guard (1...4096).contains(item.der.count), certificate == nil || certificate == item.der else {
            throw TravelDocumentReader.Failure.wrongCard
        }
        let document = try IdentityDocument(savedPreview: item.data, certificateDER: item.der)
        let cert = SigningService.CertificateSummary(der: item.der)
        // A local reader verifies the exact certificate on the same handle
        // even for documents without optional DG11. The phone path additionally
        // requires the holder identifier at transfer time.
        guard cert.sha1Hex == id, document.issuingState == "MDA",
              document.personalNumber == nil || document.matchesSigningCertificate(item.der) else {
            throw TravelDocumentReader.Failure.wrongCard
        }
        return (document, cert)
    }
}
