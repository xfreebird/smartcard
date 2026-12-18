#if canImport(CWebKitGTK)
import CAdwaita
import CWebKitGTK
import Foundation

/// The web view of the app's own browser (LNX-17): WebKitGTK with one session kept on disk, so a sign-in on a
/// portal survives a restart. Pages reach the bridge as in any browser and meet the same consent.
///
/// The view says the app's language as its own (`Accept-Language` and `navigator.language`), so no script
/// touches a page; it keeps WebKitGTK's own user agent. Pop-ups open in the same view. Nothing but a clicked
/// mail or phone link starts another program.
final class BrowserWebView: BrowserEngine {
    let widget: Widget = vbox()
    private(set) var state = BrowserEngineState()
    var onState: (() -> Void)?
    var onMessage: ((String?) -> Void)?

    private let session: OpaquePointer
    private let context: OpaquePointer
    private let settings: OpaquePointer
    private let window: () -> UnsafeMutablePointer<GtkWindow>?
    private let handOver: (URL) -> Void
    private var view: Widget!
    private var tunnel: BridgeNameTunnel?
    private var nameBlocked = false

    /// - Parameters:
    ///   - language: the app's language ("ro", "en", "ru").
    ///   - handOver: opens a mail or phone link in the desktop's program for it.
    init(dataURL: URL, cacheURL: URL, language: String, window: @escaping () -> UnsafeMutablePointer<GtkWindow>?,
         handOver: @escaping (URL) -> Void) {
        try? FileManager.default.createDirectory(at: dataURL, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let session = webkit_network_session_new(dataURL.path, cacheURL.path)!
        // Site passwords are not written to the keyring, and a proxy challenge never asks it.
        webkit_network_session_set_persistent_credential_storage_enabled(session, 0)
        webkit_cookie_manager_set_persistent_storage(webkit_network_session_get_cookie_manager(session),
                                                     dataURL.appendingPathComponent("cookies.sqlite").path,
                                                     WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE)
        let context = webkit_web_context_new()!
        withCStringArray([language]) { webkit_web_context_set_preferred_languages(context, $0) }
        let settings = webkit_settings_new()!
        webkit_settings_set_javascript_can_open_windows_automatically(settings, 0)
        self.session = session
        self.context = context
        self.settings = settings
        self.window = window
        self.handOver = handOver
        gtk_widget_set_vexpand(widget, 1)
        makeView()
        onSignal(session, "download-started") { [weak self] (download: UnsafeMutableRawPointer?) in
            if let download { self?.started(OpaquePointer(download)) }
        }
    }

    deinit {
        tunnel?.stop()
        g_object_unref(session.raw)
        g_object_unref(context.raw)
        g_object_unref(settings.raw)
    }

    private func makeView() {
        let view = moldsign_web_view_new(session, context, settings)!
        gtk_widget_set_vexpand(view, 1)
        gtk_widget_set_hexpand(view, 1)
        onSignalBool(view, "decide-policy") { [weak self] decision, type in
            guard let self, let decision else { return false }
            return self.decide(OpaquePointer(decision), type)
        }
        onSignalEnum(view, "load-changed") { [weak self] _ in self?.changed() }
        for property in ["uri", "title", "estimated-load-progress", "is-loading"] {
            onSignal(view, "notify::" + property) { [weak self] (_: UnsafeMutableRawPointer?) in self?.changed() }
        }
        onSignalEnum(view, "web-process-terminated") { [weak self] _ in
            self?.onMessage?(L10n.text(.browser_page_unavailable))
            self?.changed()
        }
        onSignalBool(view, "authenticate") { [weak self] (request: UnsafeMutableRawPointer?) in
            guard let self, let request else { return false }
            return self.authenticate(OpaquePointer(request))
        }
        append(widget, view)
        self.view = view
    }

    // MARK: - BrowserEngine

    func open(_ url: URL) {
        guard BrowserNavigation.isWebAddress(url) else { return }
        onMessage?(nil)
        webkit_web_view_load_uri(view.cast(), url.absoluteString)
    }

    func goBack() { webkit_web_view_go_back(view.cast()) }
    func goForward() { webkit_web_view_go_forward(view.cast()) }
    func reload() { webkit_web_view_reload(view.cast()) }
    func stop() { webkit_web_view_stop_loading(view.cast()) }

    func clear(cache: Bool, cookies: Bool, history: Bool, finished: @escaping () -> Void) {
        var types: UInt32 = 0
        if cache {
            types |= WEBKIT_WEBSITE_DATA_MEMORY_CACHE.rawValue | WEBKIT_WEBSITE_DATA_DISK_CACHE.rawValue
                | WEBKIT_WEBSITE_DATA_OFFLINE_APPLICATION_CACHE.rawValue | WEBKIT_WEBSITE_DATA_DOM_CACHE.rawValue
                | WEBKIT_WEBSITE_DATA_SERVICE_WORKER_REGISTRATIONS.rawValue
        }
        if cookies {
            types |= WEBKIT_WEBSITE_DATA_COOKIES.rawValue | WEBKIT_WEBSITE_DATA_SESSION_STORAGE.rawValue
                | WEBKIT_WEBSITE_DATA_LOCAL_STORAGE.rawValue | WEBKIT_WEBSITE_DATA_INDEXEDDB_DATABASES.rawValue
                | WEBKIT_WEBSITE_DATA_DEVICE_ID_HASH_SALT.rawValue | WEBKIT_WEBSITE_DATA_HSTS_CACHE.rawValue
                | WEBKIT_WEBSITE_DATA_ITP.rawValue
        }
        if cookies || history {
            // WebKitGTK cannot empty a view's back and forward list: a new view on the same session has none,
            // and keeps the sign-in cookies when only the history was chosen.
            webkit_web_view_stop_loading(view.cast())
            gtk_box_remove(widget.cast(), view)
            makeView()
            changed()
        }
        guard types != 0 else { return finished() }
        let manager = webkit_network_session_get_website_data_manager(session)
        let (callback, data) = asyncReady { result in
            var error: UnsafeMutablePointer<GError>?
            _ = webkit_website_data_manager_clear_finish(manager, result, &error)
            if let error { g_error_free(error) }
            finished()
        }
        webkit_website_data_manager_clear(manager, WebKitWebsiteDataTypes(rawValue: types), 0, nil, callback, data)
    }

    func setBridgeNameBlocked(_ blocked: Bool) {
        guard blocked != nameBlocked else { return }
        nameBlocked = blocked
        if blocked {
            let tunnel = BridgeNameTunnel()
            if tunnel.start(), let address = tunnel.proxyAddress {
                self.tunnel = tunnel
                let proxy = webkit_network_proxy_settings_new(nil, nil)
                webkit_network_proxy_settings_add_proxy_for_scheme(proxy, "https", address)
                webkit_network_session_set_proxy_settings(session, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, proxy)
                webkit_network_proxy_settings_free(proxy)
                return
            }
        }
        // The name resolves (or the tunnel could not listen): pages ask the network, as any browser does.
        webkit_network_session_set_proxy_settings(session, WEBKIT_NETWORK_PROXY_MODE_DEFAULT, nil)
        tunnel?.stop()
        tunnel = nil
    }

    // MARK: - The page

    private func changed() {
        var next = BrowserEngineState()
        next.address = webkit_web_view_get_uri(view.cast()).map { String(cString: $0) }
        next.title = webkit_web_view_get_title(view.cast()).map { String(cString: $0) }
        next.canGoBack = webkit_web_view_can_go_back(view.cast()) != 0
        next.canGoForward = webkit_web_view_can_go_forward(view.cast()) != 0
        next.loading = webkit_web_view_is_loading(view.cast()) != 0
        next.progress = webkit_web_view_get_estimated_load_progress(view.cast())
        guard next != state else { return }
        state = next
        onState?()
    }

    private func decide(_ decision: OpaquePointer, _ type: UInt32) -> Bool {
        if type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE.rawValue {
            // What the view cannot show is saved; the rest (attachments included) is WebKitGTK's own choice.
            guard webkit_response_policy_decision_is_mime_type_supported(decision) == 0 else { return false }
            webkit_policy_decision_download(decision.cast())
            return true
        }
        let newWindow = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION.rawValue
        guard newWindow || type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION.rawValue,
              let action = webkit_navigation_policy_decision_get_navigation_action(decision),
              let request = webkit_navigation_action_get_request(action) else { return false }
        let address = webkit_uri_request_get_uri(request).map { String(cString: $0) }
        let clicked = webkit_navigation_action_get_navigation_type(action) == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED
            && webkit_navigation_action_is_user_gesture(action) != 0
        switch BrowserNavigation.decide(address, clicked: clicked) {
        case .load where !newWindow:
            webkit_policy_decision_use(decision.cast())
        case .load:
            // One view: a page that asks for a new window gets the address in this one.
            webkit_policy_decision_ignore(decision.cast())
            if let address, let url = URL(string: address), BrowserNavigation.isWebAddress(url) {
                webkit_web_view_load_uri(view.cast(), address)
            }
        case .handOver:
            webkit_policy_decision_ignore(decision.cast())
            if let address, let url = URL(string: address) { handOver(url) }
        case .refuse:
            webkit_policy_decision_ignore(decision.cast())
        }
        return true
    }

    /// Answers the tunnel's own question and no other: a site's sign-in box stays WebKitGTK's.
    private func authenticate(_ request: OpaquePointer) -> Bool {
        guard let tunnel, let port = tunnel.port, webkit_authentication_request_is_for_proxy(request) != 0,
              webkit_authentication_request_is_retry(request) == 0,
              webkit_authentication_request_get_port(request) == guint(port),
              let host = webkit_authentication_request_get_host(request), String(cString: host) == "127.0.0.1" else {
            return false
        }
        let credential = webkit_credential_new(BridgeNameTunnel.user, tunnel.token, WEBKIT_CREDENTIAL_PERSISTENCE_FOR_SESSION)
        webkit_authentication_request_authenticate(request, credential)
        webkit_credential_free(credential)
        return true
    }

    // MARK: - Downloads

    private func started(_ download: OpaquePointer) {
        onSignalBool(download, "decide-destination") { [weak self] (name: UnsafeMutableRawPointer?) in
            guard let self else { return false }
            let suggested = name.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) } ?? ""
            self.chooseDestination(download, suggested: suggested)
            return true   // answered when the person has chosen
        }
        onSignal(download, "failed") { [weak self] (error: UnsafeMutableRawPointer?) in
            guard moldsign_download_was_cancelled(error?.assumingMemoryBound(to: GError.self)) == 0 else { return }
            self?.onMessage?(L10n.text(.browser_download_failed))
        }
    }

    private func chooseDestination(_ download: OpaquePointer, suggested: String) {
        let name = URL(fileURLWithPath: suggested).lastPathComponent
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_initial_name(dialog, name.isEmpty || name == "/" ? "download" : name)
        if let folder = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD), let file = g_file_new_for_path(folder) {
            gtk_file_dialog_set_initial_folder(dialog, file)
            g_object_unref(file.raw)
        }
        g_object_ref(download.raw)
        let (callback, data) = asyncReady { result in
            var error: UnsafeMutablePointer<GError>?
            let file = gtk_file_dialog_save_finish(dialog, result, &error)
            if let error { g_error_free(error) }
            if let file, let path = filePath(file) {
                // The dialog already asked about replacing a file of that name.
                webkit_download_set_allow_overwrite(download, 1)
                webkit_download_set_destination(download, path)
            } else {
                webkit_download_cancel(download)
            }
            if let file { g_object_unref(file.raw) }
            g_object_unref(dialog.raw)
            g_object_unref(download.raw)
        }
        gtk_file_dialog_save(dialog, window(), nil, callback, data)
    }
}
#endif
