import CAdwaita
import Foundation

/// The GNOME launcher owns its shortcuts. GTK hands selected addresses to the default browser (OpenURI portal).
final class BrowserPage {
    let root: Widget
    let menuButton: Widget
    let readerStatus = ReaderStatusIndicator()
    let address = gtk_entry_new()!
    private let tiles = gtk_flow_box_new()!
    private let empty = label(L10n.text(.browser_bookmark_empty), classes: ["dim-label"])
    private let message = label("", classes: ["error"], wrap: true)
    private let bookmarks: BrowserBookmarks
    private let parent: () -> UnsafeMutablePointer<GtkWindow>?
    private let launch: (URL, UnsafeMutablePointer<GtkWindow>?, @escaping (String?) -> Void) -> Void
    private let canLaunch: Bool

    init(bookmarks: BrowserBookmarks, window: @escaping () -> UnsafeMutablePointer<GtkWindow>?,
         canLaunch: Bool = true,
         launch: @escaping (URL, UnsafeMutablePointer<GtkWindow>?, @escaping (String?) -> Void) -> Void = BrowserPage.launchURI) {
        self.bookmarks = bookmarks
        parent = window
        self.canLaunch = canLaunch
        self.launch = launch
        menuButton = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(menuButton.opaque, "user-bookmarks-symbolic")
        gtk_widget_set_tooltip_text(menuButton, L10n.text(.browser_bookmarks))
        setAccessibleLabel(menuButton, L10n.text(.browser_bookmarks))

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
        let content = vbox(spacing: 12, [label(L10n.text(.ui_browser), classes: ["title-1"]),
                                         label(L10n.text(.browser_default_hint), classes: ["dim-label"], wrap: true),
                                         controls, message, label(L10n.text(.browser_bookmarks), classes: ["title-3"]), tiles, empty])
        margins(content, 18)
        margins(readerStatus.root, 10)
        root = vbox(spacing: 0, [scrolledPage(content), readerStatus.root])
        onSignal(open, "clicked") { [weak self] in self?.openTypedAddress() }
        onSignal(address, "activate") { [weak self] in self?.openTypedAddress() }
        onSignal(address, "changed") { [weak self] in self?.showMessage(nil) }

        let popover = gtk_popover_new()!
        let actions = vbox(spacing: 3)
        margins(actions, 6)
        append(actions, button(L10n.text(.browser_bookmark_add), classes: ["flat"]) { [weak self] in
            gtk_popover_popdown(popover.cast())
            guard let self, let window = self.parent() else { return }
            self.presentEditor(nil, parent: window.widget) {}
        })
        append(actions, button(L10n.text(.browser_bookmark_manage), classes: ["flat"]) { [weak self] in
            gtk_popover_popdown(popover.cast())
            self?.presentManager()
        })
        gtk_popover_set_child(popover.cast(), actions)
        gtk_menu_button_set_popover(menuButton.opaque, popover.cast())
        refreshTiles()
        showMessage(bookmarks.loadFailed ? L10n.text(.browser_bookmark_write_failed) : nil)
    }

    private func showMessage(_ text: String?) {
        setLabel(message, text ?? "")
        setVisible(message, text != nil)
        if let text { announce(message, text) }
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
        launch(url, parent()) { [weak self] error in self?.showMessage(error) }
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
        for item in bookmarks.items {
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
        setVisible(empty, bookmarks.items.isEmpty)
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

    private func presentEditor(_ item: BrowserBookmark?, parent: Widget, changed: @escaping () -> Void) {
        let body = vbox(spacing: 12)
        margins(body, 16)
        let dialog = dialog(title: item == nil ? .browser_bookmark_add : .browser_bookmark_edit, body: body, height: 380)
        let name = adw_entry_row_new()!
        let url = adw_entry_row_new()!
        adw_preferences_row_set_title(name.cast(), L10n.text(.browser_bookmark_title))
        adw_preferences_row_set_title(url.cast(), L10n.text(.browser_address_label))
        gtk_editable_set_text(name.opaque, item?.title ?? "")
        gtk_editable_set_text(url.opaque, item?.url.absoluteString ?? "")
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
