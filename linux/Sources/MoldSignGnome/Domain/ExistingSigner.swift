import Foundation
import MoldSignKit

/// What Sign shows about the signatures a PDF already has.
enum ExistingSigner {
    static let shownAtFirst = 3

    /// The signatures shown before "Show all": every one with a problem, then the newest, in document order.
    static func visible(_ reports: [SignatureReport], all: Bool) -> [Int] {
        guard !all, reports.count > shownAtFirst else { return Array(reports.indices) }
        let problems = reports.indices.filter { !Verdict([reports[$0]]).isValid }
        let sound = reports.indices.filter { !problems.contains($0) }
        return (problems + sound.suffix(max(0, shownAtFirst - problems.count))).sorted()
    }

    /// The person about to sign has a verified signature here. Compared by personal number or the exact
    /// certificate, never by name.
    static func includes(_ certificate: SigningService.CertificateSummary?, in reports: [SignatureReport]) -> Bool {
        guard let certificate, !certificate.der.isEmpty else { return false }
        let fingerprint = certificate.der.sha256().hexString.lowercased()
        let person = certificate.subjectSerialNumber
        return reports.contains { report in
            guard report.trustConfirmed || report.extendedAfterSigning else { return false }
            if let signer = report.signerIDNP, signer == person { return true }
            return report.certificateDetails["SHA-256 fingerprint"]?.lowercased() == fingerprint
        }
    }
}
