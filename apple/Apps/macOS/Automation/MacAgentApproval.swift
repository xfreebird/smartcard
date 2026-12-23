import AppKit
import PDFKit
import MoldSignKit

/// A single, explicit decision freezes the person's edits along with their consent.
enum MacAgentDecision {
    case rejected
    case approved(PDFStampPlacement?)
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
                                      certificateHash: certificate.der.sha256().hexString,
                                      phone: self.model.cardIsOnPhone ? self.model.phoneSigner.phone?.name : nil,
                                      stampedPDF: initial.map { (pdf, $0) })
            self.review = window
            defer { window.close(); self.review = nil }
            return await window.present()
        }, stillAuthorized: authorized, trackPIN: { self.cancelPINAcquisition = $0 },
           willSign: willSign)
    }
}
