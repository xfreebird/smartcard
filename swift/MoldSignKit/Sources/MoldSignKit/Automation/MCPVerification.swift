#if os(macOS) || os(Linux)
import Foundation

/// A bounded projection of PDF results. Never forward the validator's entire
/// certificate dictionary, distinguished names, field names or diagnostic text.
public struct MCPVerification: Sendable {
    private typealias Fields = [String: any Sendable]
    private static let limit = 100
    private let result: Fields
    public var fields: [String: Any] { result }

    init(pdf: Data) {
        self.init(reports: Validator.validatePDF(pdf), digest: pdf.sha256().hexString)
    }

    init(reports: [Validator.Report], digest: String) {
        let status: String
        if reports.isEmpty { status = "no_recognized_signature" }
        else if reports.contains(where: { Self.status($0) == "invalid" }) { status = "invalid" }
        else { status = reports.allSatisfy(\.chainTrusted) ? "valid" : "unconfirmed" }

        let entries = reports.prefix(Self.limit).enumerated().map { Self.signature($1, index: $0 + 1) }
        var output: Fields = ["status": status, "signature_count": String(reports.count),
                              "input_sha256": digest, "mode": "offline", "revocation_checked": false,
                              "timestamp_signature_checked": false, "signatures": entries]
        if reports.count > Self.limit { output["signatures_truncated"] = true }
        result = output
    }

    private static func status(_ report: Validator.Report) -> String {
        guard report.signatureValid, report.contentIntact else { return "invalid" }
        return report.chainTrusted && !report.coversPriorRevision ? "valid" : "unconfirmed"
    }

    private static func signature(_ report: Validator.Report, index: Int) -> Fields {
        var fields: Fields = ["index": index, "kind": report.kind, "status": status(report),
                              "content_intact": report.contentIntact, "signature_valid": report.signatureValid,
                              "chain_trusted": report.chainTrusted]
        if report.coversPriorRevision { fields["covers_prior_revision"] = true }
        if !report.level.isEmpty { fields["level"] = report.level }
        fields["signing_time"] = instant(report.cmsSigningTime)
        fields["timestamp_time"] = instant(report.cmsTimestampTime)
        let details = report.certificateDetails
        fields["signer_name"] = displayName(details["Subject · Name"])
        var certificate: [String: String] = [:]
        certificate["issuer"] = displayName(details["Issuer · Name"])
        if let serial = details["Serial number"], (1...100).contains(serial.utf8.count),
           serial.utf8.allSatisfy({ (48...57).contains($0) }) {
            certificate["serial_number"] = serial
        }
        if let hash = details["SHA-256 fingerprint"], hash.utf8.count == 64,
           hash.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }) {
            certificate["sha256"] = hash.uppercased()
        }
        certificate["valid_from"] = report.certificateValidity?.notBefore?.ISO8601Format()
        certificate["valid_until"] = report.certificateValidity?.notAfter?.ISO8601Format()
        if !certificate.isEmpty { fields["certificate"] = certificate }
        return fields
    }

    /// A certificate CN is untrusted input. Drop personal identifiers masquerading
    /// as names, and keep control characters out of the client's display.
    private static func displayName(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        var clean = ""
        var digits = 0
        var length = 0
        for scalar in value.unicodeScalars where !scalar.properties.isDefaultIgnorableCodePoint &&
                !CharacterSet.controlCharacters.contains(scalar) && !CharacterSet.newlines.contains(scalar) {
            // Exclude encoded attributes, joined CNs, distinguished names and mail addresses.
            if "#;=@".unicodeScalars.contains(scalar) { return nil }
            digits = CharacterSet.decimalDigits.contains(scalar) ? digits + 1 : 0
            if digits == 13 { return nil }
            if length < 200 { clean.unicodeScalars.append(scalar); length += 1 }
        }
        let name = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "?" ? nil : name
    }

    /// CMS UTCTime (1950–2049) or GeneralizedTime. Report whole UTC seconds
    /// without guessing a time zone from a localized date.
    private static func instant(_ raw: String?) -> String? {
        guard let raw, (13...30).contains(raw.utf8.count), raw.last == "Z" else { return nil }
        let parts = raw.dropLast().split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var digits = String(whole)
        if digits.utf8.count == 12 { digits = (digits.prefix(2) >= "50" ? "19" : "20") + digits }
        guard digits.utf8.count == 14 else { return nil }
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(secondsFromGMT: 0)
        utc.dateFormat = "yyyyMMddHHmmss"
        guard let date = utc.date(from: digits), utc.string(from: date) == digits else { return nil }
        return date.ISO8601Format()
    }
}
#endif
