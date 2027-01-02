import AppKit
import PDFKit
import MoldSignKit

/// A single, explicit decision freezes the person's edits along with their consent.
enum MacAgentDecision {
    case rejected
    case approved(PDFStampPlacement?)
    case approvedBatch([PDFStampPlacement?])

    /// An absent stamp is valid. An absent decision for even one PDF is not.
    func stamps(for count: Int) -> [PDFStampPlacement?]? {
        switch self {
        case .approved(let stamp) where count == 1: return [stamp]
        case .approvedBatch(let stamps) where count > 1 && stamps.count == count: return stamps
        default: return nil
        }
    }
}

/// Every MCP signing request requires an explicit decision in the Mac app.
@MainActor
final class MacAgentApproval {
    private let model: AppModel
    private var review: MacMCPReview?
    private var cancelPINAcquisition: (() -> Void)?

    init(model: AppModel) { self.model = model }

    func cancel() {
        review?.reject()
        cancelPINAcquisition?()
    }

    func signBatch(documents: [MacMCPDocument], client: String,
                   authorized: () -> Bool, willSign: () -> Void,
                   signed: @escaping @MainActor (Int, Data) async throws -> Void) async throws {
        guard (2...10).contains(documents.count) else { throw CocoaError(.fileReadCorruptFile) }
        defer { cancelPINAcquisition = nil }
        try await model.signAgentDocuments(documents.map { ($0.filename, $0.bytes) }, approve: { certificate in
            guard authorized() else { return .rejected }
            let window = MacMCPReview(documents: documents, client: client, holder: certificate.holder,
                                      certificateHash: certificate.der.sha256().hexString, country: certificate.country,
                                      phone: self.model.cardIsOnPhone ? self.model.phoneSigner.phone?.name : nil)
            return await self.present(window)
        }, stillAuthorized: authorized, trackPIN: { self.cancelPINAcquisition = $0 },
           willSign: willSign, signed: signed)
    }

    func sign(pdf: Data, name: String, hash: String, client: String, stamp: PDFStampPlacement? = nil,
              authorized: () -> Bool, willSign: () -> Void) async throws -> Data {
        guard let document = PDFDocument(data: pdf), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { cancelPINAcquisition = nil }
        return try await model.signAgentPDF(pdf, name: name, approve: { certificate in
            guard authorized() else { return .rejected }
            var initial = stamp
            if initial != nil {
                // A request can suggest geometry. Only this Mac supplies the artwork.
                let look = StampPreferences.requestStamp
                initial?.emblem = look.emblem
                initial?.showsAppName = look.showsAppName
            }
            let window = MacMCPReview(document: document, filename: name, client: client,
                                      holder: certificate.holder, documentHash: hash,
                                      certificateHash: certificate.der.sha256().hexString, country: certificate.country,
                                      phone: self.model.cardIsOnPhone ? self.model.phoneSigner.phone?.name : nil,
                                      stampedPDF: initial.map { (pdf, $0) })
            return await self.present(window)
        }, stillAuthorized: authorized, trackPIN: { self.cancelPINAcquisition = $0 },
           willSign: willSign)
    }

    private func present(_ window: MacMCPReview) async -> MacAgentDecision {
        review = window
        defer { window.close(); review = nil }
        return await window.present()
    }
}
