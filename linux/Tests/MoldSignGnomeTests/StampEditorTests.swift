import CAdwaita
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// The visible-signature editor: Poppler preview, drag/resize, keyboard resize, pages, reason, picture and answers.
final class StampEditorTests: GnomeTestCase {
    private var parent: UnsafeMutablePointer<GtkWindow>!
    private var folder: URL!

    override func setUpWithError() throws {
        try GTKTest.require()
        L10n.language = "ro"
        parent = GTKTest.window()
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        while let chooser = GTKTest.fileChooser() { gtk_window_destroy(chooser.cast()); GTKTest.pump() }
        while let editor = GTKTest.toplevel(titled: L10n.text(.stamp_title)) { gtk_window_destroy(editor); GTKTest.pump() }
        GTKTest.close(parent)
        L10n.language = nil
    }

    private func editor() throws -> Widget { try XCTUnwrap(GTKTest.toplevel(titled: L10n.text(.stamp_title))).widget }

    private func row(_ window: Widget, _ key: L10n.Key, file: StaticString = #filePath, line: UInt = #line) throws -> Widget {
        try XCTUnwrap(GTKTest.row(window, titled: L10n.text(key), file: file, line: line), file: file, line: line)
    }

    private func shown(_ widget: Widget) -> Bool { gtk_widget_get_visible(widget) != 0 }

    func testBatchReviewUsesOneWindowAndRetainsPerDocumentEditsUntilApproval() throws {
        let url = try Fixtures.pdf(pages: 2, in: folder)
        var first = SignItem(url: url)
        first.previewPDF = try Data(contentsOf: url)
        first.startsWithStamp = false
        var second = SignItem(url: folder.appendingPathComponent("second.pdf"))
        second.previewPDF = first.previewPDF
        second.stamp = PDFStampPlacement(page: 1)
        try FileManager.default.removeItem(at: url)
        var answers: [[PDFStampPlacement?]] = []
        let cancel = presentStampReview(parent: parent, items: [first, second], holder: "ION", requester: "Editor",
                                        details: ["First", "Second"], memory: StampEditorMemory()) { answers.append($0) }
        defer { cancel() }
        let title = String(format: L10n.text(.automation_mcp_batch_title), 2)
        let window = try XCTUnwrap(GTKTest.toplevel(titled: title)).widget
        GTKTest.setActive(try row(window, .stamp_visible), true)
        GTKTest.select(try row(window, .stamp_scope), 1)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.automation_mcp_batch_next)))
        GTKTest.setActive(try row(window, .stamp_visible), false)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.automation_mcp_batch_previous)))
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_scope)), 1)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.automation_mcp_batch_next)))
        XCTAssertTrue(answers.isEmpty)
        GTKTest.click(GTKTest.button(window, labelled: String(format: L10n.text(.automation_mcp_batch_approve), 2)))
        XCTAssertEqual(answers.count, 1)
        let stamps = try XCTUnwrap(answers.first)
        XCTAssertEqual(stamps.count, 2)
        let firstStamp = try XCTUnwrap(stamps.first ?? nil)
        XCTAssertTrue(firstStamp.allPages)
        XCTAssertNil(stamps.last ?? nil)
        XCTAssertNil(GTKTest.toplevel(titled: title))
    }

    func testDraggingResizingAndSavingAStampForAllPages() throws {
        let pdf = try Fixtures.pdf(in: folder)
        var saved: [PDFStampPlacement?] = []
        var queued: [PDFStampPlacement?] = []
        var item = SignItem(url: pdf)
        item.stamp = PDFStampPlacement(page: 0)
        presentPDFStampEditor(parent: parent, item: item, holder: "POPESCU ION", requester: "https://msign.gov.md",
                              applyQueue: { queued.append($0) }) { saved.append($0) }
        let window = try editor()
        GTKTest.pump(0.4)   // draws the page and the stamp
        XCTAssertTrue(GTKTest.contains(window, text: "https://msign.gov.md"))
        XCTAssertTrue(GTKTest.contains(window, text: "✓  1 / 1"))
        let area = try XCTUnwrap(GTKTest.widgets(window, ofType: gtk_drawing_area_get_type()).first)
        let drag = try XCTUnwrap(GTKTest.controllers(area, ofType: gtk_gesture_drag_get_type()).first)
        // Grab the stamp body and move it; then grab a corner and resize; then click outside to recentre.
        GTKTest.emit(drag, "drag-begin", [GTKTest.double(50), GTKTest.double(250)])
        GTKTest.emit(drag, "drag-update", [GTKTest.double(10), GTKTest.double(-20)])
        GTKTest.emit(drag, "drag-begin", [GTKTest.double(14), GTKTest.double(244)])
        GTKTest.emit(drag, "drag-update", [GTKTest.double(-5), GTKTest.double(-5)])
        GTKTest.emit(drag, "drag-begin", [GTKTest.double(200), GTKTest.double(40)])
        GTKTest.emit(drag, "drag-update", [GTKTest.double(500), GTKTest.double(500)])
        XCTAssertTrue(GTKTest.key(area, 43))     // "+"
        XCTAssertTrue(GTKTest.key(area, 45))     // "-"
        XCTAssertFalse(GTKTest.key(area, 0x61))
        GTKTest.pump(0.2)
        let scope = try row(window, .stamp_scope)
        XCTAssertEqual(GTKTest.selected(scope), 0, "one page until the person says otherwise")
        GTKTest.select(scope, 1)
        XCTAssertFalse(shown(try row(window, .stamp_pages_field)), "no list of pages for all pages")
        GTKTest.setActive(GTKTest.row(window, titled: L10n.text(.stamp_queue)), true)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        let placement = try XCTUnwrap(saved.first ?? nil)
        XCTAssertTrue(placement.allPages)
        XCTAssertEqual(placement.otherPages, [])
        XCTAssertNil(placement.reason, "a stamp that came without a reason keeps the signing call's")
        XCTAssertNotNil(placement.documentSHA256, "The stamp is bound to the previewed bytes")
        XCTAssertTrue((0...1).contains(placement.x) && placement.x + placement.width <= 1.000001)
        XCTAssertTrue((0...1).contains(placement.y) && placement.y + placement.height <= 1.000001)
        XCTAssertEqual(queued.count, 1)
        XCTAssertNil(GTKTest.toplevel(titled: L10n.text(.stamp_title)))
    }

    func testChosenPagesAreTypedAsAListAndAnUnreadableListCannotBeSaved() throws {
        let pdf = try Fixtures.pdf(pages: 7, in: folder)
        var saved: [PDFStampPlacement?] = []
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION") { saved.append($0) }
        let window = try editor()
        GTKTest.pump(0.4)
        XCTAssertTrue(GTKTest.contains(window, text: "✓  1 / 7"))
        let scope = try row(window, .stamp_scope)
        let pages = try row(window, .stamp_pages_field)
        let apply = try XCTUnwrap(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertFalse(shown(pages))
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.stamp_pages_hint)))

        GTKTest.select(scope, 2)
        XCTAssertTrue(shown(pages))
        XCTAssertEqual(GTKTest.text(pages), "1", "the list starts with the page being worked on")
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.stamp_pages_hint)))

        // Page 9 of 7: said under the field, and nothing can be saved.
        GTKTest.setText(pages, "1, 9")
        XCTAssertTrue(GTKTest.showsLabel(window, localized(.stamp_pages_invalid, "7")))
        XCTAssertEqual(gtk_widget_get_sensitive(apply), 0)
        GTKTest.click(apply)
        XCTAssertTrue(saved.isEmpty)
        XCTAssertNotNil(GTKTest.toplevel(titled: L10n.text(.stamp_title)))
        XCTAssertFalse(GTKTest.contains(window, text: "✓  1 / 7"), "an unreadable list stamps no page")

        GTKTest.setText(pages, "1, 3, 5-7")
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.stamp_pages_hint)))
        XCTAssertNotEqual(gtk_widget_get_sensitive(apply), 0)
        for page in [1, 3, 5, 6, 7] { XCTAssertTrue(GTKTest.contains(window, text: "✓  \(page) / 7"), "\(page)") }
        for page in [2, 4] { XCTAssertFalse(GTKTest.contains(window, text: "✓  \(page) / 7"), "\(page)") }

        // Working on a page that is not in the list adds it, and it carries the signature field.
        let areas = GTKTest.widgets(window, ofType: gtk_drawing_area_get_type())
        XCTAssertEqual(areas.count, 7)
        let drag = try XCTUnwrap(GTKTest.controllers(areas[1], ofType: gtk_gesture_drag_get_type()).first)
        GTKTest.emit(drag, "drag-begin", [GTKTest.double(120), GTKTest.double(120)])
        GTKTest.pump()
        XCTAssertEqual(GTKTest.text(pages), "1-3, 5-7")
        XCTAssertTrue(GTKTest.contains(window, text: "✓  2 / 7"))

        GTKTest.click(apply)
        let placement = try XCTUnwrap(saved.first ?? nil)
        XCTAssertFalse(placement.allPages)
        XCTAssertEqual(placement.page, 1)
        XCTAssertEqual(placement.stampedPages(pageCount: 7).sorted(), [0, 1, 2, 4, 5, 6])
        XCTAssertEqual(StampPageChoice.summary(placement), localized(.file_stamp_pages, "1-3, 5-7"))

        // Opening that stamp again shows its list. Hiding the stamp saves none, whatever the field says.
        var item = SignItem(url: pdf)
        item.stamp = placement
        presentPDFStampEditor(parent: parent, item: item, holder: "ION") { saved.append($0) }
        let again = try editor()
        XCTAssertEqual(GTKTest.selected(try row(again, .stamp_scope)), 2)
        XCTAssertEqual(GTKTest.text(try row(again, .stamp_pages_field)), "1-3, 5-7")
        GTKTest.setText(try row(again, .stamp_pages_field), "nu")
        let applyAgain = try XCTUnwrap(GTKTest.button(again, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual(gtk_widget_get_sensitive(applyAgain), 0)
        GTKTest.setActive(try row(again, .stamp_visible), false)
        XCTAssertNotEqual(gtk_widget_get_sensitive(applyAgain), 0)
        GTKTest.click(applyAgain)
        XCTAssertEqual(saved.count, 2)
        XCTAssertNil(saved[1])
    }

    func testEachChosenPageKeepsThePlaceItWasGivenAndPageTwoGetsNoStamp() throws {
        let pdf = try Fixtures.pdf(pages: 3, in: folder)
        var saved: [PDFStampPlacement?] = []
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION") { saved.append($0) }
        var window = try editor()
        GTKTest.pump(0.4)
        // On one page there is nothing to tell apart: no switch. On pages 1 and 3 it is there, on at first.
        XCTAssertFalse(shown(try row(window, .stamp_same_place)))
        GTKTest.select(try row(window, .stamp_scope), 2)
        GTKTest.setText(try row(window, .stamp_pages_field), "1, 3")
        var same = try row(window, .stamp_same_place)
        XCTAssertTrue(shown(same))
        XCTAssertNotEqual(adw_switch_row_get_active(same.opaque), 0)
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.stamp_own_place_hint)))
        XCTAssertFalse(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "1")))
        GTKTest.setActive(same, false)
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.stamp_own_place_hint)))
        // The editor names the page whose place the switch would give to every page: page 1 so far.
        XCTAssertTrue(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "1")))

        let areas = GTKTest.widgets(window, ofType: gtk_drawing_area_get_type())
        XCTAssertEqual(areas.count, 3)
        let first = try XCTUnwrap(GTKTest.controllers(areas[0], ofType: gtk_gesture_drag_get_type()).first)
        let third = try XCTUnwrap(GTKTest.controllers(areas[2], ofType: gtk_gesture_drag_get_type()).first)
        // A press far outside a preview brings the stamp to the nearest corner of its page, whatever size the
        // preview has on this display: the top left corner of page 1, then the bottom right corner of page 3.
        GTKTest.emit(first, "drag-begin", [GTKTest.double(-5000), GTKTest.double(-5000)])
        GTKTest.emit(third, "drag-begin", [GTKTest.double(5000), GTKTest.double(5000)])
        GTKTest.pump()
        for page in [1, 3] { XCTAssertTrue(GTKTest.contains(window, text: "✓  \(page) / 3"), "\(page)") }
        XCTAssertFalse(GTKTest.contains(window, text: "✓  2 / 3"), "page 2 shows no stamp")
        XCTAssertEqual(GTKTest.text(try row(window, .stamp_pages_field)), "1, 3")
        // Page 3 was worked on last: it is the page named now, wherever the window is scrolled to.
        XCTAssertTrue(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "3")))
        XCTAssertFalse(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "1")))
        // "+" on a preview makes that page's stamp wider. Page 2 has none.
        XCTAssertTrue(GTKTest.key(areas[0], 43))
        XCTAssertFalse(GTKTest.key(areas[1], 43))
        // Page 1's stamp is taken again and dragged far to the right: it stops at the edge of its page.
        GTKTest.emit(first, "drag-begin", [GTKTest.double(-5000), GTKTest.double(-5000)])
        GTKTest.emit(first, "drag-update", [GTKTest.double(5000), GTKTest.double(0)])
        GTKTest.pump()
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))

        let placement = try XCTUnwrap(saved.first ?? nil)
        XCTAssertFalse(placement.allPages)
        XCTAssertEqual(placement.stampedPages(pageCount: 3).sorted(), [0, 2])
        XCTAssertEqual(placement.page, 0, "the page worked on last carries the signature")
        XCTAssertEqual(placement.pagePlaces.keys.sorted(), [0, 2])
        let onFirst = placement.place(on: 0), onThird = placement.place(on: 2)
        XCTAssertEqual(onFirst.x, 0.58, accuracy: 1e-9, "the top right corner, 0.42 of the page wide")
        XCTAssertEqual(onFirst.y, 0, accuracy: 1e-9)
        XCTAssertEqual(onFirst.width, 0.42, accuracy: 1e-9)
        XCTAssertEqual(onThird.x, 0.60, accuracy: 1e-9, "moving page 1 left page 3 at the bottom right")
        XCTAssertTrue(placement.preservesArtworkAspectRatio)
        XCTAssertEqual(onThird.y, 1 - 95.2 / 842.0, accuracy: 1e-9)
        XCTAssertEqual(onThird.width, 0.40, accuracy: 1e-9)
        XCTAssertEqual(placement.place, PDFStampPlacement().place, "the shared place is not what was moved")
        XCTAssertNotNil(placement.documentSHA256)

        // Opened again the stamp is as it was left: the switch off, each page at its place.
        var item = SignItem(url: pdf)
        item.stamp = placement
        presentPDFStampEditor(parent: parent, item: item, holder: "ION") { saved.append($0) }
        window = try editor()
        GTKTest.pump(0.4)
        same = try row(window, .stamp_same_place)
        XCTAssertTrue(shown(same))
        XCTAssertEqual(adw_switch_row_get_active(same.opaque), 0)
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.stamp_own_place_hint)))
        XCTAssertTrue(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "1")), "page 1 carries the signature")
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_scope)), 2)
        XCTAssertEqual(GTKTest.text(try row(window, .stamp_pages_field)), "1, 3")
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[1], placement, "saved without a change: the same stamp")

        // The switch on again: every page takes the place of the page worked on, page 1.
        presentPDFStampEditor(parent: parent, item: item, holder: "ION") { saved.append($0) }
        window = try editor()
        GTKTest.setActive(try row(window, .stamp_same_place), true)
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.stamp_own_place_hint)))
        XCTAssertFalse(GTKTest.showsLabel(window, localized(.stamp_same_place_source, "1")))
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        let shared = try XCTUnwrap(saved.last ?? nil)
        XCTAssertEqual(shared.pagePlaces, [:])
        XCTAssertEqual(shared.place, onFirst)
        XCTAssertEqual(shared.stampedPages(pageCount: 3).sorted(), [0, 2])

        // "Selected page": one page has one place, and no switch. Pages chosen again afterwards share it.
        presentPDFStampEditor(parent: parent, item: item, holder: "ION") { saved.append($0) }
        window = try editor()
        same = try row(window, .stamp_same_place)
        GTKTest.select(try row(window, .stamp_scope), 0)
        XCTAssertFalse(shown(same))
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.stamp_own_place_hint)))
        GTKTest.select(try row(window, .stamp_scope), 1)
        XCTAssertTrue(shown(same))
        XCTAssertNotEqual(adw_switch_row_get_active(same.opaque), 0)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        let everywhere = try XCTUnwrap(saved.last ?? nil)
        XCTAssertTrue(everywhere.allPages)
        XCTAssertEqual(everywhere.pagePlaces, [:])
        XCTAssertEqual(everywhere.place, onFirst)
        XCTAssertEqual(saved.count, 4)
    }

    func testReasonPictureAndAppLineStartFromTheLastChoicesAndAreRemembered() throws {
        let pdf = try Fixtures.pdf(in: folder)
        var remembered: [PDFStampPlacement] = []
        var memory = StampEditorMemory()
        memory.look.reason = .endorsed
        memory.look.showsAppName = false
        memory.remember = { remembered.append($0) }
        var saved: [PDFStampPlacement?] = []
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "POPESCU ION", memory: memory) { saved.append($0) }
        var window = try editor()
        GTKTest.pump(0.4)
        let reason = try row(window, .stamp_reason)
        let words = try row(window, .reason_custom_field)
        let appLine = try row(window, .stamp_app_line)
        XCTAssertEqual(GTKTest.selected(reason), 2, "a new stamp starts from the last reason")
        XCTAssertEqual(adw_switch_row_get_active(appLine.opaque), 0)
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_picture)), 0)
        XCTAssertFalse(shown(words))

        GTKTest.select(reason, 3)
        XCTAssertTrue(shown(words))
        GTKTest.setText(words, String(repeating: "a", count: 100))
        XCTAssertEqual(GTKTest.text(words)?.count, PDFSignatureReason.maximumLength)
        GTKTest.setText(words, "Pentru conformitate")
        GTKTest.select(try row(window, .stamp_picture), 1)
        GTKTest.setActive(appLine, true)
        GTKTest.pump(0.4)   // the stamp is drawn again with the new look
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        let placement = try XCTUnwrap(saved.first ?? nil)
        XCTAssertEqual(placement.reason, .custom("Pentru conformitate"))
        XCTAssertEqual(placement.emblem, PDFStampEmblem.none)
        XCTAssertTrue(placement.showsAppName)
        XCTAssertEqual(placement.language, .ro)
        XCTAssertEqual(remembered, [placement])

        // A stamp the document already has is edited as it is, whatever was chosen last elsewhere.
        var item = SignItem(url: pdf)
        item.stamp = placement
        memory.look.reason = .approved
        memory.look.emblem = .coatOfArms
        presentPDFStampEditor(parent: parent, item: item, holder: "POPESCU ION", memory: memory) { saved.append($0) }
        window = try editor()
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_reason)), 3)
        XCTAssertEqual(GTKTest.text(try row(window, .reason_custom_field)), "Pentru conformitate")
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_picture)), 1)
        GTKTest.select(try row(window, .stamp_reason), 1)
        XCTAssertFalse(shown(try row(window, .reason_custom_field)))
        // A hidden stamp chooses nothing: its look is not remembered and its rows cannot be changed.
        GTKTest.setActive(try row(window, .stamp_visible), false)
        XCTAssertEqual(gtk_widget_get_sensitive(try row(window, .stamp_reason)), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(try row(window, .stamp_picture)), 0)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual(saved.count, 2)
        XCTAssertNil(saved[1])
        XCTAssertEqual(remembered.count, 1)
    }

    func testAnSVGFileBecomesThePictureAndAFileTheStampCannotDrawIsRefused() throws {
        let pdf = try Fixtures.pdf(in: folder)
        let good = folder.appendingPathComponent("logo.svg")
        try Fixtures.svg.write(to: good)
        let bad = folder.appendingPathComponent("text.svg")
        try Data("<svg><text>x</text></svg>".utf8).write(to: bad)
        var saved: [PDFStampPlacement?] = []
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION") { saved.append($0) }
        var window = try editor()
        GTKTest.pump(0.3)
        let picture = try row(window, .stamp_picture)
        let choose = try row(window, .stamp_picture_choose)
        XCTAssertFalse(shown(choose))
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.linux_stamp_invalid)))

        // No file was chosen before: "Custom image" asks for one. A file the stamp cannot draw changes nothing.
        GTKTest.select(picture, 2)
        XCTAssertTrue(GTKTest.answerFileChooser(bad.path))
        XCTAssertEqual(GTKTest.selected(picture), 0, "the coat of arms stays")
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.linux_stamp_invalid)))
        XCTAssertFalse(shown(choose))

        GTKTest.select(picture, 2)
        XCTAssertTrue(GTKTest.answerFileChooser(nil))
        XCTAssertEqual(GTKTest.selected(picture), 0, "a dismissed chooser changes nothing")

        GTKTest.select(picture, 2)
        XCTAssertTrue(GTKTest.answerFileChooser(good.path))
        XCTAssertEqual(GTKTest.selected(picture), 2)
        XCTAssertFalse(GTKTest.showsLabel(window, L10n.text(.linux_stamp_invalid)))
        XCTAssertTrue(shown(choose))

        // Another file through "Choose file…": refused, the accepted one stays.
        GTKTest.activateRow(choose)
        XCTAssertTrue(GTKTest.answerFileChooser(bad.path))
        XCTAssertEqual(GTKTest.selected(picture), 2)
        XCTAssertTrue(GTKTest.showsLabel(window, L10n.text(.linux_stamp_invalid)))

        // The file stays at hand in this editor: leaving "Custom image" and coming back asks nothing.
        GTKTest.select(picture, 1)
        XCTAssertFalse(shown(choose))
        GTKTest.select(picture, 2)
        XCTAssertNil(GTKTest.fileChooser())
        XCTAssertEqual(GTKTest.selected(picture), 2)
        GTKTest.pump(0.4)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual((saved.first ?? nil)?.emblem, .svg(Fixtures.svg))

        // A stamp that has its own file keeps it at hand, whatever was kept from an earlier stamp.
        var own = SignItem(url: pdf)
        own.stamp = PDFStampPlacement(emblem: .svg(Fixtures.svg))
        presentPDFStampEditor(parent: parent, item: own, holder: "ION") { saved.append($0) }
        window = try editor()
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_picture)), 2)
        GTKTest.select(try row(window, .stamp_picture), 0)
        GTKTest.select(try row(window, .stamp_picture), 2)
        XCTAssertNil(GTKTest.fileChooser())
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual((saved.last ?? nil)?.emblem, .svg(Fixtures.svg))

        // The file kept from an earlier stamp is used without asking.
        var memory = StampEditorMemory()
        memory.picture = Fixtures.svg
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION", memory: memory) { saved.append($0) }
        window = try editor()
        GTKTest.select(try row(window, .stamp_picture), 2)
        XCTAssertNil(GTKTest.fileChooser())
        XCTAssertEqual(GTKTest.selected(try row(window, .stamp_picture)), 2)
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual((saved.last ?? nil)?.emblem, .svg(Fixtures.svg))
    }

    func testTheStampShownIsTheOneTheSigningCodeDraws() throws {
        let placement = PDFStampPlacement(language: .ro, reason: .approved)
        let surface = try XCTUnwrap(StampArtwork.surface(pdf: try placement.preview(holder: "POPESCU ION")))
        defer { cairo_surface_destroy(surface) }
        XCTAssertEqual(cairo_image_surface_get_width(surface), 960)
        XCTAssertEqual(cairo_image_surface_get_height(surface), 384)
        // Transparent where the stamp has nothing, painted where it has text, its box and the coat of arms.
        let stride = Int(cairo_image_surface_get_stride(surface))
        let pixels = try XCTUnwrap(cairo_image_surface_get_data(surface))
        var painted = 0, clear = 0
        for y in 0..<384 {
            for x in 0..<960 {
                if pixels[y * stride + x * 4 + 3] != 0 { painted += 1 } else { clear += 1 }
            }
        }
        XCTAssertGreaterThan(painted, 5_000)
        XCTAssertGreaterThan(clear, 5_000)
        // Without the picture the right side of the stamp is empty.
        var plain = placement
        plain.emblem = .none
        let bare = try XCTUnwrap(StampArtwork.surface(pdf: try plain.preview(holder: "POPESCU ION")))
        defer { cairo_surface_destroy(bare) }
        let bareStride = Int(cairo_image_surface_get_stride(bare))
        let barePixels = try XCTUnwrap(cairo_image_surface_get_data(bare))
        var rightSide = 0, rightSideBare = 0
        for y in 0..<384 {
            for x in 760..<960 {
                if pixels[y * stride + x * 4 + 3] != 0 { rightSide += 1 }
                if barePixels[y * bareStride + x * 4 + 3] != 0 { rightSideBare += 1 }
            }
        }
        XCTAssertGreaterThan(rightSide, 1_000, "the coat of arms")
        XCTAssertLessThan(rightSideBare, rightSide / 4)
        XCTAssertNil(StampArtwork.surface(pdf: Data("not a PDF".utf8)))

        // Only what changes the drawing draws it again: not where the stamp is.
        let key = StampArtwork.key(placement, holder: "POPESCU ION")
        var moved = placement
        moved.x = 0.5; moved.page = 3; moved.allPages = true
        XCTAssertEqual(StampArtwork.key(moved, holder: "POPESCU ION"), key)
        XCTAssertNotEqual(StampArtwork.key(plain, holder: "POPESCU ION"), key)
        XCTAssertNotEqual(StampArtwork.key(placement, holder: "CIOBANU MARIA"), key)
        var other = placement
        other.reason = .custom("Verificat")
        XCTAssertNotEqual(StampArtwork.key(other, holder: "POPESCU ION"), key)
        other = placement
        other.showsAppName = false
        XCTAssertNotEqual(StampArtwork.key(other, holder: "POPESCU ION"), key)
        other = placement
        other.emblem = .svg(Fixtures.svg)
        XCTAssertNotEqual(StampArtwork.key(other, holder: "POPESCU ION"), key)
    }

    func testHidingTheStampSavesNoAppearanceAndCancelPathsAnswerOnce() throws {
        let pdf = try Fixtures.pdf(in: folder)
        var saved: [PDFStampPlacement?] = []
        var cancelled = 0
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION", cancelled: { cancelled += 1 }) { saved.append($0) }
        var window = try editor()
        GTKTest.setActive(GTKTest.row(window, titled: L10n.text(.stamp_visible)), false)
        let area = try XCTUnwrap(GTKTest.widgets(window, ofType: gtk_drawing_area_get_type()).first)
        XCTAssertFalse(GTKTest.key(area, 43), "A hidden stamp cannot be resized")
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.stamp_save)))
        XCTAssertEqual(saved.count, 1)
        XCTAssertNil(saved[0])
        // Cancel button.
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION", cancelled: { cancelled += 1 }) { saved.append($0) }
        window = try editor()
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.ui_cancel)))
        // Window close.
        presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION", cancelled: { cancelled += 1 }) { saved.append($0) }
        window = try editor()
        gtk_window_close(window.cast())
        GTKTest.pump()
        // Programmatic cancellation (the browser request went away), then a second call is a no-op.
        let cancel = presentPDFStampEditor(parent: parent, item: SignItem(url: pdf), holder: "ION", cancelled: { cancelled += 1 }) { saved.append($0) }
        cancel()
        cancel()
        GTKTest.pump()
        XCTAssertEqual(cancelled, 3)
        XCTAssertEqual(saved.count, 1)
    }

    func testAnUnreadableDocumentOffersOnlyCancel() throws {
        var cancelled = 0
        presentPDFStampEditor(parent: nil, item: SignItem(url: folder.appendingPathComponent("missing.pdf")), holder: "ION",
                              cancelled: { cancelled += 1 }) { _ in XCTFail("Nothing to save") }
        let window = try editor()
        XCTAssertTrue(GTKTest.contains(window, text: L10n.text(.stamp_unavailable)))
        GTKTest.click(GTKTest.button(window, labelled: L10n.text(.ui_cancel)))
        XCTAssertEqual(cancelled, 1)
    }
}
