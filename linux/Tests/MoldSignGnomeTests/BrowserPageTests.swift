import CAdwaita
import Foundation
import MoldSignKit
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
        func visible() throws -> Widget {
            // A fast Save can reach libadwaita 1.5 before an editor has
            // finished opening, when its close request is still ignored.
            GTKTest.pump(0.5)
            return try XCTUnwrap(GTKTest.visibleDialog(win)).widget
        }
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
    // MARK: - The app's own browser (LNX-17)

    /// A Browser page with a fake web view inside a window, and what it asked of the outside.
    private final class Embedded {
        let window = GTKTest.window()
        let engine = FakeEngine()
        var external = false
        var made = 0
        var launched: [URL] = []
        private(set) var page: BrowserPage!

        init() {
            let embedding = BrowserEmbedding(makeEngine: { [unowned self] in self.made += 1; return self.engine },
                                             isExternal: { [unowned self] in self.external },
                                             setExternal: { [unowned self] in self.external = $0 })
            let window = self.window
            page = BrowserPage(bookmarks: BrowserBookmarks(storageURL: nil), window: { window }, embedding: embedding) { [unowned self] url, _, done in
                self.launched.append(url)
                done(nil)
            }
            adw_application_window_set_content(window.cast(), vbox(spacing: 8, [hbox(spacing: 0, [page.menuButton]), page.root]))
            GTKTest.pump()
        }

        func close() {
            GTKTest.dismissDialogs(window)
            GTKTest.close(window)
        }

        func button(tooltip key: L10n.Key) -> Widget? { GTKTest.buttons(page.root, tooltip: L10n.text(key)).first }

        /// Opens the bookmarks menu and chooses `key`; the dialog that came up, once it finished opening.
        func choose(_ key: L10n.Key) throws -> Widget {
            gtk_menu_button_popup(page.menuButton.opaque)
            let popover = try XCTUnwrap(gtk_menu_button_get_popover(page.menuButton.opaque))
            GTKTest.click(GTKTest.button(popover.widget, labelled: L10n.text(key)))
            let dialog = try XCTUnwrap(GTKTest.visibleDialog(window))
            GTKTest.pump(0.5)   // libadwaita 1.5 ignores a close request while the dialog is still opening
            return dialog.widget
        }
    }

    func testHUBLoginRequiresAnInsertedCEIAndAnApprovedAuthenticationPIN() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!
        let identity = try SigningService.CertificateSummary(eid: ScriptedRomanianCard().certificate)
        let destination = try XCTUnwrap(URL(string: "https://hub.mai.gov.ro/fixture"))
        let reader = HUBReader(key: "USB#1", name: "USB", begin: { true }, end: {}, identify: { identity },
                               authenticate: { certificate, pin in
            XCTAssertEqual(certificate, identity.der)
            XCTAssertEqual(pin, "0246")
            return destination
        })
        XCTAssertTrue(GTKTest.buttons(page.root, labelled: RomanianHUB.title).isEmpty)
        page.setHUBReaders([reader])
        GTKTest.click(GTKTest.button(page.root, labelled: L10n.text(.browser_external)))
        XCTAssertTrue(GTKTest.buttons(page.root, labelled: RomanianHUB.title).isEmpty)
        GTKTest.click(GTKTest.button(page.root, labelled: L10n.text(.browser_in_app)))
        let home = try XCTUnwrap(GTKTest.button(page.root, labelled: RomanianHUB.title))
        try GTKTest.captureEvidence("hub-01-launcher")
        append(e.engine.widget, label("HUB MAI · simulated page", classes: ["dim-label"], xalign: 0.5))
        GTKTest.click(home)
        XCTAssertEqual(e.engine.opened, [RomanianHUB.loginPage])
        let login = try XCTUnwrap(GTKTest.button(page.root, labelled: L10n.text(.hub_cei_login)))
        e.engine.state.address = "https://hub.mai.gov.ro.example.org/site/login"
        XCTAssertEqual(gtk_widget_get_visible(login), 0)
        e.engine.state.address = RomanianHUB.loginPage.absoluteString
        XCTAssertNotEqual(gtk_widget_get_visible(login), 0)
        try GTKTest.captureEvidence("hub-02-login")
        GTKTest.click(login)
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(e.window)).widget
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(dialog, text: identity.holder) }))
        let field = try XCTUnwrap(GTKTest.widgets(dialog, ofType: adw_password_entry_row_get_type()).first)
        let submit = try XCTUnwrap(GTKTest.button(dialog, labelled: L10n.text(.hub_cei_login)))
        for invalid in ["246", "abcdef", "1234567890123"] {
            gtk_editable_set_text(field.opaque, invalid)
            XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)
        }
        gtk_editable_set_text(field.opaque, "0246")
        XCTAssertNotEqual(gtk_widget_get_sensitive(submit), 0)
        try GTKTest.captureEvidence("hub-03-approval")
        GTKTest.click(submit)
        XCTAssertTrue(GTKTest.pump(until: { e.engine.opened.count == 2 }))
        XCTAssertEqual(e.engine.opened, [RomanianHUB.loginPage, destination])
        XCTAssertTrue(e.launched.isEmpty)
    }

    func testHUBWrongPINStopsAndShowsRemainingAttempts() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!
        let identity = try SigningService.CertificateSummary(eid: ScriptedRomanianCard().certificate)
        var operations = 0
        let reader = HUBReader(key: "USB#1", name: "USB", begin: { operations += 1; return true },
                               end: {}, identify: { identity }, authenticate: { _, _ in
            throw CardError.wrongPIN(remaining: 2)
        })
        page.setHUBReaders([reader])
        GTKTest.click(GTKTest.button(page.root, labelled: RomanianHUB.title))
        GTKTest.click(GTKTest.button(page.root, labelled: L10n.text(.hub_cei_login)))
        let dialog = try XCTUnwrap(GTKTest.visibleDialog(e.window)).widget
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(dialog, text: identity.holder) }))
        let field = try XCTUnwrap(GTKTest.widgets(dialog, ofType: adw_password_entry_row_get_type()).first)
        gtk_editable_set_text(field.opaque, "2468")
        let submit = try XCTUnwrap(GTKTest.button(dialog, labelled: L10n.text(.hub_cei_login)))
        GTKTest.click(submit)
        let message = L10n.text(.ui_incorrect_pin) + " " + localized(.ui_attempts_remaining_value, "2")
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(dialog, text: message) }))
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(field), 0)
        XCTAssertEqual(String(cString: gtk_editable_get_text(field.opaque)), "")
        XCTAssertEqual(operations, 2, "One identity read and one PIN submission")
        XCTAssertEqual(e.engine.opened, [RomanianHUB.loginPage])
    }

    func testHUBDropsPendingLoginOnReloadOrCardRemoval() throws {
        try GTKTest.require()
        let identity = try SigningService.CertificateSummary(eid: ScriptedRomanianCard().certificate)
        for reload in [false, true] {
            let e = Embedded()
            defer { e.close() }
            let page = e.page!
            let gate = DispatchSemaphore(value: 0)
            var operations = 0
            let reader = HUBReader(key: "USB#1", name: "USB", begin: { operations += 1; return true },
                                   end: { operations -= 1 }, identify: { identity }, authenticate: { _, _ in
                _ = gate.wait(timeout: .now() + 4)
                return URL(string: "https://hub.mai.gov.ro/stale")!
            })
            page.setHUBReaders([reader])
            GTKTest.click(GTKTest.button(page.root, labelled: RomanianHUB.title))
            GTKTest.click(GTKTest.button(page.root, labelled: L10n.text(.hub_cei_login)))
            let dialog = try XCTUnwrap(GTKTest.visibleDialog(e.window)).widget
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(dialog, text: identity.holder) }))
            let field = try XCTUnwrap(GTKTest.widgets(dialog, ofType: adw_password_entry_row_get_type()).first)
            gtk_editable_set_text(field.opaque, "2468")
            GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.hub_cei_login)))
            XCTAssertEqual(operations, 1)
            XCTAssertEqual(String(cString: gtk_editable_get_text(field.opaque)), "")
            if reload {
                e.engine.state.loading = true
                e.engine.state.loading = false
            } else {
                page.setHUBReaders([])
                page.setHUBReaders([reader])
            }
            gate.signal()
            XCTAssertTrue(GTKTest.pump(until: { operations == 0 && GTKTest.visibleDialog(e.window) == nil }))
            XCTAssertEqual(e.engine.opened, [RomanianHUB.loginPage])
            XCTAssertTrue(e.launched.isEmpty)
        }
    }

    func testAddressesOpenInTheAppAndTheBarFollowsThePage() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!
        // No web view, and so no web process, before the first page.
        XCTAssertEqual(e.made, 0)
        XCTAssertFalse(page.showsPage)
        page.setBridgeNameBlocked(true)

        GTKTest.click(GTKTest.button(page.root, labelled: "MPass"))
        XCTAssertEqual(e.engine.opened.map(\.host), ["mpass.gov.md"])
        XCTAssertTrue(e.launched.isEmpty)
        XCTAssertEqual(e.made, 1)
        XCTAssertTrue(page.showsPage)
        // The web view learns at its creation that this network hides the bridge's name, and of every change.
        XCTAssertEqual(e.engine.blocked, [true])
        page.setBridgeNameBlocked(false)
        XCTAssertEqual(e.engine.blocked, [true, false])
        XCTAssertTrue(String(cString: gtk_editable_get_text(page.location.opaque)).contains("mpass.gov.md"))

        let back = try XCTUnwrap(e.button(tooltip: .ui_back)), forward = try XCTUnwrap(e.button(tooltip: .ui_forward))
        let reload = try XCTUnwrap(e.button(tooltip: .ui_reload))
        XCTAssertEqual(gtk_widget_get_sensitive(back), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(forward), 0)
        gtk_widget_grab_focus(reload)
        e.engine.state = BrowserEngineState(address: "https://mpass.gov.md/login", title: "MPass", canGoBack: true,
                                            canGoForward: false, loading: true, progress: 0.4)
        GTKTest.pump()
        XCTAssertNotEqual(gtk_widget_get_sensitive(back), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(forward), 0)
        XCTAssertEqual(String(cString: gtk_editable_get_text(page.location.opaque)), "https://mpass.gov.md/login")
        // While a page loads, the reload button stops it.
        XCTAssertEqual(gtk_widget_get_tooltip_text(reload).map { String(cString: $0) }, L10n.text(.ui_cancel))
        GTKTest.click(reload)
        e.engine.state.loading = false
        e.engine.state.canGoForward = true
        GTKTest.pump()
        XCTAssertEqual(gtk_widget_get_tooltip_text(reload).map { String(cString: $0) }, L10n.text(.ui_reload))
        GTKTest.click(reload)
        GTKTest.click(back)
        GTKTest.click(forward)
        XCTAssertEqual(e.engine.calls, ["stop", "reload", "back", "forward"])

        // An address typed above the page opens in the same view; a page's own blank document is not shown as one.
        gtk_editable_set_text(page.location.opaque, "example.md/portal")
        GTKTest.emit(page.location, "activate")
        XCTAssertEqual(e.engine.opened.last?.absoluteString, "https://example.md/portal")
        e.engine.state.address = "about:blank"
        GTKTest.pump()
        XCTAssertEqual(String(cString: gtk_editable_get_text(page.location.opaque)), "https://example.md/portal")
        gtk_editable_set_text(page.location.opaque, "mailto:office@example.md")
        GTKTest.emit(page.location, "activate")
        XCTAssertEqual(e.engine.opened.count, 2)
        XCTAssertTrue(GTKTest.contains(page.root, text: L10n.text(.ui_enter_a_valid_web_address_https)))

        // What the web view has to say (a download that failed) is shown, and taken away again.
        e.engine.onMessage?("The file could not be saved")
        XCTAssertTrue(GTKTest.contains(page.root, text: "The file could not be saved"))
        e.engine.onMessage?(nil)
        XCTAssertFalse(GTKTest.contains(page.root, text: "The file could not be saved"))

        GTKTest.click(e.button(tooltip: .browser_home))
        XCTAssertFalse(page.showsPage)
        XCTAssertEqual(e.made, 1)
    }

    func testThePersonChoosesWhereALauncherAddressOpens() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!
        let inApp = try XCTUnwrap(GTKTest.button(page.root, labelled: L10n.text(.browser_in_app)))
        let outside = try XCTUnwrap(GTKTest.button(page.root, labelled: L10n.text(.browser_external)))
        XCTAssertNotEqual(gtk_toggle_button_get_active(inApp.cast()), 0)

        gtk_toggle_button_set_active(outside.cast(), 1)
        GTKTest.pump()
        XCTAssertTrue(e.external)
        GTKTest.click(GTKTest.button(page.root, labelled: "EVO"))
        XCTAssertEqual(e.launched.map(\.host), ["evo.gov.md"])
        XCTAssertEqual(e.made, 0)
        XCTAssertFalse(page.showsPage)

        gtk_toggle_button_set_active(inApp.cast(), 1)
        GTKTest.pump()
        XCTAssertFalse(e.external)
        gtk_editable_set_text(page.address.opaque, "example.md/portal")
        GTKTest.emit(page.address, "activate")
        XCTAssertEqual(e.engine.opened.map(\.absoluteString), ["https://example.md/portal"])
        XCTAssertEqual(e.launched.count, 1)
        XCTAssertTrue(page.showsPage)

        // Back at the launcher with a page still open behind it, the choice decides again.
        GTKTest.click(e.button(tooltip: .browser_home))
        gtk_toggle_button_set_active(outside.cast(), 1)
        GTKTest.pump()
        GTKTest.click(GTKTest.button(page.root, labelled: "MSign"))
        XCTAssertEqual(e.launched.last?.host, "msign.gov.md")
        XCTAssertEqual(e.engine.opened.count, 1)
    }

    func testTheChoiceIsRememberedAndAbsentWithoutAWebView() throws {
        try GTKTest.require()
        // A person who chose the default browser finds that choice again.
        let window = GTKTest.window()
        defer { GTKTest.close(window) }
        let embedding = BrowserEmbedding(makeEngine: { FakeEngine() }, isExternal: { true }, setExternal: { _ in })
        let remembered = BrowserPage(bookmarks: BrowserBookmarks(storageURL: nil), window: { window }, embedding: embedding) { _, _, done in done(nil) }
        let outside = try XCTUnwrap(GTKTest.button(remembered.root, labelled: L10n.text(.browser_external)))
        XCTAssertNotEqual(gtk_toggle_button_get_active(outside.cast()), 0)

        // Without WebKitGTK (the Mac development build) and in previews there is nothing to choose or to clear.
        let plain = BrowserPage(bookmarks: BrowserBookmarks(storageURL: nil), window: { window }) { _, _, done in done(nil) }
        let preview = BrowserPage(bookmarks: BrowserBookmarks(storageURL: nil), window: { window }, canLaunch: false,
                                  embedding: embedding) { _, _, done in done(nil) }
        for page in [plain, preview] {
            XCTAssertTrue(GTKTest.buttons(page.root, labelled: L10n.text(.browser_in_app)).isEmpty)
            let popover = try XCTUnwrap(gtk_menu_button_get_popover(page.menuButton.opaque))
            XCTAssertTrue(GTKTest.buttons(popover.widget, labelled: L10n.text(.browser_clear_data)).isEmpty)
            XCTAssertFalse(GTKTest.buttons(popover.widget, labelled: L10n.text(.browser_bookmark_add)).isEmpty)
        }

        var settings = AppSettings()
        settings.browserExternal = true
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).browserExternal)
        // Settings written before the built-in browser existed open pages in the app.
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).browserExternal)
    }

    func testClearingBrowsingDataRemovesWhatWasChosen() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!

        // Data of earlier runs can be cleared before any page was opened in this one.
        var dialog = try e.choose(.browser_clear_data)
        var rows = GTKTest.widgets(dialog, ofType: adw_switch_row_get_type())
        XCTAssertEqual(rows.count, 3)
        guard rows.count == 3 else { return }
        GTKTest.setActive(GTKTest.rows(dialog, titled: L10n.text(.browser_cache)).first, false)
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.browser_clear_selected)))
        XCTAssertEqual(e.engine.cleared, [[false, true, true]])
        XCTAssertEqual(e.made, 1)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(e.window) == nil }))

        // The cache alone leaves the open page where it is; cookies or history close it.
        GTKTest.click(GTKTest.button(page.root, labelled: "MPay"))
        XCTAssertTrue(page.showsPage)
        dialog = try e.choose(.browser_clear_data)
        GTKTest.setActive(GTKTest.rows(dialog, titled: L10n.text(.browser_cookies)).first, false)
        GTKTest.setActive(GTKTest.rows(dialog, titled: L10n.text(.browser_history)).first, false)
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.browser_clear_selected)))
        XCTAssertEqual(e.engine.cleared.last, [true, false, false])
        XCTAssertTrue(page.showsPage)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(e.window) == nil }))
        dialog = try e.choose(.browser_clear_data)
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.browser_clear_selected)))
        XCTAssertEqual(e.engine.cleared.last, [true, true, true])
        XCTAssertFalse(page.showsPage)
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(e.window) == nil }))

        // Nothing chosen, or Cancel: nothing is removed.
        dialog = try e.choose(.browser_clear_data)
        rows = GTKTest.widgets(dialog, ofType: adw_switch_row_get_type())
        rows.forEach { GTKTest.setActive($0, false) }
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.browser_clear_selected)))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(e.window) == nil }))
        dialog = try e.choose(.browser_clear_data)
        GTKTest.click(GTKTest.button(dialog, labelled: L10n.text(.ui_cancel)))
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(e.window) == nil }))
        XCTAssertEqual(e.engine.cleared.count, 3)
    }

    func testANewBookmarkStartsFromTheOpenPage() throws {
        try GTKTest.require()
        let e = Embedded()
        defer { e.close() }
        let page = e.page!
        // From the launcher the editor is empty.
        var editor = try e.choose(.browser_bookmark_add)
        var fields = GTKTest.widgets(editor, ofType: adw_entry_row_get_type())
        XCTAssertEqual(fields.map { String(cString: gtk_editable_get_text($0.opaque)) }, ["", ""])
        GTKTest.dismissDialogs(e.window)

        GTKTest.click(GTKTest.button(page.root, labelled: "MSign"))
        e.engine.state = BrowserEngineState(address: "https://msign.gov.md/#/verify", title: "Verify a signature")
        GTKTest.pump()
        editor = try e.choose(.browser_bookmark_add)
        fields = GTKTest.widgets(editor, ofType: adw_entry_row_get_type())
        XCTAssertEqual(fields.map { String(cString: gtk_editable_get_text($0.opaque)) }, ["Verify a signature", "https://msign.gov.md/#/verify"])
        GTKTest.dismissDialogs(e.window)

        // A page's own document is not an address to keep.
        e.engine.state = BrowserEngineState(address: "about:blank", title: nil)
        GTKTest.pump()
        editor = try e.choose(.browser_bookmark_add)
        fields = GTKTest.widgets(editor, ofType: adw_entry_row_get_type())
        XCTAssertEqual(fields.map { String(cString: gtk_editable_get_text($0.opaque)) }, ["", ""])
    }
}

/// Stands in for the web view: records what the Browser page asks of it.
private final class FakeEngine: BrowserEngine {
    let widget: Widget = vbox(spacing: 0)
    var state = BrowserEngineState() { didSet { onState?() } }
    var onState: (() -> Void)?
    var onMessage: ((String?) -> Void)?
    var opened: [URL] = []
    var calls: [String] = []
    var cleared: [[Bool]] = []
    var blocked: [Bool] = []

    func open(_ url: URL) {
        opened.append(url)
        state.address = url.absoluteString
    }
    func goBack() { calls.append("back") }
    func goForward() { calls.append("forward") }
    func reload() { calls.append("reload") }
    func stop() { calls.append("stop") }
    func clear(cache: Bool, cookies: Bool, history: Bool, finished: @escaping () -> Void) {
        cleared.append([cache, cookies, history])
        finished()
    }
    func setBridgeNameBlocked(_ blocked: Bool) { self.blocked.append(blocked) }
}
