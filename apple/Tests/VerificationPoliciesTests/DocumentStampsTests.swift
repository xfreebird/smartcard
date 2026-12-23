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

/// What the app keeps of a stamp for the next one, and what a website's request starts with.
final class StampLookStoreTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var store: StampLookStore { StampLookStore(defaults: defaults) }
    private let picture = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>"#.utf8)

    override func setUpWithError() throws {
        suite = "md.esemnbun.tests.stamp-look." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
    }

    func testNothingSavedGivesTheStandardStamp() {
        XCTAssertEqual(store.reason, .standard)
        XCTAssertEqual(store.emblem, .coatOfArms)
        XCTAssertTrue(store.showsAppName)
        XCTAssertEqual(store.requestStamp, PDFStampPlacement())
    }

    /// The regression: a website's request opened the editor with an empty stamp, and Apply then saved the
    /// coat of arms and the app's line over what the person had chosen.
    func testAWebsiteRequestStartsWithTheLastLookAndLeavesItAsItWas() {
        var own = PDFStampPlacement()
        own.reason = .custom("Verificat juridic")
        own.emblem = .none
        own.showsAppName = false
        store.remember(own)

        let request = store.requestStamp
        XCTAssertEqual(request.emblem, PDFStampEmblem.none)
        XCTAssertFalse(request.showsAppName)
        XCTAssertNil(request.reason, "the app's own reason is not the request's")
        XCTAssertEqual(request.reason ?? .standard, .standard, "what the editor shows and what is signed")

        // Apply without touching anything.
        store.remember(request)
        XCTAssertEqual(store.emblem, PDFStampEmblem.none)
        XCTAssertFalse(store.showsAppName)
        XCTAssertEqual(store.reason, .custom("Verificat juridic"), "kept for the app's own documents")

        // What an empty stamp did on Apply.
        store.remember(PDFStampPlacement())
        XCTAssertEqual(store.emblem, .coatOfArms)
        XCTAssertTrue(store.showsAppName)
    }

    func testAWebsiteRequestKeepsTheSVGFileChosenLast() {
        var own = PDFStampPlacement()
        own.emblem = .svg(picture)
        store.remember(own)
        XCTAssertEqual(store.requestStamp.emblem, .svg(picture))
        store.remember(store.requestStamp)
        XCTAssertEqual(store.emblem, .svg(picture))
        XCTAssertEqual(store.pictureFile, picture)
    }

    /// What the person changes in the editor of a request is a choice like any other.
    func testChoicesMadeForARequestAreUsedAndRemembered() {
        var own = PDFStampPlacement()
        own.reason = .custom("Verificat juridic")
        own.emblem = .none
        own.showsAppName = false
        store.remember(own)

        var request = store.requestStamp
        request.reason = .approved
        request.emblem = .coatOfArms
        request.showsAppName = true
        store.remember(request)
        XCTAssertEqual(store.reason, .approved)
        XCTAssertEqual(store.emblem, .coatOfArms)
        XCTAssertTrue(store.showsAppName)
    }

    /// A stamp made in the app does start from the saved reason: that is the other rule, unchanged.
    func testAStampMadeInTheAppStartsFromTheSavedReason() {
        store.reason = .endorsed
        store.emblem = .none
        var fresh = PDFStampPlacement()
        store.apply(to: &fresh)
        XCTAssertEqual(fresh.reason, .endorsed)
        XCTAssertEqual(fresh.emblem, PDFStampEmblem.none)
        XCTAssertNil(store.requestStamp.reason)
    }
}
