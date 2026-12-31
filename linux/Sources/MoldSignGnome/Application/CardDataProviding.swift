import Foundation
import MoldSignKit

struct CardReadResult {
    let certificates: [SigningService.CertificateSummary]
    let problem: String?
    let hasStoredPIN: Bool
    let storedPINCredentialIDs: Set<String>

    var certificate: SigningService.CertificateSummary? {
        certificates.count == 1 ? certificates[0] : nil
    }

    init(certificates: [SigningService.CertificateSummary], problem: String? = nil, hasStoredPIN: Bool = false,
         storedPINCredentialIDs: Set<String> = []) {
        self.certificates = certificates
        self.problem = problem
        self.hasStoredPIN = hasStoredPIN
        self.storedPINCredentialIDs = storedPINCredentialIDs
    }

    init(certificate: SigningService.CertificateSummary? = nil, problem: String? = nil, hasStoredPIN: Bool = false,
         storedPINCredentialIDs: Set<String> = []) {
        self.init(certificates: certificate.map { [$0] } ?? [], problem: problem, hasStoredPIN: hasStoredPIN, storedPINCredentialIDs: storedPINCredentialIDs)
    }
}

/// Completion is delivered on the GTK main loop. Providers own I/O and credential lookup.
protocol CardDataProviding {
    func read(reader: String, completion: @escaping (CardReadResult) -> Void)
}
