import Foundation
import Observation
import MoldSignKit

/// Signatures already inside the PDFs waiting to be signed. Files are read one at a time, never written.
@MainActor @Observable
final class ExistingSignaturesModel {
    /// An empty array means that no signature was found. A file still being read or unreadable has no entry.
    private(set) var reports: [UUID: [Validator.Report]] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var inputKey = ""
    @ObservationIgnored private var versions: [UUID: String] = [:]

    static func version(_ url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "unavailable" }
        return [attributes[.size], attributes[.modificationDate], attributes[.systemFileNumber]].map { String(describing: $0) }.joined(separator: "|")
    }

    /// Follow the queue: forget removed documents and read only the new ones.
    @discardableResult
    func update(_ documents: [(id: UUID, url: URL)], using verifier: any DocumentVerifying) -> Task<Void, Never> {
        let key = documents.map { "\($0.id)|\($0.url.absoluteString)|\(Self.version($0.url))" }.joined(separator: "\n")
        if inputKey == key, let reading { return reading }
        inputKey = key
        reading?.cancel()
        let ids = Set(documents.map(\.id))
        reports = reports.filter { ids.contains($0.key) }
        versions = versions.filter { ids.contains($0.key) }
        for document in documents where versions[document.id] != Self.version(document.url) {
            reports[document.id] = nil
        }
        let previous = reading
        let task = Task {
            // A cancelled detached verifier may still be finishing its parse. Keep one read in flight.
            await previous?.value
            for document in documents where reports[document.id] == nil {
                guard !Task.isCancelled else { return }
                let version = Self.version(document.url)
                let result = try? await verifier.inspect(document.url)
                guard !Task.isCancelled else { return }
                if let result, version == Self.version(document.url) {
                    reports[document.id] = result
                    versions[document.id] = version
                } else if version != Self.version(document.url) { inputKey = "" }
            }
        }
        reading = task
        return task
    }
}

extension Validator.Report {
    enum ListStatus { case signed, extended, other }
    /// Whole-file coverage has the same meaning in Sign and Verify. A validation-data addition
    /// explains the unsigned revision; it never promotes the displayed verification verdict.
    var listStatus: ListStatus {
        if trustConfirmed { return .signed }
        guard unsignedAddition != nil, signatureValid, chainTrusted, !usesLegacySHA1 else { return .other }
        return .extended
    }

    /// "Surname Given · Company" for a list. MDQSign appends the 13-digit IDNO to the company; leave it out.
    var signerLabel: String? { PDFSignatureInspection.signerLabel(self) }
    var signerName: String? { signer.isEmpty || signer == "?" ? nil : signer }
    var organizationLabel: String? {
        let company = certificateDetails["Subject · Organization"]?
            .replacingOccurrences(of: #"\s+[0-9]{13}$"#, with: "", options: .regularExpression)
        return company?.isEmpty == false ? company : nil
    }
}
