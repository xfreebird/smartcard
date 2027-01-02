import SwiftUI
import AppIntents
import CoreSpotlight
import MoldSignKit

/// iOS / iPadOS app: Semnează · Verifică · Browser · Card (docs/10 §4.4).
@main
struct MoldSigniOSApp: App {
    @UIApplicationDelegateAdaptor(QuickActionsAppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    init() { ESemnBunShortcuts.updateAppShortcutParameters() }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(model)
                .appPreferences()
                .task {
                    HomeScreenQuickActions.refresh()
                    model.start()
                    model.setComputerSigningActive(true)
                    model.addFiles(SharedDocumentInbox.takeDocuments(queued: model.signItems.map(\.url)))
                }
                .onOpenURL { url in
                    if DocumentWidgetSnapshot.open(url) { return }
                    // The computer's connection code, scanned with the Camera (PS-06).
                    if model.computerSigner.receive(url) { return }
                    if ["https", "http"].contains(url.scheme?.lowercased() ?? L10n.text(.ui_)) { model.browserURL = url }
                    else if url.scheme == "esemnbun", url.host == "browser",
                            let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                            let webURL = URL(string: target), ["https", "http"].contains(webURL.scheme?.lowercased() ?? L10n.text(.ui_)) {
                        model.browserURL = webURL
                    } else if url.isFileURL { model.addFiles([url]) }
                }   // "Open in…" / share-to (IOS-04)
        }
        .onChange(of: scenePhase) { _, phase in
            // R-01: iOS suspends us in the background; the bridge only serves while we are foreground
            if phase == .active {
                if wasInBackground { wasInBackground = false; model.recoverReaders() }
                HomeScreenQuickActions.refresh()
                DocumentDiscovery.refresh()
                let shared = SharedDocumentInbox.takeDocuments(queued: model.signItems.map(\.url))
                model.addFiles(shared)
                if !shared.isEmpty { NotificationCenter.default.post(name: .sharedDocumentsImported, object: nil) }
                if model.bridgeEnabled { model.startBridge() }
                model.setComputerSigningActive(true)
            }
            if phase == .background {
                wasInBackground = true
                model.pauseReaderRecovery()
                DocumentWidgetSnapshot.refresh()
                HomeScreenQuickActions.refresh()
                model.stopBridge()
                // Like the bridge, the phone answers a computer only while it is on screen.
                model.setComputerSigningActive(false)
            }
        }
    }
}

struct RootTabView: View {
    enum TabID: String { case sign, verify, documents, browser; case settings = "card" }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var windowSize
    @State private var identityPreview = MobileIdentityPreview()
    @State private var shortcutNavigation = ShortcutNavigation.shared
    @State private var tab: TabID = {
        #if DEBUG
        // Keep the previous card route as an alias for Settings in debug captures.
        if let raw = ProcessInfo.processInfo.environment["MSIGN_DEMO_TAB"], let tab = TabID(rawValue: raw == "settings" ? "card" : raw) { return tab }
        #endif
        return .sign
    }()

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            NavigationStack { SignScreen(onOpenDocuments: { tab = .documents }) }
                .environment(\.horizontalSizeClass, windowSize)
                .tabItem { Label(L10n.text(.ui_sign), systemImage: "signature") }
                .tag(TabID.sign)
            NavigationStack { VerifyScreen() }
                .environment(\.horizontalSizeClass, windowSize)
                .tabItem { Label(L10n.text(.ui_verify), systemImage: "checkmark.seal") }
                .tag(TabID.verify)
            NavigationStack { ActivityScreen() }
                .environment(\.horizontalSizeClass, windowSize)
                .tabItem { Label(L10n.text(.saved_title), systemImage: "folder") }
                .tag(TabID.documents)
            NavigationStack { BrowserScreen() }
                .environment(\.horizontalSizeClass, windowSize)
                .tabItem { Label(L10n.text(.ui_browser), systemImage: "globe") }
                .tag(TabID.browser)
            NavigationStack { MobileSettingsView() }
                .environment(\.horizontalSizeClass, windowSize)
                .tabItem { Label(L10n.text(.ui_settings), systemImage: "gearshape") }
                .tag(TabID.settings)
        }
        // Keep all five tabs visible even in a narrow tablet window. The
        // navigation stacks above retain the actual size for their layouts.
        .environment(\.horizontalSizeClass, .compact)
        .environment(identityPreview)
        .onChange(of: phase) { _, next in
            if next == .background { identityPreview.clear() }
        }
        .onChange(of: model.demoMode) { _, _ in identityPreview.clear() }
        .onChange(of: model.mobileIdentityRevision) { _, _ in
            if !model.demoMode && !model.identityOffline { identityPreview.refresh(model.mobileIdentityIndex()) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            identityPreview.clear()
            model.lockRomanianImages()
            model.computerSigner.cancelPreview()
        }
        .onChange(of: model.computerSigner.sharingPreview) { _, sharing in
            if sharing { identityPreview.suppressAutomaticUnlock() }
        }
        .onContinueUserActivity(DocumentDiscovery.activityType, perform: DocumentDiscovery.resume)
        .onContinueUserActivity(CSSearchableItemActionType, perform: DocumentDiscovery.resume)
        .userActivity(DocumentDiscovery.activityType, isActive: tab == .documents) { activity in
            activity.title = L10n.text(.saved_title)
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
            activity.isEligibleForPublicIndexing = false
        }
        .onChange(of: model.browserURL) { _, url in if url != nil { tab = .browser } }
        .onReceive(NotificationCenter.default.publisher(for: .sharedDocumentsImported)) { _ in tab = .sign }
        .task { consumeShortcutNavigation() }
        .onChange(of: shortcutNavigation.request?.id) { _, _ in consumeShortcutNavigation() }
        .onChange(of: shortcutNavigationBlocked) { _, blocked in
            if !blocked { consumeShortcutNavigation() }
        }
        .tint(Theme.brand)
        .sheet(item: $model.bridgeStampRequest, onDismiss: { model.finishBridgeStampDismissal() }) { stamp in
            PDFStampEditor(url: stamp.url, initial: StampPreferences.requestStamp, holder: stamp.holder,
                save: { model.answerBridgeStamp(.proceed($0), afterDismissal: true) },
                onCancel: { model.answerBridgeStamp(.cancel, afterDismissal: true) }, requester: stamp.origin)
                .interactiveDismissDisabled()
        }
        .sheet(item: $model.pinRequest) { request in
            PinEntryView(request: request, initialPIN: model.carriedSigningPIN(for: request),
                         onSubmit: { model.submitPIN($0, remember: $1, accessNumber: $2, for: request) },
                         onCancel: { model.cancelPIN(for: request) })
                .id(request.id)
                .presentationDetents([.large])
                .interactiveDismissDisabled()
        }
        .sheet(item: $model.consentRequest) { consent in
            ConsentView(consent: consent) { model.answerConsent(consent, approved: $0, trust: $1) }
                .id(consent.id)
                .presentationDetents([.large])
                .interactiveDismissDisabled()
        }
        .sheet(item: $model.computerSignRequest) { request in
            ComputerRequestView(request: request, contactless: model.signingMethod == .nfc) {
                model.answerComputerRequest($0)
            }
            .presentationDetents([.medium, .large])
            .interactiveDismissDisabled()
        }
        .sheet(item: Binding(get: { model.computerSigner.imageRequest }, set: { _ in })) { request in
            ComputerCEIImagesView(request: request)
                .environment(model).appPreferences()
                .onDisappear { model.computerSigner.answerImages(request, payload: nil) }
        }
        .sheet(item: Binding(get: { model.computerSigner.hubRequest }, set: { _ in })) { request in
            HUBLoginSheet(computer: request.computer) { destination in
                model.computerSigner.answerHub(request.id, destination: destination)
            }
            .onDisappear { model.computerSigner.answerHub(request.id, destination: nil) }
            .appPreferences()
        }
        .sheet(item: Binding(get: { model.computerSigner.previewRequest }, set: { _ in })) { request in
            ComputerPreviewRequestView(request: request, signer: model.computerSigner)
                .presentationDetents([.fraction(request.accounts.count > 1 ? 0.86 : 0.68), .large])
                .presentationBackground(Color(uiColor: .systemBackground))
                .interactiveDismissDisabled()
        }
        .sheet(item: Binding(get: { model.computerSigner.pairing },
                             set: { if $0 == nil { model.computerSigner.endPairing() } })) { _ in
            // Full height: the confirmation text fits at every text size and the code step has a keyboard.
            ComputerPairingSheet().environment(model).appPreferences()
                .presentationDetents([.large])
        }
        // Another card on the phone: connected computers must learn it before they ask again.
        .onChange(of: model.signingCertificate?.der) { _, _ in model.computerSigner.cardChanged() }
    }

    private var shortcutNavigationBlocked: Bool {
        model.light == .busy || model.computerSigner.sharingPreview
    }

    private func consumeShortcutNavigation() {
        guard !shortcutNavigationBlocked else { return }
        guard let request = shortcutNavigation.request else { return }
        shortcutNavigation.request = nil
        if let purpose = request.pickerPurpose {
            tab = purpose == .verify ? .verify : .sign
            shortcutNavigation.pendingPDFSelection = .init(id: request.id, purpose: purpose, waitsForIntent: request.pickerWaitsForIntent)
        } else if let url = request.preparedURL {
            model.addFiles([url])
            tab = .sign
        } else if let reports = request.reports, let filename = request.filename {
            model.clearVerification()
            // Results contain metadata only. The shortcut's private input copy has been erased;
            // this display URL is deliberately not a file URL or persistent document permission.
            let displayURL = URL(string: "esemnbun-verification://result")!.appendingPathComponent(filename)
            model.verifyFile = displayURL
            model.verifyReports = reports
            model.verifiedDocuments = [(displayURL, reports)]
            tab = .verify
        } else {
            if let id = request.documentID { shortcutNavigation.selectedDocumentID = id }
            tab = .documents
        }
    }
}
