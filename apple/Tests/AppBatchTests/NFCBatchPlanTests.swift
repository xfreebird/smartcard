import XCTest
@testable import AppBatch

final class NFCBatchPlanTests: XCTestCase {
    func testOneSheetServesTheBatchUntilTheLastDocument() {
        var plan = NFCBatchPlan(total: 3)
        XCTAssertEqual(plan.connection(sheetAge: nil, sinceLastSheetClosed: nil), .open(after: 0))
        XCTAssertEqual(plan.current, 1)
        XCTAssertFalse(plan.isLastDocument, "the card stays connected after the first document")
        plan.documentSigned()
        XCTAssertEqual(plan.connection(sheetAge: 8, sinceLastSheetClosed: nil), .reuse)
        XCTAssertEqual(plan.current, 2)
        XCTAssertFalse(plan.isLastDocument)
        plan.documentSigned()
        XCTAssertEqual(plan.connection(sheetAge: 16, sinceLastSheetClosed: nil), .reuse)
        XCTAssertEqual(plan.current, 3)
        XCTAssertTrue(plan.isLastDocument, "the card is released with the last signature")
        plan.documentSigned()
        plan.documentSigned()
        XCTAssertEqual(plan.signed, 3)
    }

    func testASingleDocumentReleasesTheCardAtOnce() {
        XCTAssertTrue(NFCBatchPlan(total: 1).isLastDocument)
        XCTAssertTrue(NFCBatchPlan(total: 0).isLastDocument)
    }

    func testAnOldSheetIsReplacedBeforeTheSystemClosesIt() {
        let plan = NFCBatchPlan(total: 20)
        XCTAssertEqual(plan.connection(sheetAge: NFCBatchPlan.startLimit - 0.1, sinceLastSheetClosed: nil), .reuse)
        XCTAssertEqual(plan.connection(sheetAge: NFCBatchPlan.startLimit, sinceLastSheetClosed: nil), .reopen(after: NFCBatchPlan.pause))
        XCTAssertLessThan(NFCBatchPlan.startLimit, NFCBatchPlan.sheetLimit)
    }

    func testANewSheetWaitsForThePreviousOneToBeGone() {
        let plan = NFCBatchPlan(total: 2)
        XCTAssertEqual(plan.connection(sheetAge: nil, sinceLastSheetClosed: 0.5), .open(after: NFCBatchPlan.pause - 0.5))
        XCTAssertEqual(plan.connection(sheetAge: nil, sinceLastSheetClosed: 10), .open(after: 0))
        XCTAssertEqual(NFCBatchPlan.wait(sinceLastSheetClosed: -5), 0, "a clock that went back does not block signing")
        XCTAssertEqual(NFCBatchPlan.wait(sinceLastSheetClosed: nil), 0)
    }
}
