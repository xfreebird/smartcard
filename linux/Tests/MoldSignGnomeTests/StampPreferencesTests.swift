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
