import CAdwaita
import Foundation
import XCTest
@testable import MoldSignGnome

final class BrowserPageTests: GnomeTestCase {
    func testTilesTypedAddressesAndBookmarkEditorJourney() throws {
        try GTKTest.require()
        let win = GTKTest.window()
        let books = BrowserBookmarks(storageURL: nil)
        var launched: [URL] = []
        let page = BrowserPage(bookmarks: books, window: { win }) { url, _, done in
            launched.append(url)
            done(nil)
        }
        let header = hbox(spacing: 0, [page.menuButton])
        let body = vbox(spacing: 8, [header, page.root])
        adw_application_window_set_content(win.cast(), body)
        defer { GTKTest.dismissDialogs(win); GTKTest.close(win) }

        GTKTest.click(GTKTest.button(page.root, labelled: "MPass"))
        XCTAssertEqual(launched.last?.host, "mpass.gov.md")
        gtk_editable_set_text(page.address.opaque, "mailto:unsafe@example.md")
        GTKTest.emit(page.address, "activate")
        XCTAssertEqual(launched.count, 1)
        gtk_editable_set_text(page.address.opaque, "example.md/portal")
        GTKTest.emit(page.address, "activate")
        XCTAssertEqual(launched.last?.absoluteString, "https://example.md/portal")

        gtk_menu_button_popup(page.menuButton.opaque)
        let popover = try XCTUnwrap(gtk_menu_button_get_popover(page.menuButton.opaque))
        GTKTest.click(GTKTest.button(popover.widget, labelled: L10n.text(.browser_bookmark_manage)))
        func visible() throws -> Widget { try XCTUnwrap(GTKTest.visibleDialog(win)).widget }
        let manager = try visible()
        GTKTest.click(GTKTest.button(manager, labelled: L10n.text(.browser_bookmark_add)))
        let editor = try visible()
        XCTAssertNotEqual(manager, editor)
        let fields = GTKTest.widgets(editor, ofType: adw_entry_row_get_type())
        XCTAssertEqual(fields.count, 2)
        guard fields.count == 2 else { return }
        GTKTest.click(GTKTest.button(editor, labelled: L10n.text(.browser_bookmark_save)))
        XCTAssertTrue(GTKTest.contains(editor, text: L10n.text(.browser_bookmark_invalid)))
        gtk_editable_set_text(fields[0].opaque, "My portal")
        gtk_editable_set_text(fields[1].opaque, "example.md/portal")
        GTKTest.click(GTKTest.button(editor, labelled: L10n.text(.browser_bookmark_save)))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(win)?.widget == manager }))
        let row = try XCTUnwrap(GTKTest.row(manager, titled: "My portal"))
        GTKTest.click(GTKTest.buttons(row, tooltip: L10n.text(.browser_bookmark_edit)).first)
        let editing = try visible()
        let name = try XCTUnwrap(GTKTest.widgets(editing, ofType: adw_entry_row_get_type()).first)
        gtk_editable_set_text(name.opaque, "Changed")
        GTKTest.click(GTKTest.button(editing, labelled: L10n.text(.browser_bookmark_save)))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(win)?.widget == manager }))
        let changed = try XCTUnwrap(GTKTest.row(manager, titled: "Changed"))
        GTKTest.click(GTKTest.buttons(changed, tooltip: L10n.text(.browser_bookmark_edit)).first)
        GTKTest.click(GTKTest.button(try visible(), labelled: L10n.text(.ui_delete)))
        GTKTest.respond(GTKTest.visibleDialog(win), "cancel")
        XCTAssertNotNil(books.items.first { $0.title == "Changed" })
        GTKTest.click(GTKTest.button(try visible(), labelled: L10n.text(.ui_delete)))
        GTKTest.respond(GTKTest.visibleDialog(win), "ok")
        XCTAssertNil(books.items.first { $0.title == "Changed" })
    }
}
