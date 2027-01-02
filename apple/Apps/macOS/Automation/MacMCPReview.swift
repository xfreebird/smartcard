import SwiftUI
import PDFKit
import MoldSignKit

/// A private window for one immutable signing request. Only an explicit button
/// press can approve it. Closing, Return and Escape are all safe ways out.
@MainActor
final class MacMCPReview: NSWindow, NSWindowDelegate {
    private var decision: CheckedContinuation<MacAgentDecision, Never>?

    convenience init(document: PDFDocument, filename: String, client: String, holder: String,
                     documentHash: String, certificateHash: String, country: CardCountry = .moldova, phone: String?,
                     stampedPDF: (data: Data, initial: PDFStampPlacement)? = nil) {
        self.init(reviewTitle: L10n.text(.automation_mcp_review_title), wide: stampedPDF != nil)
        let identity = MCPReviewIdentity(client: client, holder: holder, certificateHash: certificateHash, phone: phone, country: country)
        showReview(MCPDocumentReview(document: document, filename: filename, documentHash: documentHash,
                                     identity: identity, stampedPDF: stampedPDF) { [weak self] result in
            self?.finish(result)
        })
    }

    convenience init(documents: [MacMCPDocument], client: String, holder: String,
                     certificateHash: String, country: CardCountry = .moldova, phone: String?) {
        self.init(reviewTitle: L10n.text(.automation_mcp_batch_title, documents.count), wide: true)
        let identity = MCPReviewIdentity(client: client, holder: holder, certificateHash: certificateHash, phone: phone, country: country)
        showReview(MCPBatchReview(documents: documents, identity: identity) { [weak self] result in
            self?.finish(result)
        })
    }

    private init(reviewTitle: String, wide: Bool) {
        let area = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1024, height: 768)
        let size = NSSize(width: min(wide ? 1040 : 740, area.width - 60), height: min(780, area.height - 64))
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = reviewTitle
        delegate = self
        minSize = wide ? NSSize(width: 860, height: 548) : NSSize(width: 560, height: 490)
    }

    private func showReview(_ view: some View) {
        let size = contentRect(forFrameRect: frame).size
        contentView = NSHostingView(rootView: view)
        setContentSize(size)
        center()
    }

    func present() async -> MacAgentDecision {
        await withCheckedContinuation { reply in
            decision = reply
            makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func reject() { finish(.rejected) }

    private func finish(_ result: MacAgentDecision) {
        guard let reply = decision else { return }
        decision = nil
        orderOut(nil)
        reply.resume(returning: result)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { reject(); return false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // In the stamp editor Return commits the text field, never the document.
        if [36, 76].contains(event.keyCode), let input = firstResponder as? NSTextView, input.isEditable {
            return super.performKeyEquivalent(with: event)
        }
        if [36, 76, 53].contains(event.keyCode),
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            reject()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct MCPReviewIdentity {
    let client: String
    let holder: String
    let certificateHash: String
    let phone: String?
    let country: CardCountry
}

struct MCPReviewHeader<Navigation: View>: View {
    let filename: String
    let documentHash: String
    let identity: MCPReviewIdentity
    @ViewBuilder let navigation: Navigation
    @State private var showingDetails = false

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "doc.text")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: filename).font(.title3.bold()).lineLimit(2)
                    .truncationMode(.middle).help(filename)
                Text(L10n.text(.automation_mcp_from, identity.client)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            navigation
            Button { showingDetails.toggle() } label: {
                Label(L10n.text(.card_document_view), systemImage: "info.circle")
            }
            .accessibilityIdentifier("mcp.review.details")
            .fixedSize()
            .popover(isPresented: $showingDetails) { details }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text(.automation_mcp_hashes)).font(.headline)
            Text(verbatim: filename)
            hashRow(.automation_mcp_file_hash, documentHash)
            Divider()
            Text(verbatim: identity.holder)
            hashRow(.automation_mcp_cert_hash, identity.certificateHash)
        }
        .textSelection(.enabled)
        .frame(width: 330, alignment: .leading)
        .padding()
    }

    private func hashRow(_ key: L10n.Key, _ hash: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text(key)).foregroundStyle(.secondary)
            MCPHashLabel(value: hash)
                .frame(width: MCPHashLabel.width, height: 34, alignment: .leading)
        }
    }
}

struct MCPReviewFooter: View {
    let identity: MCPReviewIdentity
    let count: Int
    let ready: Bool
    let reject: () -> Void
    let approve: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Label(L10n.text(.automation_mcp_sign_as, identity.holder), systemImage: "signature")
                    .fontWeight(.semibold).lineLimit(2).help(identity.holder)
                if identity.country == .romania {
                    Text(L10n.text(.format_pdf_baseline)).font(.callout.weight(.medium))
                }
                Text(L10n.text(count > 1 ? .automation_mcp_batch_review : .automation_mcp_review)).foregroundStyle(.secondary)
                if let phone = identity.phone {
                    Text(L10n.text(.automation_approve_phone, phone)).foregroundStyle(.secondary)
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(L10n.text(.automation_reject)) { reject() }
                .accessibilityIdentifier("mcp.review.reject")
            Button(count > 1 ? L10n.text(.automation_mcp_batch_approve, count) : L10n.text(.automation_approve)) { approve() }
                .disabled(!ready)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("mcp.review.approve")
        }
        .controlSize(.large)
        .padding(.horizontal, 20).padding(.vertical, 16)
    }
}

private struct MCPDocumentReview: View {
    let document: PDFDocument
    let filename: String
    let documentHash: String
    let identity: MCPReviewIdentity
    let stampedPDF: (data: Data, initial: PDFStampPlacement)?
    let decide: (MacAgentDecision) -> Void
    @State private var stamp: PDFStampPlacement?
    @State private var editorReady = false
    @State private var page = 1
    @State private var preview = PDFView()

    var body: some View {
        VStack(spacing: 0) {
            MCPReviewHeader(filename: filename, documentHash: documentHash, identity: identity) { EmptyView() }
            Divider()
            if let stampedPDF {
                PDFStampEditor(reviewData: stampedPDF.data, filename: filename, initial: stampedPDF.initial,
                               holder: identity.holder, country: identity.country) { ready, selection in
                    stamp = selection
                    editorReady = ready && (selection == nil || selection?.documentSHA256 == documentHash)
                }
            } else {
                documentPreview
            }
            Divider()
            MCPReviewFooter(identity: identity, count: 1, ready: stampedPDF == nil || editorReady,
                            reject: { decide(.rejected) }, approve: { decide(.approved(stamp)) })
        }
    }

    @ViewBuilder private var documentPreview: some View {
        MCPPreview(document: document, preview: preview)
            .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: preview)) { _ in
                if let current = preview.currentPage {
                    let index = document.index(for: current)
                    if index < document.pageCount { page = index + 1 }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        Divider()
        HStack(spacing: 12) {
            if document.pageCount > 1 {
                control(.stamp_previous_page, "chevron.left") { preview.goToPreviousPage(nil) }
                    .disabled(page == 1)
            }
            Text(L10n.text(.automation_mcp_pages, Int64(page), Int64(document.pageCount)))
                .monospacedDigit().foregroundStyle(.secondary)
            if document.pageCount > 1 {
                control(.stamp_next_page, "chevron.right") { preview.goToNextPage(nil) }
                    .disabled(page == document.pageCount)
            }
            Spacer()
            control(.automation_mcp_zoom_out, "minus.magnifyingglass") { preview.zoomOut(nil) }
            control(.automation_mcp_zoom_in, "plus.magnifyingglass") { preview.zoomIn(nil) }
            control(.automation_mcp_fit, "arrow.up.left.and.arrow.down.right") { preview.autoScales = true }
        }
        .padding(.horizontal, 18).padding(.vertical, 7)
    }

    private func control(_ key: L10n.Key, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(L10n.text(key)).help(L10n.text(key))
    }
}

/// Display two rows of 32 digits while keeping a single, selectable value.
/// Word wrapping can insert a misleading hyphen into a long hexadecimal string.
private struct MCPHashLabel: NSViewRepresentable {
    let value: String
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static var width: CGFloat {
        ceil((String(repeating: "0", count: 32) as NSString).size(withAttributes: [.font: font]).width) + 2
    }

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: value)
        label.font = Self.font
        label.isSelectable = true
        label.lineBreakMode = .byCharWrapping
        label.preferredMaxLayoutWidth = Self.width
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        if label.stringValue != value { label.stringValue = value }
    }
}

private struct MCPPreview: NSViewRepresentable {
    let document: PDFDocument
    let preview: PDFView

    func makeNSView(context: Context) -> PDFView {
        preview.displayMode = .singlePageContinuous
        preview.displayDirection = .vertical
        preview.document = document
        preview.autoScales = true
        preview.delegate = context.coordinator
        return preview
    }

    func updateNSView(_ view: PDFView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, PDFViewDelegate {
        // A review should never navigate to a URL embedded in an agent's PDF.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    }
}
