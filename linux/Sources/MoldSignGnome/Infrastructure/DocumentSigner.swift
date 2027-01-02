import Foundation
import MoldSignKit

/// Produces the signature bytes for one document (the card, through the core).
protocol SignatureProducing {
    func signature(for item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
                   progress: @escaping (SigningService.Step) -> Void) throws -> Data
}

/// A signature inside the PDF, detached XAdES otherwise. The core signs with the card that is in the reader,
/// Moldovan or Romanian, and stops with `cardChanged` when it is not the one the person approved. It adds the
/// timestamp for a Moldovan card (PAdES-T) and none for a Romanian one, for which no timestamp service is asked.
struct CardSignatureProducer: SignatureProducing {
    let service: SigningService
    func signature(for item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
                   progress: @escaping (SigningService.Step) -> Void) throws -> Data {
        if let xades = item.format.xades {
            return try service.signXAdES(files: [item.url], format: xades, type: .detached, pin: pin, reader: reader,
                                         expectedCertificateSHA1: expectedCertificate.sha1Hex,
                                         expectedCertificate: expectedCertificate, progress: progress)
        }
        return try service.signPDF(try Data(contentsOf: item.url), askingPIN: { pin }, reader: reader,
                                   expectedCertificateSHA1: expectedCertificate.sha1Hex, expectedCertificate: expectedCertificate,
                                   appearance: item.stamp, reason: item.reason, progress: progress)
    }
}

/// Signs and writes a single document; no UI, queue management, or PIN retention.
final class DocumentSigner: DocumentSigning {
    private let producer: any SignatureProducing
    private let fallbackFolder: () -> URL

    convenience init(service: SigningService) { self.init(producer: CardSignatureProducer(service: service)) }

    /// `fallbackFolder`: where outputs go when the original's folder is not writable (`~/Documents/MoldSign`).
    init(producer: any SignatureProducing,
         fallbackFolder: @escaping () -> URL = { URL(fileURLWithPath: documentsDir).appendingPathComponent("MoldSign") }) {
        self.producer = producer
        self.fallbackFolder = fallbackFolder
    }

    /// One file, written next to the original.
    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
              progress: @escaping (SigningService.Step) -> Void) throws -> URL {
        let input = item.url
        let signed = try producer.signature(for: item, pin: pin, reader: reader, expectedCertificate: expectedCertificate,
                                            progress: progress)
        progress(.writing)
        if !Self.isLonePortalDocument(input) {
            let preferred = SigningService.outputURL(for: input, pathExtension: item.format.outputExtension)
            do {
                try signed.write(to: preferred, options: .withoutOverwriting)
                return preferred
            } catch {}   // a read-only folder: the fallback below
        }
        // ~/Documents/MoldSign (granted to the Flatpak by --filesystem=xdg-documents).
        // TODO(LNX-13): offer a GtkFileDialog save instead when the fallback also fails.
        let folder = fallbackFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fallback = SigningService.outputURL(for: folder.appendingPathComponent(input.lastPathComponent),
                                                pathExtension: item.format.outputExtension)
        try signed.write(to: fallback, options: .withoutOverwriting)
        return fallback
    }

    /// A single file handed over by the document portal: `/run/user/<uid>/doc/<id>/<name>` (or
    /// `/run/flatpak/doc/<id>/<name>`). The portal takes a second file in that folder without an error and keeps it
    /// as a hidden `.xdp-<name>-XXXXXX` next to the original, where nobody finds it. Inside a folder that was
    /// handed over whole (one level deeper) new files are ordinary ones.
    static func isLonePortalDocument(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.first == "run" else { return false }
        if parts.count == 6, parts[1] == "user", parts[3] == "doc" { return true }
        return parts.count == 5 && parts[1] == "flatpak" && parts[2] == "doc"
    }

}
