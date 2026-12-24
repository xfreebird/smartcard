#if os(macOS)
import AppKit
import MoldSignKit
import PDFKit
import XCTest

@MainActor
final class MacMCPBatchReviewTests: XCTestCase {
    private struct Folder: MCPInputFolder {
        let files: [String: Data]
        let canSave = true
        func readPDF(named name: String, remainingBytes: Int) throws -> Data {
            guard let data = files[name], data.count <= remainingBytes else { throw CocoaError(.fileReadUnknown) }
            return data
        }
    }

    private func documents() throws -> [MacMCPDocument] {
        func makePDF(width: CGFloat) throws -> Data {
            let pdf = PDFDocument()
            for size in [CGSize(width: width, height: 800), CGSize(width: 800, height: width)] {
                let page = PDFPage()
                page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
                pdf.insert(page, at: pdf.pageCount)
            }
            return try XCTUnwrap(pdf.dataRepresentation())
        }

        let folder = try Folder(files: ["first.pdf": makePDF(width: 600), "second.pdf": makePDF(width: 510),
                                        "third.pdf": makePDF(width: 480)])
        let all = try XCTUnwrap(MCPStamp(["pages": "all"]))
        let last = try XCTUnwrap(MCPStamp(["pages": "last"]))
        let call = MCPCall.prepareSigningBatch([
            MCPRequestedPDF(filename: "first.pdf", stamp: all),
            MCPRequestedPDF(filename: "second.pdf"),
            MCPRequestedPDF(filename: "third.pdf", stamp: last)
        ])
        guard case .sign(let snapshots) = MCPPreflight.inspect(folder, call) else {
            XCTFail("The three synthetic PDFs must reach native review")
            throw CancellationError()
        }
        return snapshots
    }

    func testReviewBindsIndividualEditsAndRequiresEveryPreview() throws {
        let files = try documents()
        let look = PDFStampPlacement(emblem: .none, showsAppName: false)
        var review = MCPBatchSelection(documents: files, look: look)
        XCTAssertNil(review.approval)
        review.open(1)
        XCTAssertEqual(review.index, 0)
        XCTAssertFalse(review.drafts[1].enabled)
        XCTAssertTrue(review.drafts[0].placement.allPages)
        XCTAssertEqual(review.drafts[2].placement.page, 1)
        XCTAssertTrue(review.drafts.allSatisfy { $0.placement.emblem == .none && !$0.placement.showsAppName })

        var first = review.drafts[0].placement
        first.x = 0.13
        review.update(index: 0, ready: true, stamp: first)
        review.open(2)
        review.update(index: 0, ready: true, stamp: nil) // stale callback from a previous editor
        review.update(index: 2, ready: true, stamp: first) // wrong source hash
        XCTAssertFalse(review.drafts[2].ready)
        review.update(index: 2, ready: true, stamp: nil) // remove the suggested stamp
        XCTAssertNil(review.approval)
        review.open(1)
        var second = review.drafts[1].placement
        second.page = 1
        second.y = 0.23
        review.update(index: 1, ready: true, stamp: second) // add a previously absent stamp
        let approval = try XCTUnwrap(review.approval)
        XCTAssertEqual(approval.stamps(for: 3), [first, second, nil])
        XCTAssertNil(approval.stamps(for: 2))
        XCTAssertNil(MacAgentDecision.approved(first).stamps(for: 3))
        XCTAssertNil(MacAgentDecision.rejected.stamps(for: 3))

        review.open(0)
        XCTAssertNil(review.approval, "Revisiting a file must wait for its own preview")
        XCTAssertEqual(review.drafts[0].placement, first)
        review.update(index: 0, ready: true, stamp: first)
        review.update(index: 0, ready: false, stamp: nil)
        XCTAssertNil(review.approval, "An invalid edit must revoke readiness")
        XCTAssertEqual(approval.stamps(for: 3), [first, second, nil], "Earlier decisions remain immutable")
    }

    func testBatchWindowNeverApprovesViaReturnOrClosing() throws {
        try MacScreenFixture.prepare(demo: true)
        let window = MacMCPReview(documents: try documents(), client: "Fixture", holder: "Test holder",
                                  certificateHash: String(repeating: "a", count: 64), phone: "Test phone")
        defer { window.close() }
        try XCTUnwrap(window.contentView).layoutSubtreeIfNeeded()
        XCTAssertEqual(window.title, L10n.text(.automation_mcp_batch_title, 3))
        for key: UInt16 in [36, 76, 53] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        }
        XCTAssertFalse(window.windowShouldClose(window))
        XCTAssertFalse(window.isVisible)
    }
}
#endif
