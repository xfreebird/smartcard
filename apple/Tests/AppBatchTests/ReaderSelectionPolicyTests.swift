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
