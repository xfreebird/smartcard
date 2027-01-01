import CAdwaita
import Foundation
import MoldSignKit

/// AdwApplicationWindow: header bar with view switcher, banner, toasts, four pages (LNX-09, UX-07).
///
/// ```
/// AdwToolbarView
///  ├─ top:    AdwHeaderBar [re-read cards | AdwViewSwitcher | primary menu]
///  ├─ top:    AdwBanner (browser bridge could not bind its ports, or browsers cannot find it by name)
///  ├─ content AdwToastOverlay → AdwViewStack: Sign · Verify · Documents · Browser
///  └─ bottom: AdwViewSwitcherBar (revealed on narrow windows by an AdwBreakpoint)
/// ```
///
/// Card status is not a banner: the card wallet on Semnează / Card shows it (docs/10 §0.2), and the status
/// light goes to the Background portal (§0.1).
final class MainWindow {
    let window: UnsafeMutablePointer<GtkWindow>
    private let controller: AppController
    private let stack: OpaquePointer
    private let banner: OpaquePointer
    private let toasts: OpaquePointer
    private var bannerAction: (() -> Void)?

    // Pages are owned here: they observe the controller weakly.
    let signPage: SignPage
    let verifyPage: VerifyPage
    let activityPage: ActivityPage
    let browserPage: BrowserPage

    init(app: UnsafeMutablePointer<AdwApplication>, controller: AppController) {
        self.controller = controller
        let win = adw_application_window_new(app.cast())!
        window = win.cast()
        gtk_window_set_title(window, "eSemnBun")
        gtk_window_set_default_size(window, 960, 640)
        gtk_widget_set_size_request(win, 360, 420)

        var windowRef: UnsafeMutablePointer<GtkWindow>?
        let parent: () -> UnsafeMutablePointer<GtkWindow>? = { windowRef }

        // Pages
        signPage = SignPage(controller: controller, window: parent)
        verifyPage = VerifyPage(controller: controller, window: parent)
        activityPage = ActivityPage(controller: controller, window: parent)

        let library = BrowserBookmarks(storageURL: controller.isDemo ? nil : Store.bookmarksURL)
        #if canImport(CWebKitGTK)
        // The app's own browser (LNX-17). Fictional cards open nothing, so they get no web view either.
        let embedding: BrowserEmbedding? = controller.isDemo ? nil : BrowserEmbedding(
            makeEngine: {
                let language = L10n.language ?? Locale.current.language.languageCode?.identifier ?? "ro"
                return BrowserWebView(dataURL: Store.browserDataURL, cacheURL: Store.browserCacheURL,
                                      language: ["ro", "en", "ru"].contains(language) ? language : "ro", window: parent,
                                      handOver: { BrowserPage.launchURI($0, parent: parent()) { _ in } })
            },
            isExternal: { controller.settings.browserExternal },
            setExternal: { controller.setBrowserExternal($0) })
        #else
        let embedding: BrowserEmbedding? = nil
        #endif
        browserPage = BrowserPage(bookmarks: library, window: parent, canLaunch: !controller.isDemo, embedding: embedding,
                                  startBridge: { [weak controller] in controller?.setBridgeEnabled(true) },
                                  retryBridge: { [weak controller] in controller?.restartBridge() })

        stack = OpaquePointer(adw_view_stack_new()!)
        adw_view_stack_set_hhomogeneous(stack, 0)
        let pages: [(Widget, String, String, String)] = [
            (signPage.root, "sign", L10n.text(.ui_sign), "document-edit-symbolic"),
            (verifyPage.root, "verify", L10n.text(.ui_verify), "security-high-symbolic"),
            (activityPage.root, "activity", L10n.text(.ui_activity), "folder-documents-symbolic"),
            (browserPage.root, "browser", L10n.text(.ui_browser), "web-browser-symbolic"),
        ]
        for (widget, name, title, icon) in pages {
            adw_view_stack_add_titled_with_icon(stack, widget, name, title, icon)
        }

        let documentStack = stack
        signPage.onShowSignatures = { [weak activityPage] path in activityPage?.presentDetails(path) }
        signPage.onShowDocuments = { adw_view_stack_set_visible_child_name(documentStack, "activity") }
        activityPage.onVerify = { path in
            adw_view_stack_set_visible_child_name(documentStack, "verify")
            controller.verify(paths: [path])
        }

        // Header bar + switchers
        let switcher = adw_view_switcher_new()!
        adw_view_switcher_set_stack(switcher.opaque, stack)
        adw_view_switcher_set_policy(switcher.opaque, ADW_VIEW_SWITCHER_POLICY_WIDE)
        let header = adw_header_bar_new()!
        adw_header_bar_set_title_widget(header.opaque, switcher)

        let menu = g_menu_new()
        let section = g_menu_new()
        g_menu_append(section, L10n.text(.ui_preferences), "app.preferences")
        g_menu_append(section, L10n.text(.ui_about_esemnbun), "app.about")
        g_menu_append(section, L10n.text(.update_check), "app.check-updates")
        g_menu_append_section(menu, nil, section?.cast())
        let quitSection = g_menu_new()
        g_menu_append(quitSection, L10n.text(.ui_quit), "app.quit")
        g_menu_append_section(menu, nil, quitSection?.cast())
        let menuButton = gtk_menu_button_new()!
        gtk_menu_button_set_icon_name(menuButton.opaque, "open-menu-symbolic")
        gtk_menu_button_set_menu_model(menuButton.opaque, menu?.cast())
        gtk_menu_button_set_primary(menuButton.opaque, 1)   // F10
        gtk_widget_set_tooltip_text(menuButton, L10n.text(.ui_main_menu))
        setAccessibleLabel(menuButton, L10n.text(.ui_main_menu))
        adw_header_bar_pack_end(header.opaque, menuButton)
        adw_header_bar_pack_end(header.opaque, browserPage.menuButton)
        let bookmarkMenu = browserPage.menuButton
        setVisible(bookmarkMenu, false)
        onSignal(stack, "notify::visible-child-name") { [weak browserPage] _ in
            let active = adw_view_stack_get_visible_child_name(documentStack).map { String(cString: $0) } == "browser"
            setVisible(bookmarkMenu, active)
            if !active { browserPage?.cancelHUB() }
        }
        // Where the card is: in a reader, or on a paired phone (PS-12). A window-level choice, so it sits in the
        // header bar; it concerns signing only, so it shows on the Sign page.
        let readerSource = Self.sourceToggle("auth-smartcard-symbolic", L10n.text(.phone_source_reader_short))
        // The short word keeps the page names whole at the default width; the full one is a hover away.
        gtk_widget_set_tooltip_text(readerSource.button, L10n.text(.phone_source_reader))
        setAccessibleLabel(readerSource.button, L10n.text(.phone_source_reader))
        let phoneSource = Self.sourceToggle("phone-symbolic", L10n.text(.phone_source_phone))
        // The phone is not only an NFC reader: say what it can sign with.
        gtk_widget_set_tooltip_text(phoneSource.button, L10n.text(.phone_source_detail))
        gtk_toggle_button_set_group(phoneSource.button.cast(), readerSource.button.cast())
        let source = hbox(classes: ["linked", "source-switch"], [readerSource.button, phoneSource.button])
        setAccessibleLabel(source, L10n.text(.phone_source_label))
        gtk_widget_set_margin_end(source, 12)   // apart from the view switcher at the default width
        adw_header_bar_pack_start(header.opaque, source)
        let sourceLabels = [readerSource.label, phoneSource.label]
        var syncingSource = false
        let syncSource = {
            syncingSource = true
            gtk_toggle_button_set_active((controller.usesPhone ? phoneSource : readerSource).button.cast(), 1)
            syncingSource = false
            setSensitive(source, !controller.isSigning)
            let page = adw_view_stack_get_visible_child_name(documentStack).map { String(cString: $0) } ?? "sign"
            setVisible(source, controller.offersPhone && page == "sign" && !controller.showsOnlyResults)
        }
        onSignal(phoneSource.button, "toggled") {
            guard !syncingSource else { return }
            controller.setSigningSource(phone: gtk_toggle_button_get_active(phoneSource.button.cast()) != 0)
            syncSource()   // a refused change (signing in progress) snaps back
        }
        onSignal(stack, "notify::visible-child-name") { _ in syncSource() }
        // Nothing looks for the phone behind a closed window.
        onSignal(win, "notify::visible") { _ in controller.setWindowVisible(gtk_widget_get_visible(win) != 0) }

        // docs/10 §0.2: re-read is a card context-menu action plus a small toolbar button
        let reread = iconButton("view-refresh-symbolic", tooltip: L10n.text(.ui_read_the_cards_again)) { controller.retryCard() }
        adw_header_bar_pack_start(header.opaque, reread)
        g_object_unref(section?.raw)
        g_object_unref(quitSection?.raw)
        g_object_unref(menu?.raw)

        banner = OpaquePointer(adw_banner_new("")!)

        toasts = OpaquePointer(adw_toast_overlay_new()!)
        adw_toast_overlay_set_child(toasts, stack.widget)

        let switcherBar = adw_view_switcher_bar_new()!
        adw_view_switcher_bar_set_stack(switcherBar.opaque, stack)
        addClasses(switcherBar, ["compact-navigation"])

        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, header)
        adw_toolbar_view_add_top_bar(toolbar.opaque, banner.widget)
        adw_toolbar_view_set_content(toolbar.opaque, toasts.widget)
        adw_toolbar_view_add_bottom_bar(toolbar.opaque, switcherBar)
        adw_application_window_set_content(win.cast(), toolbar)

        // Narrow windows: switcher moves from the header to the bottom bar (GNOME HIG adaptive pattern);
        // narrower still, the wallet draws compact cards (260 × 164 instead of 340 × 214). Before that, the
        // source switch drops its words and keeps the icons (the last matching breakpoint wins, so each
        // narrower one repeats it).
        for (query, movesSwitcher, compactCards) in [("max-width: 940sp", false, false), ("max-width: 550sp", true, false),
                                                     ("max-width: 420sp", true, true)] {
            guard let condition = adw_breakpoint_condition_parse(query) else { continue }
            let breakpoint = adw_breakpoint_new(condition)!
            for word in sourceLabels { setBreakpointBool(breakpoint, word, "visible", false) }
            if movesSwitcher {
                setBreakpointBool(breakpoint, switcherBar, "reveal", true)
                setBreakpointBool(breakpoint, switcher, "visible", false)
            }
            if compactCards {
                let wallets = [signPage.wallet]
                let signing = signPage
                onSignal(breakpoint, "apply") { wallets.forEach { $0.setCompact(true) }; signing.setCompact(true) }
                onSignal(breakpoint, "unapply") { wallets.forEach { $0.setCompact(false) }; signing.setCompact(false) }
            }
            adw_application_window_add_breakpoint(win.cast(), breakpoint)
        }

        windowRef = window
        onSignal(banner, "button-clicked") { [weak self] in self?.bannerAction?() }
        controller.observe { [weak self] in
            guard let self else { return }
            self.renderBanner()
            self.browserPage.setHUBReaders(self.controller.hubReaders, phone: self.controller.phone.liveSession)
            self.browserPage.readerStatus.update(self.controller.statusLight)
            self.browserPage.setBridgeNameBlocked(self.controller.bridgeState == .running && self.controller.bridgeNameBlocked)
            self.browserPage.setBridge(self.controller.isDemo ? .hidden
                : BridgeNotice.Content(enabled: self.controller.settings.bridgeEnabled, state: self.controller.bridgeState))
            syncSource()
            // Re-reading concerns the readers.
            setVisible(reread, !self.controller.usesPhone)
        }
    }

    /// One half of the "Card reader | Phone" switch: icon and word; narrow windows keep the icon (tooltip and
    /// accessible name say the same).
    private static func sourceToggle(_ icon: String, _ text: String) -> (button: Widget, label: Widget) {
        let word = label(text)
        let toggle = gtk_toggle_button_new()!
        gtk_button_set_child(toggle.cast(), hbox(spacing: 6, [image(icon), word]))
        gtk_widget_set_tooltip_text(toggle, text)
        setAccessibleLabel(toggle, text)
        return (toggle, word)
    }

    /// Sign is open in a window that is shown.
    var showsSignPage: Bool { visiblePage == "sign" && gtk_widget_get_mapped(window.widget) != 0 }

    var visiblePage: String {
        adw_view_stack_get_visible_child_name(stack).map { String(cString: $0) } ?? "sign"
    }

    func show(page: String) {
        #if MOLDSIGN_DEMO
        if controller.isDemo, DemoMode.screenshotCapture, page == "saved-cards" || page == "details" {
            after(milliseconds: 800) { [weak self] in
                guard let self else { return }
                if page == "saved-cards" {
                    showSavedCards(parent: self.window.widget, controller: self.controller)
                } else {
                    showIdentityDetails(parent: self.window.widget, controller: self.controller,
                                        usingPhone: self.controller.usesPhone)
                }
            }
            return
        }
        #endif
        if page == "card" {
            presentCardSettings(parent: window.cast(), controller: controller)
        } else if page == "settings" {
            presentPreferences(parent: window.cast(), controller: controller)
        } else {
            adw_view_stack_set_visible_child_name(stack, page)
        }
    }

    func present() {
        gtk_window_present(window)
    }

    func toast(_ text: String) {
        let toast = adw_toast_new(escapeMarkup(text))
        adw_toast_set_timeout(toast, 5)
        // Under an open dialog the window's own toasts cannot be read.
        let dialog = adw_application_window_get_visible_dialog(window.cast())
        adw_toast_overlay_add_toast(dialog.flatMap { Self.toastOverlay(in: $0.widget) } ?? toasts, toast)
    }

    private static func toastOverlay(in widget: Widget) -> OpaquePointer? {
        if g_type_check_instance_is_a(widget.cast(GTypeInstance.self), adw_toast_overlay_get_type()) != 0 { return widget.opaque }
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            if let found = toastOverlay(in: current) { return found }
            child = gtk_widget_get_next_sibling(current)
        }
        return nil
    }

    /// Outcome toast with one action ("Document semnat" · "Arată").
    func toast(_ text: String, button: String, action: @escaping () -> Void) {
        let toast = adw_toast_new(escapeMarkup(text))
        adw_toast_set_timeout(toast, 6)
        adw_toast_set_button_label(toast, button)
        onSignal(toast!, "button-clicked") { action() }
        adw_toast_overlay_add_toast(toasts, toast)
    }

    /// A browser bridge that could not bind its ports (the vendor suite holds them). Card problems are shown by
    /// the wallet instead (docs/10 §0.2).
    private func renderBanner() {
        var title: String?
        var buttonLabel: String?
        bannerAction = nil
        if controller.settings.bridgeEnabled, controller.bridgeState == .portBusy {
            title = localized(.linux_bridge_ports_banner, String(MoldSignServer.defaultHTTPPort), String(MoldSignServer.defaultHTTPSPort))
            buttonLabel = L10n.text(.linux_vendor_resolve)
            bannerAction = { [weak self] in self?.resolveBridgeConflict() }
        } else if controller.settings.bridgeEnabled, controller.bridgeState == .identityRequired {
            title = controller.bridgeState.description
            buttonLabel = L10n.text(.ui_import)
            bannerAction = { [weak self] in
                guard let self else { return }
                chooseBridgeIdentity(parent: self.window.cast(), controller: self.controller)
            }
        } else if controller.settings.bridgeEnabled, controller.bridgeState == .running, controller.bridgeNameBlocked {
            // The bridge runs, but browsers cannot find it by name on this network (LNX-16).
            title = L10n.text(.bridge_name_blocked)
            buttonLabel = L10n.text(.bridge_name_how_to_fix)
            bannerAction = { [weak self] in
                guard let self else { return }
                presentBridgeNameHelp(parent: self.window.cast(), controller: self.controller) { [weak self] in self?.toast($0) }
            }
        }
        adw_banner_set_title(banner, escapeMarkup(title ?? ""))
        adw_banner_set_button_label(banner, buttonLabel)
        adw_banner_set_revealed(banner, title == nil ? 0 : 1)
    }

    private func resolveBridgeConflict() {
        // /proc may be unavailable inside a sandbox; absence of a match must never kill an unknown process.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let listeners = VendorPortConflict.listeners()
            onMain {
                guard let self, self.controller.bridgeState == .portBusy else { return }
                guard !listeners.isEmpty else {
                    self.toast(L10n.text(.linux_vendor_unknown))
                    self.controller.restartBridge()
                    return
                }
                presentConfirmDialog(parent: self.window.cast(), heading: L10n.text(.linux_vendor_quit_title),
                                     body: L10n.text(.linux_vendor_quit_body), action: L10n.text(.linux_vendor_quit_action)) { approved in
                    guard approved else { return }
                    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                        VendorPortConflict.requestQuit(listeners)
                        Thread.sleep(forTimeInterval: 1)
                        onMain { self?.controller.restartBridge() }
                    }
                }
            }
        }
    }
}

/// `adw_breakpoint_add_setter` with a boolean GValue (the setters API is variadic in C).
private func setBreakpointBool(_ breakpoint: GPointer, _ object: GPointer, _ property: String, _ value: Bool) {
    var v = GValue()
    g_value_init(&v, g_type_from_name("gboolean"))
    g_value_set_boolean(&v, value ? 1 : 0)
    adw_breakpoint_add_setter(breakpoint.opaque, object.object, property, &v)
    g_value_unset(&v)
}
