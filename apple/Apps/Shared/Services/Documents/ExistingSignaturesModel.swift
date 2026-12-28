import Foundation
import Observation
import MoldSignKit

/// Signatures already inside the PDFs waiting to be signed. Files are read one at a time, never written.
@MainActor @Observable
final class ExistingSignaturesModel {
    /// An empty array means that no signature was found. A file still being read or unreadable has no entry.
    private(set) var reports: [UUID: [Validator.Report]] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// Follow the queue: forget removed documents and read only the new ones.
    @discardableResult
    func update(_ documents: [(id: UUID, url: URL)], using verifier: any DocumentVerifying) -> Task<Void, Never> {
        reading?.cancel()
        let ids = Set(documents.map(\.id))
        reports = reports.filter { ids.contains($0.key) }
        let task = Task {
            for document in documents where reports[document.id] == nil {
                guard !Task.isCancelled else { return }
                let result = try? await verifier.inspect(document.url)
                guard !Task.isCancelled else { return }
                if let result { reports[document.id] = result }
            }
        }
        reading = task
        return task
    }
}

extension Validator.Report {
    enum ListStatus { case signed, extended, other }
    /// The vendor's application appends certificates and revocation data after signing. The signature stays good and
    /// nothing visible changed, so the list says who signed. Any other addition is named next to the signer.
    var listStatus: ListStatus {
        if trustConfirmed { return .signed }
        guard let unsignedAddition, signatureValid, chainTrusted, !usesLegacySHA1 else { return .other }
        return unsignedAddition == .validationData ? .signed : .extended
    }

    /// "Surname Given · Company" for a list. MDQSign appends the 13-digit IDNO to the company; leave it out.
    var signerLabel: String? {
        guard signer != "?", !signer.isEmpty else { return nil }
        let company = certificateDetails["Subject · Organization"]?
            .replacingOccurrences(of: #"\s+[0-9]{13}$"#, with: "", options: .regularExpression)
        return [signer, company].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
