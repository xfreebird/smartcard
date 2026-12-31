import Foundation
import MoldSignKit

/// What Sign shows about the signatures a PDF already has.
enum ExistingSigner {
    static let shownAtFirst = 3

    /// The signatures shown before "Show all": every one with a problem, then the newest, in document order.
    static func visible(_ reports: [Validator.Report], all: Bool) -> [Int] {
        guard !all, reports.count > shownAtFirst else { return Array(reports.indices) }
        let problems = reports.indices.filter { reports[$0].listStatus != .signed }
        let newest = reports.indices.reversed().filter { !problems.contains($0) }
        return (problems + newest.prefix(max(0, shownAtFirst - problems.count))).sorted()
    }

    /// The person about to sign has a verified signature here. Compared by personal number or the exact
    /// certificate, never by name.
    static func includes(_ certificate: SigningService.CertificateSummary?, in reports: [Validator.Report]) -> Bool {
        guard let certificate, !certificate.der.isEmpty else { return false }
        let fingerprint = certificate.der.sha256().hexString.lowercased()
        return reports.contains { report in
            guard report.listStatus != .other else { return false }
            if let person = report.signerIDNP, person == certificate.subjectSerialNumber { return true }
            return report.certificateDetails["SHA-256 fingerprint"]?.lowercased() == fingerprint
        }
    }
}
