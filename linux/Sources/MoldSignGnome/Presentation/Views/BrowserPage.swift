import CAdwaita
import Foundation
import MoldSignKit

/// The Browser page: a launcher of saved addresses, and the app's own browser where WebKitGTK is present
/// (LNX-17). The person chooses where a launcher address opens: in the app, or in the default browser (GTK's
/// URI launcher, the OpenURI portal in Flatpak). Once a page is open in the app, addresses typed above it and
/// bookmarks open there too.
final class BrowserPage {
    let root: Widget
    let menuButton: Widget
    let readerStatus = ReaderStatusIndicator()
    /// The launcher's address field.
    let address = gtk_entry_new()!
    /// The address field above an open page.
    let location = gtk_entry_new()!
    private let stack = gtk_stack_new()!
    private let tiles = gtk_flow_box_new()!
    private let empty = label(L10n.text(.browser_bookmark_empty), classes: ["dim-label"])
    private let message = label("", classes: ["error"], wrap: true)
    private let pageMessage = label("", classes: ["error"], wrap: true)
    private let hint = label(L10n.text(.browser_default_hint), classes: ["dim-label"], wrap: true)
    private let back: Widget
    private let forward: Widget
    private let reload: Widget
    private let progress = gtk_progress_bar_new()!
    private let pageBox = vbox(spacing: 0)
    private let bookmarks: BrowserBookmarks
    private let parent: () -> UnsafeMutablePointer<GtkWindow>?
    private let launch: (URL, UnsafeMutablePointer<GtkWindow>?, @escaping (String?) -> Void) -> Void
    private let canLaunch: Bool
    private let embedding: BrowserEmbedding?
    private var engine: BrowserEngine?
    private var nameBlocked = false
    private var hubPhone: PhoneSignerComputerSession?
    private var hasHUB: Bool { !hubReaders.isEmpty || hubPhone?.supportsHUB == true }
    private var hubReaders: [HUBReader] = []
    private var hubDialog: HUBLoginDialog?
    private let hubLogin = gtk_button_new_with_label(L10n.text(.hub_cei_login))!
    /// Above the bookmarks, and above an open page.
    private let notices: [BridgeNotice]

    /// A page is open in the app's own browser (the launcher is hidden).
    var showsPage: Bool {
        gtk_stack_get_visible_child_name(stack.opaque).map { String(cString: $0) } == "page"
    }

    init(bookmarks: BrowserBookmarks, window: @escaping () -> UnsafeMutablePointer<GtkWindow>?,
         canLaunch: Bool = true, embedding: BrowserEmbedding? = nil,
         startBridge: @escaping () -> Void = {}, retryBridge: @escaping () -> Void = {},
         launch: @escaping (URL, UnsafeMutablePointer<GtkWindow>?, @escaping (String?) -> Void) -> Void = BrowserPage.launchURI) {
        self.bookmarks = bookmarks
        parent = window
        self.canLaunch = canLaunch
        self.embedding = canLaunch ? embedding : nil
        self.launch = launch
        notices = [BridgeNotice(start: startBridge, retry: retryBridge), BridgeNotice(start: startBridge, retry: retryBridge)]
        menuButton = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(menuButton.opaque, "user-bookmarks-symbolic")
        gtk_widget_set_tooltip_text(menuButton, L10n.text(.browser_bookmarks))
        setAccessibleLabel(menuButton, L10n.text(.browser_bookmarks))
        var engineActions: (back: () -> Void, forward: () -> Void, reload: () -> Void) = ({}, {}, {})
        back = iconButton("go-previous-symbolic", tooltip: L10n.text(.ui_back)) { engineActions.back() }
        forward = iconButton("go-next-symbolic", tooltip: L10n.text(.ui_forward)) { engineActions.forward() }
        reload = iconButton("view-refresh-symbolic", tooltip: L10n.text(.ui_reload)) { engineActions.reload() }

        // The launcher
        let controls = hbox(spacing: 8)
        gtk_entry_set_placeholder_text(address.cast(), L10n.text(.browser_enter_address))
        gtk_entry_set_input_purpose(address.cast(), GTK_INPUT_PURPOSE_URL)
        setAccessibleLabel(address, L10n.text(.browser_address_label))
        gtk_widget_set_hexpand(address, 1)
        append(controls, address)
        let open = gtk_button_new_with_label(L10n.text(.ui_open))!
        append(controls, open)
        setSensitive(open, canLaunch)
        gtk_flow_box_set_selection_mode(tiles.opaque, GTK_SELECTION_NONE)
        gtk_flow_box_set_min_children_per_line(tiles.opaque, 1)
        gtk_flow_box_set_max_children_per_line(tiles.opaque, 2)
        gtk_flow_box_set_homogeneous(tiles.opaque, 1)
        gtk_flow_box_set_column_spacing(tiles.opaque, 8)
        gtk_flow_box_set_row_spacing(tiles.opaque, 8)
        let title = label(L10n.text(.ui_browser), classes: ["title-1"])
        gtk_widget_set_hexpand(title, 1)
        let heading = hbox(spacing: 12, [title])
        let content = vbox(spacing: 12, [heading, notices[0].root, hint, controls, message,
                                         label(L10n.text(.browser_bookmarks), classes: ["title-3"]), tiles, empty])
        margins(content, 18)
        setVisible(hubLogin, false)
        gtk_widget_set_halign(hubLogin, GTK_ALIGN_CENTER)
        margins(hubLogin, 6)

        // An open page: where it is, and the page
        gtk_entry_set_input_purpose(location.cast(), GTK_INPUT_PURPOSE_URL)
        setAccessibleLabel(location, L10n.text(.browser_address_label))
        gtk_widget_set_hexpand(location, 1)
        let home = iconButton("view-grid-symbolic", tooltip: L10n.text(.browser_home)) {}
        let bar = hbox(spacing: 4, [back, forward, reload, location, home])
        margins(bar, 6)
        addClasses(progress, ["osd"])
        setVisible(progress, false)
        setVisible(pageMessage, false)
        margins(pageMessage, 8)
        margins(notices[1].root, 8)
        for child in [bar, progress, notices[1].root, pageMessage, hubLogin] { append(pageBox, child) }

        gtk_stack_add_named(stack.opaque, scrolledPage(content), "launcher")
        gtk_stack_add_named(stack.opaque, pageBox, "page")
        gtk_widget_set_vexpand(stack, 1)
        margins(readerStatus.root, 10)
        root = vbox(spacing: 0, [stack, readerStatus.root])

        if let embedding = self.embedding {
            // Where a launcher address opens. A choice of the person, kept between runs.
            let inApp = gtk_toggle_button_new_with_label(L10n.text(.browser_in_app))!
            let outside = gtk_toggle_button_new_with_label(L10n.text(.browser_external))!
            gtk_toggle_button_set_group(outside.cast(), inApp.cast())
            gtk_toggle_button_set_active((embedding.isExternal() ? outside : inApp).cast(), 1)
            let choice = hbox(classes: ["linked"], [inApp, outside])
            gtk_widget_set_valign(choice, GTK_ALIGN_CENTER)
            setAccessibleLabel(choice, L10n.text(.ui_browser))
            append(heading, choice)
            setVisible(hint, embedding.isExternal())
            onSignal(outside, "toggled") { [weak self] in
                let external = gtk_toggle_button_get_active(outside.cast()) != 0
                guard external != embedding.isExternal() else { return }
                embedding.setExternal(external)
                if let self {
                    setVisible(self.hint, external)
                    self.refreshTiles()
                }
            }
        }
        engineActions = ({ [weak self] in self?.engine?.goBack() }, { [weak self] in self?.engine?.goForward() }, { [weak self] in
            guard let engine = self?.engine else { return }
            if engine.state.loading { engine.stop() } else { engine.reload() }
        })
        onSignal(hubLogin, "clicked") { [weak self] in self?.beginHUB() }
        onSignal(root, "unmap") { [weak self] in self?.cancelHUB() }
        onSignal(home, "clicked") { [weak self] in self?.showLauncher() }
        onSignal(open, "clicked") { [weak self] in self?.openTypedAddress() }
        onSignal(address, "activate") { [weak self] in self?.openTypedAddress() }
        onSignal(address, "changed") { [weak self] in self?.showMessage(nil) }
        onSignal(location, "activate") { [weak self] in
            guard let self else { return }
            self.open(String(cString: gtk_editable_get_text(self.location.opaque)))
        }

        let popover = gtk_popover_new()!
        let actions = vbox(spacing: 3)
        margins(actions, 6)
        append(actions, button(L10n.text(.browser_bookmark_add), classes: ["flat"]) { [weak self] in
            gtk_popover_popdown(popover.cast())
            guard let self, let window = self.parent() else { return }
            self.presentEditor(nil, draft: self.openPage, parent: window.widget) {}
        })
        append(actions, button(L10n.text(.browser_bookmark_manage), classes: ["flat"]) { [weak self] in
            gtk_popover_popdown(popover.cast())
            self?.presentManager()
        })
        if self.embedding != nil {
            append(actions, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!)
            append(actions, button(L10n.text(.browser_clear_data), classes: ["flat"]) { [weak self] in
                gtk_popover_popdown(popover.cast())
                self?.presentClearData()
            })
        }
        gtk_popover_set_child(popover.cast(), actions)
        gtk_menu_button_set_popover(menuButton.opaque, popover.cast())
        refreshTiles()
        showMessage(bookmarks.loadFailed ? L10n.text(.browser_bookmark_write_failed) : nil)
    }

    private func showMessage(_ text: String?) {
        for target in [message, pageMessage] {
            setLabel(target, text ?? "")
            setVisible(target, text != nil)
        }
        if let text { announce(showsPage ? pageMessage : message, text) }
    }

    private func openTypedAddress() {
        let value = String(cString: gtk_editable_get_text(address.opaque))
        open(value)
    }

    private func open(_ address: String) {
        guard canLaunch else { return }
        guard let url = BrowserBookmark.webURL(address) else {
            showMessage(L10n.text(.ui_enter_a_valid_web_address_https))
            return
        }
        showMessage(nil)
        // From the launcher the person's choice decides; above an open page everything opens in that view.
        if let embedding, showsPage || !embedding.isExternal() {
            show(url)
        } else {
            launch(url, parent()) { [weak self] error in self?.showMessage(error) }
        }
    }

    // MARK: - The app's own browser

    /// The title and address of the page that is open, for a new bookmark.
    private var openPage: (title: String, address: String)? {
        guard showsPage, let state = engine?.state, let address = state.address,
              BrowserBookmark.webURL(address) != nil else { return nil }
        return (state.title ?? "", address)
    }

    func setHUBReaders(_ readers: [HUBReader], phone: PhoneSignerComputerSession? = nil) {
        let eligible = phone?.supportsHUB == true ? phone : nil
        if hubPhone !== eligible { cancelHUB() }
        if readers.map({ $0.key }) != hubReaders.map({ $0.key }) { cancelHUB() }
        let changed = hubReaders.isEmpty != readers.isEmpty || hubPhone !== eligible
        hubPhone = eligible
        hubReaders = readers
        if changed { refreshTiles() }
        refreshHUB()
    }

    private var hubPage: URL? {
        guard showsPage, hasHUB, let state = engine?.state, !state.loading,
              let address = state.address, let url = URL(string: address), RomanianHUB.offersLogin(at: url) else { return nil }
        return url
    }

    private func refreshHUB() {
        let page = hubPage
        if let dialog = hubDialog, !dialog.attempt.matches(dialog.attempt, page: page) { cancelHUB() }
        setVisible(hubLogin, page != nil)
    }

    func cancelHUB() {
        let previous = hubDialog
        hubDialog = nil
        previous?.cancel()
    }

    private func beginHUB() {
        guard hubDialog == nil, let window = parent(), let attempt = RomanianHUB.Attempt(page: hubPage) else { return }
        let login = HUBLoginDialog(attempt: attempt) { [weak self] destination in
            guard let self, self.hubDialog?.attempt.id == attempt.id else { return }
            self.hubDialog = nil
            guard let destination, attempt.matches(attempt, page: self.hubPage) else { return }
            self.show(destination)
        }
        hubDialog = login
        login.present(readers: hubReaders, phone: hubPhone, parent: window.widget)
    }

    private func show(_ url: URL) {
        cancelHUB()
        guard let engine = ensureEngine() else { return }
        gtk_editable_set_text(location.opaque, url.absoluteString)
        gtk_stack_set_visible_child_name(stack.opaque, "page")
        engine.open(url)
        renderPage()
    }

    /// The web view is made when the first page is opened: until then the app starts no web processes.
    private func ensureEngine() -> BrowserEngine? {
        if let engine { return engine }
        guard let embedding else { return nil }
        let engine = embedding.makeEngine()
        engine.onState = { [weak self] in self?.renderPage() }
        engine.onMessage = { [weak self] text in self?.showMessage(text) }
        engine.setBridgeNameBlocked(nameBlocked)
        append(pageBox, engine.widget)
        self.engine = engine
        return engine
    }

    private func showLauncher() {
        cancelHUB()
        showMessage(nil)
        gtk_editable_set_text(address.opaque, "")
        gtk_stack_set_visible_child_name(stack.opaque, "launcher")
    }

    private func renderPage() {
        refreshHUB()
        guard let state = engine?.state else { return }
        setSensitive(back, state.canGoBack)
        setSensitive(forward, state.canGoForward)
        gtk_button_set_icon_name(reload.cast(), state.loading ? "process-stop-symbolic" : "view-refresh-symbolic")
        let reloadLabel = L10n.text(state.loading ? .ui_cancel : .ui_reload)
        gtk_widget_set_tooltip_text(reload, reloadLabel)
        setAccessibleLabel(reload, reloadLabel)
        setVisible(progress, state.loading)
        gtk_progress_bar_set_fraction(progress.opaque, state.progress)
        // Never under the person's typing.
        let typing = gtk_widget_get_state_flags(location).rawValue & GTK_STATE_FLAG_FOCUS_WITHIN.rawValue != 0
        if !typing, let address = state.address, !address.isEmpty, address != "about:blank" {
            gtk_editable_set_text(location.opaque, address)
        }
    }

    /// Whether sites can reach the card at all, and if not, how to start the connection.
    func setBridge(_ content: BridgeNotice.Content) {
        for notice in notices { notice.show(content) }
    }

    /// The bridge runs and this network does not lead its name here: pages in the app get their own way to it.
    func setBridgeNameBlocked(_ blocked: Bool) {
        nameBlocked = blocked
        engine?.setBridgeNameBlocked(blocked)
    }

    private func presentClearData() {
        guard let window = parent(), embedding != nil else { return }
        let body = vbox(spacing: 14)
        margins(body, 16)
        let dialog = dialog(title: .browser_clear_data, body: body, height: 330)
        let rows = [L10n.Key.browser_cache, .browser_cookies, .browser_history].map { key -> Widget in
            let row = adw_switch_row_new()!
            adw_preferences_row_set_title(row.cast(), L10n.text(key))
            adw_switch_row_set_active(row.opaque, 1)
            return row
        }
        let form = boxedList()
        rows.forEach { gtk_list_box_append(form.opaque, $0) }
        append(body, form)
        append(body, label(L10n.text(.browser_data_reset_note), classes: ["dim-label", "caption"], wrap: true))
        let actions = hbox(spacing: 8)
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        append(actions, button(L10n.text(.ui_cancel)) { adw_dialog_close(dialog) })
        let clear = button(L10n.text(.browser_clear_selected), classes: ["destructive-action"]) { [weak self] in
            let chosen = rows.map { adw_switch_row_get_active($0.opaque) != 0 }
            adw_dialog_close(dialog)
            // Data of earlier runs is on disk even when no page was opened in this one.
            guard let self, chosen.contains(true), let engine = self.ensureEngine() else { return }
            if chosen[1] || chosen[2] { self.showLauncher() }
            engine.clear(cache: chosen[0], cookies: chosen[1], history: chosen[2]) {}
        }
        append(actions, clear)
        append(body, actions)
        adw_dialog_present(dialog, window.widget)
    }

    static func launchURI(_ url: URL, parent: UnsafeMutablePointer<GtkWindow>?, finished: @escaping (String?) -> Void) {
        let launcher = gtk_uri_launcher_new(url.absoluteString)
        let (callback, data) = asyncReady { result in
            var error: UnsafeMutablePointer<GError>?
            _ = gtk_uri_launcher_launch_finish(launcher, result, &error)
            finished(takeError(error))
            g_object_unref(launcher?.raw)
        }
        gtk_uri_launcher_launch(launcher, parent, nil, callback, data)
    }

    private typealias IconChoice = (id: String, name: L10n.Key, symbol: String)
    private static let icons: [IconChoice] = [
        ("globe", .browser_bookmark_icon_globe, "web-browser-symbolic"),
        ("bookmark", .browser_bookmark_icon_bookmark, "user-bookmarks-symbolic"),
        ("document", .browser_bookmark_icon_document, "text-x-generic-symbolic"),
        ("person", .browser_bookmark_icon_person, "avatar-default-symbolic"),
        ("building", .browser_bookmark_icon_building, "go-home-symbolic"),
        ("star", .browser_bookmark_icon_star, "starred-symbolic"),
    ]

    private func artwork(_ item: BrowserBookmark, size: Int32) -> Widget {
        if item.icon == "website", let url = bookmarks.catalog.artwork(for: item.id) {
            let file = g_file_new_for_path(url.path)!
            let fileIcon = g_file_icon_new(file)!
            let widget = gtk_image_new_from_gicon(fileIcon)!
            gtk_image_set_pixel_size(widget.opaque, size)
            g_object_unref(fileIcon.raw)
            g_object_unref(file.raw)
            return widget
        }
        return image(Self.icons.first(where: { $0.id == item.icon })?.symbol ?? "web-browser-symbolic", size: size)
    }

    private func refreshTiles() {
        while let child = gtk_widget_get_first_child(tiles) { gtk_flow_box_remove(tiles.opaque, child) }
        var items = bookmarks.items
        if hasHUB, embedding?.isExternal() == false,
           !items.contains(where: { $0.url == RomanianHUB.loginPage }) {
            items.append(BrowserBookmark(id: "hub-mai", title: RomanianHUB.title, url: RomanianHUB.loginPage, icon: "person"))
        }
        for item in items {
            let tile = gtk_button_new()!
            let title = label(item.title, classes: ["heading"])
            let host = label(item.url.host ?? item.url.absoluteString, classes: ["caption", "dim-label"])
            gtk_label_set_ellipsize(title.opaque, PANGO_ELLIPSIZE_END)
            gtk_label_set_ellipsize(host.opaque, PANGO_ELLIPSIZE_END)
            gtk_label_set_width_chars(title.opaque, 6)
            gtk_label_set_width_chars(host.opaque, 6)
            let body = hbox(spacing: 12, [artwork(item, size: 32), vbox(spacing: 3, [title, host])])
            margins(body, 8)
            gtk_button_set_child(tile.cast(), body)
            addClasses(tile, ["card"])
            setAccessibleLabel(tile, "\(item.title), \(item.url.absoluteString)")
            setSensitive(tile, canLaunch)
            gtk_widget_set_tooltip_text(tile, item.url.absoluteString)
            onSignal(tile, "clicked") { [weak self] in self?.open(item.url.absoluteString) }
            gtk_flow_box_insert(tiles.opaque, tile, -1)
        }
        setVisible(empty, items.isEmpty)
    }

    private func dialog(title: L10n.Key, body: Widget, height: Int32) -> UnsafeMutablePointer<AdwDialog> {
        let dialog = adw_dialog_new()!
        adw_dialog_set_title(dialog, L10n.text(title))
        adw_dialog_set_content_width(dialog, 440)
        adw_dialog_set_content_height(dialog, height)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
        adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(body))
        adw_dialog_set_child(dialog, toolbar)
        return dialog
    }

    private func presentManager() {
        guard let window = parent() else { return }
        let list = vbox(spacing: 8)
        let body = vbox(spacing: 14)
        margins(body, 16)
        let dialog = dialog(title: .browser_bookmark_manage, body: body, height: 460)
        func render() {
            clearBox(list)
            if bookmarks.items.isEmpty { append(list, label(L10n.text(.browser_bookmark_empty), classes: ["dim-label"])) }
            for item in bookmarks.items {
                let edit = iconButton("document-edit-symbolic", tooltip: L10n.text(.browser_bookmark_edit)) { [weak self] in
                    self?.presentEditor(item, parent: dialog.widget, changed: render)
                }
                setAccessibleLabel(edit, L10n.text(.browser_bookmark_edit) + ", " + item.title)
                let row = actionRow(title: item.title, subtitle: item.url.absoluteString, suffix: [edit])
                adw_action_row_add_prefix(row.cast(), artwork(item, size: 24))
                adw_action_row_set_activatable_widget(row.cast(), edit)
                let group = boxedList()
                gtk_list_box_append(group.opaque, row)
                append(list, group)
            }
        }
        append(body, button(L10n.text(.browser_bookmark_add)) { [weak self] in
            self?.presentEditor(nil, parent: dialog.widget, changed: render)
        })
        append(body, list)
        render()
        adw_dialog_present(dialog, window.widget)
    }

    /// - Parameter draft: for a new bookmark, the page that is open in the app.
    private func presentEditor(_ item: BrowserBookmark?, draft: (title: String, address: String)? = nil, parent: Widget,
                               changed: @escaping () -> Void) {
        let body = vbox(spacing: 12)
        margins(body, 16)
        let dialog = dialog(title: item == nil ? .browser_bookmark_add : .browser_bookmark_edit, body: body, height: 380)
        let name = adw_entry_row_new()!
        let url = adw_entry_row_new()!
        adw_preferences_row_set_title(name.cast(), L10n.text(.browser_bookmark_title))
        adw_preferences_row_set_title(url.cast(), L10n.text(.browser_address_label))
        gtk_editable_set_text(name.opaque, item?.title ?? draft?.title ?? "")
        gtk_editable_set_text(url.opaque, item?.url.absoluteString ?? draft?.address ?? "")
        adw_entry_row_set_input_purpose(url.cast(), GTK_INPUT_PURPOSE_URL)
        let icons = adw_combo_row_new()!
        adw_preferences_row_set_title(icons.cast(), L10n.text(.browser_bookmark_icon))
        var choices = Self.icons
        if let item, bookmarks.catalog.artwork(for: item.id) != nil {
            choices.insert(("website", .browser_website_icon, ""), at: 0)
        }
        withCStringArray(choices.map { L10n.text($0.name) }) { strings in
            let model = gtk_string_list_new(strings)!
            adw_combo_row_set_model(icons.cast(), model.opaque)
            g_object_unref(model.raw)
        }
        adw_combo_row_set_selected(icons.cast(), UInt32(choices.firstIndex { $0.id == item?.icon } ?? 0))
        let form = boxedList()
        [name, url, icons].forEach { gtk_list_box_append(form.opaque, $0) }
        append(body, form)
        let error = label("", classes: ["error"], wrap: true)
        setVisible(error, false)
        append(body, error)
        func fail(_ problem: Error) {
            let key: L10n.Key
            switch problem {
            case BrowserBookmarks.Failure.invalid: key = .browser_bookmark_invalid
            case BrowserBookmarks.Failure.duplicate: key = .browser_bookmark_duplicate
            default: key = .browser_bookmark_write_failed
            }
            setLabel(error, L10n.text(key))
            setVisible(error, true)
            announce(error, L10n.text(key))
        }
        func complete() {
            refreshTiles()
            changed()
            adw_dialog_close(dialog)
        }
        let actions = hbox(spacing: 8)
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        append(actions, button(L10n.text(.ui_cancel)) { adw_dialog_close(dialog) })
        append(actions, button(L10n.text(.browser_bookmark_save), classes: ["suggested-action"]) {
            do {
                try self.bookmarks.save(existing: item, title: String(cString: gtk_editable_get_text(name.opaque)),
                                        address: String(cString: gtk_editable_get_text(url.opaque)),
                                        icon: choices[Int(adw_combo_row_get_selected(icons.cast()))].id)
                complete()
            } catch { fail(error) }
        })
        append(body, actions)
        if let item {
            append(body, button(L10n.text(.ui_delete), classes: ["destructive-action"]) {
                presentConfirmDialog(parent: dialog.widget, heading: L10n.text(.browser_remove_bookmark),
                                     body: item.title, action: L10n.text(.ui_delete), defaultApprove: false,
                                     destructive: true) { approved in
                    guard approved else { return }
                    do { try self.bookmarks.remove(item); complete() } catch { fail(error) }
                }
            })
        }
        adw_dialog_present(dialog, parent)
    }
}
