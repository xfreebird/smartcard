import XCTest
@testable import AppBatch

final class ReaderSelectionPolicyTests: XCTestCase {
    func testPreferredReaderReturnsAfterTransientCardAbsence() {
        let both = ["reader-one", "reader-two"]
        var preferred = ReaderSelectionPolicy.preferredReader(previous: nil, available: both)
        XCTAssertEqual(preferred, "reader-one")
        // The user selects the second reader, then its card briefly leaves the ready state.
        preferred = "reader-two"
        preferred = ReaderSelectionPolicy.preferredReader(previous: preferred, available: ["reader-one"])
        XCTAssertEqual(preferred, "reader-two")
        XCTAssertEqual(ReaderSelectionPolicy.activeReader(preferred: preferred, available: ["reader-one"]), "reader-one")
        preferred = ReaderSelectionPolicy.preferredReader(previous: preferred, available: [])
        XCTAssertNil(ReaderSelectionPolicy.activeReader(preferred: preferred, available: []))
        preferred = ReaderSelectionPolicy.preferredReader(previous: preferred, available: both)
        XCTAssertEqual(ReaderSelectionPolicy.activeReader(preferred: preferred, available: both), "reader-two")
    }
}

#if os(macOS)
final class DocumentCardPreviewTests: XCTestCase {
    private let card = DocumentCard(reader: "A", generation: 1, certificateDER: Data([1]))

    func testSwitchingToPhoneHidesPreviewUntilReturningToSameInsertion() {
        let states = [false, true, true, false].map {
            card.preview(selected: card, inserted: [card], demoMode: false, usesPhone: $0)
        }
        XCTAssertEqual(states, [.visible, .hidden, .hidden, .visible])
    }

    func testHiddenPreviewIsDiscardedOnRemovalReplacementReaderChangeOrDemo() {
        let changes = [
            DocumentCard(reader: "B", generation: 1, certificateDER: card.certificateDER),
            DocumentCard(reader: "A", generation: 2, certificateDER: card.certificateDER),
            DocumentCard(reader: "A", generation: 1, certificateDER: Data([2]))
        ]
        for changed in changes {
            XCTAssertEqual(card.preview(selected: changed, inserted: [card, changed], demoMode: false, usesPhone: true), .discard)
            XCTAssertEqual(card.preview(selected: card, inserted: [changed], demoMode: false, usesPhone: true), .discard)
        }
        XCTAssertEqual(card.preview(selected: card, inserted: [], demoMode: false, usesPhone: true), .discard)
        XCTAssertEqual(card.preview(selected: card, inserted: [card], demoMode: true, usesPhone: false), .discard)
    }
}

final class ReaderResetWindowTests: XCTestCase {
    func testReservationAndTwoResetsPreserveOneInsertion() {
        var window = ReaderResetWindow()
        for _ in 0..<3 {
            window.begin("reader")
            XCTAssertTrue(window.observeProbe("reader"))
            XCTAssertTrue(window.restored("reader"))
            XCTAssertFalse(window.restored("reader"))
            XCTAssertFalse(window.end("reader"))
        }
        XCTAssertFalse(window.observeProbe("reader"))
    }

    func testReaderRemovalMuteOrUnfinishedResetBreaksContinuity() {
        var window = ReaderResetWindow()
        window.begin("reader")
        XCTAssertTrue(window.observeProbe("reader"))
        XCTAssertTrue(window.end("reader"))
        XCTAssertFalse(window.restored("reader"))
        XCTAssertFalse(window.observeProbe("reader"))
        window.begin("reader")
        XCTAssertFalse(window.restored("reader"))
        XCTAssertFalse(window.end("reader"))
    }

    func testOtherReadersNeverInheritTheExpectedProbe() {
        var window = ReaderResetWindow()
        window.begin("A")
        XCTAssertFalse(window.observeProbe("B"))
        XCTAssertTrue(window.observeProbe("A"))
        XCTAssertFalse(window.restored("B"))
        XCTAssertFalse(window.end("B"))
        XCTAssertTrue(window.restored("A"))
    }
}
#endif
