import SwiftUI
import MoldSignKit

/// Keep one editor on screen. Each visit needs a fresh readable rendering, including
/// a visit to a document that has no visible stamp. Never reuse another PDF's draft.
struct MCPBatchReview: View {
    let documents: [MacMCPDocument]
    let identity: MCPReviewIdentity
    let decide: (MacAgentDecision) -> Void
    @State private var selection: MCPBatchSelection

    init(documents: [MacMCPDocument], identity: MCPReviewIdentity, decide: @escaping (MacAgentDecision) -> Void) {
        self.documents = documents
        self.identity = identity
        self.decide = decide
        _selection = State(initialValue: MCPBatchSelection(documents: documents, look: StampPreferences.requestStamp))
    }

    var body: some View {
        let index = selection.index
        let document = documents[index]
        let draft = selection.drafts[index]
        VStack(spacing: 0) {
            MCPReviewHeader(filename: document.filename, documentHash: document.hash, identity: identity) {
                navigation
            }
            Divider()
            PDFStampEditor(reviewData: document.bytes, filename: document.filename, initial: draft.placement,
                           holder: identity.holder, stampEnabled: draft.enabled, country: identity.country) { ready, stamp in
                selection.update(index: index, ready: ready, stamp: stamp)
            }
            .id(index)
            Divider()
            MCPReviewFooter(identity: identity, count: documents.count, ready: selection.canApprove,
                            reject: { decide(.rejected) }, approve: {
                if let approval = selection.approval { decide(approval) }
            })
        }
    }

    private var navigation: some View {
        HStack(spacing: 6) {
            arrow(.automation_mcp_batch_previous, "chevron.left", "previous", offset: -1)
            Menu {
                ForEach(documents.indices, id: \.self) { index in
                    Button { selection.open(index) } label: {
                        Label {
                            Text(verbatim: documents[index].filename)
                        } icon: {
                            Image(systemName: selection.drafts[index].ready ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    .disabled(index == selection.index)
                }
            } label: {
                Text(L10n.text(.automation_mcp_batch_document, selection.index + 1, documents.count))
                    .monospacedDigit()
            }
            .accessibilityIdentifier("mcp.batch.documents")
            arrow(.automation_mcp_batch_next, "chevron.right", "next", offset: 1)
        }
        .fixedSize()
        .disabled(!selection.drafts[selection.index].ready)
    }

    private func arrow(_ key: L10n.Key, _ symbol: String, _ id: String, offset: Int) -> some View {
        let target = selection.index + offset
        return Button { selection.open(target) } label: {
            Image(systemName: symbol).frame(width: 20)
        }
        .disabled(!documents.indices.contains(target))
        .accessibilityLabel(L10n.text(key)).help(L10n.text(key))
        .accessibilityIdentifier("mcp.batch.\(id)")
    }
}

/// Edits stay paired to the source hash and original order, even when files
/// are visited out of order. No selection from an invalid editor can be signed.
struct MCPBatchSelection {
    struct Draft {
        var placement: PDFStampPlacement
        var enabled: Bool
        var ready = false
    }

    private(set) var drafts: [Draft]
    private(set) var index = 0
    var canApprove: Bool { (2...10).contains(drafts.count) && drafts.allSatisfy(\.ready) }
    var approval: MacAgentDecision? {
        guard canApprove else { return nil }
        return .approvedBatch(drafts.map { $0.enabled ? $0.placement : nil })
    }

    init(documents: [MacMCPDocument], look: PDFStampPlacement) {
        drafts = documents.map { document in
            var placement = document.stamp ?? look
            placement.emblem = look.emblem
            placement.showsAppName = look.showsAppName
            placement.documentSHA256 = document.hash
            return Draft(placement: placement, enabled: document.stamp != nil)
        }
    }

    mutating func open(_ target: Int) {
        guard drafts.indices.contains(target), target != index, drafts[index].ready else { return }
        index = target
        drafts[index].ready = false
    }

    mutating func update(index source: Int, ready: Bool, stamp: PDFStampPlacement?) {
        guard source == index else { return }
        let matches = stamp == nil || stamp?.documentSHA256 == drafts[index].placement.documentSHA256
        drafts[index].ready = ready && matches
        guard drafts[index].ready else { return }
        if let stamp { drafts[index].placement = stamp }
        drafts[index].enabled = stamp != nil
    }
}
