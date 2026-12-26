import Foundation
import MoldSignKit

struct CoreCertificateReader: CertificateReading {
    let service: SigningService
    func readCertificates(reader: String) async throws -> [SigningService.CertificateSummary] {
        try await Task.detached { try service.readCertificates(reader: reader) }.value
    }
}
