import XCTest
import MoldSignKit
@testable import VerificationPolicies

/// "The same stamp for all": every document shows, and is signed with, pages it has. Seen on an iPhone: pages
/// 5–7 chosen on a document of 24 pages were shown on one of 2 pages, whose editor then offered nothing to apply.
final class DocumentBatchStampTests: XCTestCase {
    private func corpus(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("spec/pdf/corpus/" + name)
    }
    private var long: URL { corpus("pages-many.pdf") }
    private var short: URL { corpus("annots-indirect.pdf") }

    private func stamps(_ stamp: PDFStampPlacement?, missing: Bool = false) -> [PDFStampPlacement?] {
        let other = missing ? URL(fileURLWithPath: "/nonexistent/missing.pdf") : short
        return DocumentBatchStamp.stamps(stamp, placedOn: "long", documents: [(id: "long", url: long), (id: "short", url: other)])
    }

    /// Signing is the proof that a stamp fits a document: the core refuses a page the document lacks.
    private func sign(_ url: URL, with stamp: PDFStampPlacement?) throws {
        _ = try PAdESSigner().signPDF(try Data(contentsOf: url), certDER: ChainCerts.mdQSign, tsaUnsignedAttr: Data(),
                                      appearance: stamp) { _ in Data(repeating: 0xAB, count: 512) }
    }

    func testTheCorpusDocumentsHaveThePagesTheTestsCountOn() {
        XCTAssertEqual(DocumentBatchStamp.pageCount(long), 24)
        XCTAssertEqual(DocumentBatchStamp.pageCount(short), 2)
        XCTAssertNil(DocumentBatchStamp.pageCount(URL(fileURLWithPath: "/nonexistent/missing.pdf")))
    }

    func testPagesTheOtherDocumentLacksGoToItsLastPage() throws {
        let chosen = PDFStampPlacement().selecting(pages: [4, 5, 6]).bound(to: try Data(contentsOf: long))
        let result = stamps(chosen)
        XCTAssertEqual(result[0], chosen, "the document the stamp was placed on keeps it, bound to its bytes")
        let other = try XCTUnwrap(result[1])
        XCTAssertEqual(other.stampedPages(pageCount: 2), [1], "pages 5–7 of 24 are the last page of 2")
        XCTAssertNil(other.documentSHA256, "not bound to the bytes of another document")
        XCTAssertEqual([other.x, other.y, other.width, other.height], [chosen.x, chosen.y, chosen.width, chosen.height])
        XCTAssertNoThrow(try sign(long, with: result[0]))
        XCTAssertNoThrow(try sign(short, with: other))
        // What the batch menu used to hand over: the same pages, only unbound.
        var unfitted = chosen
        unfitted.documentSHA256 = nil
        XCTAssertThrowsError(try sign(short, with: unfitted))
    }

    func testPagesTheOtherDocumentHasAreKeptAndTheRestLeftOut() throws {
        // Pages 1, 2 and 6, the field on page 6.
        let chosen = PDFStampPlacement().selecting(pages: [0, 1, 5], preferred: 5).bound(to: try Data(contentsOf: long))
        XCTAssertEqual(chosen.page, 5)
        let other = try XCTUnwrap(stamps(chosen)[1])
        XCTAssertEqual(other.stampedPages(pageCount: 2), [0, 1])
        XCTAssertFalse(other.allPages)
        XCTAssertNoThrow(try sign(short, with: other))
    }

    func testAllPagesStaysAllPages() throws {
        var chosen = PDFStampPlacement(page: 9, allPages: true)
        chosen = chosen.bound(to: try Data(contentsOf: long))
        let other = try XCTUnwrap(stamps(chosen)[1])
        XCTAssertTrue(other.allPages)
        XCTAssertEqual(other.page, 1, "the field goes to a page the document has")
        XCTAssertNoThrow(try sign(short, with: other))
    }

    func testNoStampIsNoStampForEveryDocument() {
        XCTAssertEqual(stamps(nil), [nil, nil])
    }

    func testAFileThatCannotBeReadKeepsThePagesChosenAndLosesOnlyTheBinding() throws {
        let chosen = PDFStampPlacement().selecting(pages: [4, 5, 6]).bound(to: try Data(contentsOf: long))
        let other = try XCTUnwrap(stamps(chosen, missing: true)[1])
        XCTAssertNil(other.documentSHA256)
        XCTAssertEqual(other.stampedPages(pageCount: 24), [4, 5, 6])
    }

    func testOnlyTheDocumentTheStampWasPlacedOnKeepsTheBinding() throws {
        let chosen = PDFStampPlacement().bound(to: try Data(contentsOf: long))
        let result = DocumentBatchStamp.stamps(chosen, placedOn: 2, documents: [(id: 1, url: short), (id: 2, url: long), (id: 3, url: long)])
        XCTAssertEqual(result.map { $0?.documentSHA256 != nil }, [false, true, false])
    }
}
