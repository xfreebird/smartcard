import SwiftUI
import MoldSignKit
import WebKit
import AppKit
import UniformTypeIdentifiers

/// A persistent portal session hosted in the app, sharing the normal consent-protected bridge.
struct MacBrowserScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.locale) private var locale
    let browser: MacPortalBrowser
    @State private var address = ""
    @State private var addressFocus = MacAddressFocus()
    @State private var addressFocused = false
    @AppStorage("macBrowserExternal", store: AppPreferencesStore.defaults) private var external = false
    @State private var invalidAddress = false
    @State private var showBrowserData = false
    @State private var bookmarks = BrowserBookmarks()
    @State private var showBookmarks = false
    @State private var bookmarkSheet: BookmarkSheet?
    @State private var clearCache = true
    @State private var clearCookies = true
    @State private var clearHistory = true
    @State private var clearingData = false
    @State private var hubAttempt: RomanianHUB.Attempt?

    private var offersHUBLogin: Bool {
        (model.knowsRomanianCard || model.phoneSigner.liveSession?.supportsHUB == true) && !model.demoMode && !browser.loading && !browser.showingHome &&
            RomanianHUB.offersLogin(at: browser.url)
    }

    var body: some View {
        screenWithToolbar
            .sheet(isPresented: $showBrowserData) { browserDataSheet }
            .sheet(item: $hubAttempt) { attempt in
                HUBLoginSheet { destination in
                    guard attempt.matches(hubAttempt, page: browser.url), offersHUBLogin else { return }
                    hubAttempt = nil
                    browser.open(destination)
                }
                .task {
                    try? await Task.sleep(until: attempt.expiry, clock: .continuous)
                    if !Task.isCancelled && hubAttempt?.id == attempt.id { hubAttempt = nil }
                }
                .frame(width: 460, height: 440).appPreferences()
            }
        .onChange(of: offersHUBLogin) { _, available in
            if !available { hubAttempt = nil }
        }
        .onDisappear { hubAttempt = nil }
        .onChange(of: browser.url) { _, url in
            hubAttempt = nil
            if !browser.showingHome, !addressFocused, let url { address = url.absoluteString }
        }
        .onChange(of: model.browserURL) { _, url in if !model.demoMode, let url { browser.open(url) } }
        .onChange(of: model.demoMode) { _, demo in
            browser.webView.stopLoading()
            browser.clearSessionNavigation()
            if !demo { openInitialPage() }
        }
        .onChange(of: locale.identifier) { _, _ in browser.synchronizeLanguage() }
        .onAppear {
            browser.synchronizeLanguage()
            openInitialPage()
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if env["MSIGN_QA_BOOKMARKS"] == "1", env["MSIGN_QA_NO_HARDWARE"] == "1",
               env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true {
                bookmarkSheet = .manage
            }
            #endif
        }
    }

    private var addressCommand: (() -> Void)? {
        guard bookmarkSheet == nil, !showBrowserData, !model.demoNotices.replacesBrowser else { return nil }
        return { addressFocus.selectAll() }
    }

    private var screenWithToolbar: some View {
        browserContent
        .navigationTitle(L10n.text(.ui_browser))
        .modifier(BrowserWindowTitle())
        .toolbar { browserToolbar }
        .focusedSceneValue(\.focusBrowserAddress, addressCommand)
        .disabled(clearingData || model.demoNotices.replacesBrowser)
        .sheet(item: $bookmarkSheet) { BookmarkSheetView(route: $0, bookmarks: bookmarks).appPreferences() }
    }

    private var browserContent: some View {
        VStack(spacing: 0) {
            if invalidAddress {
                Text(L10n.text(.ui_enter_a_valid_web_address_https))
                    .foregroundStyle(Theme.warning).font(.caption).padding(8)
            }
            if model.demoNotices.replacesBrowser {
                ContentUnavailableView(L10n.text(.demo_browser_title), systemImage: "globe",
                                       description: Text(L10n.text(.demo_browser_description)))
            } else if browser.showingHome {
                launcher
            } else {
                if offersHUBLogin {
                    Button(L10n.text(.hub_cei_login)) { hubAttempt = .init(page: browser.url) }
                        .buttonStyle(.borderedProminent).padding(10)
                        .disabled(!model.canChangeCardCountry)
                        .accessibilityIdentifier("browser.hub.login")
                }
                if model.cardCountry == .moldova, BridgeServiceNotice.isNeeded(model) { BridgeServiceNotice().padding(10) }
                MacPortalWebView(browser: browser).id(browser.sessionID)
            }
            if let error = browser.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
            }
        }
    }

    private var browserDataSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text(.browser_clear_data)).font(.headline)
            Toggle(L10n.text(.browser_cache), isOn: $clearCache)
            Toggle(L10n.text(.browser_cookies), isOn: $clearCookies)
            Toggle(L10n.text(.browser_history), isOn: $clearHistory)
            Text(L10n.text(.browser_data_reset_note)).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text(.ui_cancel)) { showBrowserData = false }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.text(.browser_clear_selected)) {
                    showBrowserData = false
                    clearingData = true
                    Task { @MainActor in
                        await browser.clearBrowsingData(cache: clearCache, cookies: clearCookies, history: clearHistory)
                        if clearCookies || clearHistory { address = "" }
                        clearingData = false
                    }
                }
                .disabled(!clearCache && !clearCookies && !clearHistory)
                .keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440)
    }

    private func openInitialPage() {
        guard !model.demoMode || model.isScreenshotCapture else { return }
        if model.bridgeEnabled { model.startBridge() }
        if !browser.initialPageRequested {
            if let url = model.browserURL { browser.open(url) }
            #if DEBUG
            openCaptureURLIfNeeded()
            #endif
        }
        if !browser.showingHome { address = browser.url?.absoluteString ?? "" }
    }

    #if DEBUG
    private func openCaptureURLIfNeeded() {
        guard !browser.initialPageRequested, model.isScreenshotCapture,
              let raw = ProcessInfo.processInfo.environment["MSIGN_BROWSER_URL"],
              let url = BrowserBookmark.webURL(raw) else { return }
        browser.open(url)
    }
    #endif

    @ToolbarContentBuilder
    private var browserToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { browser.webView.goBack() } label: { Label(L10n.text(.ui_back), systemImage: "chevron.left") }
                .disabled(browser.showingHome || !browser.canGoBack).help(L10n.text(.ui_back))
            Button { browser.webView.goForward() } label: { Label(L10n.text(.ui_forward), systemImage: "chevron.right") }
                .disabled(browser.showingHome || !browser.canGoForward).help(L10n.text(.ui_forward))
        }
        principalAddress
        ToolbarItemGroup(placement: .primaryAction) {
            if model.offersSigningSource {
                // Pages are offered the card of this source and no other (spec/phone-signer.md §5).
                SigningSourceMenu()
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("browser.source")
            }
            Button { showBookmarks.toggle() } label: {
                Label(L10n.text(.browser_bookmarks), systemImage: "book")
            }
            .help(L10n.text(.browser_bookmarks))
            .accessibilityIdentifier("browser.bookmarks")
            .popover(isPresented: $showBookmarks, arrowEdge: .bottom) { bookmarksPopover }
            if !browser.showingHome {
                Button(action: showHome) { Label(L10n.text(.browser_home), systemImage: "square.grid.2x2") }
                    .help(L10n.text(.browser_home))
                    .accessibilityIdentifier("browser.home")
            }
        }
    }

    @ToolbarContentBuilder
    private var principalAddress: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: .principal) { addressField }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { addressField }
        }
    }

    private var addressField: some View {
        HStack(spacing: 7) {
            Image(systemName: "globe").foregroundStyle(.secondary).accessibilityHidden(true)
            MacAddressEntry(text: $address, editing: $addressFocused, focus: addressFocus,
                            site: browser.showingHome ? nil : browser.url, submit: openAddress)
            if !browser.showingHome {
                Button {
                    if browser.loading { browser.webView.stopLoading() } else { browser.webView.reload() }
                } label: {
                    Image(systemName: browser.loading ? "xmark" : "arrow.clockwise")
                }
                .accessibilityLabel(L10n.text(browser.loading ? .ui_cancel : .ui_reload))
                .help(L10n.text(browser.loading ? .ui_cancel : .ui_reload))
                .buttonStyle(.borderless)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 11)
        .frame(minWidth: 150, idealWidth: 375, maxWidth: 480, minHeight: 29, maxHeight: 29)
        .background(.quaternary.opacity(0.65), in: Capsule())
        .overlay(Capsule().strokeBorder(
            addressFocused ? Color.accentColor : Color.secondary.opacity(0.18),
            lineWidth: addressFocused ? 2 : 1))
    }

    private var launcher: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if model.cardCountry == .moldova, BridgeServiceNotice.isNeeded(model) { BridgeServiceNotice() }
                    if (model.knowsRomanianCard || model.phoneSigner.liveSession?.supportsHUB == true) {
                        Button { browser.open(RomanianHUB.loginPage) } label: {
                            Label(RomanianHUB.title, systemImage: "building.columns")
                        }.accessibilityIdentifier("browser.hub")
                    }
                    HStack(alignment: .center) {
                        Text(L10n.text(.browser_bookmarks)).font(.system(size: 26, weight: .bold))
                        Spacer()
                        Menu {
                            Picker(L10n.text(.ui_browser), selection: $external) {
                                Text(L10n.text(.browser_in_app)).tag(false)
                                Text(L10n.text(.browser_external)).tag(true)
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Label(L10n.text(external ? .browser_external : .browser_in_app),
                                  systemImage: external ? "safari" : "macwindow")
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityIdentifier("browser.destination")
                    }
                    if bookmarks.items.isEmpty {
                        Text(L10n.text(.browser_bookmark_empty)).foregroundStyle(.secondary)
                    } else {
                        // Top-aligned cells: a name on two lines never moves the icons of its row.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 86, maximum: 104), spacing: 14, alignment: .top)],
                                  alignment: .leading, spacing: 22) {
                            ForEach(bookmarks.items) { item in
                                Button { openFromLauncher(item.url) } label: {
                                    VStack(spacing: 7) {
                                        BookmarkIcon(bookmark: item, size: 49)
                                            .frame(width: 66, height: 66)
                                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 15))
                                            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.secondary.opacity(0.15)))
                                            .shadow(color: .black.opacity(0.10), radius: 3, y: 2)
                                        Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                        Text(item.url.host ?? item.url.absoluteString)
                                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("browser.tile.\(item.id)")
                            }
                        }
                    }
                }
                .frame(maxWidth: 630, alignment: .leading)
                .padding(.horizontal, 36).padding(.top, min(110, max(48, proxy.size.height * 0.14)))
                .padding(.bottom, 32).frame(maxWidth: .infinity)
            }
        }
    }

    // A popover renders the website artwork directly at its intended size. Native
    // menu-item bridging can discard compound SwiftUI labels or template their icons.
    private var bookmarksPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                BookmarkMenuContent(bookmarks: bookmarks, pageURL: browser.showingHome ? nil : browser.url,
                                    pageTitle: browser.webView.url == browser.url ? browser.webView.title : nil, open: { url in
                    showBookmarks = false
                    if browser.showingHome { openFromLauncher(url) } else { browser.open(url) }
                }, present: { route in
                    showBookmarks = false
                    bookmarkSheet = route
                }, showHome: browser.showingHome ? nil : { showHome() })
                Divider()
                Button {
                    showBookmarks = false
                    showBrowserData = true
                } label: { Label(L10n.text(.browser_clear_data), systemImage: "trash") }
            }
            .labelStyle(.titleAndIcon).buttonStyle(BookmarkPopoverButtonStyle())
            .padding(10)
        }
        .frame(width: 248, height: min(420, CGFloat(bookmarks.items.count + (browser.showingHome ? 3 : 4)) * 35 + 50))
    }

    private func showHome() {
        browser.showingHome = true
        address = ""
        invalidAddress = false
        browser.error = nil
        showBookmarks = false
    }

    private func openFromLauncher(_ url: URL) {
        invalidAddress = false
        browser.error = nil
        if external {
            if !NSWorkspace.shared.open(url) { browser.error = L10n.text(.browser_page_unavailable) }
        } else {
            browser.open(url)
            address = url.absoluteString
        }
    }

    private func openAddress(_ input: String) {
        guard !model.demoMode || model.isScreenshotCapture else { return }
        guard let url = BrowserBookmark.webURL(input) else { invalidAddress = true; return }
        invalidAddress = false
        addressFocused = false
        address = url.absoluteString
        if browser.showingHome { openFromLauncher(url) } else { browser.open(url) }
    }
}

private struct BrowserWindowTitle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// Toolbar controls are hosted outside the detail view's SwiftUI focus tree.
/// Address the real window field editor for the standard Select Location command.
@MainActor
private final class MacAddressFocus {
    weak var field: MacAddressEntry.LocationField?
    var currentURL: URL?

    func selectAll() {
        guard let field, let window = field.window else { return }
        field.beginEditing?()
        if let currentURL { field.stringValue = currentURL.absoluteString }
        window.makeFirstResponder(field)
        field.selectText(nil)
        // AppKit may attach the toolbar field editor on the next layout pass.
        DispatchQueue.main.async { [weak field, weak window] in
            guard let field, let editor = field.currentEditor(), window?.firstResponder === editor else { return }
            if let currentURL = self.currentURL { editor.string = currentURL.absoluteString }
            editor.selectAll(nil)
        }
    }
}

private struct MacAddressEntry: NSViewRepresentable {
    @Binding var text: String
    @Binding var editing: Bool
    let focus: MacAddressFocus
    let site: URL?
    let submit: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class LocationField: NSTextField {
        var beginEditing: (() -> Void)?
        override func becomeFirstResponder() -> Bool {
            beginEditing?()
            return super.becomeFirstResponder()
        }
    }

    func makeNSView(context: Context) -> LocationField {
        let field = LocationField()
        field.beginEditing = { [weak coordinator = context.coordinator, weak field] in
            guard let coordinator, let field else { return }
            if !coordinator.parent.editing {
                field.stringValue = coordinator.parent.site?.absoluteString ?? coordinator.parent.text
                coordinator.parent.editing = true
            }
        }
        field.isEditable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.font = .systemFont(ofSize: 13)
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit(_:))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityIdentifier("browser.address")
        focus.field = field
        return field
    }

    func updateNSView(_ field: LocationField, context: Context) {
        context.coordinator.parent = self
        focus.field = field
        focus.currentURL = site
        let placeholder = L10n.text(.browser_enter_address)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        if !editing {
            let display = site?.host ?? text
            if field.stringValue != display { field.stringValue = display }
        }
        field.alignment = editing ? .left : .center
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MacAddressEntry
        init(_ parent: MacAddressEntry) { self.parent = parent }

        func controlTextDidChange(_ notice: Notification) {
            guard let field = notice.object as? NSTextField else { return }
            parent.text = field.currentEditor()?.string ?? field.stringValue
        }

        func controlTextDidEndEditing(_ notice: Notification) { parent.editing = false }

        @objc func submit(_ field: NSTextField) {
            let input = field.currentEditor()?.string ?? field.stringValue
            parent.text = input
            parent.submit(input)
            field.window?.makeFirstResponder(nil)
        }
    }
}

private struct FocusBrowserAddressKey: FocusedValueKey {
    typealias Value = () -> Void
}

private extension FocusedValues {
    var focusBrowserAddress: (() -> Void)? {
        get { self[FocusBrowserAddressKey.self] }
        set { self[FocusBrowserAddressKey.self] = newValue }
    }
}

struct BrowserAddressCommands: Commands {
    @FocusedValue(\.focusBrowserAddress) private var focusAddress
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L10n.text(.ui_open_an_address)) { focusAddress?() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(focusAddress == nil)
        }
    }
}

private struct BookmarkPopoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
            .background(configuration.isPressed ? Color.accentColor.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }

}

@MainActor @Observable
final class MacPortalBrowser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    var webView: WKWebView
    var sessionID = UUID()
    var initialPageRequested = false
    var showingHome = true
    private var language = BrowserLocale.language
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var loading = false
    var error: String?
    private var downloads: [ObjectIdentifier: WKDownload] = [:]

    override init() {
        // Pages reach the bridge by its name even where the network does not resolve it.
        BridgeNameRoute.shared.start()
        let configuration = WKWebViewConfiguration()
        BrowserLocale.install(in: configuration, language: BrowserLocale.language)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configureWebView()
    }

    private func configureWebView() {
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    /// Remove only selected web data. Recreate the view to discard WebKit's back/forward list.
    func clearBrowsingData(cache: Bool, cookies: Bool, history: Bool) async {
        // Reusing configuration keeps its process pool and session cookies when only history is cleared.
        let configuration = webView.configuration
        let store = configuration.websiteDataStore
        let retainedCookies: [HTTPCookie]
        if history && !cookies {
            retainedCookies = await withCheckedContinuation { continuation in
                store.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
            }
        } else { retainedCookies = [] }
        let cacheTypes: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                                      WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeFetchCache,
                                      WKWebsiteDataTypeServiceWorkerRegistrations]
        var types: Set<String> = cache ? cacheTypes : []
        if cookies { types.formUnion(WKWebsiteDataStore.allWebsiteDataTypes().subtracting(cacheTypes)) }
        if cookies || history {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.loadHTMLString("", baseURL: nil)
            for download in downloads.values { download.cancel { _ in } }
            downloads.removeAll()
            BrowserLocale.install(in: configuration, language: BrowserLocale.language)
            webView = WKWebView(frame: .zero, configuration: configuration)
            configureWebView()
            sessionID = UUID()
            initialPageRequested = true // Clearing closes the page; do not recreate website data by auto-loading.
            url = nil
            canGoBack = false
            canGoForward = false
            loading = false
            error = nil
        }
        if !types.isEmpty {
            await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        // Preserve login cookies when the user selected only navigation history.
        for cookie in retainedCookies {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.httpCookieStore.setCookie(cookie) { continuation.resume() }
            }
        }
    }

    static func isWebURL(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false
    }

    func clearSessionNavigation() {
        initialPageRequested = false
        showingHome = true
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        url = nil
        canGoBack = false
        canGoForward = false
        error = nil
    }

    func synchronizeLanguage(reload: Bool = true) {
        let selected = BrowserLocale.language
        guard selected != language else { return }
        language = selected
        BrowserLocale.install(in: webView.configuration, language: selected)
        // Use a new GET for the visible page; never replay a form's POST body.
        if reload, let url = webView.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            webView.load(BrowserLocale.request(URLRequest(url: url), language: selected))
        }
    }

    func open(_ url: URL) {
        synchronizeLanguage(reload: false)
        guard Self.isWebURL(url) else { return }
        initialPageRequested = true
        self.url = url
        showingHome = false
        error = nil
        webView.load(BrowserLocale.request(URLRequest(url: url), language: BrowserLocale.language))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url else { decisionHandler(.cancel); return }
        let internalDocument = target.scheme == "blob" ||
            (target.scheme == "data" && action.shouldPerformDownload)
        if !Self.isWebURL(target) && !BrowserNavigationPolicy.isPageInternalDocument(target) && !internalDocument {
            // External application links require an explicit user click; redirected schemes never launch apps.
            if action.navigationType == .linkActivated,
               ["mailto", "tel"].contains(target.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(target)
            }
            decisionHandler(.cancel)
            return
        }
        if action.shouldPerformDownload {
            // Start through WebKit's download API so the request retains this browser's cookies/TLS policy.
            // Cancelling navigation also keeps the portal result page in place while the file is saved.
            decisionHandler(.cancel)
            webView.startDownload(using: action.request) { [weak self] download in
                self?.retain(download)
            }
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true; error = nil
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { updateNavigation() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading = false; updateNavigation() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    private func failed(_ error: Error) {
        loading = false
        if (error as NSError).code != NSURLErrorCancelled { self.error = error.localizedDescription }
        updateNavigation()
    }
    private func updateNavigation() {
        url = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url, Self.isWebURL(url) {
            webView.load(BrowserLocale.request(action.request, language: BrowserLocale.language))
        }
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
        if let window = self.webView.window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        retain(download)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        retain(download)
    }
    private func retain(_ download: WKDownload) {
        downloads[ObjectIdentifier(download)] = download
        download.delegate = self
        loading = false
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        var filename = URL(fileURLWithPath: suggestedFilename).lastPathComponent
        if URL(fileURLWithPath: filename).pathExtension.isEmpty,
           let mime = response.mimeType, let ext = UTType(mimeType: mime)?.preferredFilenameExtension {
            filename += "." + ext
        }
        panel.nameFieldStringValue = filename
        let completion: (NSApplication.ModalResponse) -> Void = { result in
            completionHandler(result == .OK ? panel.url : nil)
        }
        if let window = webView.window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
    func downloadDidFinish(_ download: WKDownload) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        failed(error)
    }
}

private struct MacPortalWebView: NSViewRepresentable {
    let browser: MacPortalBrowser
    func makeNSView(context: Context) -> WKWebView { browser.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
