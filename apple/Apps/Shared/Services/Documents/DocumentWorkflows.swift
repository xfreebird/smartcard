import Foundation
import MoldSignKit

/// Narrow app ports let a scenario replace card reads, signing or verification independently.
protocol CertificateReading: Sendable {
    func readCertificates(reader: String) async throws -> [SigningService.CertificateSummary]
}
protocol DocumentSigning: Sendable {
    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary?,
              progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL
    /// Called once after the last `sign` of a batch, also when the batch stopped early.
    func endBatch() async
}

extension DocumentSigning {
    func endBatch() async {}
}
