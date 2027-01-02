import CAdwaita
import Dispatch
import Foundation
import MoldSignKit

/// App state and flows for the GNOME app; the GTK counterpart of apple/Apps/Shared/Model/AppModel.swift.
///
/// Threading: every property is read and written on the GTK main thread only. Card, vault and
/// validation work runs on background queues and comes back through `onMain` (GLib main loop,
/// not DispatchQueue.main). The core serializes card access itself (one card operation at a time).
final class AppController {
    // Readers / cards (several eID cards can be connected)
    private(set) var status: ReaderStatus { get { readers.status } set { readers.status = newValue } }
    private(set) var cards: [CardSlot] { get { readers.cards } set { readers.cards = newValue } }
    var selectedReaderName: String? { readers.selectedReaderName }
    private(set) var lastAttemptsLeft: Int?

    /// The card the UI signs with: the user's pick, else the first inserted one.
    var selectedCard: CardSlot? { cards.first { $0.reader == selectedReaderName } ?? cards.first }
    var certificate: SigningService.CertificateSummary? { selectedCard?.certificate }
    var hasStoredPIN: Bool { selectedCard?.hasStoredPIN ?? false }

    // Sign
    private(set) var signItems: [SignItem] = []
    private(set) var isSigning = false {
        didSet { if !isSigning { readers.reloadTokensIfNeeded() } }
    }
    private(set) var currentStep: UIStep?
    private(set) var lastSigned: [URL] = []
    private(set) var lastError: (message: String, recovery: String)?

    // Phone as the card (PS-12, spec/phone-signer.md): pairing, the Bluetooth link and what the Sign page shows
    let phone: PhoneSignerComputerController
    private let phoneStore: any PhoneSignerPeerStoring
    /// Sign page: the card is on a paired phone. Bluetooth is used only while this holds and the window is open.
    private(set) var usesPhone = false
    /// Set by the window (`setWindowVisible`): the app can start, and stay, without one.
    private var windowVisible = false
    private var pairingRequested = false
    private var phoneViews = Set<UUID>()
    private var identityPhoneWanted: Bool { !phoneViews.isEmpty }
    private var phoneSession: PhoneSignerComputerSession?
    private var phoneCancel: PhoneSigningCancel?
    /// Tests replace the document builder behind the phone's signature.
    var phoneBatchSigner: ((PhoneSignatureProducer) -> any BatchSigning)?
    #if MOLDSIGN_DEMO
    /// Debug screenshots of the phone states without Bluetooth (`MSIGN_DEMO_PHONE`, `MSIGN_DEMO_PAIRING`).
    private(set) var phonePreview: PhoneSignerPanel?
    private(set) var pairingPreview: PhoneSignerPairingView?
    #endif

    // Verify
    private let verification = VerificationWorkspace()
    private(set) var verifiedDocuments: [(url: URL, reports: [SignatureReport])] {
        get { verification.documents }
        set { verification.documents = newValue }
    }
    private(set) var verifyFile: URL? {
        get { verification.file }
        set { verification.file = newValue }
    }
    private(set) var verifyReports: [SignatureReport]? {
        get { verification.reports }
        set { verification.reports = newValue }
    }

    // Activity, settings, bridge, PIN vault
    /// Pruned on load: entries whose file was deleted or moved are dropped (browser requests stay).
    private(set) var activity: [ActivityItem]
    private(set) var signedDocuments: [ActivityItem]
    private let activityStore: any ActivityStoring
    var settings: AppSettings { preferences.settings }
    private let preferences: SettingsCoordinator
    var bridgeState: BridgeState { bridge.state }
    /// The bridge runs, and this network does not lead its name to this computer: a site opened in a browser
    /// finds no card (LNX-16). The usual cause is DNS Rebind Protection in the router.
    private(set) var bridgeNameBlocked = false
    private var bridgeNameRun = 0
    private var bridgeWasRunning = false
    private var watchesNetwork = false
    private let bridgeNameResolver: BridgeNameCheck.Resolver
    private(set) var vaultProblem: String?
    /// A browser request was approved and the card is signing it (blue status light until `onSignResult`).
    private(set) var bridgeSigning = false

    /// A card or token PIN is being changed. `isSigning` is set too: it keeps every other card operation out.
    var isChangingPIN: Bool { pinChangeStep != nil || tokenPINChangeStep != nil }

    /// docs/10 §0.1 five-state status light, shown in the window (Sign page action bar, UX-01).
    var statusLight: StatusLight {
        StatusLight.from(status: status, cardCount: cards.count, busy: isSigning || bridgeSigning, changingPIN: isChangingPIN,
                         isUSBToken: selectedCard?.isUSBToken == true, hasUSBToken: cards.contains(where: \.isUSBToken))
    }

    /// docs/10 §0.2b two-state status for the Background portal (UX-11): the chosen source's, reader or phone.
    var trayStatus: TrayStatus {
        guard usesPhone else { return TrayStatus.from(cards: cards, selected: selectedCard, status: status) }
        return TrayStatus.from(phone: phonePanel, light: signStatusLight, looking: looksForPhone)
    }

    /// Something is looking for the phone: the window is open, or a preview stands in for it.
    private var looksForPhone: Bool {
        #if MOLDSIGN_DEMO
        if phonePreview != nil { return true }
        #endif
        return phone.connection != .off
    }

    /// The Background portal identifies an app by its scope, which a demo preview launched from the app shares:
    /// fictional cards must never replace the real app's status there.
    var backgroundStatusText: String? { isDemo ? nil : trayStatus.text }

    // UI hooks, installed by MainWindow (all called on the main thread).
    var askPIN: ((PinRequest, @escaping (PinEntry?) -> Void) -> Void)?
    var askStamp: ((SignItem, String, String?, @escaping (PDFStampDecision) -> Void) -> (() -> Void))?
    /// One editor, one consent. A nil answer cancels, a nil element signs that PDF without a stamp.
    var askAgentBatch: (([SignItem], String, String, [String], @escaping ([PDFStampPlacement?]?) -> Void) -> (() -> Void))?
    private var cancelStamp: (() -> Void)?
    var askConsent: ((ConsentRequest, @escaping (ConsentAnswer) -> Void) -> Void)?
    var askAgentApproval: ((_ heading: String, _ body: String, _ action: String, @escaping (Bool) -> Void) -> Void)?
    var askConfirm: ((_ heading: String, _ body: String, _ action: String, @escaping (Bool) -> Void) -> Void)?
    var toast: ((String) -> Void)?
    /// Toast with one button, e.g. "Document semnat" + "Arată".
    var toastWithAction: ((_ text: String, _ button: String, _ action: @escaping () -> Void) -> Void)?
    var presentWindow: (() -> Void)?
    /// The Sign page is the one in front of the person.
    var signPageVisible: (() -> Bool)?
    var configureLoginStartup: ((Bool, @escaping (Bool) -> Void) -> Void)?
    private(set) var configuringLoginStartup = false
    /// A hidden app is opened by starting it again. `MoldSignApp` says whether that reaches this process.
    var canReopenWhenHidden = true { didSet { if canReopenWhenHidden != oldValue { changed() } } }
    /// Shows a file in the file manager (OpenURI portal / FileManager1).
    var reveal: ((URL) -> Void)?

    let service: SigningService
    private let vault: any PINStoring
    private let previewVault: (any PINStoring)?
    private(set) lazy var identityCards = IdentityCards(pins: vault, previews: previewVault, queue: vaultQueue,
        changed: { [weak self] in self?.directoryChanged() },
        storageError: { [weak self] in self?.toast?(L10n.text(.linux_cards_error)) })
    private let readers: ReaderSession
    private let batchSigner: any BatchSigning
    private let allowsDemoSigning: Bool
    private let documentVerifier: any DocumentVerifying
    private let stampPictures: any StampPictureStoring
    private let diagnostics: AppDiagnostics

    init(service: SigningService = .shared, vault: any PINStoring = PinVault(), previewVault: (any PINStoring)? = nil,
         monitor: any CardMonitoring = ReaderMonitor(),
         transportFactory: ((String?) throws -> CardTransport)? = nil,
         batchSigner: (any BatchSigning)? = nil, documentVerifier: (any DocumentVerifying)? = nil,
         cardData: (any CardDataProviding)? = nil, activityStore: (any ActivityStoring)? = nil,
         settingsStore: any SettingsStoring = JSONSettingsStore(), bridge: any BridgeHosting = BridgeHost(),
         phoneStore: (any PhoneSignerPeerStoring)? = nil, phoneCentral: (() -> PhoneSignerScanning)? = nil,
         bridgeNameResolver: @escaping BridgeNameCheck.Resolver = BridgeNameCheck.systemResolver,
         stampPictures: (any StampPictureStoring)? = nil, diagnostics: AppDiagnostics? = nil,
         demo: DemoMode? = DemoMode.current) {
        self.demo = demo
        self.bridgeNameResolver = bridgeNameResolver
        let demoSession = demo != nil
        // The demo keeps its own stamp picture and log: never the real app's files.
        self.stampPictures = stampPictures ?? (demoSession ? MemoryStampPictureStore() as any StampPictureStoring : FileStampPictureStore())
        self.diagnostics = diagnostics ?? (demoSession ? AppDiagnostics.demo() : AppDiagnostics())
        // The demo never reads the real key or the paired phones, and never touches Bluetooth.
        let phoneStore: any PhoneSignerPeerStoring = demoSession ? DemoPhoneStore() : (phoneStore ?? PhoneSignerKeyStore())
        self.phoneStore = phoneStore
        phone = PhoneSignerComputerController(store: phoneStore, central: phoneCentral ?? { BlueZCentral() },
                                              computerName: String(cString: g_get_host_name()), home: { onMain($0) })
        let vault: any PINStoring = demoSession ? DemoPINStore() : vault
        let resolvedActivityStore: any ActivityStoring = activityStore ??
            (demoSession ? MemoryActivityStore() as any ActivityStoring : JSONActivityStore())
        self.activityStore = resolvedActivityStore
        activity = resolvedActivityStore.loadActivity().filter(\.isShowable)
        signedDocuments = resolvedActivityStore.loadDocuments().filter(\.isShowable)
        self.bridge = bridge
        self.preferences = SettingsCoordinator(store: demoSession ? MemorySettingsStore(settingsStore.load()) : settingsStore)
        #if MOLDSIGN_DEMO
        if let scenario = ScenarioDocumentSigner.selected {
            self.allowsDemoSigning = true
            self.batchSigner = batchSigner ?? BatchSigningService(signer: ScenarioDocumentSigner(scenario), vault: DemoPINStore())
        } else {
            self.allowsDemoSigning = false
            self.batchSigner = batchSigner ?? BatchSigningService(signer: DocumentSigner(service: service), vault: vault)
        }
        #else
        self.allowsDemoSigning = false
        self.batchSigner = batchSigner ?? BatchSigningService(signer: DocumentSigner(service: service), vault: vault)
        #endif
        self.documentVerifier = documentVerifier ?? DocumentVerifier(service: service)
        self.service = service
        self.vault = vault
        self.previewVault = demoSession ? nil : previewVault
        let resolvedCardData: any CardDataProviding
        if let demo {
            resolvedCardData = cardData ?? DemoCardDataProvider(demo: demo)
        } else {
            resolvedCardData = cardData ?? LiveCardDataProvider(service: service, vault: vault)
        }
        self.readers = ReaderSession(service: service, vault: vault, monitor: monitor,
                                     transportFactory: transportFactory, cardData: resolvedCardData, demo: demo)
        readers.isBusy = { [weak self] in self?.isSigning ?? false }
        readers.onChange = { [weak self] in self?.cardsChanged() }
        readers.onInsertion = { [weak self] in self?.presentWindow?() }
        readers.onSelection = { [weak self] in
            self?.lastAttemptsLeft = nil
            self?.authorization.cancel()
        }
        readers.showOnCardInsertion = { [weak self] in self?.settings.showOnCardInsertion ?? false }
        phone.onChange = { [weak self] in
            guard let self else { return }
            if self.phone.tokenFamily != nil, let id = self.phone.certificate?.sha1Hex { self.identityCards.unregisterToken(id) }
            self.cardsChanged()
        }
        applyTokenSettings()
        if !demoSession, service.identityTransportFactory == nil {
            service.identityTransportFactory = transportFactory ?? { reader in
                try PCSCTransport(readerName: reader, exclusive: true)
            }
        }
    }
    private let bridge: any BridgeHosting
    private let authorization = BridgeAuthorizationCoordinator()
    private var observers: [Int: () -> Void] = [:]
    private var nextObserver = 0
    private var renderScheduled = false
    /// Set by `shutdown()`. The views may be gone by then (a closed window destroys its widgets while the page
    /// objects live on), so nothing is redrawn afterwards, not even a redraw that was already queued.
    private var stopped = false

    private(set) lazy var mcp = MCPService(controller: self)
    private let cardQueue = DispatchQueue(label: "md.moldsign.card")
    private let phoneQueue = DispatchQueue(label: "md.moldsign.phone")
    private let vaultQueue = DispatchQueue(label: "md.moldsign.vault")
    private lazy var pinSaves = PINSaveAuthority(queue: vaultQueue)
    private var browserPINGrant: BrowserPINGrant?
    private let verifyQueue = DispatchQueue(label: "md.moldsign.verify")

    /// The interactive demo has no card, keyring or bridge I/O.
    private let demo: DemoMode?
    var isDemo: Bool { demo != nil }
    /// Sandboxed packages cannot use token clients installed on the host.
    var offersTokenClients: Bool {
        !isDemo && !LoginStartup.sandboxed && !FileManager.default.fileExists(atPath: "/.flatpak-info")
            && ProcessInfo.processInfo.environment["SNAP"] == nil
    }
    var requestDemoMode: ((Bool) -> Void)?
    #if MOLDSIGN_DEMO
    private var demoDocuments: DemoDocuments?
    private(set) var demoPrepared = false
    var showDemoPage: ((String) -> Void)?
    var showDemoPreferences: (() -> Void)?
    #endif

    /// Registers a re-render callback (called once now, then after state changes). Returns a token for `unobserve`.
    @discardableResult
    func observe(_ callback: @escaping () -> Void) -> Int {
        nextObserver += 1
        observers[nextObserver] = callback
        callback()
        return nextObserver
    }

    func unobserve(_ token: Int) {
        observers[token] = nil
    }

    /// Coalesces bursts of changes (progress steps, monitor ticks) into one re-render on the next
    /// main-loop iteration, which also keeps signal handlers from rebuilding the widget that emitted them.
    private func changed() {
        guard !stopped, !renderScheduled else { return }
        renderScheduled = true
        onMain { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            guard !self.stopped else { return }
            if let form = self.savedPINForm, !self.isCurrent(form) { form.close?() }
            self.observers.keys.sorted().forEach { self.observers[$0]?() }
        }
    }

    func start() {
        MSLog.sink = nil   // SEC-04: core traces contain SM session keys
        if let demo {
            vaultProblem = DemoMode.screenshotCapture ? nil : L10n.text(.linux_demo_mode)
            activity = []
            signedDocuments = []
            preferences.update { $0.bridgeEnabled = false }
            identityCards.startDemo(demo.identities)
            demo.savedTokens.forEach { identityCards.rememberToken($0) }
            readers.apply(demo.snapshot)
            #if MOLDSIGN_DEMO
            after(milliseconds: 900) { [weak self] in self?.prepareDemoScenario() }
            if let value = ProcessInfo.processInfo.environment["MSIGN_DEMO_SELECTED"], let index = Int(value),
               cards.indices.contains(index) {
                selectCard(cards[index].reader)
            }
            phonePreview = PhonePreview.panel(certificate: demo.certificates.sorted { $0.key < $1.key }.first?.value)
            pairingPreview = PhonePreview.pairing
            usesPhone = phonePreview != nil
            #endif
            return
        }
        // Left on in Preferences: the log continues with this start (spec/diagnostics.md §1).
        if settings.diagnosticLogEnabled { diagnostics.start(language: appLanguage) }
        readers.start()
        setSigningSource(phone: settings.signWithPhone, remember: false)
        mcp.start()
        identityCards.start()
        for peer in phone.phones {
            if let der = peer.certificate, (1...4096).contains(der.count) {
                let id = der.sha1().hexString.lowercased()
                if peer.token == nil { identityCards.register(id) } else { identityCards.unregisterToken(id) }
            }
        }
        let vault = self.vault
        vaultQueue.async { [weak self] in
            let problem = vault.availabilityProblem()
            onMain { [weak self] in
                self?.vaultProblem = problem
                self?.changed()
            }
        }
        if settings.bridgeEnabled { startBridge() }
    }

    #if MOLDSIGN_DEMO
    private func prepareDemoScenario() {
        guard isDemo else { return }
        guard let scenario = DemoScenario.current else { demoPrepared = true; return }
        do {
            let files = try DemoDocuments()
            demoDocuments = files
            let state = DemoScenarioState(scenario: scenario, files: files)
            signItems = state.signItems
            isSigning = state.isSigning
            currentStep = state.currentStep
            lastAttemptsLeft = state.lastAttemptsLeft
            lastError = state.lastError
            lastSigned = state.lastSigned
            verifyFile = state.verifyFile
            verifyReports = state.verifyReports
            activity = state.activity
            signedDocuments = state.signedDocuments
            showDemoPage?(scenario.page)
            changed()
            if scenario == .pin || scenario == .pinError {
                askPIN?(PinRequest(holder: certificate?.holder ?? "POPESCU ION · DEMO",
                    purpose: (certificate?.holder ?? "POPESCU ION · DEMO") + "\n" +
                        signItems.map { "\($0.url.lastPathComponent) → \($0.format.label)" }.joined(separator: "\n"), attemptsLeft: lastAttemptsLeft,
                    canRemember: false, vaultProblem: DemoMode.screenshotCapture ? nil : L10n.text(.ui_demo_data_no_real_card_pin_or_signatures))) { _ in }
            } else if scenario == .settings {
                showDemoPreferences?()
            }
            demoPrepared = true
        } catch {
            lastError = (L10n.text(.ui_demo_data_could_not_be_prepared), error.localizedDescription)
            changed()
            // Do not emit the ready marker: the capture driver must fail instead of taking a stale page.
        }
    }
    #endif

    func shutdown() {
        stopped = true
        tokenPINChangeGate?.cancel()
        identityCards.lock()
        cancelPhoneSigning()
        endPhonePairing()
        phone.setWanted(false)
        mcp.stop()
        readers.stop()
        stopBridge()
        diagnostics.stop()
    }

    func rereadCards() { readers.rereadCards() }
    func rereadCard(reader: String) { readers.rereadCard(reader: reader) }
    func retryCard() { readers.retryCard() }
    private var preview: (account: String, explicit: Bool)?
    private var lastReaderAccount: String?
    private var manualInsertions: Set<String>?

    var signingWallet: SigningWallet {
        SigningWallet(readers: cards, active: selectedCard,
                      directory: identityCards.index, preview: preview?.account)
    }

    func selectSigningPage(_ page: SigningWallet.Page) {
        guard !isSigning, !bridgeSigning, !identityCards.busy, !usesPhone,
              signingWallet.pages.contains(page) else { return }
        switch page {
        case .reader(let slot):
            selectCard(slot.reader)
        case .saved(let id):
            preview = (id, true)
            changed()
        }
    }

    func selectCard(_ reader: String) {
        guard !isSigning, cards.contains(where: { $0.reader == reader }) else { return }
        if preview != nil {
            preview = nil
            changed()
        }
        manualInsertions = Set(cards.map(\.key))
        readers.selectCard(reader)
    }

    private func directoryChanged() {
        if !isSigning {
            for index in signItems.indices where signItems[index].handwritingCard != nil {
                guard signItems[index].handwritingCard != identityCards.ceiImages?.certificate.sha1Hex.lowercased() else { continue }
                signItems[index].stamp = nil
                signItems[index].handwritingCard = nil
            }
        }
        if let id = preview?.account, !identityCards.index.cards.contains(where: { $0.id == id }) {
            preview = nil
        }
        changed()
    }

    func selectCertificate(_ der: Data?, on key: String) {
        guard !bridgeSigning, !identityCards.busy else { return }
        readers.selectCertificate(der, on: key)
    }

    /// The panel retains a certificate while reconnecting. Only the link that
    /// actually announced this card can display or request its details.
    var identitySession: PhoneSignerComputerSession? {
        guard let session = phone.liveSession, session.isOpen, phone.pairing == nil,
              session.phoneKey == phone.phone?.key, let cert = phone.certificate,
              session.certificate == cert.der else { return nil }
        return session
    }

    private func cardsChanged() {
        authorization.cardsChanged(cards)
        // A different reader can immediately become active after a removal.
        // Keep the displayed registered account until it returns or the user
        // deliberately picks another card, even across out-of-order reads.
        if preview == nil, let previous = lastReaderAccount,
           !cards.contains(where: { $0.certificate?.sha1Hex.lowercased() == previous }),
           identityCards.index.cards.contains(where: { $0.id == previous }) {
            preview = (previous, false)
        }
        lastReaderAccount = certificate?.sha1Hex.lowercased()
        adjustDocumentsForCard()
        // An earlier preferred reader can finish discovery after the chosen
        // card. It must not take over the user's pick for this insertion.
        if let manualInsertions, manualInsertions != Set(cards.map(\.key)) { self.manualInsertions = nil }
        if !isDemo {
            identityCards.observe(cards: cards, phone: identitySession) { [weak self] reader in
                guard let self, self.preview == nil, self.manualInsertions == nil else { return }
                self.readers.selectCard(reader)
            }
        }
        if let target = preview, let slot = cards.first(where: { $0.certificate?.sha1Hex.lowercased() == target.account }) {
            if target.explicit {
                selectCard(slot.reader)
            } else {
                // A normal reinsertion still honours the saved default.
                preview = nil
                readers.selectCard(slot.reader)
            }
        }
        changed()
    }

    private func setStoredPIN(_ stored: Bool, certID: String) {
        readers.setStoredPIN(stored, certID: certID)
        identityCards.setPIN(stored, id: certID)
    }

    func preferCard(_ id: String) {
        identityCards.prefer(id)
        if let slot = cards.first(where: { $0.certificate?.isUSBToken == false && $0.certificate?.sha1Hex == id }) { selectCard(slot.reader) }
    }

    func saveCurrentPIN() { savePINForCard(selectedCard) }

    func savePINForCard(_ card: CardSlot?) {
        guard card?.isUSBToken != true else { return }
        guard !isDemo, !isSigning, !bridgeSigning, !identityCards.busy,
              let card, let cert = card.certificate, vaultProblem == nil else {
            toast?(vaultProblem ?? L10n.text(.linux_cards_connect))
            return
        }
        let pinSavePermit = cert.linuxPINCredentialID.map { pinSaves.permit(for: $0) }
        let prompt = PinRequest(holder: cert.holder, purpose: cert.holder + "\n" + L10n.text(.linux_cards_pin_hint),
                                attemptsLeft: nil, canRemember: false, vaultProblem: nil, saveOnly: true, country: cert.country)
        askPIN?(prompt) { [weak self] entry in
            guard let self, let entry else { return }
            guard self.cards.contains(where: { $0.key == card.key && $0.certificate?.der == cert.der }),
                  !self.isSigning, !self.bridgeSigning else {
                self.toast?(L10n.text(.linux_card_changed))
                return
            }
            self.identityCards.savePIN(entry.pin, for: cert, pinSavePermit: pinSavePermit) { [weak self] saved in
                if saved { self?.setStoredPIN(true, certID: cert.sha1Hex) }
                self?.toast?(L10n.text(saved ? .ui_the_pin_is_saved_in_gnome_keyring : .linux_cards_error))
            }
        }
    }

    // MARK: - Replace a saved PIN

    /// The open form. It belongs to one account and dies with its saved PIN, a lock or another operation.
    private final class SavedPINForm {
        let account: String
        let permit: PINSavePermit
        let lockGeneration: Int
        /// A failed write may have removed the old value; the form is then offered once more.
        var writeFailed = false
        var close: (() -> Void)?

        init(account: String, permit: PINSavePermit, lockGeneration: Int) {
            self.account = account
            self.permit = permit
            self.lockGeneration = lockGeneration
        }
    }
    private var savedPINForm: SavedPINForm?

    /// Whether this computer can write that account now. Nothing reaches the card or token, so it may be away.
    private func canWriteSavedPIN(_ account: String) -> Bool {
        let supported = SavedTokenPIN(id: account)?.isNative ?? SavedCardIndex.valid(account)
        return supported && !stopped && (isDemo || vaultProblem == nil) && !isSigning && !bridgeSigning
            && browserPINGrant == nil && !identityCards.busy && phone.stage == nil
    }

    /// Only where a PIN is already saved for exactly this account.
    func canReplaceSavedPIN(_ account: String) -> Bool {
        guard canWriteSavedPIN(account) else { return false }
        if SavedTokenPIN(id: account) != nil {
            return identityCards.tokenPINs.contains { $0.id == account }
                || cards.contains { $0.storedPINCredentialIDs.contains(account) }
        }
        return identityCards.index.cards.contains { $0.id == account && $0.pin }
            || cards.contains { $0.hasStoredPIN && $0.certificate?.linuxPINCredentialID == account }
    }

    private func isCurrent(_ form: SavedPINForm) -> Bool {
        form.permit.isCurrent && form.lockGeneration == identityCards.lockGeneration
            && (form.writeFailed ? canWriteSavedPIN(form.account) : canReplaceSavedPIN(form.account))
    }

    /// Replaces only the PIN this computer keeps. The old value is never read; the card or token is not used.
    func replaceSavedPIN(account: String) {
        guard savedPINForm == nil, canReplaceSavedPIN(account) else { return }
        askForSavedPIN(SavedPINForm(account: account, permit: pinSaves.permit(for: account),
                                    lockGeneration: identityCards.lockGeneration))
    }

    private func askForSavedPIN(_ form: SavedPINForm, problem: String? = nil) {
        guard let ask = askPIN else { return }
        let account = form.account
        let connected = cards.flatMap(\.availableCertificates).first { $0.linuxPINCredentialIDs.contains(account) }
        let entry = SavedTokenPIN(id: account)
        let saved = identityCards.tokenPINs.first { $0.id == account }
        let certificate = connected ?? (entry == nil ? identityCards.preview(account)?.certificate : nil)
        let holder = certificate?.holder ?? saved?.holder ?? (entry == nil ? "…" + account.suffix(8).uppercased() : "")
        let kind: PinRequest.TokenPIN? = entry.map {
            $0.family == .ePass2003 ? .ePass2003 : $0.signaturePIN ? .safeNetSignature : .safeNetUser
        }
        let about = entry.map { $0.displayName + (holder.isEmpty ? "" : "\n" + holder) } ?? holder
        let hint = L10n.text(entry == nil ? .linux_cards_pin_hint : .saved_pin_change_detail)
        // A card that is away is asked for the PIN of the country it said while it was here.
        let country: CardCountry = entry == nil && (certificate?.country == .romania || identityCards.isRomanian(account))
            ? .romania : .moldova
        var request = PinRequest(holder: holder, purpose: about + "\n" + hint, attemptsLeft: nil, canRemember: false,
                                 vaultProblem: nil, tokenPIN: kind, country: country, certificateFingerprint: entry?.fingerprint)
        request.saveOnly = true
        request.replacing = true
        request.saveProblem = problem
        request.presented = { [weak form] close in form?.close = close }
        savedPINForm = form
        let accepts = request.accepts
        ask(request) { [weak self] answer in
            guard let self else { return }
            let current = self.isCurrent(form)
            self.savedPINForm = nil
            form.close = nil
            guard let answer else { return }
            guard current, accepts(answer.pin) else { self.toast?(Self.savedPINFailure); return }
            self.writeSavedPIN(answer.pin, holder: holder, form: form)
        }
    }

    private static var savedPINFailure: String {
        localized(.ui_pin_cannot_be_saved_value, L10n.text(.linux_keyring_unavailable))
    }

    private func writeSavedPIN(_ pin: String, holder: String, form: SavedPINForm) {
        let account = form.account
        guard !isDemo else { toast?(L10n.text(.ui_demo_data_no_real_card_pin_or_signatures)); return }
        // A pending approval or Remember choice must not bring the old PIN back.
        pinSaves.revoke(account)
        let next = SavedPINForm(account: account, permit: pinSaves.permit(for: account), lockGeneration: form.lockGeneration)
        let retry = form.writeFailed
        if SavedTokenPIN(id: account) == nil { bridge.forgetCard(certificateSHA1: account) }
        for cert in cards.flatMap(\.availableCertificates) where cert.linuxPINCredentialIDs.contains(account) {
            bridge.forgetCard(certificateSHA1: cert.sha1Hex)
        }
        let vault = self.vault
        vaultQueue.async { [weak self] in
            // Deleted meanwhile, also by another program: there is nothing to replace.
            let present = retry || vault.hasPIN(certID: account)
            var removed = false
            let saved = present && next.permit.perform({ try vault.save(pin, certID: account, holder: holder) },
                                                       ifRevoked: { removed = vault.delete(certID: account) })
            onMain { [weak self] in
                guard let self, !self.stopped else { return }
                guard next.permit.isCurrent else {
                    if removed { self.setStoredPIN(false, certID: account) }
                    return
                }
                if saved {
                    self.setStoredPIN(true, certID: account)
                    self.toast?(L10n.text(.ui_the_pin_is_saved_in_gnome_keyring))
                } else {
                    if removed { self.setStoredPIN(false, certID: account) }
                    next.writeFailed = true
                    if present, self.isCurrent(next) { self.askForSavedPIN(next, problem: Self.savedPINFailure) }
                    else { self.toast?(Self.savedPINFailure) }
                }
                self.changed()
            }
        }
    }

    func removeIdentity(_ id: String, entireCard: Bool, completion: @escaping (Bool) -> Void) {
        guard !isSigning, !bridgeSigning, !identityCards.busy, SavedCardIndex.valid(id) else {
            return completion(false)
        }
        if entireCard && !isDemo {
            guard phone.forgetCard(certID: id) else { return completion(false) }
            pinSaves.revoke(id)
            bridge.forgetCard(certificateSHA1: id)
            if certificate?.sha1Hex == id { lastAttemptsLeft = nil }
        }
        identityCards.remove(id, entireCard: entireCard) { [weak self] success, pinGone in
            if pinGone { self?.readers.setStoredPIN(false, certID: id) }
            completion(success)
        }
    }

    // MARK: - Signing

    func addFiles(_ paths: [String]) {
        let candidates = DocumentImportPolicy.newFiles(paths.map { URL(fileURLWithPath: $0) },
                                                       excluding: signItems.map(\.url))
        let fresh = candidates.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        guard !fresh.isEmpty else { return }
        // A file starts with the format the card on the page signs: plain XAdES for a Romanian card.
        let country = cardCountry
        signItems += fresh.map { SignItem(url: $0, country: country) }
        adjustDocumentsForCard()
        lastSigned = []
        lastError = nil
        changed()
    }

    /// Everything is signed and nothing waits: Sign shows only the results until they are closed or a document
    /// is added. A document that failed keeps the whole page, to try again.
    var showsOnlyResults: Bool { !lastSigned.isEmpty && signItems.isEmpty && !isSigning }

    /// Closes the "Signed documents" box on Sign. The files and the Documents page keep them.
    func clearSignedResults() {
        guard !isSigning, !lastSigned.isEmpty else { return }
        lastSigned = []
        changed()
    }

    func remove(_ id: UUID) {
        signItems.removeAll { $0.id == id }
        changed()
    }

    func setFormat(_ format: SignFormat, for id: UUID) {
        guard let index = signItems.firstIndex(where: { $0.id == id }) else { return }
        guard SignFormat.choices(for: signItems[index].url, country: cardCountry).contains(format) else { return }
        signItems[index].format = format
        changed()
    }

    /// The country of the card the next signature uses. It follows the card: nobody chooses it. A saved card
    /// that is away keeps the country it said while it was here.
    var cardCountry: CardCountry {
        if usesPhone { return phonePanel.certificate?.country ?? .moldova }
        if let account = preview?.account { return identityCards.isRomanian(account) ? .romania : .moldova }
        return certificate?.country ?? .moldova
    }

    /// What the card that signs next cannot sign is changed to the nearest thing it can
    /// (spec/country-profiles.md "One flow, adjusted by the card"): "XAdES with time" and "XAdES with validation
    /// data" become the plain XAdES for a Romanian card, whose signatures carry no timestamp, a stamp follows
    /// the card's country, and a handwritten signature is dropped for a card that is not the one it was read
    /// from. Without a card nothing is touched.
    private func adjustDocumentsForCard() {
        guard !isSigning, let card = signingCertificate else { return }
        for index in signItems.indices {
            signItems[index].signerCountry = card.country
            signItems[index].format = signItems[index].format.adjusted(for: card.country)
            guard var stamp = signItems[index].stamp else { continue }
            if stamp.isHandwritten {
                if signItems[index].handwritingCard != card.sha1Hex.lowercased() {
                    signItems[index].stamp = nil
                    signItems[index].handwritingCard = nil
                }
                continue
            }
            // The picture the person chose stays theirs: the editor shows a Romanian card's stamp without the
            // Moldovan coat of arms and the core never draws it for that card, so another card finds it kept.
            stamp.country = card.country
            signItems[index].stamp = stamp
        }
    }

    /// The reader that holds this Romanian card now, free for a read of its photo and handwritten signature.
    /// `account`: the card's certificate SHA-1; nil is the card selected for signing.
    private func romanianImagesSlot(_ account: String?) -> CardSlot? {
        guard !isDemo, !isSigning, !bridgeSigning, !identityCards.busy, !stopped else { return nil }
        guard let account else {
            guard !usesPhone, preview == nil, let card = selectedCard, !card.isUSBToken,
                  card.certificate?.country == .romania else { return nil }
            return card
        }
        let wanted = account.lowercased()
        return cards.first { slot in
            guard !slot.isUSBToken, let certificate = slot.certificate, certificate.country == .romania else { return false }
            return certificate.sha1Hex.lowercased() == wanted
        }
    }

    /// Website authentication uses the inserted CEI and a separate PIN, never a saved signing PIN.
    var hubReaders: [HUBReader] {
        guard !isDemo, !stopped else { return [] }
        return cards.compactMap { slot in
            guard !slot.isUSBToken, slot.problem == nil, let cert = slot.certificate, cert.country == .romania else { return nil }
            let service = service
            return HUBReader(key: slot.key, name: slot.reader, begin: { [weak self] in
                guard let self, !self.isSigning, !self.bridgeSigning, !self.identityCards.busy, !self.stopped,
                      self.cards.contains(where: { $0.key == slot.key && $0.certificate?.der == cert.der }) else { return false }
                self.isSigning = true
                self.changed()
                return true
            }, end: { [weak self] in
                self?.isSigning = false
                self?.changed()
            }, identify: {
                try service.readHUBIdentity(reader: slot.reader)
            }, authenticate: { der, pin in
                try service.loginToHUB(reader: slot.reader, expectedCertificate: der, pin: pin)
            })
        }
    }

    /// A read of a Romanian card's photo and handwritten signature can be tried now: the card is in a reader.
    func canReadRomanianImages(_ account: String? = nil) -> Bool { romanianImagesSlot(account) != nil }

    /// How a read of a Romanian card's photo and handwritten signature through a reader ended.
    enum RomanianImagesRead {
        case images(RomanianCEIImages)
        /// The card refused the way to them through the reader: it keeps them for a phone's NFC. Nothing was
        /// said about the number, so it is not a wrong number.
        case contactlessOnly
        case failed
    }

    /// The card's side of that read; nil = the signing service's (tests answer without a card).
    var romanianImagesReader: ((_ reader: String, _ certificateDER: Data, _ can: String) throws -> RomanianCEIImages)?

    /// Tries the read with the number printed on the card (CAN). One attempt for one press: no PIN is sent
    /// and nothing is tried again, whatever the card answers.
    func readRomanianImages(can: String, account: String? = nil, completion: @escaping (RomanianImagesRead) -> Void) {
        guard let card = romanianImagesSlot(account), let der = card.certificate?.der,
              RomanianCEIProfile.acceptsCAN(can) else { return completion(.failed) }
        isSigning = true
        changed()
        let service = service
        let read = romanianImagesReader ?? { reader, certificateDER, can in
            try service.readRomanianImages(reader: reader, expectedCertificate: certificateDER, can: can)
        }
        cardQueue.async { [weak self] in
            let outcome: RomanianImagesRead
            do {
                outcome = .images(try read(card.reader, der, can))
            } catch RomanianCEIError.contactlessOnly {
                outcome = .contactlessOnly
            } catch {
                outcome = .failed
            }
            onMain {
                guard let self, !self.stopped else { return }
                self.isSigning = false
                self.changed()
                // The card left the reader meanwhile: what was read is not shown.
                guard case .images(let images) = outcome else { return completion(outcome) }
                guard self.cards.contains(where: { $0.key == card.key && $0.certificate?.der == der }) else {
                    return completion(.failed)
                }
                self.identityCards.revealCei(images, insertion: card.key)
                completion(outcome)
            }
        }
    }

    /// `handwritingFrom`: the card (certificate SHA-1) whose handwritten signature the stamp shows. A
    /// handwritten stamp is taken only with it, only on a PDF, and only while that card is the one that signs.
    func setStamp(_ stamp: PDFStampPlacement?, for id: UUID, handwritingFrom card: String? = nil) {
        guard !isSigning, let index = signItems.firstIndex(where: { $0.id == id }) else { return }
        var owner: String?
        if let stamp, stamp.isHandwritten {
            // Moved or resized in the editor: it is still the same card's signature.
            owner = (card ?? signItems[index].handwritingCard)?.lowercased()
            guard signItems[index].format == .padesT, let owner,
                  let images = identityCards.ceiImages, images.handwriting != nil,
                  images.certificate.der == signingCertificate?.der,
                  signingCertificate.map({ $0.sha1Hex.lowercased() == owner && $0.country == .romania }) == true else { return }
        }
        signItems[index].stamp = stamp
        signItems[index].handwritingCard = owner
        adjustDocumentsForCard()
        changed()
    }

    /// "Apply to all queued PDFs": every PDF in the list gets the stamp made on the document `source`. Another
    /// document gets it fitted to the pages it has, each at its place, and not bound to the source's bytes.
    func setStampForQueue(_ stamp: PDFStampPlacement?, madeOn source: UUID) {
        guard !isSigning, stamp?.isHandwritten != true else { return }
        for index in signItems.indices where signItems[index].format == .padesT {
            var template = stamp
            if signItems[index].id != source, let stamp {
                template = StampPageChoice.fitted(stamp, toDocumentAt: signItems[index].url)
            }
            signItems[index].stamp = template
            signItems[index].handwritingCard = nil
        }
        adjustDocumentsForCard()
        changed()
    }

    /// A dedicated signature PIN or a SafeNet client login authorizes one signature.
    var needsSingleDocument: Bool {
        !usesPhone && preview == nil && certificate?.requiresSingleDocument == true && signItems.count > 1
    }

    var canSign: Bool {
        guard !signItems.isEmpty, !needsSingleDocument, !isSigning, !bridgeSigning, !identityCards.busy else { return false }
        return usesPhone ? phonePanel.canSign : preview == nil && status.canSign
    }

    /// Signs every queued file with one PIN entry. Wrong PIN: stop, drop the stored PIN, never retry (MAC-05).
    func signAll() { signBatch(signItems) }

    func retry(_ id: UUID) {
        guard let item = signItems.first(where: { $0.id == id }) else { return }
        signBatch([item])
    }

    private func signBatch(_ queued: [SignItem]) {
        // The card is known now: what it cannot sign becomes the nearest thing it can, before anything is asked.
        adjustDocumentsForCard()
        let adjusted = queued.compactMap { item in signItems.first { $0.id == item.id } }
        // The reason from Preferences, read once for the batch. A stamp that names its own overrides it.
        let reason = signatureReason
        let items = adjusted.map { item -> SignItem in
            var copy = item
            copy.reason = reason
            return copy
        }
        if usesPhone { return signWithPhone(items) }
        guard canSign, let card = selectedCard, let cert = card.certificate else { return }
        if isDemo {
            #if MOLDSIGN_DEMO
            if allowsDemoSigning {
                isSigning = true
                lastError = nil
                lastSigned = []
                runSigning(items, pin: "", remember: false, cert: cert, reader: card.reader)
                return
            }
            #endif
            toast?(L10n.text(.ui_demo_mode_signing_is_disabled))
            return
        }
        isSigning = true
        lastError = nil
        lastSigned = []
        changed()
        for index in signItems.indices where items.contains(where: { $0.id == signItems[index].id }) { signItems[index].error = nil }
        let what = items.count == 1 ? items[0].url.lastPathComponent : localized(.ui_value_documents, String(items.count))
        let holder = card.approvalIdentity(cert)
        let storedIdentity: String
        if cert.isUSBToken {
            let role: L10n.Key = cert.isIDPrime ? (cert.usesSignaturePIN ? .token_safenet_signature_pin_hint : .token_safenet_pin_hint) : .token_epass_pin_hint
            storedIdentity = [holder, Self.fingerprintLine(cert.der.sha256().hexString), L10n.text(role)].joined(separator: "\n")
        } else { storedIdentity = cert.holder }
        let pinSavePermit = cert.linuxPINCredentialID.map { pinSaves.permit(for: $0) }
        obtainPIN(certID: cert.linuxPINCredentialID, holder: holder, tokenPIN: PinRequest.TokenPIN(cert), country: cert.country,
                  purpose: holder + "\n" + items.map { "\($0.url.lastPathComponent) → \($0.format.label)" }.joined(separator: "\n"),
                  confirmStored: (heading: localized(.ui_sign_value, what),
                                  body: localized(cert.country == .romania ? .ro_using_saved_pin
                                                      : .ui_using_the_certificate_of_value_mdqsign_and_the_saved_pin_value, storedIdentity,
                                        items.map { "\($0.url.lastPathComponent) → \($0.format.label)" }.joined(separator: ", "))),
                  allowRemember: true) { [weak self] entry in
            guard let self else { return }
            guard let entry else {
                self.isSigning = false
                self.changed()
                return
            }
            self.runSigning(items, pin: entry.pin, remember: entry.remember, pinSavePermit: pinSavePermit, cert: cert, reader: card.reader)
        }
    }

    private func runSigning(_ items: [SignItem], pin: String, remember: Bool, pinSavePermit: PINSavePermit? = nil, cert: SigningService.CertificateSummary,
                            reader: String) {
        status = .busy(reader: reader, holder: cert.holder)
        currentStep = .card
        changed()
        let batch = batchSigner
        cardQueue.async { [weak self] in
            let failure = batch.sign(items, pin: pin, remember: remember, pinSavePermit: pinSavePermit, cert: cert, reader: reader,
                progress: { [weak self] step in
                    onMain { self?.currentStep = UIStep(step); self?.changed() }
                }, completed: { [weak self] item, result, stored in
                    onMain {
                        guard let self else { return }
                        if stored, pinSavePermit?.isCurrent != false, let credentialID = cert.linuxPINCredentialID {
                            self.setStoredPIN(true, certID: credentialID)
                            self.identityCards.rememberToken(cert)
                        }
                        if case .success = result, !cert.isUSBToken {
                            self.identityCards.register(cert.sha1Hex, romanian: cert.country == .romania)
                        }
                        self.itemFinished(item, result, describe: Self.describe)
                    }
                })
            onMain { [weak self] in self?.finishSigning(failure: failure, cert: cert) }
        }
    }

    /// One document of a batch is signed, or failed: the list, the result and the activity log follow.
    private func itemFinished(_ item: SignItem, _ result: Result<URL, Error>,
                              describe: (Error) -> (message: String, recovery: String)) {
        switch result {
        case .success(let output):
            lastSigned.append(output)
            signItems.removeAll { $0.id == item.id }
            log(ActivityItem(kind: .signed, title: output.lastPathComponent,
                             subtitle: localized(.ui_signed_value, item.format.label), ok: true, filePath: output.path))
        case .failure(let error):
            // Stopped by the owner (here or on the phone): the document simply stays in the list.
            guard !(error is CancellationError) else { break }
            diagnostics.recordShown(error)
            if let index = signItems.firstIndex(where: { $0.id == item.id }) {
                signItems[index].error = UserFacingError.documentLine(error, describe: describe)
            }
            log(ActivityItem(kind: .failed, title: item.url.lastPathComponent,
                             subtitle: describe(error).message, ok: false, filePath: item.url.path))
        }
        changed()
    }

    private func announceSigned() {
        // Sign lists what was signed: a toast there would say the same twice.
        guard signPageVisible?() != true else { return }
        if lastSigned.count == 1, let file = lastSigned.first, let toastWithAction {
            toastWithAction(localized(.ui_document_signed_value, file.lastPathComponent), L10n.text(.ui_show)) { [weak self] in self?.reveal?(file) }
        } else {
            toast?(localized(.ui_documents_signed_value, String(lastSigned.count)))
        }
    }

    private func finishSigning(failure: Error?, cert: SigningService.CertificateSummary) {
        let certID = cert.sha1Hex
        if let failure, SavedPINFailure.invalidates(failure), let credentialID = cert.linuxPINCredentialID {
            setStoredPIN(false, certID: credentialID)
        }
        isSigning = false
        currentStep = nil
        readers.refreshSnapshot()   // the reader/card may have changed while signing
        if let failure {
            switch failure {
            case CardError.wrongPIN(let remaining):
                if !cert.isUSBToken {
                    lastAttemptsLeft = remaining
                    setStoredPIN(false, certID: certID)
                } else if let account = cert.linuxPINCredentialID {
                    tokenAttemptsLeft[account] = remaining
                }
            case CardError.pinBlocked:
                if !cert.isUSBToken { setStoredPIN(false, certID: certID) }
            case CardError.apduError(0x6985):
                // card stuck: a re-insert gives it a new generation and a fresh read
                if let index = cards.firstIndex(where: { $0.certificate?.sha1Hex == certID }) {
                    cards[index].certificate = nil
                    cards[index].problem = Self.describe(failure).message
                }
            case CardError.cardChanged:
                rereadCards()
            default:
                break
            }
            if cert.isUSBToken || cert.country == .romania, case CardError.pinBlocked = failure {
                // "Unblock it at CEV" is the Moldovan card's way.
                lastError = (L10n.text(.linux_pin_blocked), "")
            } else {
                lastError = Self.describe(failure)
            }
            if case CardError.apduError(0x6985) = failure, let error = lastError {
                status = .error(message: error.message, recovery: error.recovery)
            }
            toast?(lastError.map { $0.recovery.isEmpty ? $0.message : "\($0.message). \($0.recovery)" } ?? L10n.text(.ui_signing_failed))
        } else {
            lastAttemptsLeft = nil
            if let account = cert.linuxPINCredentialID { tokenAttemptsLeft[account] = nil }
            announceSigned()
        }
        changed()
    }

    // MARK: - Phone as the card (PS-12)

    /// What the Sign page shows in place of the card wallet while "Phone" is chosen.
    var phonePanel: PhoneSignerPanel {
        #if MOLDSIGN_DEMO
        if let phonePreview { return phonePreview }
        #endif
        return PhoneSignerPanel(phone)
    }

    /// The name on the visible signature of the card that signs next: the reader's, or the phone's.
    var signingHolder: String {
        signingCertificate?.holder ?? ""
    }

    /// The certificate that would sign now.
    var signingCertificate: SigningService.CertificateSummary? {
        if usesPhone { return phonePanel.certificate }
        return preview == nil ? certificate : nil
    }

    /// The choice between reader and phone is offered. The demo has no phone (it never uses Bluetooth).
    var offersPhone: Bool {
        #if MOLDSIGN_DEMO
        if phonePreview != nil { return true }
        #endif
        return !isDemo
    }

    /// Footer of the Sign page: the reader's light, or the phone's while it holds the card.
    var signStatusLight: StatusLight {
        if usesPhone { return StatusLight.from(phone: phonePanel, stage: phone.stage, busy: isSigning, changingPIN: isChangingPIN) }
        if case .saved(let id) = signingWallet.selected {
            return StatusLight(light: .idle, text: L10n.text(.linux_wallet_saved) + " · " + id.suffix(8).uppercased())
        }
        return statusLight
    }

    /// "Card reader" or "Phone" on the Sign page; remembered for the next start.
    func setSigningSource(phone usePhone: Bool, remember: Bool = true) {
        guard !isDemo, !isSigning, usePhone != usesPhone else { return }
        authorization.cancel()
        usesPhone = usePhone
        if remember { preferences.update { $0.signWithPhone = usePhone } }
        lastError = nil
        applyPhoneWanted()
        adjustDocumentsForCard()
        changed()
    }

    /// The window was closed to the background, or shown again: nothing scans for the phone behind a closed window.
    func setWindowVisible(_ visible: Bool) {
        guard visible != windowVisible else { return }
        windowVisible = visible
        if !visible { identityCards.lock() }
        applyPhoneWanted()
    }

    /// Settings can ask a paired phone for a preview without changing the
    /// signing source used by the document queue, browser or agent requests.
    func setIdentityPhoneWanted(_ wanted: Bool, owner: UUID) {
        let previous = identityPhoneWanted
        if wanted { phoneViews.insert(owner) } else { phoneViews.remove(owner) }
        // A nested preview closing must not disconnect the phone shown by
        // the card settings underneath, or change the signing preference.
        if previous != identityPhoneWanted && !usesPhone { applyPhoneWanted() }
    }

    private func applyPhoneWanted() {
        guard !isSigning, !bridgeSigning else { return }   // decided again when the batch or the page's request ends
        guard usesPhone || identityPhoneWanted, windowVisible, !isDemo else { return phone.setWanted(false) }
        // Nothing is paired: nothing to look for, and no reason to ask the keyring for the key yet.
        guard !phone.phones.isEmpty else { return phone.setWanted(true) }
        preparePhoneKey { [weak self] in
            guard let self, self.usesPhone || self.identityPhoneWanted, self.windowVisible, !self.isSigning else { return }
            self.phone.setWanted(true)
        }
    }

    /// The key that identifies this computer to its phones is in the keyring: fetch it off the main thread
    /// before Bluetooth or a connection code needs it.
    private func preparePhoneKey(_ then: @escaping () -> Void) {
        guard let store = phoneStore as? PhoneSignerKeyPreparing else { return then() }
        store.prepare(then)
    }

    /// The pairing dialog opened: show a fresh connection code.
    func beginPhonePairing() {
        guard !isDemo else { return }
        pairingRequested = true
        preparePhoneKey { [weak self] in
            guard let self, self.pairingRequested else { return }
            self.phone.beginPairing()
        }
    }

    func endPhonePairing() {
        pairingRequested = false
        phone.endPairing()
    }

    /// What the pairing dialog shows; nil while the code is being prepared.
    var phonePairing: PhoneSignerPairingView? {
        #if MOLDSIGN_DEMO
        if let pairingPreview { return pairingPreview }
        #endif
        return PhoneSignerPairingView(phone)
    }

    func forgetPhone(_ peer: PhoneSignerPeer) {
        guard !isSigning else { return }
        phone.forget(peer)
    }

    /// The phone's owner approves, types the PIN and holds the card there. This computer builds the documents
    /// for the certificate the phone announced; it never asks for, sees or stores that card's PIN, and a PIN
    /// saved here for the same card is left alone. A lost link fails the batch and is never retried by itself.
    private func signWithPhone(_ items: [SignItem]) {
        guard canSign, let session = phone.liveSession, let cert = phone.certificate else { return }
        isSigning = true
        lastError = nil
        lastSigned = []
        currentStep = nil
        for index in signItems.indices where items.contains(where: { $0.id == signItems[index].id }) { signItems[index].error = nil }
        let cancel = PhoneSigningCancel()
        phoneCancel = cancel
        phoneSession = session
        changed()
        let producer = PhoneSignatureProducer(
            service: service, session: session, certificate: cert.der,
            batch: PhoneSignerBatch(documents: items.map { $0.url.lastPathComponent }),
            cancelled: { cancel.isSet },
            stage: { [weak self] stage in onMain { self?.phone.report(stage) } })
        let batch = phoneBatchSigner?(producer)
            ?? BatchSigningService(signer: DocumentSigner(producer: producer), vault: NoPINStore())
        phoneQueue.async { [weak self] in
            let failure = batch.sign(items, pin: "", remember: false, cert: cert, reader: "",
                progress: { [weak self] step in
                    onMain {
                        // While the phone is asked its own stage is shown; the steps return for the timestamp.
                        switch step {
                        case .timestamping, .writing, .done: self?.currentStep = UIStep(step)
                        default: self?.currentStep = nil
                        }
                        self?.changed()
                    }
                }, completed: { [weak self] item, result, _ in
                    onMain {
                        if case .success = result { self?.identityCards.register(cert.sha1Hex) }
                        self?.itemFinished(item, result, describe: UserFacingError.describePhone)
                    }
                })
            onMain { [weak self] in self?.finishPhoneSigning(failure: failure) }
        }
    }

    /// The Sign button reads "Cancel" while the phone is asked.
    var canCancelSigning: Bool { isSigning && phoneCancel != nil }

    /// Withdraws the request on the phone and sends no further document of the batch.
    func cancelPhoneSigning() {
        guard let phoneCancel else { return }
        phoneCancel.set()
        phoneSession?.cancelPending()
    }

    private func finishPhoneSigning(failure: Error?) {
        isSigning = false
        currentStep = nil
        phoneSession = nil
        phoneCancel = nil
        phone.report(nil)
        applyPhoneWanted()   // the window may have been closed meanwhile
        if let failure {
            // Stopped here or declined on the phone: nothing to explain.
            if !(failure is CancellationError) {
                lastError = UserFacingError.describePhone(failure)
                toast?(lastError.map { $0.recovery.isEmpty ? $0.message : "\($0.message). \($0.recovery)" } ?? L10n.text(.ui_signing_failed))
            }
        } else {
            announceSigned()
        }
        changed()
    }

    // MARK: - PIN (LNX-10)

    /// Stored PIN (after a confirmation when `confirmStored` is set) or the PIN dialog.
    private func obtainPIN(certID: String?, holder: String, tokenPIN: PinRequest.TokenPIN?, country: CardCountry = .moldova,
                           purpose: String, confirmStored: (heading: String, body: String)?, allowRemember: Bool,
                           fromBrowser: Bool = false,
                           isCurrent: @escaping () -> Bool = { true },
                           completion: @escaping (PinEntry?) -> Void) {
        let revision = readers.tokenSettingsRevision
        let credentialPermit = certID.map { pinSaves.permit(for: $0) }
        let certificateFingerprint = certID.flatMap { SavedTokenPIN(id: $0)?.fingerprint }
        let current: () -> Bool = { [weak self] in
            guard let self, isCurrent(), credentialPermit?.isCurrent != false else { return false }
            return tokenPIN == nil || (self.readers.tokenSettingsRevision == revision && tokenPIN?.enabled(in: self.settings) == true)
        }
        guard current() else { return completion(nil) }
        guard let certID else { return completion(nil) }
        let vault = self.vault
        let validation = PinRequest(holder: holder, purpose: purpose, attemptsLeft: nil,
                                    canRemember: false, vaultProblem: nil, tokenPIN: tokenPIN, country: country)
        vaultQueue.async { [weak self] in
            // Revocation can happen while this lookup waits behind another vault operation. Check only
            // the lock-protected permit here; the wider insertion/settings checks belong to the UI thread.
            guard credentialPermit?.isCurrent != false else {
                onMain { completion(nil) }
                return
            }
            let lookup = vault.load(certID: certID)
            // Complete removal before presenting a new PIN, so it cannot erase a later successful save.
            let incompatible: Bool
            if case .found(let pin) = lookup { incompatible = !validation.accepts(pin) }
            else { incompatible = false }
            if incompatible { _ = vault.delete(certID: certID) }
            onMain { [weak self] in
                guard let self, current() else { return completion(nil) }
                if case .unavailable = lookup {} else { self.vaultProblem = nil }
                if case .found(let pin) = lookup, validation.accepts(pin) {
                    guard let confirm = confirmStored else { return completion(PinEntry(pin: pin, remember: false)) }
                    self.presentWindow?()
                    guard let ask = self.askConfirm else { return completion(nil) }
                    ask(confirm.heading, confirm.body, L10n.text(.ui_sign)) { ok in
                        completion(ok && current() ? PinEntry(pin: pin, remember: false) : nil)
                    }
                    return
                }
                if incompatible { self.setStoredPIN(false, certID: certID) }
                if case .unavailable = lookup {
                    self.vaultProblem = self.vaultProblem ?? L10n.text(.linux_keyring_unavailable)
                }
                let request = PinRequest(holder: holder, purpose: purpose, attemptsLeft: tokenPIN == nil ? self.lastAttemptsLeft : self.tokenAttemptsLeft[certID],
                                         canRemember: allowRemember && (tokenPIN != nil || self.vaultProblem == nil),
                                         vaultProblem: allowRemember ? self.vaultProblem : nil,
                                         fromBrowser: fromBrowser, tokenPIN: tokenPIN, country: country,
                                         certificateFingerprint: certificateFingerprint)
                self.presentWindow?()
                guard let ask = self.askPIN else { return completion(nil) }
                ask(request) { entry in
                    guard current(), let entry, request.accepts(entry.pin) else { return completion(nil) }
                    completion(PinEntry(pin: entry.pin, remember: allowRemember && entry.remember && self.vaultProblem == nil))
                }
            }
        }
    }

    // MARK: - PIN change (a card in a reader of this computer)

    /// How a PIN change ended, for its dialog.
    enum PINChangeOutcome {
        /// All three of the card's PINs are the new one. The counters are nil when the card could not be read once more.
        case changed(CardPINStatus?, saved: SavedPINAction)
        /// The card stopped the change, or the app refused the two PINs before sending anything.
        case stopped(PINChangeError, saved: SavedPINAction)
        /// The card or the reader failed before anything was changed.
        case failed(message: String, recovery: String)
        /// No card in a reader of this computer.
        case unavailable
        /// The token answered, or its answer was lost: the core's classification of the one command sent.
        case token(TokenPINChangeResult, savedRemoved: Bool)
        /// The core stopped before it sent the PIN.
        case tokenStopped(TokenPINChangeStop, savedRemoved: Bool)
        /// A saved PIN could not be deleted, so nothing was sent.
        case savedPINKept
        /// The person cancelled before the PIN was sent; saved PINs are untouched.
        case tokenCancelled
    }

    /// The step of a running PIN change.
    private(set) var pinChangeStep: PINChangeStep?

    /// The card's side of a PIN change; nil = the signing service's (tests answer without a card).
    var pinChanger: ((_ current: String, _ new: String, _ reader: String, _ certificateDER: Data,
                      _ progress: @escaping (PINChangeStep) -> Void) throws -> CardPINStatus?)?

    /// Bind the form to one reader insertion, even when the wallet later selects a different card.
    struct PINChangeTarget: Equatable {
        let insertion: String
        let certificateDER: Data
        /// A native USB token's family; nil for an identity card.
        var family: TokenFamily?
    }

    var pinChangeTarget: PINChangeTarget? {
        // A Romanian card's PINs are not changed here: the change is simply not offered for it.
        guard !stopped, !usesPhone, let card = selectedCard, !card.reader.isEmpty,
              let cert = card.certificate, !cert.der.isEmpty, cert.country == .moldova else { return nil }
        if card.isUSBToken { return tokenPINChangeTarget(card, cert) }
        return PINChangeTarget(insertion: card.key, certificateDER: cert.der)
    }

    var canChangeCardPIN: Bool {
        pinChangeTarget != nil && !isSigning && !bridgeSigning && !identityCards.busy
    }

    /// Changes the PIN of the selected card. Nothing is retried. A PIN saved for this card follows the PIN that
    /// signs (`PINChangeError.savedPINAction`). `completion` runs once, on the main thread.
    func changeCardPIN(for target: PINChangeTarget, current: String, new: String,
                       completion: @escaping (PINChangeOutcome) -> Void) {
        guard target.family == nil, canChangeCardPIN, pinChangeTarget == target, let card = selectedCard,
              let cert = card.certificate else { return completion(.unavailable) }
        do {
            try CardPINRules.validateChange(current: current, new: new)
        } catch let error as PINChangeError {
            return completion(.stopped(error, saved: .keep))
        } catch {
            let text = Self.describe(error)
            return completion(.failed(message: text.message, recovery: text.recovery))
        }
        isSigning = true
        pinChangeStep = .checkingCard
        status = .changingPIN(reader: card.reader, holder: cert.holder)
        changed()
        let service = self.service, vault = self.vault, demo = isDemo, certID = cert.sha1Hex
        // A browser batch must not send the old PIN after the card changes it.
        if !demo { bridge.forgetCard(certificateSHA1: certID) }
        let change = pinChanger ?? { current, new, reader, certificateDER, progress in
            try service.changePIN(current: current, new: new, reader: reader, expectedCertificateDER: certificateDER, progress: progress)
        }
        let report: (PINChangeStep) -> Void = { [weak self] step in onMain { self?.pinChangeStep = step; self?.changed() } }
        cardQueue.async { [weak self] in
            let result: Result<CardPINStatus?, Error>
            if demo {
                // Fictional cards: the steps are shown and nothing is sent anywhere.
                for step in [PINChangeStep.checkingCurrentPIN] + CardPINReference.changeOrder.map({ PINChangeStep.changing($0) }) {
                    report(step)
                    Thread.sleep(forTimeInterval: 0.3)
                }
                result = .success(CardPINStatus(triesLeft: 10, maxTries: 10))
            } else {
                result = Result { try change(current, new, card.reader, target.certificateDER, report) }
            }
            var wanted = SavedPINAction.keep
            switch result {
            case .success: wanted = .replace
            case .failure(let error as PINChangeError): wanted = error.savedPINAction
            case .failure: break
            }
            // Only a card that already has a saved PIN gets the new one saved; one that cannot be replaced is deleted.
            var saved = SavedPINAction.keep
            if wanted != .keep, !demo, vault.hasPIN(certID: certID) {
                if wanted == .replace, (try? vault.save(new, certID: certID, holder: cert.holder)) != nil {
                    saved = .replace
                } else {
                    _ = vault.delete(certID: certID)
                    saved = .delete
                }
            }
            onMain {
                guard let self else { return }
                self.isSigning = false
                self.pinChangeStep = nil
                self.readers.refreshSnapshot()   // the reader/card may have changed meanwhile
                if saved != .keep { self.setStoredPIN(saved == .replace, certID: certID) }
                switch result {
                case .success(let counters):
                    self.lastAttemptsLeft = nil
                    completion(.changed(counters, saved: saved))
                case .failure(let error as PINChangeError):
                    if case .wrongPIN(let remaining) = error { self.lastAttemptsLeft = remaining }
                    completion(.stopped(error, saved: saved))
                case .failure(let error):
                    // No card, another card, a lost reader: nothing was changed.
                    if case CardError.cardChanged = error { self.rereadCards() }
                    let text = Self.describe(error)
                    completion(.failed(message: text.message, recovery: text.recovery))
                }
                self.changed()
            }
        }
    }

    // MARK: - PIN change (a native USB token)

    private(set) var tokenPINChangeStep: TokenPINChangeStep?
    private var tokenPINChangeGate: TokenPINChangeGate?
    /// Attempts a token named when it last refused a PIN, by PIN account. Shown at the next prompt.
    private var tokenAttemptsLeft: [String: Int] = [:]

    /// The token's side; nil = the signing service's (tests answer without a token).
    var tokenPINChanger: ((_ current: String, _ new: String, _ confirmation: String, _ reader: String, _ target: PINChangeTarget,
                           _ progress: @escaping (TokenPINChangeStep) throws -> Void) throws -> TokenPINChangeOutcome)?
    var tokenPINStatusReader: ((_ reader: String, _ target: PINChangeTarget) throws -> TokenPINRetries)?

    /// Change PIN is offered for the user PIN of the two native families, never for a signature PIN or an
    /// installed client's token.
    func tokenPINChangeTarget(_ card: CardSlot, _ cert: SigningService.CertificateSummary) -> PINChangeTarget? {
        guard !stopped, !card.reader.isEmpty, !cert.der.isEmpty, !cert.usesSignaturePIN,
              settings.nativeTokensEnabled, card.availableCertificates.contains(cert) else { return nil }
        let available: Bool
        switch cert.tokenFamily {
        case .ePass2003: available = service.ePassPINChangeCapability().isAvailable
        case .idPrime: available = service.safeNetPINChangeCapability().isAvailable
        default: return nil
        }
        guard available || isDemo else { return nil }
        return PINChangeTarget(insertion: card.key, certificateDER: cert.der, family: cert.tokenFamily)
    }

    /// The connected token a saved PIN belongs to, if its PIN can be changed here.
    func pinChangeTarget(for entry: SavedTokenPIN) -> PINChangeTarget? {
        for card in cards {
            for cert in card.availableCertificates where entry.matches(cert) {
                if let target = tokenPINChangeTarget(card, cert) { return target }
            }
        }
        return nil
    }

    /// The reader and certificate a form was opened for, while exactly that insertion is present.
    func pinChangeCard(_ target: PINChangeTarget) -> (card: CardSlot, certificate: SigningService.CertificateSummary)? {
        guard target.family != nil else {
            guard pinChangeTarget == target, let card = selectedCard, let cert = card.certificate else { return nil }
            return (card, cert)
        }
        guard let card = cards.first(where: { $0.key == target.insertion }),
              let cert = card.availableCertificates.first(where: { $0.der == target.certificateDER }),
              tokenPINChangeTarget(card, cert) == target else { return nil }
        return (card, cert)
    }

    func canChangePIN(for target: PINChangeTarget) -> Bool {
        pinChangeCard(target) != nil && !isSigning && !bridgeSigning && !identityCards.busy
    }

    /// Public attempt counter or limit, read without a PIN and off the main thread. Nil when the token did not say.
    func readTokenPINStatus(for target: PINChangeTarget, completion: @escaping (TokenPINRetries?) -> Void) {
        guard let family = target.family, let reader = pinChangeCard(target)?.card.reader, !isSigning, !bridgeSigning else {
            return completion(nil)
        }
        if isDemo {
            return completion(DemoTokens.status(family))
        }
        let service = self.service
        let read = tokenPINStatusReader ?? { reader, target in
            target.family == .idPrime
                ? try service.safeNetUserPINStatus(reader: reader, expectedCertificate: target.certificateDER)
                : try service.ePassUserPINLimit(reader: reader, expectedCertificate: target.certificateDER)
        }
        cardQueue.async {
            let status = try? read(reader, target)
            onMain { completion(status) }
        }
    }

    func tokenPINIssue(_ target: PINChangeTarget, current: String, new: String, confirmation: String) -> TokenPINInputIssue? {
        target.family == .idPrime
            ? service.validateSafeNetPINChange(current: current, new: new, confirmation: confirmation)
            : service.validateEPassPINChange(current: current, new: new, confirmation: confirmation)
    }

    /// Saved PINs that hold this token's user PIN: every user certificate of the insertion, by any route.
    private func savedUserPINAccounts(_ card: CardSlot, family: TokenFamily) -> [String] {
        let certificates = card.availableCertificates.filter { $0.tokenFamily == family && !$0.usesSignaturePIN }
        let fingerprints = Set(certificates.map { $0.der.sha256().hexString.lowercased() })
        var accounts = certificates.flatMap(\.linuxPINCredentialIDs)
        for entry in identityCards.tokenPINs where !entry.signaturePIN && fingerprints.contains(entry.fingerprint)
            && !accounts.contains(entry.id) {
            accounts.append(entry.id)
        }
        return accounts
    }

    /// Changes the user PIN of a connected token with one command. At `.changing`, the core's last stop before the
    /// command, the saved PINs it affects are deleted; if one cannot be, nothing is sent. An earlier stop or
    /// `cancelTokenPINChange` leaves them alone. Nothing is retried and the new PIN is never saved here.
    /// `completion` runs once, on the main thread.
    func changeTokenPIN(for target: PINChangeTarget, current: String, new: String, confirmation: String,
                        completion: @escaping (PINChangeOutcome) -> Void) {
        guard let family = target.family, canChangePIN(for: target), let (card, cert) = pinChangeCard(target) else {
            return completion(.unavailable)
        }
        if let issue = tokenPINIssue(target, current: current, new: new, confirmation: confirmation) {
            return completion(.tokenStopped(.input(issue), savedRemoved: false))
        }
        isSigning = true
        tokenPINChangeStep = .checkingCard
        status = .changingPIN(reader: card.reader, holder: cert.holder)
        let gate = TokenPINChangeGate()
        tokenPINChangeGate = gate
        changed()
        let accounts = savedUserPINAccounts(card, family: family)
        // A pending browser approval or Remember choice must not outlive the PIN it was given for.
        accounts.forEach { pinSaves.revoke($0) }
        if !isDemo { card.availableCertificates.forEach { bridge.forgetCard(certificateSHA1: $0.sha1Hex) } }
        let known = Set(accounts.filter { id in
            card.storedPINCredentialIDs.contains(id) || identityCards.tokenPINs.contains { $0.id == id }
        })
        let reader = card.reader
        let service = self.service, demo = isDemo, vault = self.vault, vaultQueue = self.vaultQueue
        let change = tokenPINChanger ?? { current, new, confirmation, reader, target, progress in
            target.family == .idPrime
                ? try service.changeSafeNetUserPIN(current: current, new: new, confirmation: confirmation, reader: reader,
                    expectedCertificate: target.certificateDER, insertion: target.insertion, holderConsent: true, progress: progress)
                : try service.changeEPassUserPIN(current: current, new: new, confirmation: confirmation, reader: reader,
                    expectedCertificate: target.certificateDER, insertion: target.insertion, holderConsent: true, progress: progress)
        }
        let progress: (TokenPINChangeStep) throws -> Void = { [weak self] step in
            // On the card queue. The keyring's own queue is waited for; it never waits for the main loop.
            try gate.pass(step) {
                vaultQueue.sync { Self.removeSavedPINs(accounts, known: known, vault: vault) }
            }
            onMain {
                guard let self, self.tokenPINChangeGate === gate else { return }
                self.tokenPINChangeStep = step
                self.changed()
            }
        }
        cardQueue.async { [weak self] in
            let result = Result {
                demo ? try DemoTokens.change(progress: progress)
                    : try change(current, new, confirmation, reader, target, progress)
            }
            onMain { [weak self] in
                guard let self else { return }
                gate.removed.forEach { self.setStoredPIN(false, certID: $0) }
                let removed = !gate.removed.isEmpty
                let outcome: PINChangeOutcome
                switch (result, gate.state) {
                case (.success(let answer), _):
                    outcome = .token(answer.result, savedRemoved: removed)
                    for account in accounts {
                        self.tokenAttemptsLeft[account] = answer.result.kind == .wrongCurrent ? answer.result.remaining : nil
                    }
                    let others = answer.affectedAccounts.subtracting(accounts)
                    if !demo, !others.isEmpty {
                        self.vaultQueue.async { others.forEach { _ = vault.delete(certID: $0) } }
                        others.forEach { self.pinSaves.revoke($0); self.setStoredPIN(false, certID: $0) }
                    }
                case (.failure, .cancelled): outcome = .tokenCancelled
                case (.failure, .savedPINKept): outcome = .savedPINKept
                case (.failure, .released):
                    // The core was already allowed to send: whatever the error says, the PIN may have changed.
                    self.rereadCards()
                    outcome = .token(TokenPINChangeContract.classify(stage: .changeDispatched, reply: .transportFailure),
                                     savedRemoved: removed)
                case (.failure(let stop as TokenPINChangeStop), _):
                    if stop == .cardChanged { self.rereadCards() }
                    outcome = .tokenStopped(stop, savedRemoved: removed)
                case (.failure(let error), _):
                    if case CardError.cardChanged = error { self.rereadCards() }
                    let text = Self.describe(error)
                    outcome = .failed(message: text.message, recovery: text.recovery)
                }
                self.finishTokenPINChange(outcome, completion)
            }
        }
    }

    /// True while a running token change can still be stopped with no PIN sent.
    var canCancelTokenPINChange: Bool { tokenPINChangeGate?.state == .open }

    /// Stops a running change before the PIN is sent; false when it is too late.
    @discardableResult func cancelTokenPINChange() -> Bool {
        let cancelled = tokenPINChangeGate?.cancel() ?? false
        changed()
        return cancelled
    }

    private static func removeSavedPINs(_ accounts: [String], known: Set<String>,
                                        vault: any PINStoring) -> (removed: Set<String>, kept: Bool) {
        var removed = Set<String>()
        var kept = false
        for account in accounts {
            switch vault.load(certID: account) {
            case .missing: if known.contains(account) { removed.insert(account) }
            case .found: if vault.delete(certID: account) { removed.insert(account) } else { kept = true }
            // A computer without a keyring has nothing saved, unless the app remembers saving it.
            case .unavailable: if known.contains(account) { kept = true }
            }
        }
        return (removed, kept)
    }

    private func finishTokenPINChange(_ outcome: PINChangeOutcome, _ completion: (PINChangeOutcome) -> Void) {
        isSigning = false
        tokenPINChangeStep = nil
        tokenPINChangeGate = nil
        readers.refreshSnapshot()   // the token may have been removed meanwhile
        completion(outcome)
        changed()
    }

    /// The separate choice after a confirmed change: the new PIN goes to the same account signing uses.
    func saveChangedTokenPIN(_ pin: String, for certificate: SigningService.CertificateSummary,
                             completion: @escaping (Bool) -> Void) {
        guard !isDemo else { return completion(true) }   // shown, never stored
        guard vaultProblem == nil, let account = certificate.linuxPINCredentialID else { return completion(false) }
        persistVerifiedPIN(PinEntry(pin: pin, remember: true), certificate: certificate, account: account,
                           permit: pinSaves.permit(for: account), completion: completion)
    }

    /// Saved token PINs, connected tokens first.
    var orderedTokenPINs: [SavedTokenPIN] {
        let connected = cards.flatMap(\.availableCertificates)
        let entries = identityCards.tokenPINs
        func present(_ entry: SavedTokenPIN) -> Bool { connected.contains { entry.matches($0) } }
        return entries.filter(present) + entries.filter { !present($0) }
    }

    func forgetPIN() {
        guard let cert = certificate, let credentialID = cert.linuxPINCredentialID else { return }
        forgetPIN(forCertificateID: credentialID)
    }

    /// PIN management targets its displayed card without changing the signing selection.
    func forgetPIN(forCertificateID certID: String) {
        pinSaves.revoke(certID)
        if SavedTokenPIN(id: certID) == nil { bridge.forgetCard(certificateSHA1: certID) }
        else {
            for cert in cards.flatMap(\.availableCertificates) where cert.linuxPINCredentialIDs.contains(certID) {
                bridge.forgetCard(certificateSHA1: cert.sha1Hex)
            }
        }
        let vault = self.vault
        vaultQueue.async { [weak self] in
            let removed: Bool
            if SavedTokenPIN(id: certID) != nil {
                switch vault.load(certID: certID) {
                case .missing: removed = true
                case .unavailable: removed = false
                case .found: removed = vault.delete(certID: certID)
                }
            } else { removed = vault.delete(certID: certID) }
            onMain { [weak self] in
                guard removed else { self?.toast?(L10n.text(.ui_the_pins_could_not_be_deleted)); return }
                self?.setStoredPIN(false, certID: certID)
                self?.toast?(L10n.text(.ui_the_saved_pin_was_deleted))
                self?.changed()
            }
        }
    }

    func forgetAllPINs() {
        guard !isDemo else { return }
        pinSaves.revokeAll()
        for card in identityCards.index.cards where card.pin { bridge.forgetCard(certificateSHA1: card.id) }
        for cert in cards.flatMap(\.availableCertificates) { bridge.forgetCard(certificateSHA1: cert.sha1Hex) }
        let vault = self.vault
        vaultQueue.async { [weak self] in
            let cleared = vault.deleteAll()
            onMain { [weak self] in
                guard let self else { return }
                if cleared {
                    self.identityCards.clearPINFlags()
                    self.readers.clearStoredPINs()
                }
                self.toast?(cleared ? L10n.text(.ui_the_saved_pins_were_deleted) : L10n.text(.ui_the_pins_could_not_be_deleted))
                self.changed()
            }
        }
    }

    // MARK: - Verify

    func verify(path: String) { verify(paths: [path]) }

    func verify(paths: [String]) {
        let generation = verification.begin(clearDocuments: true)
        changed()
        for path in paths { verifyDocument(path: path, generation: generation) }
    }

    /// Inspect a saved document without replacing Verify's selection or creating history.
    func inspectDocument(path: String, companions: [URL] = [], completion: @escaping ([SignatureReport]?) -> Void) {
        let verifier = documentVerifier
        let url = URL(fileURLWithPath: path)
        verifyQueue.async {
            guard FileManager.default.isReadableFile(atPath: path) else {
                onMain { completion(nil) }
                return
            }
            let reports = verifier.verify(url, companions: companions)
            onMain { completion(FileManager.default.isReadableFile(atPath: path) ? reports : nil) }
        }
    }

    private func verifyDocument(path: String, generation: UUID, companions: [URL] = []) {
        let url = URL(fileURLWithPath: path)
        verification.select(url)
        changed()
        let verifier = documentVerifier
        verifyQueue.async { [weak self] in
            let reports = verifier.verify(url, companions: companions)
            onMain { [weak self] in
                guard let self, self.verification.complete(reports, for: url, generation: generation) else { return }
                self.log(ActivityItem(kind: .verified, title: url.lastPathComponent, subtitle: localized(.linux_verified_result, Verdict(reports).title),
                                      ok: Verdict(reports).isValid, filePath: url.path))
                self.changed()
            }
        }
    }

    func verifyOriginals(path: String, companions: [URL]) {
        let generation = verification.begin(clearDocuments: false)
        verifyDocument(path: path, generation: generation, companions: companions)
    }

    func resetVerify() {
        verification.begin(clearDocuments: true)
        changed()
    }

    // MARK: - Bridge (LNX-11)

    func updateMCP(_ change: (inout MCPSettings) -> Void) {
        guard !isDemo else { return }
        var next = settings.mcp
        change(&next)
        if next.selection != settings.mcp.selection {
            // A credential granted for one folder must never follow a new selection.
            next = MCPSettings(selection: next.selection)
        }
        if next.selection == nil { next = MCPSettings() }
        preferences.update { $0.mcp = next }
        if next.enabled { mcp.start() } else { mcp.stop() }
        changed()
    }

    private func agentPreview(url: URL, pdf: Data, suggestion: PDFStampPlacement?, country: CardCountry) -> SignItem {
        var item = SignItem(url: url)
        item.signerCountry = country
        item.previewPDF = pdf
        item.startsWithStamp = suggestion != nil
        var stamp = suggestion ?? PDFStampPlacement()
        stampMemory.look.apply(to: &stamp)
        stamp.reason = nil
        item.stamp = stamp
        return item
    }

    /// An MCP request never enters the normal file queue or borrows browser consent.
    /// The exact bytes and certificate are frozen before a fresh preview and approval.
    /// Also withdraws a request the phone's owner has not approved yet (PS-13).
    func cancelAgentPreview() {
        cancelStamp?(); cancelStamp = nil
        withdrawAgentPhoneRequest?()
    }
    /// Set while an agent's request is on the phone's screen and its owner has not approved it.
    private var withdrawAgentPhoneRequest: (() -> Void)?

    func signAgentPDF(_ pdf: Data, name: String, stagingURL: URL,
                      client: String? = nil, suggestion: PDFStampPlacement? = nil,
                      authorized: @escaping () -> Bool, willSign: @escaping () -> Void,
                      completion: @escaping (Result<Data, Error>) -> Void) {
        let document = MCPDocument(filename: name, hash: pdf.sha256().hexString, stamp: suggestion, bytes: pdf)
        // The single-file MCP adapter receives bytes on completion. The worker has finished writing
        // this value before handing completion back to the main loop.
        var output: Data?
        signAgentDocuments([document], urls: [stagingURL], client: client, authorized: authorized, willSign: willSign,
                           mayStart: { true }, save: { _, bytes in output = bytes }) { error in
            if let output { completion(.success(output)) }
            else { completion(.failure(error ?? AgentSigningError.unavailable)) }
        }
    }

    func signAgentBatch(_ documents: [MCPDocument], folder: URL, client: String,
                        authorized: @escaping () -> Bool, willSign: @escaping () -> Void,
                        mayStart: @escaping () -> Bool, save: @escaping (Int, Data) throws -> Void,
                        done: @escaping (Error?) -> Void) {
        guard (2...10).contains(documents.count) else { done(AgentSigningError.unavailable); return }
        let urls = documents.map { folder.appendingPathComponent($0.filename) }
        signAgentDocuments(documents, urls: urls, client: client, authorized: authorized, willSign: willSign,
                           mayStart: mayStart, save: save, done: done)
    }

    /// Freeze both the source and the certificate while the user reviews the captured bytes.
    /// The URLs are display names only. Neither preview nor signing reopens a client's file.
    private func signAgentDocuments(_ documents: [MCPDocument], urls: [URL], client: String?,
                                    authorized: @escaping () -> Bool, willSign: @escaping () -> Void,
                                    mayStart: @escaping () -> Bool, save: @escaping (Int, Data) throws -> Void,
                                    done: @escaping (Error?) -> Void) {
        let multiple = documents.count > 1
        let hasUI = multiple ? askAgentBatch != nil : askStamp != nil && askAgentApproval != nil
        guard !isDemo, !isSigning, !bridgeSigning, !identityCards.busy, hasUI, authorized() else {
            done(AgentSigningError.unavailable); return
        }
        let viaPhone = usesPhone
        // Nothing looks for the phone behind a closed window.
        if viaPhone { presentWindow?() }
        let card = viaPhone ? nil : selectedCard
        guard let cert = viaPhone ? phone.certificate : card?.certificate else {
            done(AgentSigningError.noCard); return
        }
        if multiple && cert.requiresSingleDocument {
            toast?(L10n.text(.token_safenet_signature_pin_single))
            done(AgentSigningError.unavailable)
            return
        }
        // Bind native credential use before the first review prompt. A later Forget cancels any
        // remaining document, even if the request already obtained and cached its PIN.
        let nativePINPermit: PINSavePermit? = !viaPhone
            ? cert.linuxPINCredentialID.map { pinSaves.permit(for: $0) } : nil
        let mayStartWithPIN: () -> Bool = { nativePINPermit?.isCurrent != false && mayStart() }
        isSigning = true
        if viaPhone { lookForPhoneDuringReview() }
        changed()
        if !viaPhone { presentWindow?() }
        func finish(_ count: Int, _ error: Error?) {
            if count > 0 && !cert.isUSBToken && !(viaPhone && self.phone.tokenFamily != nil) {
                self.identityCards.register(cert.sha1Hex, romanian: cert.country == .romania)
            }
            self.isSigning = false
            if viaPhone {
                self.currentStep = nil
                self.phoneSession = nil
                self.phoneCancel = nil
                self.withdrawAgentPhoneRequest = nil
                self.phone.report(nil)
                self.applyPhoneWanted()
            } else {
                self.readers.refreshSnapshot()
            }
            self.changed()
            done(error)
        }

        let certificateHash = cert.der.sha256().hexString
        let tokenRevision = readers.tokenSettingsRevision
        let items = zip(documents, urls).map { document, url in
            agentPreview(url: url, pdf: document.bytes, suggestion: document.stamp, country: cert.country)
        }
        let certificateLabel = card?.approvalIdentity(cert) ?? cert.holder
        let role: String? = cert.isIDPrime ? L10n.text(cert.usesSignaturePIN ? .token_safenet_signature_pin_hint : .token_safenet_pin_hint) : nil
        let signingIdentity = [certificateLabel, role].compactMap { $0 }.joined(separator: " · ")
        // A Romanian card's signature carries no timestamp: its approval does not name a PAdES-T.
        let approval: L10n.Key = cert.country == .romania ? .ro_automation_approval : .automation_mcp_approval
        let details = documents.map { document in
            var text = localized(approval, document.filename, signingIdentity, document.hash, Format.fingerprint(certificateHash))
            if viaPhone, let device = phone.phones.first?.name {
                text += "\n\n" + localized(.automation_approve_phone, device)
            }
            return text
        }
        let purpose = multiple ? String(format: L10n.text(.automation_mcp_batch_approve), documents.count) : documents[0].filename
        func reviewed(_ answer: [PDFStampPlacement?]?) {
            self.cancelStamp = nil
            guard let placements = answer, placements.count == documents.count, authorized(), nativePINPermit?.isCurrent != false,
                  !cert.isUSBToken || self.readers.tokenSettingsRevision == tokenRevision else {
                finish(0, AgentSigningError.cancelled); return
            }
            if let card {
                self.obtainPIN(certID: cert.linuxPINCredentialID, holder: signingIdentity, tokenPIN: PinRequest.TokenPIN(cert),
                               country: cert.country,
                               purpose: cert.isUSBToken ? signingIdentity + "\n" + purpose : purpose,
                               confirmStored: cert.isUSBToken ? (L10n.text(.token_use_saved_pin_title),
                                   localized(.token_use_saved_pin_detail,
                                             signingIdentity + " · " + Self.fingerprintLine(certificateHash), purpose)) : nil,
                               allowRemember: cert.isUSBToken,
                               isCurrent: { authorized() && nativePINPermit?.isCurrent != false }) { entry in
                    guard let entry, authorized(), nativePINPermit?.isCurrent != false else {
                        finish(0, AgentSigningError.cancelled); return
                    }
                    willSign()
                    let service = self.service
                    self.cardQueue.async {
                        let result = Self.signReviewedPDFs(documents, placements: placements, mayStart: mayStartWithPIN, save: save) { pdf, placement in
                            try service.signPDF(pdf, askingPIN: {
                                guard mayStartWithPIN() else { throw CancellationError() }
                                return entry.pin
                            }, reader: card.reader, expectedCertificateSHA1: cert.sha1Hex, expectedCertificate: cert,
                               appearance: placement, expectedCertificateSHA256: certificateHash)
                        }
                        onMain {
                            if result.completed > 0, let account = cert.linuxPINCredentialID, let permit = nativePINPermit {
                                self.persistVerifiedPIN(entry, certificate: cert, account: account, permit: permit)
                            }
                            if let error = result.error, SavedPINFailure.invalidates(error), let credentialID = cert.linuxPINCredentialID {
                                self.vaultQueue.async { _ = self.vault.delete(certID: credentialID) }
                                self.setStoredPIN(false, certID: credentialID)
                            }
                            finish(result.completed, result.error)
                        }
                    }
                }
            } else {
                self.signAgentWithPhone(documents, placements: placements, cert: cert, willSign: willSign,
                                        mayStart: mayStart, save: save, done: finish)
            }
        }

        if multiple, let askAgentBatch {
            let requester = client.map { localized(.automation_mcp_from, $0) } ?? L10n.text(.automation_approve_title)
            cancelStamp = askAgentBatch(items, cert.holder, requester, details, reviewed)
        } else if let askStamp, let askAgentApproval {
            let requester = client.map { localized(.automation_mcp_from, $0) + " · " + documents[0].filename }
            cancelStamp = askStamp(items[0], cert.holder, requester) { decision in
                self.cancelStamp = nil
                guard case .proceed(let placement) = decision, authorized() else { reviewed(nil); return }
                askAgentApproval(requester ?? L10n.text(.automation_approve_title), details[0], L10n.text(.automation_approve)) {
                    reviewed($0 ? [placement] : nil)
                }
            }
        } else {
            finish(0, AgentSigningError.unavailable)
        }
    }

    /// On the signing worker, publish each output before the next signature. A revoked grant,
    /// rejected PIN, failed write or other error ends the batch without retrying or skipping a file.
    static func signReviewedPDFs(_ documents: [MCPDocument], placements: [PDFStampPlacement?],
                                 mayStart: () -> Bool, save: (Int, Data) throws -> Void,
                                 sign: (Data, PDFStampPlacement?) throws -> Data) -> (completed: Int, error: Error?) {
        guard documents.count == placements.count else { return (0, AgentSigningError.unavailable) }
        var completed = 0
        do {
            for index in documents.indices {
                guard mayStart() else { throw CancellationError() }
                let signed = try sign(documents[index].bytes, placements[index])
                try save(index, signed)
                completed += 1
            }
            return (completed, nil)
        } catch {
            return (completed, error)
        }
    }

    /// One phone batch and one PIN on the phone. A client can withdraw only up to the phone's approval.
    private func signAgentWithPhone(_ documents: [MCPDocument], placements: [PDFStampPlacement?],
                                    cert: SigningService.CertificateSummary, willSign: @escaping () -> Void,
                                    mayStart: @escaping () -> Bool, save: @escaping (Int, Data) throws -> Void,
                                    done: @escaping (Int, Error?) -> Void) {
        guard let session = phone.liveSession else { done(0, AgentSigningError.noCard); return }
        guard phone.certificate?.der == cert.der else { done(0, CardError.cardChanged); return }
        let cancel = PhoneSigningCancel()
        phoneCancel = cancel
        phoneSession = session
        withdrawAgentPhoneRequest = {
            cancel.set()
            session.cancelPending()
        }
        changed()
        let service = self.service
        let batch = PhoneSignerBatch(documents: documents.map(\.filename))
        let approvedOnPhone: () -> Void = { [weak self] in
            guard let self, self.withdrawAgentPhoneRequest != nil else { return }
            self.withdrawAgentPhoneRequest = nil
            willSign()
        }
        phoneQueue.async { [phone] in
            let result = Self.signReviewedPDFs(documents, placements: placements, mayStart: mayStart, save: save) { pdf, placement in
                if cancel.isSet { throw CancellationError() }
                return try service.signPDF(pdf, certificateDER: cert.der, appearance: placement) { digestInfo in
                    if cancel.isSet || !mayStart() { throw CancellationError() }
                    let signature = try session.signature(for: digestInfo, certificateDER: cert.der, batch: batch) { stage in
                        onMain {
                            phone.report(stage)
                            if stage == .waitingForCard || stage == .signing { approvedOnPhone() }
                        }
                    }
                    onMain { approvedOnPhone() }
                    return signature
                }
            }
            onMain {
                guard let error = result.error else { done(result.completed, nil); return }
                switch PhoneSignerAgentFailure(error) {
                case .cancelled?: done(result.completed, AgentSigningError.cancelled)
                case .code(let code)?: done(result.completed, AgentSigningError.phone(code))
                case nil: done(result.completed, error)
                }
            }
        }
    }

    /// An agent's request waits for its review: look for the phone meanwhile. `applyPhoneWanted` decides
    /// nothing while a signature is in progress, and decides again from the window when the request ends.
    private func lookForPhoneDuringReview() {
        guard !phone.phones.isEmpty else { return }
        preparePhoneKey { [weak self] in
            guard let self, self.usesPhone, self.isSigning else { return }
            self.phone.setWanted(true)
        }
    }

    enum AgentSigningError: Error {
        case unavailable, cancelled, noCard
        /// The phone's card answered: one of the broker's codes (`PhoneSignerAgentFailure`).
        case phone(String)
    }

    // MARK: - Signature reason and the stamp's look

    /// Written into PDF signatures made in the app, with or without a stamp. Requests from websites and from
    /// agents keep the standard reason.
    var signatureReason: PDFSignatureReason { PDFSignatureReason(storedValue: settings.signatureReason) }

    func setSignatureReason(_ reason: PDFSignatureReason) {
        guard reason != signatureReason else { return }
        preferences.update { $0.signatureReason = reason.storedValue }
        changed()
    }

    /// The stamp a request from a website or from an agent starts with. It has no reason of its own, so such a
    /// request is signed with the standard reason whatever the app's own setting says, unless the person chooses
    /// another in the editor (spec/pdf/visible-signature.md). The picture and the app line are the ones chosen last.
    /// An agent's request used to start from the app's setting: a custom reason saved there was written for it.
    var requestStamp: PDFStampPlacement {
        var stamp = PDFStampPlacement()
        StampLook(settings: settings, picture: stampPictures.load()).apply(to: &stamp)
        stamp.reason = nil
        return stamp
    }

    /// What a new stamp starts from, and where a saved stamp leaves its choices.
    var stampMemory: StampEditorMemory {
        let picture = stampPictures.load()
        return StampEditorMemory(look: StampLook(settings: settings, picture: picture), picture: picture,
                                 remember: { [weak self] in self?.rememberStamp($0) })
    }

    /// The reason, picture and app line of a saved stamp become the start of the next one.
    func rememberStamp(_ placement: PDFStampPlacement) {
        let look = StampLook(settings: settings, picture: stampPictures.load()).remembering(placement)
        if let picture = StampPicture.data(placement.emblem) { stampPictures.save(picture) }
        preferences.update { look.write(to: &$0) }
        changed()
    }

    // MARK: - Diagnostics (spec/diagnostics.md)

    /// "ro", "en" or "ru": the language the app shows.
    private var appLanguage: String {
        let chosen = settings.language == "system" ? nil : settings.language
        return chosen ?? L10n.language ?? Locale.current.language.languageCode?.identifier ?? "ro"
    }

    var diagnosticLogHasContent: Bool { diagnostics.hasContent }

    /// The switch in Preferences. A log that cannot be written stays off.
    func setDiagnosticLogEnabled(_ on: Bool) {
        let running = on && diagnostics.start(language: appLanguage)
        if !running { diagnostics.stop() }
        preferences.update { $0.diagnosticLogEnabled = running }
        changed()
    }

    /// Removes the file. A log that is still on starts a new one.
    func deleteDiagnosticLog() {
        diagnostics.delete(restart: settings.diagnosticLogEnabled ? appLanguage : nil)
        changed()
    }

    /// A copy of the log for the person to send.
    func saveDiagnosticLog(to url: URL) -> Bool { diagnostics.save(to: url) }

    /// The read-only report about the device in the selected reader, or nil when there is none
    /// (spec/diagnostics.md §2). No PIN and no authentication; answers on the main thread. The demo has no
    /// reader and reads none.
    func readDeviceReport(completion: @escaping (String?) -> Void) {
        guard !isDemo else { return completion(nil) }
        let service = self.service
        let reader = selectedCard?.reader
        let line = AppDiagnostics.appLine
        DispatchQueue.global(qos: .userInitiated).async {
            let report = (try? service.probeDevice(reader: reader)).map { line + "\n" + $0 }
            onMain { completion(report) }
        }
    }

    /// Browser page: where a launcher address opens.
    func setBrowserExternal(_ on: Bool) {
        preferences.update { $0.browserExternal = on }
    }

    func setBrowserStampsEnabled(_ on: Bool) {
        preferences.update { $0.browserStampsEnabled = on }; changed()
    }

    private func applyTokenSettings() {
        service.nativeTokensEnabled = settings.nativeTokensEnabled
        service.experimentalTokens = settings.experimentalTokensEnabled
        let clients = offersTokenClients && settings.experimentalTokensEnabled
        service.safeNetClientEnabled = clients && settings.safeNetClientEnabled
        service.cryptoMateClientEnabled = clients && settings.cryptoMateClientEnabled
        // The native route needs no installed client, so a sandboxed package has it too.
        service.safeNetMPassEnabled = settings.nativeTokensEnabled && settings.safeNetMPassEnabled
    }

    private func revokeTokenPINApprovals() {
        pinSaves.revoke { SavedTokenPIN(id: $0) != nil }
        browserPINGrant?.entry = nil
        authorization.cancel()
    }

    func setNativeTokensEnabled(_ on: Bool) {
        guard on != settings.nativeTokensEnabled else { return }
        revokeTokenPINApprovals()
        preferences.update { $0.nativeTokensEnabled = on }
        applyTokenSettings()
        readers.tokenSettingsChanged()
        changed()
    }

    /// Re-read inserted cards after changing token support so the selected credential reflects the new setting.
    func setExperimentalTokensEnabled(_ on: Bool) {
        guard on != settings.experimentalTokensEnabled else { return }
        revokeTokenPINApprovals()
        preferences.update {
            $0.experimentalTokensEnabled = on
            if !on {
                $0.safeNetClientEnabled = false
                $0.cryptoMateClientEnabled = false
            }
        }
        applyTokenSettings()
        readers.tokenSettingsChanged()
        changed()
    }

    func setSafeNetClientEnabled(_ on: Bool) {
        guard offersTokenClients, settings.experimentalTokensEnabled, on != settings.safeNetClientEnabled else { return }
        revokeTokenPINApprovals()
        preferences.update { $0.safeNetClientEnabled = on }
        applyTokenSettings()
        readers.tokenSettingsChanged()
        changed()
    }

    func setCryptoMateClientEnabled(_ on: Bool) {
        guard offersTokenClients, settings.experimentalTokensEnabled, on != settings.cryptoMateClientEnabled else { return }
        revokeTokenPINApprovals()
        preferences.update { $0.cryptoMateClientEnabled = on }
        applyTokenSettings()
        readers.tokenSettingsChanged()
        changed()
    }

    func setSafeNetMPassEnabled(_ on: Bool) {
        guard !on || settings.nativeTokensEnabled, on != settings.safeNetMPassEnabled else { return }
        revokeTokenPINApprovals()
        preferences.update { $0.safeNetMPassEnabled = on }
        applyTokenSettings()
        authorization.cancel()
        changed()
    }

    func setBridgeEnabled(_ on: Bool) {
        preferences.update { $0.bridgeEnabled = on }
        on ? startBridge() : stopBridge()
        changed()
    }

    func setRunInBackground(_ on: Bool) {
        preferences.update { $0.runInBackground = on }
        changed()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isDemo, !configuringLoginStartup, let configureLoginStartup else { return }
        configuringLoginStartup = true
        changed()
        configureLoginStartup(enabled) { [weak self] accepted in
            guard let self else { return }
            self.configuringLoginStartup = false
            if accepted {
                self.preferences.setLaunchAtLogin(enabled)
            } else {
                self.toast?(L10n.text(.ui_could_not_configure_start_at_login))
            }
            self.changed()
        }
    }

    func setShowOnCardInsertion(_ on: Bool) {
        preferences.setShowOnCardInsertion(on)
        changed()
    }

    func setShowWindowAtLaunch(_ shown: Bool) {
        preferences.setShowWindowAtLaunch(shown)
        changed()
    }

    /// Why a plain start shows the window even with "Show the window when the app starts" off. The demo
    /// preview is a process of its own and describes the choice as the app itself has it.
    var launchWindowObstacle: LaunchWindowPolicy.Obstacle? {
        LaunchWindowPolicy.obstacle(canReopen: isDemo || canReopenWhenHidden, backgroundAllowed: shouldRunInBackground)
    }

    /// First-run onboarding (docs/10 §4.7): any dismissal completes it; the switches applied it live.
    func completeOnboarding() {
        preferences.completeOnboarding()
        changed()
    }

    func setTheme(_ value: String) {
        preferences.update { $0.theme = value }
        applyAppearance()
        changed()
    }

    func setLanguage(_ value: String) {
        preferences.update { $0.language = value }
        L10n.language = value == "system" ? nil : value
        toast?(L10n.text(.ui_restart_the_app_to_apply_the_language))
        changed()
    }

    func applyAppearance() {
        L10n.language = settings.language == "system" ? nil : settings.language
        if isDemo, let language = ProcessInfo.processInfo.environment["MSIGN_DEMO_LANGUAGE"],
           ["ro", "en", "ru"].contains(language) { L10n.language = language }
        if let manager = adw_style_manager_get_default() {
            let mode = (ProcessInfo.processInfo.environment["MSIGN_DEMO_DARK"] == "1" && isDemo) || settings.theme == "dark" ? ADW_COLOR_SCHEME_FORCE_DARK :
                settings.theme == "light" ? ADW_COLOR_SCHEME_FORCE_LIGHT : ADW_COLOR_SCHEME_DEFAULT
            adw_style_manager_set_color_scheme(manager, mode)
        }
    }

    /// The window may close into the background while card monitoring or the bridge is enabled.
    var shouldRunInBackground: Bool {
        settings.runInBackground && (mcp.running || settings.launchAtLogin || settings.showOnCardInsertion || (settings.bridgeEnabled && bridgeState == .running))
    }

    func setLegacyDesktopClientEnabled(_ enabled: Bool) {
        preferences.update { $0.legacyDesktopClientEnabled = enabled }
        if settings.bridgeEnabled { restartBridge() }
        changed()
    }

    func restartBridge() {
        stopBridge()
        startBridge()
        changed()
    }

    func importBridgeIdentity(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            try MoldSignServer.validateTLSP12(data)
            let destination = Store.bridgeIdentityURL
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: destination, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            if settings.bridgeEnabled { restartBridge() }
            toast?(L10n.text(.ui_the_https_identity_was_imported))
        } catch is MoldSignServer.TLSIdentityError {
            toast?(L10n.text(.ui_the_file_does_not_contain_the_moldsign_https_identity_choose_localhost_p12_from_moldsign))
        } catch {
            toast?(localized(.ui_the_https_identity_could_not_be_imported_value, error.localizedDescription))
        }
    }

    private func bridgeStateChanged() {
        let running = bridge.state == .running
        if !running { authorization.cancel() }
        if running != bridgeWasRunning {
            bridgeWasRunning = running
            if running { checkBridgeName() } else { bridgeNameRun += 1; bridgeNameBlocked = false }
        }
        changed()
    }

    /// Asks the system resolver whether browsers can find the bridge by its name; `finished` gets the answer
    /// on the main loop. Runs when the bridge starts, when the network changes and when the person asks.
    func checkBridgeName(_ finished: ((Bool) -> Void)? = nil) {
        guard !isDemo, bridge.state == .running else { finished?(false); return }
        bridgeNameRun += 1
        let run = bridgeNameRun
        let resolver = bridgeNameResolver
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = BridgeNameCheck.run(resolver: resolver)
            onMain {
                guard let self, !self.stopped, run == self.bridgeNameRun else { return }
                // Offline says nothing about the router: no notice.
                let blocked = result == .blocked && self.bridge.state == .running
                if blocked != self.bridgeNameBlocked {
                    self.bridgeNameBlocked = blocked
                    self.changed()
                }
                finished?(blocked)
            }
        }
    }

    private func startBridge() {
        guard !isDemo else { return }
        bridge.allowsLegacyDesktopClient = settings.legacyDesktopClientEnabled
        bridge.onStateChange = { [weak self] in self?.bridgeStateChanged() }
        if !watchesNetwork {
            watchesNetwork = true
            onNetworkChanged { [weak self] in self?.checkBridgeName() }
        }
        bridge.previewPDFEnabled = { [weak self] in self?.settings.browserStampsEnabled ?? false }
        bridge.previewPDF = { [weak self] request, data, completion in
            guard let self else { return completion(.cancel) }
            guard self.settings.browserStampsEnabled else { return completion(.proceed(nil)) }
            guard !self.isSigning, let ask = self.askStamp else {
                self.authorization.resetTrust()
                return completion(.cancel)
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let url = folder.appendingPathComponent("document.pdf")
                try data.write(to: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                self.bridgeSigning = true; self.changed()
                self.presentWindow?()
                var item = SignItem(url: url); item.stamp = self.requestStamp
                self.cancelStamp = ask(item, request.certificateHolder ?? self.certificate?.holder ?? "", request.origin) { answer in
                    self.cancelStamp = nil
                    if case .cancel = answer { self.authorization.resetTrust() }
                    try? FileManager.default.removeItem(at: folder); completion(answer)
                }
            } catch {
                self.authorization.resetTrust()
                try? FileManager.default.removeItem(at: folder)
                completion(.cancel)
            }
        }
        bridge.authorize = { [weak self] request, completion in
            guard let self else { return completion(.deny) }
            self.authorize(request, completion: completion)
        }
        bridge.remoteCard = { [weak self] in try self?.bridgePhoneCard() ?? nil }
        // A browser can omit its certificate selection. Follow the certificate
        // the signing service actually read, independently of the selected row.
        bridge.onLocalCardSigned = { [weak self] der in
            guard let self, !self.isDemo, (1...4096).contains(der.count) else { return }
            self.identityCards.register(der.sha1().hexString.lowercased())
        }
        bridge.onSignResult = { [weak self] request, error in
            guard let self else { return }
            let grant = self.browserPINGrant.flatMap { $0.matches(request) ? $0 : nil }
            if grant != nil { self.browserPINGrant = nil }
            if let grant {
                if error == nil { self.tokenAttemptsLeft[grant.account] = nil }
                if case CardError.wrongPIN(let remaining)? = error { self.tokenAttemptsLeft[grant.account] = remaining }
            }
            if error == nil, let grant, grant.approved, let entry = grant.entry {
                self.persistVerifiedPIN(entry, certificate: grant.certificate, account: grant.account, permit: grant.permit)
            }
            self.bridgeSigning = false
            self.applyPhoneWanted()   // the window may have been closed while the phone was asked
            if let error {
                self.authorization.resetTrust()
                self.diagnostics.recordShown(error)
            }
            if error == nil, request.remoteCard, self.phone.tokenFamily == nil, let id = request.certificateSHA1 { self.identityCards.register(id) }
            self.log(Self.bridgeActivity(request, error))
            // A PIN mistyped on the phone says nothing about a PIN saved on this computer.
            guard let error, !request.remoteCard else { return }
            if request.isUSBToken {
                if SavedPINFailure.invalidates(error), let der = request.tokenCertificateDER {
                    let cert = SigningService.CertificateSummary(der: der, holder: request.certificateHolder ?? "", subjectDN: "",
                        issuer: "", issuerName: "", serialDecimal: "", sha1Hex: request.certificateSHA1 ?? "", notAfter: nil,
                        isEPass2003: request.isEPass2003, isIDPrime: request.isIDPrime, isSafeNetClient: request.isSafeNetClient,
                        isCryptoMateClient: request.isCryptoMateClient, usesSignaturePIN: request.usesSignaturePIN)
                    if let credentialID = cert.linuxPINCredentialID(mpass: request.usesIDPrimeMPassProvider) {
                        self.pinSaves.revoke(credentialID)
                        self.vaultQueue.async { _ = self.vault.delete(certID: credentialID) }
                        self.setStoredPIN(false, certID: credentialID)
                    }
                }
                if case CardError.cardChanged = error { self.rereadCards() }
                let text = Self.describe(error)
                if case CardError.wrongPIN = error { self.toast?(text.recovery.isEmpty ? text.message : text.message + ". " + text.recovery) }
                else { self.toast?(text.message) }
                return
            }
            switch error {
            case CardError.wrongPIN(let remaining): self.forgetRejectedPIN(remaining: remaining, certID: request.certificateSHA1)
            case CardError.pinBlocked: self.forgetRejectedPIN(remaining: 0, certID: request.certificateSHA1)
            case CardError.cardChanged: self.rereadCards()
            default: break
            }
        }
        bridge.start()
    }

    /// The phone's card for web pages while "Phone" is chosen (PS-08, spec/phone-signer.md §5). Nil: the
    /// readers sign. Throws while the phone is chosen but not connected, so a page hears why and no reader's
    /// card stands in. The phone approves, asks for the PIN and signs. Native file paths also need host consent.
    private func bridgePhoneCard() throws -> MoldSignServer.RemoteCard? {
        guard usesPhone, !isDemo else { return nil }
        guard let session = phone.liveSession, let certificate = phone.certificate else {
            throw PhoneSignerFailure(.connectionLost)
        }
        guard certificate.country == .moldova else { return nil }
        let card = MoldSignServer.RemoteCard(phone: session, certificate: certificate) { [weak self] stage in
            onMain { self?.phone.report(stage) }
        }
        return MoldSignServer.RemoteCard(certificate: certificate) { [weak self] digestInfo, request, batch in
            // Busy until the page has its answer: the link is kept even if the window is closed meanwhile.
            onMain { self?.bridgeSigning = true; self?.changed() }
            return try card.sign(digestInfo, request, batch)
        }
    }

    private func stopBridge() {
        pinSaves.revoke { SavedTokenPIN(id: $0) != nil }
        browserPINGrant = nil
        authorization.cancel(); cancelStamp?(); cancelStamp = nil; bridge.stop()
    }

    /// `certID`: the card the page picked (nil → the selected card, the one the bridge signed with).
    private func forgetRejectedPIN(remaining: Int?, certID: String?) {
        if let certID = certID ?? certificate?.sha1Hex {
            vault.delete(certID: certID)
            setStoredPIN(false, certID: certID)
        }
        lastAttemptsLeft = remaining
        switch remaining {
        case nil: toast?(L10n.text(.ui_incorrect_pin))
        case 0?: toast?(L10n.text(.ui_pin_blocked_unblock_it_at_cev))
        case let left?: toast?(localized(.ui_incorrect_pin_attempts_remaining_value, String(left)))
        }
        changed()
    }

    private func bridgeTarget(_ request: BridgeRequest) -> CardSlot? {
        // Browser selection is independent of the wallet. Bind it to the insertion and DER the core discovered.
        if request.isUSBToken {
            guard !request.isSafeNetClient || service.safeNetClientEnabled,
                  !request.isCryptoMateClient || service.cryptoMateClientEnabled,
                  let der = request.tokenCertificateDER, let reader = request.tokenReader,
                  var slot = cards.first(where: { $0.reader == reader }),
                  let cert = slot.availableCertificates.first(where: { $0.der == der }),
                  cert.isEPass2003 == request.isEPass2003, cert.isIDPrime == request.isIDPrime,
                  cert.isSafeNetClient == request.isSafeNetClient,
                  cert.isCryptoMateClient == request.isCryptoMateClient,
                  cert.usesSignaturePIN == request.usesSignaturePIN,
                  cert.sha1Hex == request.certificateSHA1 else { return nil }
            slot.certificate = cert
            slot.hasStoredPIN = cert.linuxPINCredentialID.map { slot.storedPINCredentialIDs.contains($0) } ?? false
            return slot
        }
        guard let sha = request.certificateSHA1 else {
            // A page that names no card is never given a card of another country while a Moldovan one is here.
            if selectedCard?.certificate?.country == .romania,
               let national = cards.first(where: { !$0.isUSBToken && $0.certificate?.country == .moldova }) { return national }
            return selectedCard
        }
        return cards.first { $0.availableCertificates.contains { $0.sha1Hex == sha } }
    }

    /// Site trust is restricted to a local eID. USB tokens always need fresh local consent.
    private func authorize(_ request: BridgeRequest, completion: @escaping (BridgeDecision) -> Void) {
        guard !isSigning, !identityCards.busy, usesPhone == request.remoteCard else {
            authorization.resetTrust()
            return completion(.deny)
        }
        let session = request.remoteCard ? identitySession : nil
        let phoneCertificate = request.remoteCard ? phone.certificate : nil
        let target: CardSlot?, holder: String
        if request.remoteCard {
            guard session != nil, let cert = phoneCertificate, request.certificateSHA1 == cert.sha1Hex else {
                authorization.resetTrust()
                return completion(.deny)
            }
            target = nil
            holder = cert.holder
        } else {
            target = bridgeTarget(request)
            holder = target.flatMap { slot in slot.certificate.map(slot.approvalIdentity) } ?? request.certificateHolder ?? "—"
        }
        let token = request.isUSBToken
        guard token == (target?.isUSBToken == true) else {
            authorization.resetTrust()
            return completion(.deny)
        }
        // The portals behind the bridge know the Moldovan authorities only, and the core offers them no other
        // card. A Romanian card is refused here too, before any consent or PIN.
        if target?.certificate?.country == .romania {
            authorization.resetTrust()
            return completion(.deny)
        }
        if token {
            guard request.requiresNativePIN, !request.contactlessCard,
                  let certificate = target?.certificate,
                  PinRequest.TokenPIN(certificate)?.enabled(in: settings) == true,
                  !certificate.requiresSingleDocument || request.documentCount == 1,
                  request.certificateSHA1 == certificate.sha1Hex else {
                authorization.resetTrust()
                return completion(.deny)
            }
        }
        if request.usesIDPrimeMPassProvider {
            // The core marks only its exact public-interface MPass operation. Recheck the app's
            // permission and identity before consent. Any saved PIN uses the separate SAC account.
            guard service.safeNetMPassEnabled, request.isIDPrime, !request.usesSignaturePIN,
                  request.operation == .signData, (request.contentBytes ?? 0) > 0,
                  request.origin == "https://mpass.gov.md", request.algorithm == "SHA-1", request.format == "XAdES-T",
                  request.documentCount == 1, request.batchSession == nil, !request.pinIncluded,
                  !request.remoteCard, !request.contactlessCard, request.inputPaths.isEmpty, request.outputPath == nil,
                  let certificate = target?.certificate, !certificate.usesSignaturePIN,
                  request.tokenCertificateDER == certificate.der else {
                authorization.resetTrust()
                return completion(.deny)
            }
        }
        if request.usesNativeIDPrimeMPass {
            // The driver-free MPass login: the same exact operation, with the token's own user PIN and its account.
            guard service.safeNetMPassEnabled, request.isIDPrime, !request.usesSignaturePIN,
                  request.operation == .signData, request.origin == "https://mpass.gov.md",
                  request.documentCount == 1, request.batchSession == nil, !request.remoteCard,
                  request.inputPaths.isEmpty, request.outputPath == nil,
                  request.tokenCertificateDER == target?.certificate?.der else {
                authorization.resetTrust()
                return completion(.deny)
            }
        }
        // Capture authority before consent, not after the user answers it. Forget/disable while any
        // prompt or lookup is pending must also revoke a later Remember callback.
        let grant: BrowserPINGrant?
        var consentCard = target
        if token {
            guard browserPINGrant == nil, let cert = target?.certificate,
                  let account = cert.linuxPINCredentialID(mpass: request.usesIDPrimeMPassProvider) else {
                return completion(.deny)
            }
            let current = BrowserPINGrant(request: request, certificate: cert, account: account,
                                          permit: pinSaves.permit(for: account))
            browserPINGrant = current
            grant = current
            consentCard?.hasStoredPIN = target?.storedPINCredentialIDs.contains(account) == true ||
                identityCards.tokenPINs.contains { $0.id == account }
        } else { grant = nil }
        authorization.authorize(request, card: consentCard, holder: holder,
            ask: { [weak self] consent, answer in
                guard let self, grant?.permit.isCurrent != false, let ask = self.askConsent else { answer(.deny); return }
                self.presentWindow?()
                ask(consent, answer)
            }, obtainPIN: { [weak self] certID, holder, isCurrent, answer in
                guard let self else { answer(nil); return }
                let host = ConsentRequest(request: request, holder: holder, hasStoredPIN: false).originHost
                let purpose = request.documentName.map { "\(host) · \($0)" } ?? localized(.ui_value_document, host)
                let pinKind: PinRequest.TokenPIN? = request.usesIDPrimeMPassProvider ? .safeNetMPass :
                    target?.certificate.flatMap(PinRequest.TokenPIN.init)
                let identity = grant.flatMap { SavedTokenPIN($0.certificate, account: $0.account) }.map {
                    [holder, $0.displayName, L10n.text($0.roleLabel), Self.fingerprintLine($0.fingerprint)].joined(separator: " · ")
                } ?? holder
                self.obtainPIN(certID: token ? grant?.account : certID, holder: holder, tokenPIN: pinKind,
                               purpose: token ? holder + "\n" + purpose : purpose,
                               confirmStored: token ? (L10n.text(.token_use_saved_pin_title),
                                   localized(.token_use_saved_pin_detail, identity, purpose)) : nil,
                               allowRemember: token, fromBrowser: true,
                               isCurrent: { [weak self] in
                                   isCurrent() && grant?.permit.isCurrent != false &&
                                       (!token || (self?.browserPINGrant === grant && self?.bridgeTarget(request)?.key == target?.key)) &&
                                       (!(request.usesIDPrimeMPassProvider || request.usesNativeIDPrimeMPass) || self?.service.safeNetMPassEnabled == true)
                               }) { entry in
                    grant?.entry = entry
                    answer(entry?.pin)
                }
            }, completion: { [weak self] decision in
                if case .allow(let pin, _, _) = decision {
                    guard let self, !self.isSigning, !self.identityCards.busy, self.usesPhone == request.remoteCard,
                          grant?.permit.isCurrent != false, !token || (grant?.entry?.pin == pin && self.browserPINGrant === grant),
                          !request.remoteCard || (self.identitySession === session && session?.certificate == phoneCertificate?.der)
                    else {
                        self?.authorization.resetTrust()
                        if self?.browserPINGrant === grant { self?.browserPINGrant = nil }
                        return completion(.deny)
                    }
                    grant?.approved = true
                    self.markBridgeSigning()
                } else if self?.browserPINGrant === grant {
                    self?.browserPINGrant = nil
                }
                completion(decision)
            })
    }

    private func persistVerifiedPIN(_ entry: PinEntry, certificate: SigningService.CertificateSummary,
                                    account: String, permit: PINSavePermit, completion: ((Bool) -> Void)? = nil) {
        guard entry.remember, permit.isCurrent, !isDemo, !stopped else { completion?(false); return }
        let vault = self.vault
        vaultQueue.async { [weak self] in
            let saved = permit.perform({ try vault.save(entry.pin, certID: account, holder: certificate.holder) },
                                       ifRevoked: { _ = vault.delete(certID: account) })
            onMain { [weak self] in
                guard let self, !self.stopped, permit.isCurrent else { completion?(false); return }
                guard saved else { self.toast?(L10n.text(.token_saved_pin_save_failed)); completion?(false); return }
                self.setStoredPIN(true, certID: account)
                self.identityCards.rememberToken(certificate, account: account)
                self.changed()
                completion?(true)
            }
        }
    }

    private static func fingerprintLine(_ hex: String) -> String { "SHA-256 " + Format.fingerprint(hex) }

    /// Approved browser request: the card is about to sign (cleared by `onSignResult`).
    private func markBridgeSigning() {
        bridgeSigning = true
        changed()
    }

    // MARK: - Activity

    /// "msign.gov.md · Semnat · XAdES-T (SHA-1) · lot" or the failure reason.
    static func bridgeActivity(_ request: BridgeRequest, _ error: Error?) -> ActivityItem {
        let host = request.origin.flatMap { URL(string: $0)?.host } ?? "localhost"
        var what = request.format ?? "?"
        if XAdESSigner.DigestAlgorithm(requested: request.algorithm) == .sha1, request.format?.hasPrefix("XAdES") == true {
            what += " (SHA-1)"
        }
        if let document = request.documentName { what += " · \(document)" }
        if request.batchSession != nil { what = localized(.ui_value_batch, what) }
        guard let error else { return ActivityItem(kind: .bridge, title: host, subtitle: localized(.ui_signed_value, what), ok: true) }
        let reason = (request.remoteCard ? UserFacingError.describePhone(error) : describe(error)).message
        return ActivityItem(kind: .failed, title: host, subtitle: localized(.ui_failed_value_value, what, reason), ok: false)
    }

    func recordProtectionOutput(path: String, encrypted: Bool) {
        log(ActivityItem(kind: encrypted ? .encrypted : .decrypted, title: URL(fileURLWithPath: path).lastPathComponent,
                         subtitle: L10n.text(encrypted ? .protect_encrypted : .protect_decrypted), ok: true, filePath: path))
    }

    private func log(_ item: ActivityItem) {
        if item.isSavedDocument {
            signedDocuments.removeAll { $0.filePath == item.filePath }
            signedDocuments.insert(item, at: 0)
            activityStore.saveDocuments(signedDocuments)
        }
        activity.insert(item, at: 0)
        if activity.count > Store.activityLimit { activity.removeLast(activity.count - Store.activityLimit) }
        activityStore.saveActivity(activity)
        changed()
    }

    func deleteSignedDocuments(_ items: [ActivityItem]) {
        let result = DeleteSavedDocuments().execute(items, saved: signedDocuments)
        signedDocuments = result.documents
        if !activityStore.saveDocuments(signedDocuments) {
            toast?(L10n.text(.saved_library_save_failed))
        } else if result.failed { toast?(L10n.text(.saved_delete_failed)) }
        changed()
    }

    func clearActivity() {
        // Do not discard migration sources if the independent library cannot be made durable.
        guard activityStore.saveDocuments(signedDocuments) else {
            toast?(L10n.text(.saved_library_save_failed))
            return
        }
        activity.removeAll()
        activityStore.saveActivity(activity)
        changed()
    }

    static func describe(_ error: Error) -> (message: String, recovery: String) {
        UserFacingError.describe(error)
    }

}

/// `~/Documents` (XDG user dir), falling back to `$HOME/Documents`.
var documentsDir: String {
    if let dir = g_get_user_special_dir(G_USER_DIRECTORY_DOCUMENTS) { return String(cString: dir) }
    return String(cString: g_get_home_dir()) + "/Documents"
}

/// Only the two card operations run off the GTK thread. The controller owns access to the reader.
struct HUBReader {
    let key: String
    let name: String
    let begin: () -> Bool
    let end: () -> Void
    let identify: () throws -> SigningService.CertificateSummary
    let authenticate: (Data, String) throws -> URL
}
