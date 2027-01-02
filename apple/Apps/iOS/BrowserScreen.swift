import SwiftUI
import WebKit
import MoldSignKit

/// Browser home and the open page share the same foreground signing session and bookmarks.
struct BrowserScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var browser = PortalBrowser()
    @State private var pageOpen = false
    @State private var duoOpen = false
    @State private var alongside = false
    private struct Authentication: Equatable {
        let method: AppModel.SigningMethod
        let certificate: Data?
    }
    @State private var displayedAuthentication: Authentication?
    @State private var showingAuthentication = false
    @State private var hubAttempt: RomanianHUB.Attempt?
    private var offersHUBLogin: Bool {
        model.knowsRomanianCard && !model.demoMode && !browser.loading && RomanianHUB.offersLogin(at: browser.url)
    }
    @State private var scanAfterDismissal = false
    @State private var address = ""
    @State private var addressError = false
    @State private var externalFailed = false
    @State private var showingDataReset = false
    @State private var bookmarks = BrowserBookmarks()
    @State private var bookmarkSheet: BookmarkSheet?
    @State private var showingBookmarkList = false
    @State private var afterBookmarkList: (() -> Void)?
    @State private var clearCache = true
    @State private var clearCookies = true
    @State private var clearHistory = true
    @State private var clearingData = false
    @FocusState private var addressFocused: Bool

    private var supportsAlongside: Bool { UIDevice.current.userInterfaceIdiom == .pad || duoOpen }
    private var useNFC: Bool { model.signingMethod == .nfc }
    private var authentication: Authentication {
        // USB always advertises all readers. A temporary USB disconnect must
        // not reload the page while it is waiting for the signing result.
        Authentication(method: model.signingMethod, certificate: useNFC ? model.nfcCertificate?.der : nil)
    }
    private var showsAuthentication: Bool {
        #if DEBUG
        if model.isScreenshotCapture,
           ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] == "browser-authentication" { return true }
        #endif
        return !model.demoMode && model.cardCountry == .moldova
    }

    private var attention: String? {
        if useNFC {
            guard model.nfcCertificate == nil else { return nil }
            return L10n.text(model.knownSigningCertificates.isEmpty ? .browser_nfc_read : .nfc_choose_card)
        }
        return model.status.cardPresent ? nil : model.status.title
    }

    var body: some View {
        content
            .onChange(of: addressFocused) { _, focused in
                if focused, pageOpen, !addressError { address = browser.url?.absoluteString ?? "" }
            }
            .onChange(of: locale.identifier) { _, _ in browser.synchronizeLanguage() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { hubAttempt = nil }
                if phase == .active { PortalBrowserProxy.shared.refresh() }
                if phase == .background { PortalBrowserProxy.shared.suspend() }
            }
            .onChange(of: supportsAlongside) { _, supported in if !supported { alongside = false } }
            .onChange(of: model.browserURL, initial: true) { _, url in
                if !model.demoMode, let url { openInApp(url) }
            }
            #if DEBUG
            .task { openCaptureURLIfNeeded() }
            #endif
            .onChange(of: model.demoMode) { _, _ in
                browser.webView.stopLoading()
                browser = PortalBrowser()
                showHome()
            }
            .onChange(of: authentication) { _, _ in refreshAuthentication() }
            .onChange(of: model.cardCountry) { _, _ in synchronizeLoginAvailability() }
            .onChange(of: model.knowsRomanianCard) { _, _ in synchronizeLoginAvailability() }
            .onChange(of: browser.hubLoginRequested) { _, requested in
                guard requested else { return }
                browser.hubLoginRequested = false
                if offersHUBLogin && model.canChangeCardCountry { hubAttempt = .init(page: browser.url) }
            }
            .onChange(of: browser.url) { _, _ in
                hubAttempt = nil
            }
            .onChange(of: browser.loading) { _, loading in
                if loading { hubAttempt = nil }
            }
            .onChange(of: model.browserElectronicSignatureAvailable) { _, _ in synchronizeLoginAvailability() }
            .onDisappear {
                hubAttempt = nil
                browser.synchronizeElectronicSignature(available: false, refresh: false)
                model.browserNFC.visible = false
                model.browserNFC.cancel()
            }
            .onAppear {
                model.browserNFC.visible = true
                browser.synchronizeLanguage()
                refreshAuthentication()
            }
            .modifier(DuoBrowserAvailability(unfolded: $duoOpen))
    }

    private var content: some View {
        Group {
            if model.demoNotices.replacesBrowser {
                ContentUnavailableView(L10n.text(.demo_browser_title), systemImage: "globe",
                                       description: Text(L10n.text(.demo_browser_description)))
            } else if pageOpen {
                PortalWebView(browser: browser).id(browser.id)
                    .safeAreaInset(edge: .top) {
                        if offersHUBLogin {
                            Button { hubAttempt = .init(page: browser.url) } label: {
                                Label(L10n.text(.hub_cei_login), systemImage: "person.text.rectangle")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .background(.regularMaterial)
                            .disabled(!model.canChangeCardCountry)
                            .accessibilityIdentifier("browser.hub.login")
                        }
                    }
                    // As in Safari: while the address is being edited, a tap on the page ends the editing.
                    .overlay {
                        if addressFocused {
                            Color.clear.contentShape(Rectangle()).onTapGesture { addressFocused = false }
                                .accessibilityHidden(true)
                        }
                    }
            } else {
                launcher
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if supportsAlongside && !model.demoNotices.replacesBrowser { tabletBar }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !supportsAlongside && !model.demoNotices.replacesBrowser { phoneBar }
        }
        .navigationTitle(supportsAlongside ? "" : L10n.text(.ui_browser))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !supportsAlongside { navigationActions }
            }
        }
        .sheet(item: $hubAttempt) { attempt in
            HUBLoginSheet { destination in
                guard attempt.matches(hubAttempt, page: browser.url), offersHUBLogin, model.browserNFC.visible, scenePhase == .active else { return }
                hubAttempt = nil
                openInApp(destination)
            }
            .task {
                try? await Task.sleep(until: attempt.expiry, clock: .continuous)
                if !Task.isCancelled && hubAttempt?.id == attempt.id { hubAttempt = nil }
            }
            .appPreferences()
        }
        .sheet(isPresented: $showingAuthentication, onDismiss: {
            if scanAfterDismissal {
                scanAfterDismissal = false
                Task { await model.identifyBrowserCard() }
            }
        }) {
            BrowserAuthenticationOptions {
                scanAfterDismissal = true
                showingAuthentication = false
            }.appPreferences()
        }
        .sheet(isPresented: $showingBookmarkList, onDismiss: {
            let next = afterBookmarkList
            afterBookmarkList = nil
            next?()
        }) {
            NavigationStack {
                List { menuContent }
                    .navigationTitle(L10n.text(.browser_bookmarks)).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.text(.ui_done)) { showingBookmarkList = false }
                        }
                    }
            }.presentationDetents([.medium, .large]).appPreferences()
        }
        .sheet(item: $bookmarkSheet) { route in
            BookmarkSheetView(route: route, bookmarks: bookmarks).appPreferences()
        }
        .sheet(isPresented: $showingDataReset) { dataResetSheet }
    }

    @ViewBuilder private var navigationActions: some View {
        if showsAuthentication {
            Button { showingAuthentication = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: useNFC ? "wave.3.right" : "creditcard")
                    Text(L10n.text(useNFC ? .browser_nfc_method : .browser_nfc_reader))
                    if attention != nil {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning)
                    }
                }
                .font(.subheadline.weight(.semibold)).lineLimit(1)
                .foregroundStyle(.primary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((attention == nil ? Color.secondary : Theme.warning).opacity(0.12), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.text(useNFC ? .browser_nfc_method : .browser_nfc_reader))
            .accessibilityValue(attention ?? "")
            .accessibilityIdentifier("browser.authentication")
            .disabled(!model.canChangeSigningMethod)
        }
        if supportsAlongside {
            Menu { menuContent } label: { bookmarkLabel }
                .accessibilityIdentifier("browser.bookmarks")
                .disabled(model.demoMode)
        } else {
            Button { showingBookmarkList = true } label: { bookmarkLabel }
                .accessibilityIdentifier("browser.bookmarks")
                .disabled(model.demoMode)
        }
    }

    private var bookmarkLabel: some View {
        Label(L10n.text(.browser_bookmarks), systemImage: "bookmark").labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44)
    }

    @ViewBuilder private var menuContent: some View {
        BookmarkMenuContent(bookmarks: bookmarks, pageURL: pageOpen ? browser.url : nil,
                            pageTitle: browser.title,
                            open: { url in fromMenu { open(url) } },
                            present: { route in fromMenu { bookmarkSheet = route } },
                            showHome: pageOpen ? { fromMenu { showHome() } } : nil)
        Divider()
        Button { fromMenu { showingDataReset = true } } label: {
            Label(L10n.text(.browser_clear_data), systemImage: "trash")
        }
    }

    private func fromMenu(_ action: @escaping () -> Void) {
        if showingBookmarkList {
            afterBookmarkList = action
            showingBookmarkList = false
        } else { action() }
    }

    private var launcher: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let title = Text(L10n.text(.browser_favorites)).font(.title.bold())
                if supportsAlongside {
                    ViewThatFits(in: .horizontal) {
                        HStack { title.fixedSize(); Spacer(minLength: 16); destinationPicker }
                        VStack(alignment: .leading, spacing: 8) { title; destinationPicker }
                    }
                    if alongside { Text(L10n.text(.browser_alongside_hint)).font(.footnote).foregroundStyle(.secondary) }
                } else { title }
                if model.knowsRomanianCard {
                    Button { openInApp(RomanianHUB.loginPage) } label: {
                        Label(RomanianHUB.title, systemImage: "building.columns")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityIdentifier("browser.hub")
                }
                BookmarkTiles(bookmarks: bookmarks, open: open)
            }
            .frame(maxWidth: 604, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, supportsAlongside ? 52 : 28)
            .frame(maxWidth: .infinity)
        }
        // The keyboard leaves on a drag or a tap anywhere on the launcher; a tile still opens its site.
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(TapGesture().onEnded { addressFocused = false })
        .disabled(model.demoMode)
    }

    private var destinationPicker: some View {
        Picker(L10n.text(.ui_browser), selection: $alongside) {
            Text(L10n.text(.browser_in_app)).tag(false)
            Text(L10n.text(.browser_alongside)).tag(true)
        }.pickerStyle(.segmented).fixedSize().accessibilityIdentifier("browser.destination")
    }

    private var phoneBar: some View {
        VStack(spacing: 2) {
            browserFeedback
            HStack(spacing: 8) {
                if pageOpen && !addressFocused { backButton }
                addressField.frame(maxWidth: !pageOpen && !addressFocused && !typeSize.isAccessibilitySize ? 285 : .infinity)
                if pageOpen && !addressFocused { pageMenu(includeForward: true) }
                if showsKeyboardDismissal { keyboardDismissal }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .disabled(model.demoMode)
    }

    private var tabletBar: some View {
        let compact = widthClass == .compact || typeSize.isAccessibilitySize
        return VStack(spacing: 2) {
            if compact {
                HStack(spacing: 6) {
                    if pageOpen { backButton }
                    Spacer()
                    navigationActions
                    if pageOpen { pageMenu(includeForward: true) }
                }
                HStack(spacing: 6) {
                    addressField
                    if showsKeyboardDismissal { keyboardDismissal }
                }
            } else {
                HStack(spacing: 6) {
                    backButton
                    forwardButton
                    addressField
                    if showsKeyboardDismissal { keyboardDismissal }
                    navigationActions
                    if pageOpen { pageMenu(includeForward: false) }
                }
            }
            browserFeedback
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(.bar)
    }

    private var addressField: some View {
        HStack(spacing: 2) {
            Image(systemName: pageOpen && browser.url?.scheme == "https" ? "lock.fill" : "globe")
                .font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L10n.text(.browser_address_prompt), text: Binding(
                get: { pageOpen && !addressFocused ? browser.url?.host ?? "" : address },
                set: { editAddress($0) }
            ))
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .multilineTextAlignment(addressFocused ? .leading : .center)
            .submitLabel(.go).focused($addressFocused).onSubmit(openAddress)
            .frame(minHeight: 44)
            .accessibilityIdentifier("browser.address")
            if addressFocused && !address.isEmpty {
                Button { editAddress("") } label: { controlIcon(.ui_clear, "xmark.circle.fill") }
                    .accessibilityIdentifier("browser.clearAddress")
            } else if pageOpen && !addressFocused {
                Button { browser.reload() } label: { controlIcon(.ui_reload, "arrow.clockwise") }
            }
        }
        .padding(.leading, 14).padding(.trailing, pageOpen || addressFocused ? 2 : 14)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(supportsAlongside ? 0.04 : 0.1), radius: 4, y: 1)
        .disabled(model.demoMode)
    }

    @ViewBuilder private var browserFeedback: some View {
        if addressError || externalFailed {
            Text(L10n.text(addressError ? .ui_enter_a_valid_web_address_https : .browser_page_unavailable))
                .font(.caption).foregroundStyle(.red).padding(.horizontal)
        } else if pageOpen, let error = browser.error {
            Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
        } else if pageOpen && browser.loading {
            ProgressView().controlSize(.mini).accessibilityLabel(L10n.text(.ui_browser))
        }
    }

    private func controlIcon(_ key: L10n.Key, _ symbol: String) -> some View {
        Label(L10n.text(key), systemImage: symbol).labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    /// A phone's keyboard has no key that hides it; an iPad's has one.
    private var showsKeyboardDismissal: Bool { addressFocused && UIDevice.current.userInterfaceIdiom == .phone }

    private var keyboardDismissal: some View {
        Button { addressFocused = false } label: {
            controlIcon(.browser_hide_keyboard, "keyboard.chevron.compact.down")
        }
        .accessibilityIdentifier("browser.hideKeyboard")
    }

    private var backButton: some View {
        Button { browser.goBack() } label: { controlIcon(.ui_back, "chevron.left") }
            .disabled(model.demoMode || !pageOpen || !browser.canGoBack).accessibilityIdentifier("browser.back")
    }

    private var forwardButton: some View {
        Button { browser.goForward() } label: { controlIcon(.ui_forward, "chevron.right") }
            .disabled(model.demoMode || !pageOpen || !browser.canGoForward).accessibilityIdentifier("browser.forward")
    }

    private func pageMenu(includeForward: Bool) -> some View {
        Menu {
            if includeForward {
                Button { browser.goForward() } label: { Label(L10n.text(.ui_forward), systemImage: "chevron.right") }
                    .disabled(!browser.canGoForward)
            }
            if let url = browser.url {
                ShareLink(item: url) { Label(L10n.text(.ui_share), systemImage: "square.and.arrow.up") }
            }
            Button(action: showHome) { Label(L10n.text(.browser_home), systemImage: "square.grid.2x2") }
                .accessibilityIdentifier("browser.home")
        } label: { controlIcon(.browser_page_actions, "ellipsis") }
        .disabled(model.demoMode)
        .accessibilityIdentifier("browser.actions")
    }

    private var dataResetSheet: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(L10n.text(.browser_cache), isOn: $clearCache)
                    Toggle(L10n.text(.browser_cookies), isOn: $clearCookies)
                    Toggle(L10n.text(.browser_history), isOn: $clearHistory)
                } footer: { Text(L10n.text(.browser_data_reset_note)) }
                if clearingData { ProgressView() }
            }
            .navigationTitle(L10n.text(.browser_clear_data))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { showingDataReset = false }.disabled(clearingData)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.ui_clear)) { Task { await resetBrowserData() } }
                        .disabled(clearingData || !(clearCache || clearCookies || clearHistory))
                }
            }
            .disabled(clearingData)
        }.interactiveDismissDisabled(clearingData)
    }

    private func showHome() {
        pageOpen = false
        addressFocused = false
        address = ""
        addressError = false
        externalFailed = false
    }

    private func open(_ url: URL) {
        guard !model.demoMode else { return }
        addressFocused = false
        addressError = false
        externalFailed = false
        if !pageOpen && supportsAlongside && alongside {
            openURL(url) { accepted in externalFailed = !accepted }
        } else { openInApp(url) }
    }

    #if DEBUG
    /// Isolated Debug fixtures open one page without the system's "Open in…" prompt, as on the Mac.
    private func openCaptureURLIfNeeded() {
        guard model.isScreenshotCapture, !showsAuthentication, !pageOpen,
              let raw = ProcessInfo.processInfo.environment["MSIGN_BROWSER_URL"],
              let url = URL(string: raw) else { return }
        openInApp(url)
    }
    #endif

    private func openInApp(_ url: URL) {
        guard BrowserNavigationPolicy.allows(url), url.host != nil else { return }
        synchronizeLoginAvailability()
        pageOpen = true
        browser.open(url)
    }

    /// An edit withdraws the message with the edit itself. A change observer runs with the next view update,
    /// which can come after a Go that follows the last key at once, and would then remove the new message.
    private func editAddress(_ text: String) {
        if text != address { addressError = false }
        address = text
    }

    private func openAddress() {
        // Go on an empty field has nothing to correct: put the keyboard away without a message.
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            addressError = false
            addressFocused = false
            return
        }
        // Keep the keyboard for a correction; the field, the launcher and the page can each dismiss it.
        guard let url = BrowserBookmark.webURL(address) else {
            addressError = true
            addressFocused = true
            return
        }
        open(url)
    }

    private func refreshAuthentication() {
        guard model.browserNFC.visible, !model.demoMode else { return }
        synchronizeLoginAvailability(allowRefresh: false)
        let selection = authentication
        guard displayedAuthentication != selection else { return }
        let wasDisplayed = displayedAuthentication != nil
        displayedAuthentication = selection
        // Settings can change while this tab is hidden. Refresh once on return, using GET.
        if wasDisplayed, pageOpen { browser.refreshCurrentPage() }
    }

    private func synchronizeLoginAvailability(allowRefresh: Bool = true) {
        browser.hubEnabled = model.knowsRomanianCard && !model.demoMode
        browser.synchronizeElectronicSignature(available: model.browserElectronicSignatureAvailable,
            refresh: allowRefresh && model.canChangeSigningMethod && model.pinRequest == nil && model.consentRequest == nil)
    }

    @MainActor
    private func resetBrowserData() async {
        clearingData = true
        browser.webView.stopLoading()
        // Stop the current page from recreating session storage while cookies are removed.
        if clearCookies || clearHistory {
            showHome()
            browser.webView.loadHTMLString("", baseURL: nil)
            browser.webView.navigationDelegate = nil
            browser.webView.uiDelegate = nil
            browser = PortalBrowser(configuration: browser.webView.configuration)
            address = ""
        }
        var types = Set<String>()
        if clearCache {
            types.formUnion([WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                             WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeServiceWorkerRegistrations])
        }
        if clearCookies {
            types.formUnion([WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage,
                             WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeIndexedDBDatabases,
                             WKWebsiteDataTypeWebSQLDatabases])
        }
        if !types.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) { continuation.resume() }
            }
        }
        clearingData = false
        showingDataReset = false
    }

}

/// A phone's landscape width does not indicate support for side-by-side apps.
private struct DuoBrowserAvailability: ViewModifier {
    @Binding var unfolded: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                let status = context.hinge?.status
                unfolded = status == .fullyOpen || status == .partiallyOpen
            }
        } else { content }
    }
}

@MainActor @Observable
private final class PortalBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    let id = UUID()
    let webView: WKWebView
    private var language = BrowserLocale.language
    var url: URL?
    var title: String?
    var canGoBack = false
    var canGoForward = false
    var loading = false
    var error: String?
    var hubLoginRequested = false
    var hubEnabled = false
    @ObservationIgnored private var navigationObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var loginPolicy = MobilePortalLoginPolicy()
    @ObservationIgnored private var electronicSignatureAvailable = false
    private static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    override convenience init() { self.init(configuration: WKWebViewConfiguration()) }

    init(configuration: WKWebViewConfiguration) {
        PortalBrowserProxy.shared.refresh()
        BrowserLocale.install(in: configuration, language: BrowserLocale.language)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // Portals can change history and URL through the History API without a navigation
        // delegate callback. Keep the controls and share URL in sync with WebKit itself.
        navigationObservations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateNavigation() }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateNavigation() }
            },
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateNavigation() }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateNavigation() }
            },
        ]
    }

    func synchronizeLanguage(reload: Bool = true) {
        let selected = BrowserLocale.language
        guard selected != language else { return }
        language = selected
        BrowserLocale.install(in: webView.configuration, language: selected)
        // Use a new GET for the visible page; never replay a form's POST body.
        if reload, let url = webView.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            restoreMobileBrowser()
            webView.load(BrowserLocale.request(URLRequest(url: url), language: selected))
        }
    }

    func open(_ url: URL) {
        synchronizeLanguage(reload: false)
        guard BrowserNavigationPolicy.allows(url), webView.url != url else { return }
        restoreMobileBrowser()
        self.url = url
        webView.load(BrowserLocale.request(URLRequest(url: url), language: BrowserLocale.language))
    }

    func synchronizeElectronicSignature(available: Bool, refresh: Bool) {
        guard electronicSignatureAvailable != available else { return }
        electronicSignatureAvailable = available
        if !available { restoreMobileBrowser() }
        else if refresh, !loading, let url = webView.url {
            apply(loginPolicy.finished(url, available: true))
        }
    }

    func reload() { restoreMobileBrowser(); webView.reload() }
    func goBack() { restoreMobileBrowser(); webView.goBack() }
    func goForward() { restoreMobileBrowser(); webView.goForward() }
    func refreshCurrentPage() {
        guard let url = webView.url else { return }
        restoreMobileBrowser()
        webView.load(BrowserLocale.request(URLRequest(url: url), language: language))
    }

    private func restoreMobileBrowser() {
        loginPolicy.reset()
        webView.customUserAgent = nil
    }

    private func apply(_ step: MobilePortalLoginPolicy.Step) {
        switch step {
        case .none: break
        case .restoreStock: webView.customUserAgent = nil
        case .requestDesktop(let url):
            webView.customUserAgent = Self.desktopUserAgent
            // A GET uses MPass's existing session. Never repeat the portal's POST or rewrite its challenge.
            webView.load(BrowserLocale.request(URLRequest(url: url), language: language))
        }
    }

    /// Only the MPass method-list refresh uses desktop mode. Its instrument page, third-party
    /// portals and human-verification pages keep the browser's normal mobile configuration.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if hubEnabled, navigationAction.navigationType == .linkActivated,
           navigationAction.sourceFrame.isMainFrame, navigationAction.targetFrame?.isMainFrame == true,
           RomanianHUB.offersLogin(at: webView.url),
           navigationAction.request.url?.absoluteString == "https://cei-auth-hub.mai.gov.ro/site/autentificare-cei" {
            decisionHandler(.cancel, preferences)
            hubLoginRequested = true
            return
        }
        if navigationAction.targetFrame?.isMainFrame != false {
            let desktop = electronicSignatureAvailable && loginPolicy.usesDesktop(for: navigationAction.request.url)
            preferences.preferredContentMode = desktop ? .desktop : .recommended
            webView.customUserAgent = desktop ? Self.desktopUserAgent : nil
        }
        decisionHandler(BrowserNavigationPolicy.allows(navigationAction.request.url) ? .allow : .cancel, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(BrowserNavigationPolicy.allows(navigationResponse.response.url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        error = nil
        loginPolicy.started()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        updateNavigation()
        if let url = webView.url { apply(loginPolicy.finished(url, available: electronicSignatureAvailable)) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
        restoreMobileBrowser()
        self.error = (error as NSError).code == NSURLErrorCancelled ? nil : L10n.text(.browser_page_unavailable)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading = false
        restoreMobileBrowser()
        self.error = (error as NSError).code == NSURLErrorCancelled ? nil : L10n.text(.browser_page_unavailable)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { updateNavigation() }

    private func updateNavigation() {
        url = webView.url
        title = webView.title
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    /// A portal's target=_blank links stay inside the foreground app.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, BrowserNavigationPolicy.allows(navigationAction.request.url) {
            restoreMobileBrowser()
            webView.load(BrowserLocale.request(navigationAction.request, language: BrowserLocale.language))
        }
        return nil
    }
}

private struct PortalWebView: UIViewRepresentable {
    let browser: PortalBrowser
    func makeUIView(context: Context) -> WKWebView { browser.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Adapter tiles (docs/10 §3 ConnectionGuide).
struct ConnectionGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ReaderGuideContent()
            .navigationTitle(L10n.text(.nfc_how_it_works))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L10n.text(.ui_done)) { dismiss() } }
        }
    }

}

struct ReaderGuideContent: View {
    var body: some View {
            List {
                Section {
                    Text(L10n.text(.ui_iphone_ipad_os_17_or_later))
                }
                Section(L10n.text(.ui_how_to_connect_the_reader)) {
                    tile("cable.connector", L10n.text(.ui_usb_c_usb_a),
                         L10n.text(.ui_usb_c_reader_connection))
                    tile("bolt.horizontal", L10n.text(.ui_lightning_to_usb_a_adapter),
                         L10n.text(.ui_lightning_reader_connection))
                }
                Section {
                    Text(L10n.text(.ui_the_bit4id_minilector_reader_is_detected_automatically_insert_the_card_with_the_chip_fac))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    CardHelpSection(usesReader: true).padding(.vertical, 4)
                }
            }
    }

    private func tile(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.brand).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
