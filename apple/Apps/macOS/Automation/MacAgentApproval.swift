import AppKit
import PDFKit
import MoldSignKit

/// A single, explicit decision freezes the person's edits along with their consent.
enum MacAgentDecision {
    case rejected
    case approved(PDFStampPlacement?)
}

/// The same foreground ceremony handles app MCP and the standalone app's file
/// broker. Neither the transport nor an unlocked Keychain can approve a document.
@MainActor
final class MacAgentApproval {
    private let model: AppModel
    private var alert: NSAlert?
    private var review: MacMCPReview?
    private var cancelPINAcquisition: (() -> Void)?

    init(model: AppModel) { self.model = model }

    func cancel() {
        review?.reject()
        if let sheet = alert?.window, let parent = sheet.sheetParent {
            parent.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }
        cancelPINAcquisition?()
    }

    func sign(pdf: Data, name: String, hash: String, client: String? = nil, stamp: PDFStampPlacement? = nil,
              authorized: () -> Bool, willSign: () -> Void) async throws -> Data {
        guard let document = PDFDocument(data: pdf), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { cancelPINAcquisition = nil }
        return try await model.signAgentPDF(pdf, name: name, approve: { certificate in
            guard authorized() else { return .rejected }
            if let client {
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
            }
            let approved = await self.approve(document: document, name: name, hash: hash, certificate: certificate)
            return approved ? .approved(nil) : .rejected
        }, stillAuthorized: authorized, trackPIN: { self.cancelPINAcquisition = $0 },
           willSign: willSign)
    }

    static func errorCode(_ error: Error, started: Bool) -> String {
        switch error {
        case AppModel.AgentSigningError.cancelled: return "USER_CANCELLED"
        case AppModel.AgentSigningError.busy: return "BUSY"
        case AppModel.AgentSigningError.noCard: return "NO_CARD"
        case AppModel.AgentSigningError.phone(let code): return code
        case CardError.cardChanged: return "CARD_CHANGED"
        case CardError.wrongPIN: return "PIN_INCORRECT"
        case CardError.pinBlocked: return "PIN_BLOCKED"
        default: return started ? "OUTCOME_UNKNOWN" : "INVALID_ARGUMENT"
        }
    }

    private func approve(document: PDFDocument, name: String, hash: String,
                         certificate: SigningService.CertificateSummary) async -> Bool {
        let preview = PDFView(frame: NSRect(x: 0, y: 0, width: 560, height: 340))
        preview.document = document
        preview.autoScales = true
        let window = NSWindow(contentRect: preview.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = name
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        self.alert = alert
        defer { window.close(); self.alert = nil }
        // Keep scrolling available while reviewing the exact, immutable input.
        alert.accessoryView = preview
        alert.messageText = L10n.text(.automation_approve_title)
        alert.informativeText = L10n.text(.automation_approve_details, name, certificate.holder, hash, certificate.der.sha256().hexString)
        if model.cardIsOnPhone, let phone = model.phoneSigner.phone?.name {
            alert.informativeText += "\n\n" + L10n.text(.automation_approve_phone, phone)
        }
        alert.addButton(withTitle: L10n.text(.automation_approve))
        alert.addButton(withTitle: L10n.text(.automation_reject))
        // Pressing Return in an unrelated window must never grant approval.
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
