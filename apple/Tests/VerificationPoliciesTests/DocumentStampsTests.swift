import XCTest
import MoldSignKit
@testable import VerificationPolicies

/// "The same stamp for all": every document shows, and is signed with, pages it has. Seen on an iPhone: pages
/// 5–7 chosen on a document of 24 pages were shown on one of 2 pages, whose editor then offered nothing to apply.
final class DocumentBatchStampTests: XCTestCase {
    private struct Manifest: Decodable {
        struct Fixture: Decodable {
            let pdfBase64: Data
            let sha256: String
        }
        let files: [String: Fixture]
    }

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var long: URL { directory.appendingPathComponent("pages-many.pdf") }
    private var short: URL { directory.appendingPathComponent("annots-indirect.pdf") }

    override func setUpWithError() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repository.appendingPathComponent("spec/pdf/corpus/manifest.json"))
        let files = try JSONDecoder().decode(Manifest.self, from: data).files
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { [directory] in try FileManager.default.removeItem(at: directory) }
        for url in [long, short] {
            let name = url.deletingPathExtension().lastPathComponent
            let fixture = try XCTUnwrap(files[name], name)
            XCTAssertEqual(fixture.pdfBase64.sha256().hexString.lowercased(), fixture.sha256, name)
            try fixture.pdfBase64.write(to: url)
        }
    }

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

    /// Places of their own go to the other documents with the pages they belong to.
    func testEachPagesOwnPlaceIsCopiedToTheDocumentsThatHaveThePage() throws {
        let topLeft = PDFStampRect(x: 0.05, y: 0.05, width: 0.3, height: 0.1), bottomRight = PDFStampRect(x: 0.65, y: 0.85, width: 0.3, height: 0.1)
        // Pages 1 and 3: the short document has page 1 only, so it gets one stamp, at page 1's place.
        let two = PDFStampPlacement().selecting(pages: [0, 2], preferred: 0).placing(topLeft, on: 0).placing(bottomRight, on: 2)
            .bound(to: try Data(contentsOf: long))
        let result = stamps(two)
        XCTAssertEqual(result[0], two, "the document the stamp was placed on keeps both places")
        let fitted = try XCTUnwrap(result[1])
        XCTAssertEqual(fitted.stampedPages(pageCount: 2), [0])
        XCTAssertEqual(fitted.place(on: 0), topLeft)
        XCTAssertEqual(fitted.pagePlaces, [:], "one page has one place")
        XCTAssertNil(fitted.documentSHA256)
        XCTAssertNoThrow(try sign(short, with: fitted))
        // Pages 2 and 3 of the short document's two: page 2 keeps its place, page 3 is left out.
        let later = PDFStampPlacement().selecting(pages: [1, 2], preferred: 2).placing(topLeft, on: 1).placing(bottomRight, on: 2)
        let second = try XCTUnwrap(stamps(later.bound(to: try Data(contentsOf: long)))[1])
        XCTAssertEqual(second.stampedPages(pageCount: 2), [1])
        XCTAssertEqual(second.place(on: 1), topLeft)
        XCTAssertNoThrow(try sign(short, with: second))
        // Only pages the short document lacks: its last page, where the stamp stood on the page it was made on.
        let far = PDFStampPlacement().selecting(pages: [4, 6], preferred: 6).placing(topLeft, on: 4).placing(bottomRight, on: 6)
        let last = try XCTUnwrap(stamps(far.bound(to: try Data(contentsOf: long)))[1])
        XCTAssertEqual(last.stampedPages(pageCount: 2), [1])
        XCTAssertEqual(last.place(on: 1), bottomRight)
        XCTAssertNoThrow(try sign(short, with: last))
        // All pages: the places of the pages it has.
        var every = PDFStampPlacement(allPages: true).placing(topLeft, on: 0).placing(bottomRight, on: 9)
        every = every.bound(to: try Data(contentsOf: long))
        let all = try XCTUnwrap(stamps(every)[1])
        XCTAssertTrue(all.allPages)
        XCTAssertEqual(all.pagePlaces, [0: topLeft])
        XCTAssertNoThrow(try sign(short, with: all))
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
/// The stamp editor's rules for where the stamp stands on each page (`StampEditing`): what the view does on a
/// drag, a tap, the switch "Same place on every page" and Save.
final class StampEditingTests: XCTestCase {
    private let topLeft = PDFStampRect(x: 0.05, y: 0.05, width: 0.3, height: 0.1)
    private let bottomRight = PDFStampRect(x: 0.65, y: 0.85, width: 0.3, height: 0.1)

    func testANewStampHasOnePlaceAndAMoveMovesEveryPage() {
        var editing = StampEditing(PDFStampPlacement())
        XCTAssertFalse(editing.ownPlaces)
        XCTAssertTrue(editing.stampsSeveralPages(listed: [0, 2], pageCount: 3))
        editing.set(topLeft, on: 0)
        XCTAssertEqual(editing.place(on: 0), topLeft)
        XCTAssertEqual(editing.place(on: 2), topLeft, "the same place on every page")
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        XCTAssertEqual(editing.saved(listed: [0, 2]), PDFStampPlacement(x: 0.05, y: 0.05, width: 0.3, height: 0.1, otherPages: [2]))
    }

    func testThePageThatGivesItsPlaceToEveryPageIsThePageWorkedOnOrTheFirstListed() {
        var editing = StampEditing(PDFStampPlacement().selecting(pages: [0, 2], preferred: 2)
            .placing(topLeft, on: 0).placing(bottomRight, on: 2))
        XCTAssertEqual(editing.pageWorkedOn(listed: [0, 2]), 2, "page 3 was worked on last")
        editing.placement.page = 0
        XCTAssertEqual(editing.pageWorkedOn(listed: [0, 2]), 0)
        // The list no longer names the page worked on: its first page gives the place.
        editing.placement.page = 1
        XCTAssertEqual(editing.pageWorkedOn(listed: [0, 2]), 0)
        editing.setSamePlace(true, pageInView: editing.pageWorkedOn(listed: [0, 2]))
        XCTAssertEqual(editing.place(on: 2), topLeft)
        // A list that cannot be read, one page, all pages: the page worked on.
        XCTAssertEqual(editing.pageWorkedOn(listed: nil), 1)
        XCTAssertEqual(editing.pageWorkedOn(listed: []), 1)
        editing.placement.allPages = true
        XCTAssertEqual(editing.pageWorkedOn(listed: [0, 2]), 1)
    }

    func testAStampPutOnOnePageHasOnePlaceAgain() {
        var editing = StampEditing(PDFStampPlacement())
        editing.setSamePlace(false, pageInView: 0)
        editing.set(topLeft, on: 0)
        editing.set(bottomRight, on: 2)
        editing.placement.page = 2            // page 3 is the page worked on

        editing.keepOnePage()
        XCTAssertFalse(editing.ownPlaces, "the switch is on again")
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        XCTAssertEqual(editing.placement.place, bottomRight, "the place it had on that page")
        XCTAssertEqual(editing.place(on: 0), bottomRight, "pages chosen again afterwards share it")
        XCTAssertEqual(editing.saved(listed: nil).stampedPages(pageCount: 3), [2])
    }

    func testWithPlacesOfTheirOwnMovingOnePageLeavesTheOther() {
        var editing = StampEditing(PDFStampPlacement())
        let shared = editing.placement.place
        editing.setSamePlace(false, pageInView: 0)
        XCTAssertTrue(editing.ownPlaces)
        XCTAssertEqual(editing.place(on: 0), shared, "turning the switch off moves nothing")
        XCTAssertEqual(editing.place(on: 2), shared)

        editing.placement.page = 0            // page 1 in view
        editing.set(topLeft, on: 0)
        XCTAssertEqual(editing.place(on: 0), topLeft)
        XCTAssertEqual(editing.place(on: 2), shared, "page 3 stays where it was")
        editing.placement.page = 2            // to page 3
        editing.set(bottomRight, on: 2)
        XCTAssertEqual(editing.place(on: 2), bottomRight)
        XCTAssertEqual(editing.place(on: 0), topLeft, "page 1 stays where it was")
        // Back and forth between the pages: nothing moves by looking.
        for page in [0, 1, 2, 0, 2] { editing.placement.page = page }
        XCTAssertEqual(editing.place(on: 0), topLeft)
        XCTAssertEqual(editing.place(on: 2), bottomRight)
        // A resize and a second move of page 1 still leave page 3.
        editing.set(editing.place(on: 0).resized(corner: 3, dx: 0.1, dy: 0), on: 0)
        editing.set(editing.place(on: 0).moved(toX: 0.2, y: 0.3), on: 0)
        XCTAssertEqual(editing.place(on: 2), bottomRight)
        XCTAssertEqual(editing.place(on: 0).x, 0.2)
        XCTAssertEqual(editing.place(on: 0).width, 0.4, accuracy: 1e-12)

        // Saved with pages 1 and 3: both places, page 2 without a stamp, the field on the page in view.
        editing.set(topLeft, on: 0)
        editing.placement.page = 2
        let saved = editing.saved(listed: [0, 2])
        XCTAssertEqual(saved.stampedPages(pageCount: 3), [2, 0])
        XCTAssertEqual(saved.place(on: 0), topLeft)
        XCTAssertEqual(saved.place(on: 2), bottomRight)
        XCTAssertEqual(saved.pagePlaces, [0: topLeft, 2: bottomRight])
        // Opened again, the editor shows what was saved, with the switch off.
        let reopened = StampEditing(saved)
        XCTAssertTrue(reopened.ownPlaces)
        XCTAssertEqual(reopened.place(on: 0), topLeft)
        XCTAssertEqual(reopened.place(on: 2), bottomRight)
        XCTAssertEqual(reopened.saved(listed: [0, 2]), saved)
    }

    func testTheSwitchTurnedOnGivesEveryPageThePlaceOfThePageInView() {
        var editing = StampEditing(PDFStampPlacement().selecting(pages: [0, 2]).placing(topLeft, on: 0).placing(bottomRight, on: 2))
        XCTAssertTrue(editing.ownPlaces)
        editing.setSamePlace(true, pageInView: 2)
        XCTAssertFalse(editing.ownPlaces)
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        XCTAssertEqual(editing.place(on: 0), bottomRight)
        XCTAssertEqual(editing.place(on: 2), bottomRight)
        // From here a move moves every page again.
        editing.set(topLeft, on: 0)
        XCTAssertEqual(editing.place(on: 2), topLeft)
        XCTAssertEqual(editing.placement.pagePlaces, [:])
    }

    func testSaveKeepsThePlacesOfThePagesThatShowTheStamp() {
        var editing = StampEditing(PDFStampPlacement())
        editing.setSamePlace(false, pageInView: 0)
        editing.set(topLeft, on: 0)
        editing.set(bottomRight, on: 2)
        editing.set(PDFStampRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), on: 4)
        // Page 5 was taken out of the list: its place goes with it.
        XCTAssertEqual(editing.saved(listed: [0, 2]).pagePlaces, [0: topLeft, 2: bottomRight])
        // One page: one place, the page's own.
        editing.placement.page = 2
        let single = editing.saved(listed: nil)
        XCTAssertEqual(single, PDFStampPlacement(page: 2, x: 0.65, y: 0.85, width: 0.3, height: 0.1))
        XCTAssertFalse(editing.stampsSeveralPages(listed: nil, pageCount: 9))
        XCTAssertFalse(editing.stampsSeveralPages(listed: [2], pageCount: 9))
        XCTAssertFalse(editing.stampsSeveralPages(listed: [2, 2], pageCount: 9))
        // All pages: every place is kept; a document of one page has nothing to switch.
        editing.placement.allPages = true
        XCTAssertEqual(editing.saved(listed: nil).pagePlaces.count, 3)
        XCTAssertTrue(editing.saved(listed: nil).allPages)
        XCTAssertTrue(editing.stampsSeveralPages(listed: nil, pageCount: 2))
        XCTAssertFalse(editing.stampsSeveralPages(listed: nil, pageCount: 1))
    }
}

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

    func testLegacySVGAndNewImagesShareOnePreferenceAcrossAppAndWebsite() throws {
        defaults.set("svg", forKey: "stampEmblem")
        defaults.set(picture, forKey: "stampEmblemSVG")
        XCTAssertEqual(store.customPicture, .svg(picture))
        XCTAssertEqual(store.emblem, .svg(picture))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try png.write(to: url)
        let imported = try XCTUnwrap(StampPictureImport.picture(at: url, svg: false))
        guard case .raster = imported else { return XCTFail("Expected a PNG") }
        store.emblem = imported
        XCTAssertNil(store.pictureFile)
        let restored = StampLookStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        var document = PDFStampPlacement()
        restored.apply(to: &document)
        XCTAssertEqual(document.emblem, imported)
        XCTAssertEqual(restored.requestStamp.emblem, imported)
        restored.emblem = .none
        XCTAssertEqual(restored.customPicture, imported)
        restored.removeCustomPicture()
        XCTAssertNil(restored.customPicture)
        XCTAssertEqual(restored.emblem, PDFStampEmblem.none)
        restored.emblem = imported
        restored.removeCustomPicture()
        XCTAssertEqual(restored.requestStamp.emblem, .coatOfArms)
    }

    func testPictureImportBoundsAndRejectsUnsupportedData() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".svg")
        defer { try? FileManager.default.removeItem(at: url) }
        try picture.write(to: url)
        XCTAssertEqual(StampPictureImport.picture(at: url, svg: true), .svg(picture))
        XCTAssertNil(StampPictureImport.picture(at: url, svg: false))
        try Data(repeating: 0, count: PDFStampEmblem.maximumRasterBytes + 1).write(to: url)
        XCTAssertNil(StampPictureImport.picture(at: url, svg: true))
        XCTAssertNil(StampPictureImport.picture(at: url, svg: false))
        XCTAssertNil(StampPictureImport.picture(at: url.deletingLastPathComponent(), svg: false))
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
