import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// The rules behind the stamp editor and the signature reason: what is remembered, which pages a list names,
/// which picture is accepted and how a PDF that cannot be signed is described. No GTK here.
final class StampPreferencesTests: GnomeTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        L10n.language = "en"
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        L10n.language = nil
        super.tearDown()
    }

    // MARK: - The last choices

    func testSettingsStartWithTheStandardStampAndOlderFilesReadTheSame() throws {
        let fresh = AppSettings()
        XCTAssertEqual(fresh.signatureReason, "standard")
        XCTAssertEqual(fresh.stampPicture, "coat-of-arms")
        XCTAssertTrue(fresh.stampShowsAppName)
        XCTAssertFalse(fresh.diagnosticLogEnabled, "the diagnostic log is off until the person turns it on")
        // A settings file written before these choices existed.
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"theme":"dark","bridgeEnabled":false}"#.utf8))
        XCTAssertEqual(older.signatureReason, "standard")
        XCTAssertEqual(older.stampPicture, "coat-of-arms")
        XCTAssertTrue(older.stampShowsAppName)
        XCTAssertFalse(older.diagnosticLogEnabled)
        XCTAssertEqual(StampLook(settings: older, picture: nil), StampLook())
        var changed = fresh
        changed.signatureReason = "custom:Verificat"
        changed.stampPicture = "none"
        changed.stampShowsAppName = false
        changed.diagnosticLogEnabled = true
        let again = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(changed))
        XCTAssertEqual(again, changed)
    }

    func testTheLookIsReadFromSettingsAndAMissingPictureFileFallsBackToTheCoatOfArms() {
        var settings = AppSettings()
        settings.signatureReason = "endorsed"
        settings.stampPicture = "svg"
        settings.stampShowsAppName = false
        let kept = StampLook(settings: settings, picture: Fixtures.svg)
        XCTAssertEqual(kept.reason, .endorsed)
        XCTAssertEqual(kept.emblem, .svg(Fixtures.svg))
        XCTAssertFalse(kept.showsAppName)
        XCTAssertEqual(StampLook(settings: settings, picture: nil).emblem, .coatOfArms)
        settings.stampPicture = "none"
        XCTAssertEqual(StampLook(settings: settings, picture: Fixtures.svg).emblem, PDFStampEmblem.none)
        settings.signatureReason = "custom:Pentru conformitate"
        XCTAssertEqual(StampLook(settings: settings, picture: nil).reason, .custom("Pentru conformitate"))
        settings.signatureReason = "something else"
        XCTAssertEqual(StampLook(settings: settings, picture: nil).reason, .standard)
    }

    func testANewStampStartsFromTheLastChoicesAndASavedOneLeavesItsOwn() {
        var look = StampLook()
        look.reason = .approved
        look.emblem = .none
        look.showsAppName = false
        var placement = PDFStampPlacement()
        look.apply(to: &placement)
        XCTAssertEqual(placement.reason, .approved)
        XCTAssertEqual(placement.emblem, PDFStampEmblem.none)
        XCTAssertFalse(placement.showsAppName)

        let saved = PDFStampPlacement(reason: .custom("Verificat"), emblem: .svg(Fixtures.svg), showsAppName: true)
        let next = look.remembering(saved)
        XCTAssertEqual(next.reason, .custom("Verificat"))
        XCTAssertEqual(next.emblem, .svg(Fixtures.svg))
        XCTAssertTrue(next.showsAppName)
        // A stamp for a website's request names no reason: the last one stays.
        XCTAssertEqual(look.remembering(PDFStampPlacement()).reason, .approved)

        var settings = AppSettings()
        next.write(to: &settings)
        XCTAssertEqual(settings.signatureReason, "custom:Verificat")
        XCTAssertEqual(settings.stampPicture, "svg")
        XCTAssertTrue(settings.stampShowsAppName)
        XCTAssertEqual(StampLook(settings: settings, picture: Fixtures.svg), next)
    }

    func testThePreviewNeverStartsFromTheRealAppsStampOrLog() {
        var real = AppSettings()
        real.signatureReason = "custom:Numele meu"
        real.stampPicture = "svg"
        real.stampShowsAppName = false
        real.diagnosticLogEnabled = true
        let preview = MemorySettingsStore(real).load()
        XCTAssertEqual(preview.signatureReason, "standard")
        XCTAssertEqual(preview.stampPicture, "coat-of-arms")
        XCTAssertTrue(preview.stampShowsAppName)
        XCTAssertFalse(preview.diagnosticLogEnabled)
    }

    // MARK: - The picture

    func testAPictureIsAcceptedOnlyAsASmallSVGTheStampCanDraw() throws {
        let good = folder.appendingPathComponent("logo.svg")
        try Fixtures.svg.write(to: good)
        XCTAssertEqual(StampPicture.usable(at: good), Fixtures.svg)
        let text = folder.appendingPathComponent("text.svg")
        try Data("<svg><text>x</text></svg>".utf8).write(to: text)
        XCTAssertNil(StampPicture.usable(at: text), "text needs a font the stamp does not carry")
        let notSVG = folder.appendingPathComponent("photo.svg")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]).write(to: notSVG)
        XCTAssertNil(StampPicture.usable(at: notSVG))
        // One byte over 512 KiB: refused by its size, whatever it holds.
        let large = folder.appendingPathComponent("large.svg")
        let head = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 20'><rect width='10' height='20'/>".utf8)
        let tail = Data("</svg>".utf8)
        let padding = Data(repeating: 0x20, count: StampPicture.sizeLimit + 1 - head.count - tail.count)
        try (head + padding + tail).write(to: large)
        XCTAssertNil(StampPicture.usable(at: large))
        XCTAssertNil(StampPicture.usable(at: folder.appendingPathComponent("missing.svg")))
    }

    func testPNGIsStrippedAndSavedWithoutLosingTheSoftMask() throws {
        // Two RGBA pixels with a tEXt comment that must not reach preferences.
        let raw = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEnRFWHRDb21tZW50AFRlc3QgaW1hZ2WXH6gLAAAADklEQVR4nGP4z8AAQvUAD3kDfRVnCwAAAAAASUVORK5CYII="))
        let input = folder.appendingPathComponent("mark.png")
        try raw.write(to: input)
        let picture = try XCTUnwrap(StampPicture.usable(at: input))
        XCTAssertNil(picture.range(of: Data("Test image".utf8)))
        let store = FileStampPictureStore(url: folder.appendingPathComponent("kept/stamp-picture.svg"))
        store.save(Fixtures.svg)
        store.save(picture)
        var settings = AppSettings()
        StampLook().remembering(PDFStampPlacement(emblem: .raster(picture))).write(to: &settings)
        XCTAssertEqual(settings.stampPicture, "raster")
        let restored = StampLook(settings: settings, picture: store.load())
        XCTAssertEqual(restored.emblem, .raster(picture))
        let preview = try PDFStampPlacement(emblem: restored.emblem).preview(holder: "Ana")
        let text = String(decoding: preview, as: UTF8.self)
        XCTAssertTrue(text.contains("/SMask"))
        XCTAssertTrue(text.contains("/Width 2 /Height 1"))
        store.save(Fixtures.svg)
        XCTAssertEqual(store.load(), Fixtures.svg)
        var corrupted = raw
        corrupted[20] ^= 1
        XCTAssertNil(StampPicture.usable(corrupted))
    }

    func testThePictureFileIsKeptBesideTheAppsDataAndAnOversizedOneIsNotRead() throws {
        let store = FileStampPictureStore(url: folder.appendingPathComponent("kept/stamp-picture.svg"))
        XCTAssertNil(store.load())
        store.save(Fixtures.svg)
        XCTAssertEqual(store.load(), Fixtures.svg)
        try Data(repeating: 0x20, count: StampPicture.sizeLimit + 1).write(to: store.url)
        XCTAssertNil(store.load())
        XCTAssertTrue(Store.stampPictureURL.path.hasSuffix("moldsign/stamp-picture.svg"))
        XCTAssertTrue(Store.stampPictureURL.path.hasPrefix(TestEnvironment.root.path), "tests never touch the real app's data")
    }

    // MARK: - Pages

    func testAStampIsReadAsOnePageAllPagesOrAList() {
        let one = StampPageChoice(placement: PDFStampPlacement(page: 2), pageCount: 7)
        XCTAssertEqual(one.scope, .onePage)
        XCTAssertTrue(one.isValid)
        XCTAssertTrue(one.shows(2, primary: 2))
        XCTAssertFalse(one.shows(0, primary: 2))

        let all = StampPageChoice(placement: PDFStampPlacement(page: 2, allPages: true), pageCount: 7)
        XCTAssertEqual(all.scope, .allPages)
        XCTAssertTrue((0..<7).allSatisfy { all.shows($0, primary: 2) })

        let listed = StampPageChoice(placement: PDFStampPlacement(page: 2, otherPages: [0, 4, 5, 6]), pageCount: 7)
        XCTAssertEqual(listed.scope, .chosenPages)
        XCTAssertEqual(listed.text, "1, 3, 5-7")
        XCTAssertEqual(listed.chosenPages, [0, 2, 4, 5, 6])
        XCTAssertTrue(listed.shows(4, primary: 2))
        XCTAssertFalse(listed.shows(1, primary: 2))
    }

    func testChoosingPagesStartsFromTheCurrentPageAndTouchingAPageAddsIt() {
        var choice = StampPageChoice(placement: PDFStampPlacement(page: 3), pageCount: 7)
        choice.select(.chosenPages, primary: 3)
        XCTAssertEqual(choice.text, "4")
        choice.focus(5)
        XCTAssertEqual(choice.text, "4, 6")
        choice.focus(4)
        XCTAssertEqual(choice.text, "4-6")
        choice.focus(4)
        XCTAssertEqual(choice.text, "4-6", "a page already in the list is not added again")
        // A list the person is still typing is left alone.
        choice.text = "4-"
        XCTAssertFalse(choice.isValid)
        choice.focus(0)
        XCTAssertEqual(choice.text, "4-")
        // Another scope keeps the text; coming back to the list keeps a readable one.
        choice.text = "1, 3"
        choice.select(.allPages, primary: 0)
        XCTAssertTrue(choice.isValid)
        choice.focus(6)
        XCTAssertEqual(choice.text, "1, 3", "the list changes only while it is the choice")
        choice.select(.chosenPages, primary: 6)
        XCTAssertEqual(choice.text, "1, 3")
    }

    func testAListMustNameThisDocumentsPages() {
        var choice = StampPageChoice(placement: PDFStampPlacement(), pageCount: 3)
        choice.select(.chosenPages, primary: 0)
        for text in ["", "0", "4", "1-5", "3-1", "a", "1,,x", "1 2"] {
            choice.text = text
            XCTAssertFalse(choice.isValid, text)
            XCTAssertFalse(choice.shows(0, primary: 0), text)
        }
        for (text, pages) in [("1", [0]), (" 2 , 3 ", [1, 2]), ("1-3", [0, 1, 2]), ("3;1", [0, 2]), ("2–3", [1, 2])] {
            choice.text = text
            XCTAssertEqual(choice.chosenPages, pages, text)
            XCTAssertTrue(choice.isValid, text)
        }
    }

    func testTheSavedPlacementCarriesTheChoice() {
        var placement = PDFStampPlacement(page: 4, otherPages: [1])
        var choice = StampPageChoice(placement: placement, pageCount: 7)
        choice.text = "1, 3, 5-7"
        var saved = choice.applied(to: placement)
        XCTAssertFalse(saved.allPages)
        XCTAssertEqual(saved.page, 4, "the page being worked on keeps the signature field")
        XCTAssertEqual(saved.otherPages, [0, 2, 5, 6])
        XCTAssertEqual(saved.stampedPages(pageCount: 7), [4, 0, 2, 5, 6])
        // The field's page left the list: the first listed page takes it.
        choice.text = "2, 3"
        saved = choice.applied(to: placement)
        XCTAssertEqual(saved.page, 1)
        XCTAssertEqual(saved.otherPages, [2])

        choice.select(.allPages, primary: 4)
        saved = choice.applied(to: placement)
        XCTAssertTrue(saved.allPages)
        XCTAssertEqual(saved.otherPages, [])
        XCTAssertEqual(saved.page, 4)

        choice.select(.onePage, primary: 4)
        placement.allPages = true
        saved = choice.applied(to: placement)
        XCTAssertFalse(saved.allPages)
        XCTAssertEqual(saved.otherPages, [])
        XCTAssertEqual(saved.stampedPages(pageCount: 7), [4])
    }

    func testAStampCopiedToAnotherDocumentKeepsOnlyThePagesThatDocumentHas() {
        let listed = PDFStampPlacement(page: 4, otherPages: [0, 2, 6], reason: .approved)
        // Enough pages: unchanged.
        XCTAssertEqual(StampPageChoice.fitted(listed, pageCount: 7), listed)
        // Five pages: page 7 is left out, the field stays on page 5.
        var fitted = StampPageChoice.fitted(listed, pageCount: 5)
        XCTAssertEqual(fitted.page, 4)
        XCTAssertEqual(fitted.otherPages, [0, 2])
        XCTAssertEqual(fitted.reason, .approved, "only the pages change")
        // Three pages: the field's page is gone, the first page that is left takes it.
        fitted = StampPageChoice.fitted(listed, pageCount: 3)
        XCTAssertEqual(fitted.page, 0)
        XCTAssertEqual(fitted.otherPages, [2])
        // None of the pages exists: the document's last page.
        fitted = StampPageChoice.fitted(PDFStampPlacement(page: 4, otherPages: [6]), pageCount: 2)
        XCTAssertEqual(fitted.page, 1)
        XCTAssertEqual(fitted.otherPages, [])
        fitted = StampPageChoice.fitted(PDFStampPlacement(page: 3), pageCount: 1)
        XCTAssertEqual(fitted.stampedPages(pageCount: 1), [0])
        // All pages fits any document; the field keeps to a page that exists.
        fitted = StampPageChoice.fitted(PDFStampPlacement(page: 5, allPages: true), pageCount: 2)
        XCTAssertTrue(fitted.allPages)
        XCTAssertEqual(fitted.page, 1)
        XCTAssertEqual(fitted.stampedPages(pageCount: 2), [1, 0])
        // A document whose pages cannot be counted is left to the signing code.
        XCTAssertEqual(StampPageChoice.fitted(listed, pageCount: 0), listed)
    }

    func testAQueueWideStampIsFittedToEachFileAndNotBoundToTheFirstOnesBytes() throws {
        var stamp = PDFStampPlacement(page: 4, otherPages: [0, 2, 6])
        stamp.documentSHA256 = "0011"
        let three = try Fixtures.pdf(pages: 3, in: folder, name: "three.pdf")
        var fitted = StampPageChoice.fitted(stamp, toDocumentAt: three)
        XCTAssertNil(fitted.documentSHA256)
        XCTAssertEqual(fitted.stampedPages(pageCount: 3), [0, 2])
        let seven = try Fixtures.pdf(pages: 7, in: folder, name: "seven.pdf")
        fitted = StampPageChoice.fitted(stamp, toDocumentAt: seven)
        XCTAssertEqual(fitted.stampedPages(pageCount: 7), [4, 0, 2, 6])
        // Not a PDF, or gone: the stamp is kept and the signing code reports the file.
        let text = try Fixtures.file(in: folder, name: "note.pdf")
        fitted = StampPageChoice.fitted(stamp, toDocumentAt: text)
        XCTAssertNil(fitted.documentSHA256)
        XCTAssertEqual(fitted.otherPages, [0, 2, 6])
        XCTAssertEqual(StampPageChoice.fitted(stamp, toDocumentAt: folder.appendingPathComponent("gone.pdf")).page, 4)
    }

    func testTheSignListSaysWhichPagesAreStamped() {
        XCTAssertEqual(StampPageChoice.summary(nil), L10n.text(.file_stamp_off))
        XCTAssertEqual(StampPageChoice.summary(PDFStampPlacement(page: 2)), "\(L10n.text(.file_stamp_page)) 3")
        XCTAssertEqual(StampPageChoice.summary(PDFStampPlacement(allPages: true)), L10n.text(.file_stamp_all))
        XCTAssertEqual(StampPageChoice.summary(PDFStampPlacement(page: 2, otherPages: [0, 4, 5, 6])), "Stamp: pages 1, 3, 5-7")
        XCTAssertEqual(localized(.stamp_pages_invalid, "7"), "Write the pages like 1, 3, 5-7. The document has 7 pages.")
    }

    // MARK: - A place of its own on each page

    /// Where a new stamp stands, and the two places the tests move it to.
    private let start = PDFStampPlacement().place
    private let topLeft = PDFStampRect(x: 0, y: 0, width: 0.40, height: 0.113)
    private let bottomRight = PDFStampRect(x: 0.60, y: 0.887, width: 0.40, height: 0.113)

    private func assertPlace(_ place: PDFStampRect, _ expected: PDFStampRect, _ message: String = "",
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(place.x, expected.x, accuracy: 1e-9, "x " + message, file: file, line: line)
        XCTAssertEqual(place.y, expected.y, accuracy: 1e-9, "y " + message, file: file, line: line)
        XCTAssertEqual(place.width, expected.width, accuracy: 1e-9, "width " + message, file: file, line: line)
        XCTAssertEqual(place.height, expected.height, accuracy: 1e-9, "height " + message, file: file, line: line)
    }

    /// The editor on a three-page document with pages 1 and 3 chosen, the switch off, the stamp put at the
    /// top left of page 1 and then at the bottom right of page 3.
    private func twoPlaces() -> StampEditing {
        var editing = StampEditing(placement: PDFStampPlacement(), pageCount: 3)
        editing.select(.chosenPages)
        editing.pages.text = "1, 3"
        editing.setSamePlace(false)
        editing.press(page: 0, u: 0.01, v: 0.01, reachU: 0.03, reachV: 0.03)
        editing.press(page: 2, u: 0.99, v: 0.99, reachU: 0.03, reachV: 0.03)
        return editing
    }

    func testMixedPagesUseTheDisplayedRectangleForDraggingAndKeyboardResize() {
        var editing = StampEditing(placement: PDFStampPlacement(allPages: true, x: 0.1, y: 0.2), pageCount: 2)
        editing.displayedSizes = [0: (600, 800), 1: (800, 600)]
        XCTAssertEqual(editing.place(on: 0).height * 800, 96, accuracy: 1e-9)
        XCTAssertEqual(editing.place(on: 1).height * 600, 128, accuracy: 1e-9)
        XCTAssertTrue(editing.resize(page: 1, by: -0.1))
        let first = editing.place(on: 0)
        XCTAssertEqual(first.height * 800, 72, accuracy: 1e-9)
        editing.setSamePlace(false)
        // Bottom-right of the landscape stamp. A vertical drag grows it by 32 points in height.
        editing.press(page: 1, u: 0.4, v: 0.36, reachU: 0.01, reachV: 0.01)
        editing.drag(page: 1, du: 0, dv: 32.0 / 600)
        let saved = editing.saved
        XCTAssertTrue(saved.preservesArtworkAspectRatio)
        XCTAssertNil(saved.pagePlaces[0])
        assertPlace(saved.place(on: 0, displayedSize: (600, 800)), first)
        let second = saved.place(on: 1, displayedSize: (800, 600))
        assertPlace(second, PDFStampRect(x: 0.1, y: 0.2, width: 0.4, height: 128.0 / 600))
    }

    func testOnePlaceForEveryPageIsTheStartAndEveryGestureMovesAllPages() {
        var editing = StampEditing(placement: PDFStampPlacement(), pageCount: 3)
        XCTAssertTrue(editing.samePlace)
        XCTAssertFalse(editing.offersOwnPlaces, "one page: nothing to tell apart")
        editing.select(.allPages)
        XCTAssertTrue(editing.offersOwnPlaces)
        XCTAssertTrue(editing.samePlace, "on at first")
        XCTAssertFalse(editing.showsOwnPlaces)

        // A press beside the stamp brings it there; a drag moves it; "+" makes it wider. On every page.
        editing.press(page: 1, u: 0.5, v: 0.5, reachU: 0.03, reachV: 0.03)
        assertPlace(editing.place(on: 1), PDFStampRect(x: 0.3, y: 0.4435, width: 0.40, height: 0.113))
        editing.drag(page: 1, du: 0.1, dv: -0.1)
        XCTAssertTrue(editing.resize(page: 2, by: 0.02), "any preview resizes the one stamp")
        let moved = PDFStampRect(x: 0.4, y: 0.3435, width: 0.42, height: 0.113 * 0.42 / 0.40)
        for page in 0..<3 { assertPlace(editing.place(on: page), moved, "page \(page + 1)") }
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        XCTAssertEqual(editing.placement.page, 1, "the page that was pressed carries the signature")

        let saved = editing.saved
        XCTAssertTrue(saved.allPages)
        XCTAssertEqual(saved.pagePlaces, [:])
        assertPlace(saved.place, moved)
        // One page on a one-page document, or all pages of it: no switch.
        var single = StampEditing(placement: PDFStampPlacement(), pageCount: 1)
        single.select(.allPages)
        XCTAssertFalse(single.offersOwnPlaces)
    }

    func testWithTheSwitchOffMovingOnePageLeavesTheOtherAndPageTwoHasNoStamp() {
        var editing = StampEditing(placement: PDFStampPlacement(), pageCount: 3)
        editing.select(.chosenPages)
        editing.pages.text = "1, 3"
        XCTAssertTrue(editing.offersOwnPlaces)
        editing.setSamePlace(false)
        XCTAssertTrue(editing.showsOwnPlaces)
        XCTAssertEqual(editing.placement.pagePlaces, [:], "switching off moves nothing")

        // Top left on page 1: page 3 stays where a new stamp stands.
        editing.press(page: 0, u: 0.01, v: 0.01, reachU: 0.03, reachV: 0.03)
        assertPlace(editing.place(on: 0), topLeft)
        assertPlace(editing.place(on: 2), start, "page 3 was never moved")
        // Bottom right on page 3: page 1 stays at the top left.
        editing.press(page: 2, u: 0.99, v: 0.99, reachU: 0.03, reachV: 0.03)
        assertPlace(editing.place(on: 2), bottomRight)
        assertPlace(editing.place(on: 0), topLeft, "moving page 3 leaves page 1")
        editing.drag(page: 2, du: -0.1, dv: -0.1)
        let dragged = PDFStampRect(x: 0.50, y: 0.787, width: 0.40, height: 0.113)
        assertPlace(editing.place(on: 2), dragged)
        assertPlace(editing.place(on: 0), topLeft)
        assertPlace(editing.placement.place, start, "the shared place is not what was moved")
        XCTAssertFalse(editing.shows(1), "page 2 shows no stamp")
        XCTAssertFalse(editing.resize(page: 1, by: 0.02), "and has none to resize")

        // Back to page 1 and to page 3 again: a press on a stamp's body moves nothing, both keep their place.
        editing.press(page: 0, u: 0.2, v: 0.05, reachU: 0.03, reachV: 0.03)
        XCTAssertEqual(editing.placement.page, 0)
        editing.press(page: 2, u: 0.7, v: 0.84, reachU: 0.03, reachV: 0.03)
        assertPlace(editing.place(on: 0), topLeft)
        assertPlace(editing.place(on: 2), dragged)
        // A drag belongs to the page it began on.
        editing.drag(page: 0, du: 0.3, dv: 0.3)
        assertPlace(editing.place(on: 0), topLeft)

        // A corner of page 3's stamp, pulled inwards: that stamp alone gets smaller, its far corner stays.
        editing.press(page: 2, u: 0.51, v: 0.79, reachU: 0.03, reachV: 0.03)
        editing.drag(page: 2, du: 0.05, dv: 0)
        let smaller = editing.place(on: 2)
        XCTAssertEqual(smaller.width, 0.35, accuracy: 1e-9)
        XCTAssertEqual(smaller.x + smaller.width, 0.90, accuracy: 1e-9)
        XCTAssertEqual(smaller.y + smaller.height, 0.90, accuracy: 1e-9)
        assertPlace(editing.place(on: 0), topLeft)
        // "+" on page 1's preview: page 1 alone, and page 1 is the page worked on.
        XCTAssertTrue(editing.resize(page: 0, by: 0.02))
        XCTAssertEqual(editing.place(on: 0).width, 0.42, accuracy: 1e-9)
        XCTAssertEqual(editing.place(on: 2).width, 0.35, accuracy: 1e-9)
        XCTAssertEqual(editing.placement.page, 0)

        let saved = editing.saved
        XCTAssertFalse(saved.allPages)
        XCTAssertEqual(saved.stampedPages(pageCount: 3).sorted(), [0, 2])
        XCTAssertEqual(saved.pagePlaces.keys.sorted(), [0, 2])
        XCTAssertEqual(saved.place(on: 0), editing.place(on: 0))
        XCTAssertEqual(saved.place(on: 2), smaller)
        assertPlace(saved.place, start)
    }

    func testTheSwitchOnAgainGivesEveryPageThePlaceOfThePageWorkedOn() {
        var editing = twoPlaces()
        XCTAssertEqual(editing.pageWorkedOn, 2)
        editing.setSamePlace(true)
        XCTAssertTrue(editing.samePlace)
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        assertPlace(editing.place(on: 0), bottomRight, "page 1 takes page 3's place")
        assertPlace(editing.place(on: 2), bottomRight)
        editing.setSamePlace(true)
        assertPlace(editing.placement.place, bottomRight, "said twice changes nothing")
        // Off again: nothing moves until a page is worked on.
        editing.setSamePlace(false)
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        assertPlace(editing.place(on: 0), bottomRight)

        // The page worked on left the list: the first page of the list gives its place.
        editing = twoPlaces()
        editing.press(page: 0, u: 0.2, v: 0.05, reachU: 0.03, reachV: 0.03)
        editing.pages.text = "2, 3"
        XCTAssertEqual(editing.placement.page, 0)
        XCTAssertEqual(editing.pageWorkedOn, 1)
        // What the editor says under the switch before it is turned on: the page that gives its place.
        XCTAssertEqual(localized(.stamp_same_place_source, String(editing.pageWorkedOn + 1)),
                       "Turn this on to use the place the stamp has on page 2.")
        editing.setSamePlace(true)
        assertPlace(editing.placement.place, start, "page 2 was never moved")
        XCTAssertEqual(editing.placement.pagePlaces, [:])
    }

    func testASavedStampWithPlacesOpensWithTheSwitchOffAndKeepsThem() {
        let saved = twoPlaces().saved
        XCTAssertEqual(saved.pagePlaces.keys.sorted(), [0, 2])
        var again = StampEditing(placement: saved, pageCount: 3)
        XCTAssertFalse(again.samePlace)
        XCTAssertTrue(again.showsOwnPlaces)
        XCTAssertEqual(again.pages.text, "1, 3")
        assertPlace(again.place(on: 0), topLeft)
        assertPlace(again.place(on: 2), bottomRight)
        XCTAssertEqual(again.saved, saved, "saved again without a change: the same stamp")
        again.press(page: 0, u: 0.2, v: 0.05, reachU: 0.03, reachV: 0.03)
        again.drag(page: 0, du: 0.1, dv: 0.1)
        assertPlace(again.place(on: 0), PDFStampRect(x: 0.1, y: 0.1, width: 0.40, height: 0.113))
        assertPlace(again.place(on: 2), bottomRight)

        // Without places: the switch is on. Places kept for a stamp on one page: one place, that page's.
        XCTAssertTrue(StampEditing(placement: PDFStampPlacement(page: 1, allPages: true), pageCount: 3).samePlace)
        let odd = PDFStampPlacement(page: 1, pagePlaces: [1: topLeft, 2: bottomRight])
        let one = StampEditing(placement: odd, pageCount: 3)
        XCTAssertTrue(one.samePlace)
        XCTAssertEqual(one.placement.pagePlaces, [:])
        assertPlace(one.placement.place, topLeft)

        // A list naming a page the document does not have cannot be saved. Its places wait until it is put right.
        var stale = StampEditing(placement: PDFStampPlacement(page: 0, otherPages: [2, 8], pagePlaces: [0: topLeft, 2: bottomRight]),
                                 pageCount: 3)
        XCTAssertFalse(stale.pages.isValid)
        XCTAssertFalse(stale.offersOwnPlaces)
        XCTAssertFalse(stale.samePlace)
        stale.pages.text = "1, 3"
        XCTAssertTrue(stale.showsOwnPlaces)
        assertPlace(stale.place(on: 0), topLeft)
        assertPlace(stale.place(on: 2), bottomRight)
        XCTAssertEqual(stale.saved.pagePlaces.keys.sorted(), [0, 2])
    }

    func testAListKeepsThePlacesWhileItIsTypedAndOnePageHasOnePlace() {
        var editing = twoPlaces()
        // The list is being changed: one page for a moment, then two again. Nothing is lost meanwhile.
        editing.pages.text = "3"
        XCTAssertFalse(editing.offersOwnPlaces)
        XCTAssertFalse(editing.showsOwnPlaces)
        assertPlace(editing.place(on: 2), bottomRight)
        var saved = editing.saved
        XCTAssertEqual(saved.stampedPages(pageCount: 3), [2])
        XCTAssertEqual(saved.pagePlaces, [:], "a stamp on one page has one place")
        assertPlace(saved.place, bottomRight)
        editing.pages.text = "1, 3"
        XCTAssertTrue(editing.showsOwnPlaces)
        assertPlace(editing.place(on: 0), topLeft)

        // A page that is not chosen loses its place when the stamp is saved.
        editing.pages.text = "2, 3"
        saved = editing.saved
        XCTAssertEqual(saved.pagePlaces.keys.sorted(), [2])
        assertPlace(saved.place(on: 1), start)

        // "Selected page" says it outright: one place, the one of the page worked on. Pages chosen again
        // afterwards share it, with the switch on.
        editing = twoPlaces()
        editing.select(.onePage)
        XCTAssertTrue(editing.samePlace)
        XCTAssertEqual(editing.placement.pagePlaces, [:])
        assertPlace(editing.placement.place, bottomRight)
        XCTAssertEqual(editing.saved.stampedPages(pageCount: 3), [2])
        editing.select(.allPages)
        XCTAssertTrue(editing.samePlace)
        XCTAssertTrue(editing.offersOwnPlaces)
        for page in 0..<3 { assertPlace(editing.place(on: page), bottomRight) }
    }

    func testAllPagesKeepThePlacesOfThePagesThatWereMoved() {
        var editing = StampEditing(placement: PDFStampPlacement(), pageCount: 3)
        editing.select(.allPages)
        editing.setSamePlace(false)
        editing.press(page: 1, u: 0.01, v: 0.01, reachU: 0.03, reachV: 0.03)
        let saved = editing.saved
        XCTAssertTrue(saved.allPages)
        XCTAssertEqual(saved.pagePlaces, [1: topLeft])
        assertPlace(saved.place(on: 0), start)
        assertPlace(saved.place(on: 2), start)
        XCTAssertEqual(saved.page, 1)
    }

    func testAStampCopiedToAShorterDocumentKeepsThePlacesOfThePagesItHas() throws {
        let middle = PDFStampRect(x: 0.3, y: 0.4, width: 0.40, height: 0.113)
        var stamp = PDFStampPlacement(page: 2, otherPages: [0, 4], pagePlaces: [0: topLeft, 2: bottomRight, 4: middle])
        stamp.documentSHA256 = "0011"
        // Three pages: page 5 and its place are left out, pages 1 and 3 stand where they stood.
        var fitted = StampPageChoice.fitted(stamp, pageCount: 3)
        XCTAssertEqual(fitted.stampedPages(pageCount: 3), [2, 0])
        XCTAssertEqual(fitted.pagePlaces, [0: topLeft, 2: bottomRight])
        XCTAssertEqual(fitted.place, stamp.place)
        XCTAssertNil(fitted.documentSHA256)
        // Two pages: page 1 alone is left, with one place, its own.
        fitted = StampPageChoice.fitted(stamp, pageCount: 2)
        XCTAssertEqual(fitted.stampedPages(pageCount: 2), [0])
        XCTAssertEqual(fitted.pagePlaces, [:])
        XCTAssertEqual(fitted.place, topLeft)
        // None of the pages exists: the last page, where the stamp stood on the page it was made on.
        let late = PDFStampPlacement(page: 2, otherPages: [4], pagePlaces: [2: bottomRight, 4: middle])
        fitted = StampPageChoice.fitted(late, pageCount: 1)
        XCTAssertEqual(fitted.stampedPages(pageCount: 1), [0])
        XCTAssertEqual(fitted.pagePlaces, [:])
        XCTAssertEqual(fitted.place, bottomRight)
        // All pages: the places of the pages the shorter document does not have are not used.
        var everywhere = stamp
        everywhere.allPages = true
        everywhere.otherPages = []
        fitted = StampPageChoice.fitted(everywhere, pageCount: 3)
        XCTAssertTrue(fitted.allPages)
        XCTAssertEqual(fitted.pagePlaces, [0: topLeft, 2: bottomRight])
        // The same through the file, as "Apply to all queued PDFs" does it.
        let three = try Fixtures.pdf(pages: 3, in: folder, name: "three.pdf")
        fitted = StampPageChoice.fitted(stamp, toDocumentAt: three)
        XCTAssertNil(fitted.documentSHA256)
        XCTAssertEqual(fitted.stampedPages(pageCount: 3), [2, 0])
        XCTAssertEqual(fitted.pagePlaces, [0: topLeft, 2: bottomRight])
        let seven = try Fixtures.pdf(pages: 7, in: folder, name: "seven.pdf")
        XCTAssertEqual(StampPageChoice.fitted(stamp, toDocumentAt: seven).pagePlaces, stamp.pagePlaces)
    }

    // MARK: - A PDF that cannot be signed

    func testPDFFailuresAreSaidInTheAppsLanguageWithWhatToDo() {
        let cases: [(String, L10n.Key, L10n.Key)] = [
            (PDFSigningFailure.encrypted, .error_pdf_encrypted, .error_pdf_encrypted_recovery),
            (PDFSigningFailure.damaged, .error_pdf_damaged, .error_pdf_damaged_recovery),
            (PDFSigningFailure.emblem, .error_stamp_picture, .error_stamp_picture_recovery),
        ]
        for language in ["ro", "en", "ru"] {
            L10n.language = language
            for (failure, message, recovery) in cases {
                let error = CardError.signFailed(failure)
                let text = UserFacingError.describe(error)
                XCTAssertEqual(text.message, L10n.text(message))
                XCTAssertEqual(text.recovery, L10n.text(recovery))
                XCTAssertNotEqual(text.message, failure, "never the core's English sentence")
                XCTAssertTrue(UserFacingError.isDocumentFailure(error))
                XCTAssertEqual(UserFacingError.documentLine(error, describe: UserFacingError.describe),
                               L10n.text(message) + ". " + L10n.text(recovery))
            }
            let other = CardError.signFailed("The signature stamp must fit inside the page")
            XCTAssertEqual(UserFacingError.describe(other).message, L10n.text(.error_sign_failed))
            XCTAssertEqual(UserFacingError.describe(other).recovery, L10n.text(.ui_try_again))
            XCTAssertFalse(UserFacingError.isDocumentFailure(other))
            XCTAssertEqual(UserFacingError.documentLine(other, describe: UserFacingError.describe), L10n.text(.error_sign_failed))
            // The phone's wording keeps these too: the document is built on this computer.
            XCTAssertEqual(UserFacingError.describePhone(CardError.signFailed(PDFSigningFailure.encrypted)).message,
                           L10n.text(.error_pdf_encrypted))
        }
        L10n.language = "en"
        XCTAssertEqual(UserFacingError.describe(CardError.signFailed(PDFSigningFailure.encrypted)).message,
                       "The PDF is protected with a password or restrictions")
        XCTAssertEqual(UserFacingError.describe(CardError.signFailed("TSA down")).message,
                       L10n.text(.ui_the_timestamp_service_is_not_responding))
        XCTAssertFalse(UserFacingError.isDocumentFailure(CardError.wrongPIN(remaining: 2)))
        XCTAssertEqual(UserFacingError.documentLine(CardError.wrongPIN(remaining: 2), describe: UserFacingError.describe),
                       L10n.text(.ui_incorrect_pin))
    }

    // MARK: - Diagnostics labels

    func testThePlatformIsACodeTheLogAccepts() {
        let fedora = "NAME=\"Fedora Linux\"\nVERSION=\"44 (Workstation Edition)\"\nID=fedora\nVERSION_ID=44\n"
        XCTAssertEqual(AppDiagnostics.platform(kernel: "6.17.4", osRelease: fedora, sandboxed: false), "Linux-6.17.4+fedora-44")
        XCTAssertEqual(AppDiagnostics.platform(kernel: "6.17.4", osRelease: fedora, sandboxed: true), "Linux-6.17.4+fedora-44+flatpak")
        let ubuntu = "ID=ubuntu\nVERSION_ID=\"24.04\"\nPRETTY_NAME=\"Ubuntu 24.04.2 LTS\"\n"
        XCTAssertEqual(AppDiagnostics.platform(kernel: "6.8.0", osRelease: ubuntu, sandboxed: false), "Linux-6.8.0+ubuntu-24.04")
        XCTAssertEqual(AppDiagnostics.platform(kernel: "6.8.0", osRelease: "ID=arch\n", sandboxed: false), "Linux-6.8.0+arch")
        XCTAssertEqual(AppDiagnostics.platform(kernel: "6.8.0", osRelease: nil, sandboxed: false), "Linux-6.8.0")
        // Whatever a release file holds, the result stays a code: no spaces, no text of its own.
        let odd = "ID=\"my distro; rm -rf\"\nVERSION_ID=\"1 beta (ion@example.md)\"\n"
        let code = AppDiagnostics.platform(kernel: "6.8.0 #1 SMP", osRelease: odd, sandboxed: true)
        XCTAssertEqual(DiagnosticLog.clean(code), code)
        XCTAssertFalse(code.contains(" "))
        XCTAssertFalse(code.contains("@"))
        let long = AppDiagnostics.platform(kernel: String(repeating: "9", count: 80),
                                           osRelease: "ID=" + String(repeating: "a", count: 80) + "\nVERSION_ID=" + String(repeating: "1", count: 80),
                                           sandboxed: true)
        XCTAssertLessThanOrEqual(long.utf8.count, 64)
        XCTAssertEqual(DiagnosticLog.clean(long), long)
        // This computer's own.
        XCTAssertEqual(DiagnosticLog.clean(AppDiagnostics.platform), AppDiagnostics.platform)
        XCTAssertTrue(AppDiagnostics.platform.hasPrefix("Linux-"))
        XCTAssertTrue(AppDiagnostics.appLine.hasPrefix("app eSemnBun "))
        XCTAssertEqual(AppDiagnostics.appLine.split(separator: " ").count, 4, "app, name, version, platform")
        XCTAssertTrue(Store.diagnosticLogURL.path.hasPrefix(TestEnvironment.root.path), "tests never write the real app's log")
    }
}
