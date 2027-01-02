import SwiftUI
import Security
import LocalAuthentication
import MoldSignKit
#if os(macOS)
import AppKit
import Combine
#endif
#if APP_STORE
import CryptoTokenKit
#endif

#if os(macOS)
private extension DocumentCard {
    init?(_ card: CardSlot?) {
        guard let card, card.problemText == nil, let certificate = card.certificate,
              !certificate.isUSBToken, !certificate.der.isEmpty else { return nil }
        self.init(reader: card.reader, generation: card.generation, certificateDER: certificate.der)
    }
}
#endif

private extension ReaderMonitor.Snapshot {
    func containsInsertion(_ card: CardSlot) -> Bool {
        available && slots.contains { $0.name == card.reader && $0.generation == card.generation && $0.state == .card }
    }
}

/// App state shared by the macOS menu-bar app and the iOS app.
/// UI state lives here on the main actor; card work runs detached through `SigningService` (one card op at a time).
@MainActor @Observable
final class AppModel {
    /// The country of the card the next signature uses. It follows the card: nobody chooses it.
    var cardCountry: CardCountry { documentCertificate?.country ?? .moldova }
    var hubLoginInProgress = false
    private var readingCEIImages = false
    var canChangeCardCountry: Bool { canChangeSigningMethod && readingCount == 0 && !hardwareGate.isBusy }
    /// The access number of a Romanian CEI (six digits printed on the card), kept with the saved card.
    @ObservationIgnored let accessNumbers = CardAccessNumberStore()
    /// What the person typed on the current PIN sheet. Memory only, for this operation.
    @ObservationIgnored private var typedAccessNumber: String?
    /// The PIN typed before an unannounced card turned out to be a CEI. The sheet that then asks for the
    /// access number starts with it, so it is typed once. Memory only, gone when the batch ends.
    @ObservationIgnored private var unannouncedCardPIN: String?
    #if os(iOS)
    /// The card presented over NFC said it is Romanian and no access number was known: ask once, then sign.
    @ObservationIgnored private var romanianCardAwaitsAccessNumber = false
    #endif

    /// What a card of this country cannot sign is changed to the nearest thing it can, before signing.
    private func normalizeFormats(for country: CardCountry) {
        for index in signItems.indices {
            signItems[index].format = signItems[index].format.available(for: country)
            if country == .moldova, signItems[index].stamp?.isHandwritten == true { signItems[index].stamp = nil }
        }
    }

    // Readers / cards (several eID cards can be connected)
    var status: ReaderStatus = .noReader
    var cards: [CardSlot] = [] {
        didSet {
            // Reader names may be reused after removal. Do not carry trust across insertions.
            if oldValue.contains(where: { $0.certificate != nil && !cards.contains($0) }) {
                authorization.resetTrust()
            }
            #if os(macOS)
            discardStaleIdentityDocument()
            #endif
        }
    }
    private var signingCards: [CardSlot]?
    var displayedCards: [CardSlot] { signingCards ?? cards }
    var selectedReaderName: String? {
        didSet {
            if selectedReaderName != oldValue {
                authorization.resetTrust()
                if let images = romanianImages, selectedCard?.certificate?.der != images.certificate.der {
                    lockRomanianImages()
                }
            }
            #if os(macOS)
            discardStaleIdentityDocument()
            #endif
            selectedReader.name = selectedCard?.reader
            recomputeStatus()
        }
    }
    var lastAttemptsLeft: Int?
    private var lastPINCertificateID: String?
    // Keys sharing a PIN also share its retry counter. SafeNet signature PINs are separate.
    private struct TokenPINScope: Hashable {
        let reader: String
        let generation: Int
        let kind: USBTokenPIN
        init(_ slot: CardSlot, _ kind: USBTokenPIN) {
            reader = slot.reader
            generation = slot.generation
            self.kind = kind
        }
    }
    @ObservationIgnored private var tokenPINAttempts: [TokenPINScope: Int] = [:]

    /// The card the UI signs with: the user's pick, else the first inserted one.
    var selectedCard: CardSlot? {
        if let frozen = signingCards?.first(where: { $0.reader == selectedReaderName }) ?? signingCards?.first { return frozen }
        guard let reader = ReaderSelectionPolicy.activeReader(preferred: selectedReaderName,
                                                               available: cards.map(\.reader)) else { return nil }
        return cards.first { $0.reader == reader }
    }
    var certificate: SigningService.CertificateSummary? { selectedCard?.certificate }

    // A swipe is a choice for this Sign workspace, never a change of default
    // or a synthetic reader offered to Browser, the menu bar or a paired phone.
    private var homeReaderChoice: HomeCard.Certificate?
    var homeReaderPages: [HomeCard] {
        HomeCard.pages(slots: displayedCards, saved: knownSigningCertificates)
    }
    var homeReaderPage: HomeCard? {
        let pages = homeReaderPages
        if let target = homeReaderChoice {
            if let current = selectedCard, HomeCard.inserted(current).matches(target) { return .inserted(current) }
            if let page = pages.first(where: { $0.matches(target) }) { return page }
        }
        return selectedCard.map(HomeCard.inserted) ?? pages.first
    }
    var waitingForHomeCard: Bool {
        if case .saved = homeReaderPage { return true }
        if let homeReaderChoice {
            return certificate?.sha1Hex != homeReaderChoice.sha1Hex || certificate?.der != homeReaderChoice.der
        }
        return false
    }
    var homeReaderInstruction: String {
        switch status {
        case .empty, .noReader, .unavailable: status.title
        default: L10n.text(.home_card_insert)
        }
    }

    func selectHomeReaderPage(_ page: HomeCard) {
        guard canChangeSigningMethod, status != .unavailable, homeReaderPages.contains(page) else { return }
        #if os(iOS)
        guard signingMethod == .reader else { return }
        // A late certificate read shouldn't persist a previous explicit Settings selection.
        explicitReader = nil
        #else
        guard !cardIsOnPhone else { return }
        #endif
        // Track an explicit choice across unplug/replug if the identity is registered.
        if romanianImages?.certificate.der != page.certificate?.der { lockRomanianImages() }
        homeReaderChoice = page.certificate.flatMap { knownCertificates[$0.sha1Hex] }.flatMap {
            page.matches($0) ? $0 : nil
        }
        if case .inserted(let slot) = page {
            selectedReaderName = slot.reader
        }
    }

    private func followHomeReaderChoice() {
        guard let target = homeReaderChoice, !signing, status != .unavailable,
              let slot = cards.first(where: { $0.problemText == nil && HomeCard.inserted($0).matches(target) }),
              selectedCard.map({ HomeCard.inserted($0).matches(target) }) != true else { return }
        selectedReaderName = slot.reader
    }

    // The signing picker uses only public certificates. It must never unlock a
    // document or require a PIN just to list registered cards.
    private var knownCertificates: [String: SigningService.CertificateSummary] = [:]
    @ObservationIgnored private let savedCardIdentities = SavedCardIdentityStore(defaults: AppPreferencesStore.defaults)
    @ObservationIgnored private let savedTokenIdentities = SavedTokenIdentityStore(defaults: AppPreferencesStore.defaults)
    @ObservationIgnored private var pinPersistence = PINPersistenceAuthority()
    typealias PINSaveAuthority = PINPersistenceAuthority.Grant

    func pinSaveAuthority(for certificate: SigningService.CertificateSummary?, mpass: Bool = false) -> PINSaveAuthority {
        pinPersistence.capture(account: certificate?.pinAccount(mpass: mpass))
    }

    func pinSaveAuthorityIsCurrent(_ authority: PINSaveAuthority, for certificate: SigningService.CertificateSummary?,
                                   mpass: Bool = false) -> Bool {
        _ = vaultRevision
        let account = certificate?.pinAccount(mpass: mpass)
        guard certificate?.isUSBToken != true || (account != nil && authority.account == account) else { return false }
        return pinPersistence.permits(authority, account: account)
    }

    func savedTokenPINIsVerified(for certificate: SigningService.CertificateSummary) -> Bool {
        _ = vaultRevision
        guard let account = certificate.pinAccount() else { return false }
        return savedTokenIdentities.entries(hasPIN: hasStoredPIN).contains { $0.id == account && $0.verified }
    }

    var savedTokenEntries: [SavedTokenIdentityStore.Entry] {
        _ = vaultRevision
        guard !demoMode else { return [] }
        return savedTokenIdentities.entries(hasPIN: hasStoredPIN).filter {
            Self.validCardCertificate($0.certificateDER) && $0.certificate.pinAccount(mpass: $0.family == .sacMPass) == $0.id
        }
    }

    /// Saved token PINs for the lists, the connected tokens first.
    var savedTokenRows: [SavedTokenRow] {
        _ = vaultRevision
        let rows: [SavedTokenRow]
        if demoMode {
            rows = cards.compactMap { slot in
                guard let certificate = slot.certificate, let kind = certificate.tokenPIN,
                      let account = certificate.pinAccount(), hasStoredPIN(certID: account) else { return nil }
                return SavedTokenRow(id: account, family: kind.family, certificate: certificate, verified: true, slot: slot)
            }
        } else {
            rows = savedTokenEntries.map { entry in
                SavedTokenRow(id: entry.id, family: entry.family, certificate: entry.certificate, verified: entry.verified,
                              slot: connectedToken(entry.certificate))
            }
        }
        return rows.sorted {
            ($0.connected ? 0 : 1, $0.certificate.holder, $0.id) < ($1.connected ? 0 : 1, $1.certificate.holder, $1.id)
        }
    }

    private func connectedToken(_ certificate: SigningService.CertificateSummary) -> CardSlot? {
        cards.first { slot in
            slot.problemText == nil && (slot.tokenCertificates + [slot.certificate].compactMap { $0 }).contains {
                $0.der == certificate.der && $0.tokenPIN != nil && $0.tokenPIN == certificate.tokenPIN
            }
        }
    }

    var savedTokenCertificates: [SigningService.CertificateSummary] {
        savedTokenEntries.map(\.certificate).sorted { $0.holder < $1.holder }
    }

    private func rememberTokenPIN(_ certificate: SigningService.CertificateSummary, verified: Bool, mpass: Bool = false) -> Bool {
        guard let entry = SavedTokenIdentityStore.Entry(certificate, mpass: mpass, verified: verified),
              entry.id == certificate.pinAccount(mpass: mpass) else { return false }
        return savedTokenIdentities.remember(entry)
    }

    /// Store only in the device-protected vault; public metadata cannot authorize a signature.
    private func savePIN(_ pin: String, for certificate: SigningService.CertificateSummary,
                         authority: PINSaveAuthority, newOnly: Bool = false, verified: Bool = false, mpass: Bool = false) throws {
        guard pinSaveAuthorityIsCurrent(authority, for: certificate, mpass: mpass), let account = certificate.pinAccount(mpass: mpass)
        else { throw PinVault.VaultError.keychain(errSecParam) }
        #if os(iOS)
        if newOnly, let protected = vault as? PinVault { try protected.saveNewPIN(pin, certID: account) }
        else { try vault.save(pin, certID: account) }
        #else
        try vault.save(pin, certID: account)
        #endif
        if certificate.isUSBToken, !rememberTokenPIN(certificate, verified: verified, mpass: mpass) {
            forgetPIN(certID: account)
            throw PinVault.VaultError.keychain(errSecDecode)
        }
        AppPreferencesStore.defaults.removeObject(forKey: "pendingPINDeletion." + account)
        #if os(macOS)
        revokeSafeNetMPassAccountApproval(account)
        #endif
        vaultRevision += 1
    }

    private func confirmSavedTokenPIN(_ certificate: SigningService.CertificateSummary, authority: PINSaveAuthority) {
        guard certificate.isUSBToken, let account = certificate.pinAccount(),
              pinSaveAuthorityIsCurrent(authority, for: certificate), hasStoredPIN(certID: account),
              rememberTokenPIN(certificate, verified: true) else { return }
        vaultRevision += 1
    }

    var knownSigningCertificates: [SigningService.CertificateSummary] {
        knownCertificates.values.sorted { ($0.holder, $0.sha1Hex) < ($1.holder, $1.sha1Hex) }
    }

    /// Join the existing, purpose-specific Keychain indexes without reading any protected values.
    /// Older installations can have any subset of these accounts, including no certificate.
    var registeredCards: [CardRecord] {
        let certificates = knownSigningCertificates.map(\.der)
        let identifiers = demoMode ? Array(knownCertificates.keys) : []
        #if os(macOS)
        return CardRecord.aggregate(certificates: certificates, pins: savedPINAccounts.filter { !$0.hasPrefix("token-v1:") },
                                    access: savedAccessAccounts, previews: savedPreviewAccounts,
                                    documents: [:], knownAccounts: identifiers)
        #else
        _ = mobileIdentityRevision
        let documents = demoMode || identityOffline ? [:] : MobileIdentityVault().cardIndex()
        return CardRecord.aggregate(certificates: certificates, pins: savedPINAccounts.filter { !$0.hasPrefix("token-v1:") },
                                    access: [], previews: [], documents: documents, knownAccounts: identifiers)
        #endif
    }

    @discardableResult private func rememberCard(_ certificate: SigningService.CertificateSummary,
                                                restoring: Bool = false) -> Bool {
        // Only eIDs belong in the persistent identity and NFC picker. A token stays reader-bound.
        guard !certificate.isUSBToken else { return false }
        let id = certificate.sha1Hex
        if let existing = knownCertificates[id], existing.der != certificate.der { return false }
        if !demoMode && !fixtureMode {
            let profile: SavedCardIdentityStore.Profile? = restoring ? nil : (certificate.country == .romania ? .romania : .moldova)
            guard Self.validCardCertificate(certificate.der),
                  savedCardIdentities.remember(certificate.der, profile: profile) else { return false }
        }
        if knownCertificates[id] == nil {
            knownCertificates[id] = certificate
            #if os(iOS)
            if !restoring { restoreNFCDefault() }
            #endif
        }
        return true
    }

    private static func validCardCertificate(_ der: Data) -> Bool {
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { return false }
        return SecCertificateCopyData(certificate) as Data == der
    }

    private func hasLegacyItem(_ account: String) -> Bool {
        if vault.hasPIN(certID: account) { return true }
        #if os(macOS)
        return accessVault.hasPIN(certID: account) || previewVault.hasPIN(certID: account)
        #else
        return false
        #endif
    }

    /// Also called when opening Saved cards. A device may have been locked at
    /// launch. Retry metadata lookups without unlocking a value or overriding a selection.
    func restoreSavedCards() {
        guard !demoMode else { return }
        var links = Set<String>()
        #if os(iOS)
        if !identityOffline {
            for (account, link) in MobileIdentityVault().cardIndex() {
                links.insert(link.isEmpty ? account : link)
            }
        }
        #endif
        for der in savedCardIdentities.registeredCertificates(linkedDocuments: links, hasLegacyItem: hasLegacyItem) {
            guard knownCertificates[SavedCardIdentityStore.account(for: der)] == nil,
                  Self.validCardCertificate(der) else { continue }
            if let profile = savedCardIdentities.profile(for: der) {
                let country: CardCountry = profile == .romania ? .romania : .moldova
                guard (country == .romania) == RomanianCEIProfile.issued(der) else { continue }
                rememberCard(.init(der: der, country: country), restoring: true)
            } else {
                rememberCard(.init(eid: der), restoring: true)
            }
        }
        // A card whose portrait or signature is kept here is a saved card like any other.
        for der in Set(ceiCopies.values) where knownCertificates[SavedCardIdentityStore.account(for: der)] == nil
            && Self.validCardCertificate(der) {
            guard RomanianCEIProfile.issued(der), savedCardIdentities.profile(for: der) != .moldova else { continue }
            rememberCard(.init(der: der, country: .romania), restoring: true)
        }
        #if os(iOS)
        restoreNFCDefault()
        #endif
    }

    #if os(iOS)
    let browserNFC = NFCBrowserCoordinator()
    enum SigningMethod: String, CaseIterable { case nfc, reader }
    private(set) var signingMethod: SigningMethod = .reader
    private var nfcChoice = NFCCardChoice<SigningService.CertificateSummary>.automatic
    private var documentNFCChoice = NFCCardChoice<HomeCard.Certificate>.automatic
    var documentNFCCertificate: HomeCard.Certificate? {
        documentNFCChoice.resolved(defaultCard: nfcCertificate)
    }
    var documentUsesAnotherCard: Bool {
        if case .automatic = documentNFCChoice { return usingAnotherNFCCard }
        return documentNFCCertificate == nil
    }
    var hasHomeNFCChoice: Bool {
        if case .automatic = documentNFCChoice { return false }
        return true
    }
    func selectHomeNFCCard(_ card: HomeCard.Certificate?) {
        guard canChangeSigningMethod, signingMethod == .nfc else { return }
        if romanianImages?.certificate.der != card?.der { lockRomanianImages() }
        if let card {
            guard knownCertificates[card.sha1Hex]?.der == card.der else { return }
            documentNFCChoice = .selected(card)
        } else {
            documentNFCChoice = .another
        }
        lastError = nil
    }
    private var defaultNFCAccount: String?
    private var explicitReader: (name: String, generation: Int)?
    var defaultSigningCertificate: SigningService.CertificateSummary? {
        defaultNFCAccount.flatMap { knownCertificates[$0] }
    }
    func isDefaultSigningCard(_ certificate: SigningService.CertificateSummary) -> Bool {
        defaultSigningCertificate?.sha1Hex == certificate.sha1Hex && defaultSigningCertificate?.der == certificate.der
    }
    var nfcCertificate: SigningService.CertificateSummary? {
        nfcChoice.resolved(defaultCard: defaultSigningCertificate)
    }
    var usingAnotherNFCCard: Bool {
        if case .another = nfcChoice { return true }
        return false
    }

    private func restoreNFCDefault() {
        if demoMode {
            if defaultSigningCertificate == nil {
                defaultNFCAccount = knownCertificates.count == 1 ? knownCertificates.keys.first : nil
            }
            return
        }
        guard !fixtureMode, !identityOffline else { return }
        defaultNFCAccount = savedCardIdentities.defaultNFCAccount(among: knownCertificates.values.map(\.der))
    }

    /// Explicit choices are shared by Sign, Saved cards and Browser. Never register
    /// a card, unlock a copy or switch the user's chosen transport here.
    @discardableResult func setDefaultSigningCard(_ certificate: SigningService.CertificateSummary) -> Bool {
        guard !certificate.isUSBToken, canChangeSigningMethod, !batchRunner.isRunning, !stampDecision.isPending,
              let known = knownCertificates[certificate.sha1Hex], known.der == certificate.der else { return false }
        if !demoMode {
            guard !fixtureMode, !identityOffline, savedCardIdentities.setDefaultSigningCard(known.der) else { return false }
        }
        if signingMethod == .nfc, nfcCertificate?.der != known.der { authorization.resetTrust() }
        homeReaderChoice = nil
        documentNFCChoice = .automatic
        defaultNFCAccount = known.sha1Hex
        nfcChoice = .selected(known)
        explicitReader = nil
        preferMatchingReader()
        browserNFC.error = nil
        lastError = nil
        return true
    }

    /// Reader discovery can finish out of order. Only follow the exact saved card,
    /// and never override a live manual choice or a frozen signing operation.
    private func preferMatchingReader() {
        guard signingMethod == .reader, canChangeSigningMethod, status != .unavailable,
              homeReaderChoice == nil, explicitReader == nil, let preferred = defaultSigningCertificate,
              let slot = cards.first(where: {
                  !$0.isToken && $0.problemText == nil && $0.certificate?.sha1Hex == preferred.sha1Hex &&
                  $0.certificate?.der == preferred.der
              }), selectedReaderName != slot.reader else { return }
        selectedReaderName = slot.reader
    }

    private func restoreSigningMethod() {
        signingMethod = savedCardIdentities.prefersNFC(available: nfcAvailable, demo: demoMode) ? .nfc : .reader
    }
    var nfcAvailable: Bool {
        #if DEBUG
        if isScreenshotCapture, ProcessInfo.processInfo.environment["MSIGN_STORE_READER_ONLY"] == "1" {
            return false
        }
        #endif
        if demoMode { return true }
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["MSIGN_QA_NO_HARDWARE"] == "1" && env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true {
            return false
        }
        #endif
        return NFCSigningSession.available
    }
    // Only the public certificate can join the signing picker. The document
    // stays in the viewer unless its owner explicitly saves a protected copy.
    private(set) var mobileIdentityRevision = 0
    func mobileCopiesChanged() { mobileIdentityRevision += 1 }

    func mobileIdentityIndex() -> MobileIdentityIndex {
        #if DEBUG && targetEnvironment(simulator)
        if identitySample == "home-saved-card", let copy = try? MobileIdentitySample.copy(0) {
            let der = MobileIdentitySample.readerCertificate().der
            return MobileIdentityIndex([copy.account: MobileIdentityVault.account(for: der)], certificates: [der])
        }
        #endif
        guard !demoMode, !identityOffline else { return MobileIdentityIndex() }
        return MobileIdentityIndex(MobileIdentityVault().cardIndex(), certificates: knownCertificates.values.map(\.der))
    }

    @discardableResult func registerMobileIdentity(_ copy: MobileIdentityVault.Copy) -> Bool {
        guard !demoMode, !fixtureMode, !identityOffline, let der = copy.certificateDER,
              copy.certificateReference != nil else { return false }
        let card = SigningService.CertificateSummary(der: der)
        guard rememberCard(card) else { return false }
        // An existing v2 document can now be linked by its exact reference.
        // No marker is created for a one-off read.
        if MobileIdentityVault().link(copy) { mobileCopiesChanged() }
        return true
    }

    /// Save the reviewed document and its matching signing identity together.
    /// A duplicate Keychain item is only a success if its link is correct.
    func saveMobileIdentity(_ copy: MobileIdentityVault.Copy) async throws -> MobileIdentityIndex {
        guard !demoMode, !fixtureMode, !identityOffline else { throw MobileIdentityVault.Failure.unavailable }
        let store = MobileIdentityVault()
        if let der = copy.certificateDER {
            let id = SavedCardIdentityStore.account(for: der)
            guard knownCertificates[id].map({ $0.der == der }) ?? true else {
                throw MobileIdentityVault.Failure.mismatch
            }
            // The preview may have been open across a background transition.
            try copy.validateRediscoveredCard(markers: store.checkedCardIndex(), expected: nil, unlocked: nil)
        }
        do {
            try await Task.detached(priority: .userInitiated) {
                try store.save(copy.document, certificateDER: copy.certificateDER)
            }.value
        } catch MobileIdentityVault.Failure.alreadySaved { /* Preserve the protected original. */ }
        mobileCopiesChanged()
        if let der = copy.certificateDER, !rememberCard(.init(der: der)) {
            throw MobileIdentityVault.Failure.registrationFailed
        }
        let index = mobileIdentityIndex()
        guard index.confirmsSave(copy) else { throw MobileIdentityVault.Failure.registrationFailed }
        return index
    }

    /// This is local enrollment for the displayed card. Never send a PIN to the chip here.
    func canSaveMobilePIN(for certificate: SigningService.CertificateSummary) -> Bool {
        guard !demoMode && !fixtureMode && !identityOffline && canChangeSigningMethod &&
              !batchRunner.isRunning && pinRequest == nil && !stampDecision.isPending,
              let account = certificate.savedPINCredentialID, !hasStoredPIN(certID: account) else { return false }
        if certificate.isUSBToken {
            return signingMethod == .reader && selectedCard?.certificate == certificate && certificate.isCurrentlyValid
        }
        return knownCertificates[certificate.sha1Hex]?.der == certificate.der && savedCardIdentities.isRegistered(certificate.der)
    }

    func saveMobilePIN(_ pin: String, for certificate: SigningService.CertificateSummary,
                       authority: PINSaveAuthority) throws {
        guard canSaveMobilePIN(for: certificate), certificate.acceptsSigningPIN(pin) else {
            throw MobileIdentityVault.Failure.unavailable
        }
        try savePIN(pin, for: certificate, authority: authority, newOnly: true)
    }

    private(set) var readingCardDetails = false
    var canReadCardDetails: Bool {
        cardCountry == .moldova && !demoMode && !fixtureMode && !readingCardDetails && canChangeSigningMethod &&
        readingCount == 0 && pinRequest == nil && !hardwareGate.isBusy
    }
    var identityOffline: Bool {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        return env["MSIGN_QA_NO_HARDWARE"] == "1" && env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true
        #else
        return false
        #endif
    }
    #if DEBUG && targetEnvironment(simulator)
    var identitySample: String? {
        guard identityOffline else { return nil }
        return ProcessInfo.processInfo.environment["MSIGN_QA_IDENTITY"]
    }
    #endif

    /// Verify a targeted request before registering anything. A normal untargeted
    /// read can still display a document on a chip with no signing application.
    private func acceptMobileIdentity(_ copy: MobileIdentityVault.Copy, expected: String?) throws {
        if let expected {
            let store = MobileIdentityVault()
            guard let der = copy.certificateDER else { throw MobileIdentityVault.Failure.certificateUnavailable }
            guard copy.certificateReference != nil else { throw MobileIdentityVault.Failure.mismatch }
            let id = SavedCardIdentityStore.account(for: der)
            if MobileIdentityVault.validAccount(expected) {
                guard knownCertificates[id].map({ $0.der == der }) ?? true,
                      copy.matchesSavedCopy(expected, markers: try store.checkedCardIndex())
                else { throw MobileIdentityVault.Failure.mismatch }
            } else {
                // A PIN-only legacy account may predate certificate metadata.
                let matches = knownCertificates[id].map { $0.der == der }
                    ?? (vault.hasPIN(certID: id) || cards.contains(where: { !$0.isToken && $0.certificate?.der == der }))
                guard expected == id, matches else {
                    throw MobileIdentityVault.Failure.mismatch
                }
            }
        }
        guard let der = copy.certificateDER else { return }
        let index = MobileIdentityIndex(try MobileIdentityVault().checkedCardIndex())
        guard index.containsDocument(copy) else { return }
        let saved = copy.usingSavedAccount(in: index.accounts, preferred: expected)
        guard registerMobileIdentity(saved),
              mobileIdentityIndex().confirmsLink(account: saved.account, certificate: der) else {
            throw MobileIdentityVault.Failure.registrationFailed
        }
    }

    func readMobileIdentity(_ fields: IdentityDocumentScan.Fields, reader: CardSlot?,
                            expected: String? = nil, unlocked: MobileIdentityVault.Copy?) async throws
        -> MobileIdentityVault.Copy {
        typealias Failure = TravelDocumentReader.Failure
        try Task.checkCancellation()
        guard !identityOffline, canReadCardDetails, hardwareGate.begin() else { throw Failure.readerBusy }
        readingCardDetails = true
        readingCount += 1
        defer {
            hardwareGate.end()
            readingCount -= 1
            readingCardDetails = false
        }
        guard let reader else {
            guard nfcAvailable else { throw NFCSigningError.unavailable }
            let result = try await NFCIdentityReader.read(documentNumber: fields.documentNumber,
                                                           birthDate: fields.birthDate, expiryDate: fields.expiryDate,
                                                           expectedHolderID: fields.holderID)
            try Task.checkCancellation()
            let copy = MobileIdentityVault.Copy(result.document, certificateDER: result.certificateDER)
            if result.identifierChanged, let der = result.certificateDER {
                let id = SavedCardIdentityStore.account(for: der)
                guard knownCertificates[id].map({ $0.der == der }) ?? true else {
                    throw MobileIdentityVault.Failure.mismatch
                }
                try copy.validateRediscoveredCard(markers: MobileIdentityVault().checkedCardIndex(),
                                                  expected: expected, unlocked: unlocked)
            }
            try acceptMobileIdentity(copy, expected: expected)
            return copy
        }
        guard status != .unavailable, cards.contains(reader), let cert = reader.certificate,
              !cert.isUSBToken, reader.problemText == nil
        else { throw Failure.wrongCard }
        let service = service
        let worker = Task.detached(priority: .userInitiated) { [name = reader.reader, der = cert.der] in
            try service.readMobileCard(reader: name, expectedCertificateDER: der,
                                                   scannedHolderID: fields.holderID, documentNumber: fields.documentNumber,
                                                   birthDate: fields.birthDate, expiryDate: fields.expiryDate)
        }
        let result = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        // CryptoTokenKit may still be refreshing this slot. The monitor already
        // reads its public certificate. Never start another chip or PIN operation.
        func currentSlot() -> CardSlot? {
            guard status != .unavailable else { return nil }
            return cards.first { !$0.isToken && $0.reader == reader.reader }
        }
        if result.certificateDER == nil {
            let deadline = ContinuousClock.now + .seconds(3)
            while ContinuousClock.now < deadline, status != .unavailable, readers.contains(reader.reader),
                  currentSlot()?.certificate == nil, currentSlot()?.problemText == nil {
                try await Task.sleep(for: .milliseconds(75))
            }
        }
        try Task.checkCancellation()
        let copy = try MobileIdentityVault.Copy.readerResult(result.document, selected: cert.der,
                                                            chip: result.certificateDER,
                                                            current: currentSlot()?.certificate?.der)
        try acceptMobileIdentity(copy, expected: expected)
        return copy
    }

    func selectSigningMethod(_ method: SigningMethod) {
        guard canChangeSigningMethod, method == .reader || nfcAvailable else { return }
        if method == .nfc, signingMethod == .reader, defaultSigningCertificate == nil, let certificate, !certificate.isUSBToken,
           let known = knownCertificates[certificate.sha1Hex], known.der == certificate.der {
            nfcChoice.switchFromReader(known)
        }
        if signingMethod != method { lockRomanianImages() }
        signingMethod = method
        savedCardIdentities.saveSigningMethod(nfc: method == .nfc, available: nfcAvailable, demo: demoMode || identityOffline)
        preferMatchingReader()
        browserNFC.error = nil
        lastError = nil
    }
    func useReaderCardWithNFC() {
        guard canChangeSigningMethod, nfcAvailable, status.canSign, let card = certificate,
              rememberCard(card), setDefaultSigningCard(card) else { return }
        selectSigningMethod(.nfc)
    }

    func selectNFCCard(_ certificateID: String) {
        guard let certificate = knownCertificates[certificateID] else { return }
        setDefaultSigningCard(certificate)
    }
    func useAnotherNFCCard() {
        guard canChangeSigningMethod else { return }
        authorization.resetTrust()
        documentNFCChoice = .automatic
        nfcChoice = .another
        browserNFC.error = nil
        lastError = nil
    }

    func identifyBrowserCard() async {
        guard cardCountry == .moldova, canChangeSigningMethod, signingMethod == .nfc, nfcAvailable, browserNFC.visible, !demoMode,
              !identityOffline, hardwareGate.begin() else { return }
        defer { hardwareGate.end() }
        guard let card = await browserNFC.identify(), !Task.isCancelled, browserNFC.visible, !demoMode,
              signingMethod == .nfc, canChangeSigningMethod else { return }
        guard rememberCard(card), setDefaultSigningCard(card) else {
            browserNFC.error = L10n.text(.operation_failed_safe)
            return
        }
    }

    // Phone signer, phone side (spec/phone-signer.md, PS-06): a paired computer asks for one signature.
    struct ComputerSignRequest: Identifiable {
        let id = UUID()
        let computer: String
        let documents: [String]
        let origin: String?
        let holder: String
        let hasStoredPIN: Bool
    }
    let computerSigner = PhoneSignerPhone()
    var computerSignRequest: ComputerSignRequest?
    @ObservationIgnored private let computerDecision = DecisionChannel<Bool>()
    /// One approval and one PIN entry serve the documents of one batch. Memory only; dropped on any
    /// failure, when the app leaves the foreground and after `PhoneSigner.batchIdleLimit`.
    @ObservationIgnored private var computerBatch: (key: String, pin: String, used: Date, documents: [String], next: Int)?

    func answerComputerRequest(_ approved: Bool) { computerDecision.resolve(approved) }

    func setComputerSigningActive(_ active: Bool) {
        if !active {
            computerBatch = nil
            computerDecision.resolve(false)
        }
        computerSigner.setForeground(active && !demoMode)
    }

    /// USB tokens always require fresh approval and a PIN for a paired request.
    /// Only eIDs may reuse batch approval. The computer receives the signature only.
    private func signForComputer(_ request: PhoneSignerSignRequest, computer: PhoneSignerPeer,
                                 progress: @escaping @Sendable (PhoneSignerStage) -> Void) async throws -> Data {
        guard !demoMode, canChangeSigningMethod, !batchRunner.isRunning, pinRequest == nil else {
            throw PhoneSignerFailure(.busy)
        }
        guard let certificate = signingCertificate, !certificate.isSafeNetClient, !certificate.isCryptoMateClient else {
            throw PhoneSignerFailure(.noCard)
        }
        guard certificate.der.sha256().hexString.lowercased() == request.certificateSHA256 else {
            throw PhoneSignerFailure(.cardChanged)
        }
        if certificate.isIDPrime, PhoneSignerDigestPolicy.algorithm(of: request.digestInfo) != .sha256,
           !request.isMPassLogin || certificate.usesSignaturePIN || !service.safeNetMPassEnabled {
            throw PhoneSignerFailure(.invalidRequest)
        }
        let cei = certificate.country == .romania
        let method = signingMethod
        let needsCAN = cei && method == .nfc
        let savedCAN = needsCAN ? accessNumbers.number(for: certificate.der) : nil
        defer { typedAccessNumber = nil }
        let name = request.documents[request.index]
        let key = [computer.id, request.batch, certificate.sha1Hex].joined(separator: "|")
        let tokenSlot = certificate.isUSBToken ? selectedCard : nil
        let credentialAuthority = pinSaveAuthority(for: certificate)
        let pin: String
        var remember = false
        if !certificate.isUSBToken, let batch = computerBatch, batch.key == key,
           !cei || (batch.next == request.index && batch.documents == request.documents && (!needsCAN || savedCAN != nil)),
           Date().timeIntervalSince(batch.used) < PhoneSigner.batchIdleLimit {
            pin = batch.pin
        } else {
            computerBatch = nil
            let stored = certificate.savedPINCredentialID.map { hasStoredPIN(certID: $0) } == true
            let documents = certificate.usesSignaturePIN ? [name] : request.documents
            let approved = await computerDecision.request(fallback: false, present: {
                computerSignRequest = ComputerSignRequest(computer: computer.name, documents: documents,
                                                          origin: request.origin, holder: certificate.signingLabel,
                                                          hasStoredPIN: stored)
            }, dismiss: { [weak self] in self?.computerSignRequest = nil })
            guard approved, pinSaveAuthorityIsCurrent(credentialAuthority, for: certificate) else { throw PhoneSignerFailure(.declined) }
            if let tokenSlot, tokenSlot != selectedCard { throw PhoneSignerFailure(.cardChanged) }
            guard let entry = await obtainPIN(certID: certificate.sha1Hex, holder: certificate.signingLabel,
                                              allowRemember: true, tokenPIN: certificate.tokenPIN,
                                              documentNames: documents, country: certificate.country,
                                              asksAccessNumber: needsCAN && savedCAN == nil) else {
                throw PhoneSignerFailure(.cancelled)
            }
            pin = entry.pin
            remember = entry.remember
        }
        try Task.checkCancellation()
        guard pinSaveAuthorityIsCurrent(credentialAuthority, for: certificate) else { throw PhoneSignerFailure(.cancelled) }
        guard signingMethod == method, signingCertificate?.der == certificate.der else { throw PhoneSignerFailure(.cardChanged) }
        if certificate.isUSBToken {
            guard signingMethod == .reader, let tokenSlot, tokenSlot == selectedCard,
                  tokenSlot.certificate == certificate else { throw PhoneSignerFailure(.cardChanged) }
        }
        signing = true
        defer {
            signing = false
            if let snapshot = pendingReaderSnapshot { pendingReaderSnapshot = nil; apply(snapshot) }
            recomputeStatus()
        }
        lastError = nil
        progress(.waitingForCard)
        do {
            let signature: Data
            let digestInfo = request.digestInfo, der = certificate.der
            if signingMethod == .nfc {
                signature = try await NFCDigestSigner(hardwareGate: hardwareGate).sign(
                    digestInfo, pin: pin, certificate: der, can: typedAccessNumber ?? savedCAN, message: L10n.text(.nfc_hold_to_sign, name)) { progress(.signing) }
            } else {
                guard let reader = selectedCard?.reader else { throw PhoneSignerFailure(.noCard) }
                let service = service
                progress(.signing)
                signature = try await Task.detached {
                    try service.signDigestInfo(digestInfo, pin: pin, reader: reader, expectedCertificateDER: der,
                                               expectedEPass2003: certificate.isEPass2003,
                                               expectedIDPrime: certificate.isIDPrime,
                                               expectedSignaturePIN: certificate.usesSignaturePIN,
                                               mpassLogin: request.isMPassLogin)
                }.value
            }
            // The blocking token operation can finish after the paired request
            // was cancelled. Do not retain its PIN or report that late success.
            try Task.checkCancellation()
            if let tokenSlot, let kind = certificate.tokenPIN { tokenPINAttempts[TokenPINScope(tokenSlot, kind)] = nil }
            else if cei && request.index + 1 == request.documents.count { computerBatch = nil }
            else { computerBatch = (key, pin, Date(), request.documents, request.index + 1) }
            if needsCAN, let can = typedAccessNumber { accessNumbers.save(can, for: der) }
            if remember && pinSaveAuthorityIsCurrent(credentialAuthority, for: certificate) {
                // Signing succeeded; a PIN that could not be saved is simply requested next time.
                try? savePIN(pin, for: certificate, authority: credentialAuthority, verified: true)
            }
            confirmSavedTokenPIN(certificate, authority: credentialAuthority)
            rememberCard(certificate)
            log(ActivityItem(title: name, subtitle: L10n.text(.computer_activity_signed, computer.name), ok: true))
            return signature
        } catch {
            computerBatch = nil
            if needsCAN, case ContactlessEID.Failure.accessNumberRejected = error { accessNumbers.forget(certificate.der) }
            if !(error is CancellationError) {
                handleCardError(error, certID: certificate.sha1Hex, tokenPIN: certificate.tokenPIN)
                log(ActivityItem(title: name, subtitle: lastError?.message ?? L10n.text(.ui_), ok: false))
            }
            throw error
        }
    }
    #endif
    #if os(macOS)
    /// Where the card is: in a reader on this Mac, or with a paired phone (spec/phone-signer.md, PS-05).
    enum SigningSource: String, CaseIterable { case reader, phone }
    private(set) var demoIdentity = MacDemoIdentity()

    func saveDemoIdentity(_ account: String) {
        guard demoMode, canChangeSigningMethod, demoIdentity.documents[account] != nil,
              let certificate = cards.compactMap(\.certificate).first(where: { $0.sha1Hex == account }),
              certificate.der.isEmpty, rememberCard(certificate) else { return }
        demoIdentity.save(account)
    }

    let phoneSigner = PhoneSignerComputer()
    private(set) var signingSource: SigningSource = .reader
    func selectSigningSource(_ source: SigningSource) {
        guard canChangeSigningMethod, signingSource != source else { return }
        authorization.resetTrust()
        signingSource = source
        discardStaleIdentityDocument()
        AppPreferencesStore.defaults.set(source.rawValue, forKey: "signingSource")
        lastError = nil
        phoneSigner.setWanted(usesPhone)
    }

    // MARK: - Identity document (local reader, current insertion only)

    private var documentCard: DocumentCard?
    // Read and remove old scan-only entries. New saves use previewVault exclusively.
    @ObservationIgnored private var accessVault: any PinStoring = PinVault.documentAccess
    @ObservationIgnored private var previewVault: any PinStoring = PinVault.documentPreview
    private var identityResult: (document: IdentityDocument, fromSavedPreview: Bool)?
    private var registeredResult: (id: String, document: IdentityDocument)?
    private var identityUnlock: Task<String?, Error>?
    private var identityRead: Task<IdentityDocument, Error>?
    @ObservationIgnored private var identitySessionEvents: AnyCancellable?
    var readingIdentityDocument: Bool { identityRead != nil || identityUnlock != nil || phoneSigner.preview.busy }

    private static let unlockPreference = "identityUnlockMinutes"
    private let identitySession = IdentityUnlockSession(
        minutes: AppPreferencesStore.defaults.object(forKey: AppModel.unlockPreference) as? Int ?? 15)
    private var localSettingsCopy: IdentityDocument.LocalPreview?

    var identityUnlockMinutes: Int {
        get { identitySession.minutes }
        set {
            guard IdentityUnlockSession.duration(newValue) != identitySession.minutes else { return }
            lockIdentityDetails()
            identitySession.configure(minutes: newValue)
            AppPreferencesStore.defaults.set(identitySession.minutes, forKey: Self.unlockPreference)
        }
    }

    var canLockIdentityDetails: Bool {
        romanianImages != nil || identitySession.isUnlocked || identityResult != nil || registeredResult != nil ||
            phoneSigner.preview.document != nil || readingIdentityDocument
    }

    func lockIdentityDetails() {
        lockRomanianImages()
        identitySession.lock()
        clearRegisteredPreview()
        clearIdentityDocument()
        phoneSigner.preview.clear()
    }

    private func expireIdentityPreview(_ der: Data) {
        if localSettingsCopy == nil, let id = registeredResult?.id, knownCertificates[id]?.der == der {
            clearRegisteredPreview()
        }
        if documentCard?.certificateDER == der, identityResult?.fromSavedPreview == true {
            clearIdentityDocument()
        }
        if phoneSigner.preview.card?.certificate.der == der, phoneSigner.preview.source == .keychain {
            phoneSigner.preview.clear()
        }
    }

    /// An explicit Clear revokes this card's authorization on both surfaces.
    /// Losing a connection only discards the displayed copy.
    func clearCardDetails(_ card: CardSlot, onPhone: Bool) {
        if let cert = card.certificate {
            identitySession.forget(account: cert.sha1Hex)
            if registeredResult?.id == cert.sha1Hex { clearRegisteredPreview() }
            expireIdentityPreview(cert.der)
        }
        if onPhone { phoneSigner.preview.clear() }
        else { clearIdentityDocument() }
    }

    private func previewReader(account: String) -> IdentityUnlockSession.Reader {
        let reason = L10n.text(.identity_preview_unlock)
        let store = previewVault
        return { context, reused in
            if let protectedStore = store as? PinVault {
                return try await protectedStore.loadDocumentPreview(certID: account, reason: reason,
                                                                    context: context, authenticated: reused)
            }
            return try await store.load(certID: account, reason: reason)
        }
    }

    private func loadSavedPreview(_ cert: SigningService.CertificateSummary, silent: Bool = false) async throws -> String? {
        try await identitySession.load(certificateDER: cert.der, account: cert.sha1Hex, silent: silent,
                                       read: previewReader(account: cert.sha1Hex))
    }

    private static func storedPreviewBytes(_ text: String) -> Data? {
        guard (4...previewTextLimit).contains(text.utf8.count),
              let data = Data(base64Encoded: text), data.base64EncodedString() == text else { return nil }
        return data
    }

    private func decodeRegisteredPreview(_ text: String, certificate: SigningService.CertificateSummary) throws -> IdentityDocument {
        guard let data = Self.storedPreviewBytes(text),
              let document = try? IdentityDocument(savedPreview: data, certificateDER: certificate.der)
        else {
            identitySession.forget(account: certificate.sha1Hex)
            throw CardStorageError.invalidAccess
        }
        retireLegacyAccess(for: certificate, replacedBy: document)
        return document
    }

    func registeredPreview(for certID: String) -> IdentityDocument? {
        guard let registeredResult, registeredResult.id == certID else { return nil }
        if let localSettingsCopy, let cert = knownCertificates[certID],
           !localSettingsCopy.matches(certificateDER: cert.der) { return nil }
        return registeredResult.document
    }

    func clearRegisteredPreview() {
        registeredResult = nil
        localSettingsCopy = nil
    }

    /// A protected item may have been unavailable during launch. Look up the old
    /// public index again before treating this as an independent Settings copy.
    private func previewCertificate(for account: String) throws -> SigningService.CertificateSummary? {
        var candidates = cards.filter { !$0.isToken }.compactMap(\.certificate)
        if let phone = livePhoneCard { candidates.append(phone.certificate) }
        if let known = knownCertificates[account] {
            candidates.append(known)
        } else {
            let restored = savedCardIdentities.registeredCertificates(hasLegacyItem: { $0 == account })
            if let der = restored.first(where: { SavedCardIdentityStore.account(for: $0) == account }) {
                candidates.append(SigningService.CertificateSummary(der: der))
            }
        }
        let matching = candidates.filter { $0.sha1Hex == account }
        guard let cert = matching.first else { return nil }
        guard Self.validCardCertificate(cert.der), matching.allSatisfy({ $0.der == cert.der }),
              SavedCardIdentityStore.account(for: cert.der) == account else { throw CardStorageError.invalidAccess }
        return cert
    }

    /// Settings can display an offline copy without changing the active signer.
    @discardableResult
    func loadRegisteredPreview(certID: String) async throws -> IdentityDocument {
        try Task.checkCancellation()
        guard !demoMode, canChangeSigningMethod, certID.utf8.count == 40,
              certID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              hasStoredIdentityPreview(certID: certID) else { throw CardStorageError.unavailable }
        let cert = try previewCertificate(for: certID)
        let revision = vaultRevision
        let unlock = Task {
            if let cert { return try await loadSavedPreview(cert) }
            // Never lend a standalone copy's authorization to a reader or paired phone.
            return try await identitySession.loadLocalCopy(account: certID, read: previewReader(account: certID))
        }
        identityUnlock = unlock
        let result = await withTaskCancellationHandler {
            await unlock.result
        } onCancel: { unlock.cancel() }
        identityUnlock = nil
        try Task.checkCancellation()
        guard !unlock.isCancelled, canChangeSigningMethod, !demoMode, revision == vaultRevision,
              hasStoredIdentityPreview(certID: certID), try previewCertificate(for: certID)?.der == cert?.der,
              let text = try result.get()
        else { throw CancellationError() }
        let document: IdentityDocument
        if let cert {
            document = try decodeRegisteredPreview(text, certificate: cert)
            if knownCertificates[certID] == nil { rememberCard(cert) }
            localSettingsCopy = nil
        } else {
            guard let data = Self.storedPreviewBytes(text),
                  let copy = try? IdentityDocument.LocalPreview(authenticatedCopy: data) else {
                identitySession.forget(account: certID)
                throw CardStorageError.invalidAccess
            }
            localSettingsCopy = copy
            document = copy.document
        }
        registeredResult = (certID, document)
        return document
    }

    // A connected phone can name a saved copy. It never supplies the local reader's
    // slot, access fields or PIN, and a transfer always needs a separate request.
    var livePhoneCard: PhoneIdentityPreview.Card? {
        guard usesPhone, let selected = phoneSigner.preview.card,
              phoneSigner.session(for: selected) != nil else { return nil }
        return selected
    }

    func canOpenPhoneDetails(_ card: PhoneIdentityPreview.Card) -> Bool {
        livePhoneCard == card && canChangeSigningMethod && phoneSigner.stage == nil &&
            pinRequest == nil && !stampDecision.isPending && !batchRunner.isRunning
    }

    /// Register only the public certificate announced on this live connection.
    /// A cached name during reconnect cannot create a registration or request a photo.
    func registerPhoneCard(_ card: PhoneIdentityPreview.Card) -> Bool {
        guard canOpenPhoneDetails(card), !phoneSigner.preview.busy else { return false }
        return rememberCard(card.certificate)
    }

    func openPhoneDetails(_ card: PhoneIdentityPreview.Card, from source: PhoneIdentityPreview.Source) async throws {
        guard canOpenPhoneDetails(card), let session = phoneSigner.session(for: card) else { throw CancellationError() }
        let revision = vaultRevision
        try await phoneSigner.preview.load(for: card, source: source) { [weak self] in
            guard let self, self.phoneSigner.session(for: card) === session else { throw CancellationError() }
            let bytes: Data
            switch source {
            case .keychain:
                guard let encoded = try await self.loadSavedPreview(card.certificate)
                else { throw CancellationError() }
                guard (4...Self.previewTextLimit).contains(encoded.utf8.count),
                      let data = Data(base64Encoded: encoded) else { throw CardStorageError.invalidAccess }
                bytes = data
            case .phone:
                bytes = try await session.requestPreview(certificateDER: card.certificate.der)
            }
            guard self.livePhoneCard == card, self.vaultRevision == revision else { throw CancellationError() }
            return bytes
        }
        if source == .keychain, livePhoneCard == card, let document = phoneSigner.preview.document {
            retireLegacyAccess(for: card.certificate, replacedBy: document)
        }
    }

    func savePhonePreview(_ card: PhoneIdentityPreview.Card) throws {
        guard canOpenPhoneDetails(card), phoneSigner.preview.source == .phone,
              let document = phoneSigner.preview.document else { throw CardStorageError.unavailable }
        try storePreview(document, certificate: card.certificate)
    }

    private func documentPreview(for binding: DocumentCard) -> DocumentCard.Preview {
        binding.preview(selected: DocumentCard(selectedCard), inserted: cards.compactMap { DocumentCard($0) },
                        demoMode: demoMode, usesPhone: usesPhone)
    }

    private func discardStaleIdentityDocument() {
        if let documentCard, documentPreview(for: documentCard) == .discard { clearIdentityDocument() }
    }

    func identityDocument(for card: CardSlot) -> IdentityDocument? {
        if demoMode {
            guard let cert = card.certificate, cert.der.isEmpty,
                  demoIdentity.saved.contains(cert.sha1Hex) else { return nil }
            return demoIdentity.documents[cert.sha1Hex]
        }
        guard let documentCard, DocumentCard(card) == documentCard, documentPreview(for: documentCard) == .visible else { return nil }
        return identityResult?.document
    }

    var identityFromSavedPreview: Bool {
        guard let documentCard, documentPreview(for: documentCard) == .visible else { return false }
        return identityResult?.fromSavedPreview == true
    }

    func canReadIdentityDocument(for card: CardSlot) -> Bool {
        guard let binding = DocumentCard(card), documentPreview(for: binding) == .visible, status.canSign else { return false }
        return canChangeSigningMethod && pinRequest == nil && !stampDecision.isPending && readingCount == 0
    }

    enum CardStorageError: Error { case unavailable, invalidAccess }

    func canSaveSigningPIN(for card: CardSlot) -> Bool {
        guard let cert = card.certificate, let account = cert.savedPINCredentialID else { return false }
        if cert.isUSBToken {
            return !demoMode && !fixtureMode && !cardIsOnPhone && selectedCard == card && cards.contains(card) &&
                canChangeSigningMethod && readingCount == 0 && pinRequest == nil && !stampDecision.isPending &&
                status.canSign && cert.isCurrentlyValid && !hasStoredPIN(certID: account)
        }
        return canReadIdentityDocument(for: card) && !hasStoredPIN(certID: account)
    }

    /// Saving never invokes the card. The normal signing path owns the first PIN attempt.
    func saveSigningPIN(_ pin: String, for card: CardSlot, authority: PINSaveAuthority) throws {
        guard canSaveSigningPIN(for: card), let cert = card.certificate, cert.acceptsSigningPIN(pin)
        else { throw CardStorageError.unavailable }
        try savePIN(pin, for: cert, authority: authority)
        if !cert.isUSBToken { rememberCard(cert) }
    }

    func hasStoredIdentityAccess(certID: String) -> Bool {
        _ = vaultRevision
        return !demoMode && accessVault.hasPIN(certID: certID)
    }

    var savedAccessAccounts: [String] {
        _ = vaultRevision
        return demoMode ? [] : savedAccounts(in: accessVault)
    }

    func hasStoredIdentityPreview(certID: String) -> Bool {
        _ = vaultRevision
        return !demoMode && previewVault.hasPIN(certID: certID)
    }

    var savedPreviewAccounts: [String] {
        _ = vaultRevision
        return demoMode ? Array(demoIdentity.saved) : savedAccounts(in: previewVault)
    }

    // Bound the Keychain value including Base64 expansion to 512 KiB.
    private static let previewTextLimit = 512 * 1024

    func saveIdentityPreview(for card: CardSlot) throws {
        guard !readingIdentityDocument, !identityFromSavedPreview,
              let cert = card.certificate, let doc = identityDocument(for: card)
        else { throw CardStorageError.unavailable }
        try storePreview(doc, certificate: cert)
    }

    private func storePreview(_ doc: IdentityDocument, certificate cert: SigningService.CertificateSummary) throws {
        guard !hasStoredIdentityPreview(certID: cert.sha1Hex),
              let data = try? doc.savedPreview(certificateDER: cert.der),
              data.count <= Self.previewTextLimit / 4 * 3,
              let saved = try? IdentityDocument(savedPreview: data, certificateDER: cert.der)
        else { throw CardStorageError.unavailable }
        do { try previewVault.save(data.base64EncodedString(), certID: cert.sha1Hex) }
        catch { throw CardStorageError.unavailable }
        rememberCard(cert)
        vaultRevision += 1
        retireLegacyAccess(for: cert, replacedBy: saved)
    }

    /// Only after a successful save or an authenticated, certificate-bound open.
    /// Failed cleanup can be retried on the next open without losing the new copy.
    private func retireLegacyAccess(for cert: SigningService.CertificateSummary, replacedBy document: IdentityDocument) {
        guard hasStoredIdentityAccess(certID: cert.sha1Hex),
              IdentityAccessFields(document: document, certificateDER: cert.der) != nil,
              accessVault.delete(certID: cert.sha1Hex) else { return }
        vaultRevision += 1
    }

    func readUsingSavedAccess(for card: CardSlot) async throws {
        guard let cert = card.certificate, canReadIdentityDocument(for: card) else { throw CancellationError() }
        if identityFromSavedPreview, let document = identityDocument(for: card) {
            // The owner has already unlocked this exact insertion's copy.
            guard let fields = IdentityAccessFields(document: document, certificateDER: cert.der)
            else { throw CardStorageError.invalidAccess }
            try await readIdentityDocument(for: card, documentNumber: fields.documentNumber,
                                           birthDate: fields.birthDate, expiryDate: fields.expiryDate)
        } else {
            try await unlockIdentity(for: card, purpose: .readChip)
        }
    }

    func restoreIdentityPreview(for card: CardSlot) async throws {
        try await unlockIdentity(for: card, purpose: .preview)
    }

    /// Reinsertions use only an existing authorization, never the saved chip access fields.
    var resumableReaderCard: CardSlot? {
        guard signItems.isEmpty, !batchRunner.isRunning, let card = selectedCard, let cert = card.certificate,
              identitySession.contains(cert.der), identityDocument(for: card) == nil,
              canReadIdentityDocument(for: card), hasStoredIdentityPreview(certID: cert.sha1Hex)
        else { return nil }
        return card
    }

    func resumeReaderPreview(_ card: CardSlot) async {
        guard card == resumableReaderCard else { return }
        try? await unlockIdentity(for: card, purpose: .preview, silent: true)
    }

    private enum IdentityUnlockPurpose { case readChip, preview }

    private func unlockIdentity(for card: CardSlot, purpose: IdentityUnlockPurpose, silent: Bool = false) async throws {
        guard let cert = card.certificate, let binding = DocumentCard(card), canReadIdentityDocument(for: card),
              !silent || purpose == .preview else { throw CardStorageError.unavailable }
        let hasCopy = hasStoredIdentityPreview(certID: cert.sha1Hex)
        guard hasCopy || (purpose == .readChip && hasStoredIdentityAccess(certID: cert.sha1Hex))
        else { throw CardStorageError.unavailable }
        try Task.checkCancellation()
        let revision = vaultRevision
        let unlock = Task {
            if hasCopy { return try await loadSavedPreview(cert, silent: silent) }
            return try await accessVault.load(certID: cert.sha1Hex, reason: L10n.text(.identity_access_unlock))
        }
        documentCard = binding
        identityUnlock = unlock
        let result = await withTaskCancellationHandler {
            await unlock.result
        } onCancel: { unlock.cancel() }
        identityUnlock = nil
        try Task.checkCancellation()
        // Keep the reader and signing gated until authentication has ended. Never reuse a stale result.
        guard !unlock.isCancelled, documentCard == binding, revision == vaultRevision,
              canReadIdentityDocument(for: card) else { throw CardStorageError.unavailable }
        guard case .success(let value) = result else { throw CardStorageError.invalidAccess }
        guard let text = value else { throw CancellationError() }
        let fields: IdentityAccessFields?
        if hasCopy {
            let document = try decodeRegisteredPreview(text, certificate: cert)
            try Task.checkCancellation()
            rememberCard(cert)
            if purpose == .preview {
                identityResult = (document, true)
                return
            }
            fields = IdentityAccessFields(document: document, certificateDER: cert.der)
        } else {
            fields = IdentityAccessFields.decode(text, certificateDER: cert.der)
        }
        guard let fields else { throw CardStorageError.invalidAccess }
        try await readIdentityDocument(for: card, documentNumber: fields.documentNumber,
                                       birthDate: fields.birthDate, expiryDate: fields.expiryDate)
    }

    @discardableResult
    func forgetIdentityPreview(certID: String) -> Bool {
        guard canChangeSigningMethod else { return false }
        if demoMode { demoIdentity.remove(certID); return true }
        // Keep the copy available for retry if an older item cannot be removed.
        guard accessVault.delete(certID: certID) else { return false }
        let deleted = previewVault.delete(certID: certID)
        if deleted { identitySession.forget(account: certID) }
        if deleted, registeredResult?.id == certID { clearRegisteredPreview() }
        if deleted, phoneSigner.preview.card?.certificate.sha1Hex == certID { phoneSigner.preview.clear() }
        if deleted, certID == certificate?.sha1Hex, identityResult?.fromSavedPreview == true {
            clearIdentityDocument()
        }
        vaultRevision += 1
        return deleted
    }

    func readIdentityDocument(for card: CardSlot, documentNumber: String, birthDate: String, expiryDate: String) async throws {
        try Task.checkCancellation()
        guard let binding = DocumentCard(card), canReadIdentityDocument(for: card) else { throw CancellationError() }
        identityResult = nil
        documentCard = binding
        let service = service
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try service.readIdentityDocument(reader: binding.reader, expectedCertificateDER: binding.certificateDER,
                                                     documentNumber: documentNumber, birthDate: birthDate, expiryDate: expiryDate)
        }
        identityRead = worker
        readingCount += 1
        defer {
            identityRead = nil
            readingCount -= 1
            if identityResult == nil { documentCard = nil }
        }
        let result = await withTaskCancellationHandler {
            await worker.result
        } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        guard !worker.isCancelled, documentCard == binding, documentPreview(for: binding) == .visible else { throw CancellationError() }
        identityResult = (try result.get(), false)
        if let cert = card.certificate { rememberCard(cert) }
    }

    func clearIdentityDocument() {
        // Keep other card actions gated until the current transport has actually closed.
        identityUnlock?.cancel()
        identityRead?.cancel()
        documentCard = nil
        identityResult = nil
    }

    private func observeIdentitySession() {
        identitySession.onExpire = { [weak self] der in self?.expireIdentityPreview(der) }
        identitySession.onLocalCopyExpire = { [weak self] account in
            if self?.localSettingsCopy != nil, self?.registeredResult?.id == account { self?.clearRegisteredPreview() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        identitySessionEvents = Publishers.MergeMany([
            workspace.publisher(for: NSWorkspace.sessionDidResignActiveNotification),
            workspace.publisher(for: NSWorkspace.screensDidSleepNotification),
            workspace.publisher(for: NSWorkspace.willSleepNotification),
            DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))
        ]).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.lockIdentityDetails()
        }
    }
    #endif
    /// The card that signs is with a paired phone. Everything that shows or names a card asks this, not only Sign:
    /// the menu-bar icon, the popover, the sidebar, Card and Browser (PS-13).
    var cardIsOnPhone: Bool { usesPhone }
    /// Demo mode shows fictional cards in readers only, so there is nothing to choose.
    var offersSigningSource: Bool {
        #if os(macOS)
        return !demoMode
        #else
        return false
        #endif
    }
    /// The card is on a paired phone. Demo mode never touches Bluetooth or another device.
    private var usesPhone: Bool {
        #if os(macOS)
        return signingSource == .phone && !demoMode
        #else
        return false
        #endif
    }
    var canChangeSigningMethod: Bool {
        #if os(iOS)
        if computerSigner.sharingPreview { return false }
        #endif
        return cardOperationAvailable
    }
    private var cardOperationAvailable: Bool {
        if hubLoginInProgress || readingCEIImages { return false }
        #if os(iOS)
        if readingCardDetails || browserNFC.busy || computerSignRequest != nil { return false }
        #elseif os(macOS)
        if readingIdentityDocument || phoneSigner.pairing != nil { return false }
        #endif
        return !signing && !obtainingPIN && consentRequest == nil && bridgeStampRequest == nil && currentStep == nil
    }
    var signingCertificate: SigningService.CertificateSummary? {
        #if os(iOS)
        if signingMethod == .nfc { return nfcCertificate }
        #else
        if usesPhone { return phoneSigner.certificate }
        #endif
        return certificate
    }
    var documentCertificate: HomeCard.Certificate? {
        #if os(iOS)
        if signingMethod == .nfc { return documentNFCCertificate }
        #else
        if usesPhone { return phoneSigner.certificate }
        #endif
        return homeReaderPage?.certificate
    }
    var canSignDocuments: Bool {
        guard canChangeSigningMethod, !signItems.isEmpty else { return false }
        #if os(iOS)
        if signingMethod == .nfc { return nfcAvailable }
        #else
        if usesPhone { return phoneSigner.canSign }
        #endif
        return status.canSign && !waitingForHomeCard
    }

    // Sign
    var signItems: [SignItem] = [] {
        didSet {
            // A changed queue starts a new review context. Keep per-document errors on
            // remaining items, but never carry a previous attempt's banner to new files.
            if oldValue.map(\.id) != signItems.map(\.id) {
                lastError = nil
                #if os(iOS)
                // Signed or removed: the copy the share extension handed over has served its purpose.
                if signItems.count < oldValue.count { SharedDocumentInbox.removeCopies(notIn: signItems.map(\.url)) }
                #endif
            }
            let pdfs = demoMode && !showsSampleSignatures ? [] : signItems.filter { $0.url.pathExtension.lowercased() == "pdf" }
            existingSignatures.update(pdfs.map { ($0.id, $0.url) }, using: signatureReader)
        }
    }
    let existingSignatures = ExistingSignaturesModel()
    private var signatureReader: any DocumentVerifying {
        #if DEBUG
        if showsSampleSignatures { return SampleSignatureReader() }
        #endif
        return documentVerifier
    }
    /// The demo's own documents have no signatures; only a Debug screenshot scenario shows fictional ones.
    private var showsSampleSignatures: Bool {
        #if DEBUG
        return isScreenshotCapture && ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] == "ready-multiple"
        #else
        return false
        #endif
    }
    func refreshExistingSignatures() -> Task<Void, Never> {
        let pdfs = demoMode && !showsSampleSignatures ? [] : signItems.filter { $0.url.pathExtension.lowercased() == "pdf" }
        return existingSignatures.update(pdfs.map { ($0.id, $0.url) }, using: signatureReader)
    }
    var currentStep: SigningService.Step?
    #if os(macOS) && APP_STORE
    var exportErrors: [URL: String] = [:]
    var lastSigned: [URL] = [] {
        didSet { if lastSigned.isEmpty { exportErrors.removeAll() } }
    }
    #else
    var lastSigned: [URL] = []
    #endif
    var lastError: PresentedError?

    /// Web links opened with the app are routed to the foreground iOS browser.
    var browserURL: URL?

    // Verify
    private let verification = DocumentVerificationModel()
    var verifyFile: URL? {
        get { verification.file }
        set { verification.file = newValue }
    }
    var verifiedDocuments: [(url: URL, reports: [Validator.Report])] {
        get { verification.documents }
        set { verification.documents = newValue }
    }
    var verifyReports: [Validator.Report]? {
        get { verification.reports }
        set { verification.reports = newValue }
    }

    // Sheets
    private let pinCoordinator = PINCoordinator()
    var pinRequest: PinRequest? {
        get { pinCoordinator.request }
        set { pinCoordinator.request = newValue }
    }
    private let authorization = BridgeAuthorizationCoordinator()
    var consentRequest: ConsentRequest? {
        get { authorization.request }
        set { authorization.request = newValue }
    }
    struct BridgeStampRequest: Identifiable { let id = UUID(); let url: URL; let holder: String; let origin: String? }
    var bridgeStampRequest: BridgeStampRequest?
    @ObservationIgnored private var pendingStampDecision: PDFStampDecision?
    @ObservationIgnored private let stampDecision = DecisionChannel<PDFStampDecision>()
    var browserStampsEnabled: Bool {
        get { AppPreferencesStore.defaults.bool(forKey: "browserStampsEnabled") }
        set { AppPreferencesStore.defaults.set(newValue, forKey: "browserStampsEnabled") }
    }

    // Activity + bridge
    private let library: DocumentLibraryModel
    var activity: [ActivityItem] {
        get { library.activity }
        set { library.activity = newValue }
    }
    private(set) var savedDocuments: [ActivityItem] {
        get { library.savedDocuments }
        set { library.savedDocuments = newValue }
    }
    var bridgeState: BridgeState = .stopped
    var bridgeEnabled: Bool {
        didSet {
            guard AppDistribution.browserBridge else {
                if bridgeEnabled { bridgeEnabled = false }
                stopBridge()
                return
            }
            AppPreferencesStore.defaults.set(bridgeEnabled, forKey: "bridgeEnabled")
            bridgeEnabled ? startBridge() : stopBridge()
        }
    }

    /// The old key, "safeNetMPassEnabled", meant an installed client and was stored as false.
    static let safeNetMPassDefaultsKey = "safeNetMPassLoginEnabled"

    private func saveTokenSettings() {
        let defaults = AppPreferencesStore.defaults
        defaults.set(nativeTokensEnabled, forKey: "nativeTokensEnabled")
        defaults.set(experimentalTokens, forKey: "experimentalTokensEnabled")
        #if os(macOS)
        defaults.set(safeNetClientEnabled, forKey: "safeNetClientEnabled")
        defaults.set(safeNetMPassEnabled, forKey: Self.safeNetMPassDefaultsKey)
        #if !APP_STORE
        defaults.set(cryptoMateClientEnabled, forKey: "cryptoMateClientEnabled")
        #endif
        #endif
    }

    var nativeTokensEnabled = true {
        didSet {
            guard nativeTokensEnabled != oldValue else { return }
            service.nativeTokensEnabled = nativeTokensEnabled
            #if os(macOS)
            revokeSafeNetMPassApproval()
            service.safeNetMPassEnabled = nativeTokensEnabled && safeNetMPassEnabled
            #else
            service.safeNetMPassEnabled = nativeTokensEnabled
            #endif
            saveTokenSettings()
            rereadCards()
        }
    }

    /// Optional installed clients remain experimental and independently authorized.
    var experimentalTokens = false {
        didSet {
            guard experimentalTokens != oldValue else { return }
            service.experimentalTokens = experimentalTokens
            #if os(macOS)
            if !experimentalTokens { safeNetClientEnabled = false }
            #endif
            #if os(macOS) && !APP_STORE
            if !experimentalTokens { cryptoMateClientEnabled = false }
            #endif
            saveTokenSettings()
            rereadCards()
        }
    }

    #if os(macOS)
    /// The built-in MPass login, on unless the person turns it off.
    var safeNetMPassEnabled = true {
        didSet {
            guard safeNetMPassEnabled != oldValue else { return }
            revokeSafeNetMPassApproval()
            service.safeNetMPassEnabled = nativeTokensEnabled && safeNetMPassEnabled
            saveTokenSettings()
        }
    }
    @ObservationIgnored private var safeNetMPassAuthorizationRevision: UInt64 = 0

    private func revokeSafeNetMPassAccountApproval(_ account: String) {
        if consentRequest?.request.usesIDPrimeMPassProvider == true || pinRequest?.usesIDPrimeMPassProvider == true {
            authorization.revokePINApproval(account: account)
            pinCoordinator.revoke(certID: account)
        }
        if let approved = approvedBrowserToken, approved.usesIDPrimeMPassProvider,
           approved.authority.account == account {
            server?.forgetCard(certificateSHA1: approved.certificate.sha1Hex)
            browserPINSave = nil
            approvedBrowserToken = nil
        }
    }

    private func revokeSafeNetMPassApproval() {
        safeNetMPassAuthorizationRevision &+= 1
        // The core checks the switch again before the token is asked; a waiting sheet closes here.
        if consentRequest?.request.usesNativeIDPrimeMPass == true { authorization.revokePINApproval() }
        if consentRequest?.request.usesIDPrimeMPassProvider == true || pinRequest?.usesIDPrimeMPassProvider == true {
            authorization.revokePINApproval()
            pinCoordinator.revoke()
        }
        if let approved = approvedBrowserToken, approved.usesIDPrimeMPassProvider {
            server?.forgetCard(certificateSHA1: approved.certificate.sha1Hex)
            browserPINSave = nil
            approvedBrowserToken = nil
        }
    }

    /// Disabling the parent setting revokes consent to use the installed client too.
    private var safeNetClientOptIn = false
    var safeNetClientEnabled: Bool {
        get { safeNetClientOptIn }
        set {
            let enabled = experimentalTokens && newValue
            guard enabled != safeNetClientOptIn else { return }
            safeNetClientOptIn = enabled
            saveTokenSettings()
            service.safeNetClientEnabled = enabled
            if experimentalTokens { rereadCards() }
        }
    }
    #endif

    #if os(macOS) && !APP_STORE
    private var cryptoMateClientOptIn = false
    var cryptoMateClientEnabled: Bool {
        get { cryptoMateClientOptIn }
        set {
            let enabled = experimentalTokens && newValue
            guard enabled != cryptoMateClientOptIn else { return }
            cryptoMateClientOptIn = enabled
            saveTokenSettings()
            service.cryptoMateClientEnabled = enabled
            if experimentalTokens { rereadCards() }
        }
    }
    #else
    // Store and iOS builds recognize the token but never use an installed ACS provider.
    private var cryptoMateClientEnabled: Bool { false }
    #endif

    /// macOS brings the auth panel forward (the request may come from the menu bar or the browser).
    @ObservationIgnored var presentInsertedCard: (() -> Void)?
    @ObservationIgnored var presentAuthUI: (() -> Void)?

    @ObservationIgnored let fileProtection: any FileProtectionProcessing
    @ObservationIgnored let service: SigningService
    @ObservationIgnored private let certificateReader: any CertificateReading
    @ObservationIgnored private let liveDocumentSigner: any DocumentSigning
    private var documentSigner: any DocumentSigning { demoMode ? demoServices.signer : liveDocumentSigner }
    @ObservationIgnored private let liveDocumentVerifier: any DocumentVerifying
    private var documentVerifier: any DocumentVerifying { demoMode ? demoServices.verifier : liveDocumentVerifier }
    @ObservationIgnored private let liveActivityStore: any ActivityStoring
    @ObservationIgnored private let demoActivityStore = MemoryActivityStore()
    private var activityStore: any ActivityStoring { demoMode ? demoActivityStore : liveActivityStore }
    @ObservationIgnored private let liveVault: any PinStoring
    @ObservationIgnored private let demoVault = MemoryPinVault()
    var vault: any PinStoring { demoMode ? demoVault : liveVault }
    @ObservationIgnored private let monitor: any ReaderMonitoring
    @ObservationIgnored private let transportFactory: ((String?) throws -> CardTransport)?
    @ObservationIgnored private let selectedReader = SelectedReader()
    @ObservationIgnored private var server: MoldSignServer?
    @ObservationIgnored private var lastRemoval: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private let bridgeRequests = CancellableRequestScope()
    @ObservationIgnored private var bridgeRecovery: Task<Void, Never>?
    private(set) var readers: [String] = []
    private var muteCard = false
    private var signing = false
    private var obtainingPIN: Bool { pinCoordinator.isObtaining }
    @ObservationIgnored private let batchRunner = SigningBatchRunner()
    private(set) var demoMode = false
    private var fixtureMode = false
    private var started = false
    private var readingCount = 0
    private var verifying: Bool {
        get { verification.isVerifying }
        set { verification.isVerifying = newValue }
    }
    @ObservationIgnored private let hardwareGate: DemoHardwareGate
    @ObservationIgnored private let demoServices: any DemoServiceProviding
    private var demoFiles: any DemoDocumentProviding { demoServices.files }
    @ObservationIgnored private let liveReaders: () -> [String]

    var canChangeDemoMode: Bool {
        #if os(iOS)
        if hubLoginInProgress || browserNFC.busy || computerSigner.sharingPreview { return false }
        #else
        if phoneSigner.preview.busy || phoneSigner.pairing != nil { return false }
        #endif
        return !signing && !obtainingPIN && !verifying && readingCount == 0 &&
        pinRequest == nil && consentRequest == nil && bridgeStampRequest == nil && currentStep == nil && !fixtureMode
    }
    // A saved, replaced or deleted PIN always restores the full consent sheet.
    private var vaultRevision = 0 { didSet { authorization.resetTrust() } }

    /// Tray / menu-bar light (UX-01).
    var light: StatusLight {
        #if os(macOS)
        if usesPhone { return phoneLight.light }
        if readingIdentityDocument { return .busy }
        #elseif os(iOS)
        if readingCardDetails { return .busy }
        #endif
        if signing || pinRequest != nil || consentRequest != nil || bridgeStampRequest != nil { return .busy }
        if case .choosingCertificate = status { return .reader }
        if cards.contains(where: { $0.certificate != nil }) { return .ready }
        switch status {
        case .error, .unavailable: return .error
        default: break
        }
        return readers.isEmpty ? .idle : .reader
    }

    #if os(macOS)
    /// The window's status line while the card is at a phone: the reader is not what the owner waits for,
    /// in Browser as little as on Sign (PS-08).
    private var phoneLight: (light: StatusLight, label: String) {
        if let stage = phoneSigner.stage {
            switch stage {
            case .waitingForApproval: return (.busy, L10n.text(.phone_stage_approval))
            case .waitingForCard where phoneSigner.tokenFamily != nil, .signing where phoneSigner.tokenFamily != nil:
                return (.busy, L10n.text(.phone_stage_token))
            case .waitingForCard: return (.busy, L10n.text(.phone_stage_card))
            case .signing: return (.busy, L10n.text(.phone_stage_signing))
            }
        }
        if signing { return (.busy, L10n.text(.ui_signing)) }
        guard let device = phoneSigner.phone else { return (.idle, L10n.text(.phone_connect_action)) }
        switch phoneSigner.connection {
        case .connected:
            return phoneSigner.certificate == nil ? (.reader, L10n.text(.phone_status_no_card))
                                                  : (.ready, L10n.text(.phone_status_connected, device.name))
        case .bluetoothOff, .unsupported: return (.error, L10n.text(.phone_bluetooth_off))
        case .bluetoothDenied: return (.error, L10n.text(.phone_bluetooth_denied))
        case .off, .searching: return (.idle, L10n.text(.phone_status_searching, device.name))
        }
    }
    #endif

    /// Menu-bar badge (docs/10 §0.2b, UX-11): green while the chosen source has a card to sign with, gray otherwise.
    /// A reader: a card is inserted (reading, ready or signing). A phone: it is connected and has announced its card.
    var cardConnected: Bool {
        #if os(macOS)
        if usesPhone { return phoneSigner.connection == .connected && phoneSigner.certificate != nil }
        #endif
        return cards.contains { $0.problem == nil }
    }

    /// Only isolated Debug fixtures can present staged results in the live screen layout.
    var isScreenshotCapture: Bool {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if fixtureMode && env["MSIGN_SCREENSHOT_CAPTURE"] == "1" &&
            env["MSIGN_QA_NO_HARDWARE"] == "1" &&
            env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true { return true }
        #endif
        return false
    }

    var protectionPreview: ProtectionPreview? {
        guard isScreenshotCapture else { return nil }
        return demoServices.protectionPreview(scenario: ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] ?? "")
    }

    var demoNotices: DemoNotices { DemoNotices(demoMode: demoMode, screenshotCapture: isScreenshotCapture) }

    var trayLabel: String {
        #if os(macOS)
        if usesPhone {
            if cardConnected, phoneSigner.tokenFamily == nil, let holder = phoneSigner.certificate?.holder { return L10n.text(.phone_tray_card_value, holder) }
            return "eSemnBun · \(L10n.text(.phone_source_phone)) · \(phoneLight.label)"
        }
        #endif
        if case .choosingCertificate = status { return "eSemnBun · \(status.title)" }
        if cardConnected {
            let holder = certificate?.holder ?? cards.compactMap(\.certificate).first?.holder
            return holder.map { L10n.text(.ui_esemnbun_card_connected_value, $0) } ?? L10n.text(.ui_esemnbun_card_connected)
        }
        switch status {
        case .error, .unavailable: return "eSemnBun · \(status.title)"
        default: return L10n.text(.ui_esemnbun_no_card_connected)
        }
    }

    /// Text twin of `light` (tooltip, VoiceOver).
    var lightLabel: String {
        #if os(macOS)
        if usesPhone { return phoneLight.label }
        #endif
        switch light {
        case .ready:
            let ready = cards.compactMap(\.certificate)
            let holder = certificate?.holder ?? ready.first?.holder ?? L10n.text(.ui_)
            return ready.count > 1 ? L10n.text(.ui_card_ready_count_count_cards, holder, ready.count)
                                   : L10n.text(.ui_card_ready_value, holder)
        case .reader:
            if case .choosingCertificate = status { return status.title }
            return L10n.text(.ui_reader_connected_insert_the_card)
        case .busy: return L10n.text(.ui_signing)
        case .error: return status.title
        case .idle: return L10n.text(.ui_connect_the_reader)
        }
    }

    init(service: SigningService = .shared, monitor: any ReaderMonitoring = ReaderMonitor(),
         vault: any PinStoring = PinVault(),
         documentVault: (any PinStoring)? = nil,
         previewVault: (any PinStoring)? = nil,
         certificateReader: (any CertificateReading)? = nil,
         documentSigner: (any DocumentSigning)? = nil,
         documentVerifier: (any DocumentVerifying)? = nil,
         activityStore: (any ActivityStoring)? = nil,
         demoServices: (any DemoServiceProviding)? = nil,
         fileProtection: (any FileProtectionProcessing)? = nil,
         transportFactory: ((String?) throws -> CardTransport)? = nil) {
        self.fileProtection = fileProtection ?? FileProtectionService(outputDirectory:
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Protected", isDirectory: true), signingService: service)
        self.service = service
        self.certificateReader = certificateReader ?? CoreCertificateReader(service: service)
        self.liveDocumentSigner = documentSigner ?? CoreDocumentSigner(service: service)
        self.liveDocumentVerifier = documentVerifier ?? CoreDocumentVerifier(service: service)
        #if DEBUG
        let offlineQA = ProcessInfo.processInfo.environment["MSIGN_QA_NO_HARDWARE"] == "1" &&
            ProcessInfo.processInfo.environment["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true
        // Keep an injected mock so offline tests can drive removal and reinsertion.
        self.monitor = offlineQA ? (monitor as? MockReaderMonitor ?? MockReaderMonitor()) : monitor
        #else
        self.monitor = monitor
        #endif
        #if DEBUG
        let fixture = ProcessInfo.processInfo.environment["MSIGN_DEMO_CARDS"] != nil
        #else
        let fixture = false
        #endif
        let demo = fixture || AppPreferencesStore.defaults.bool(forKey: "demoModeEnabled")
        fixtureMode = fixture
        demoMode = demo
        #if os(macOS) && APP_STORE
        ReaderActivationService.publishDemoMode(demo)
        #endif
        hardwareGate = DemoHardwareGate(demo: demo)
        self.demoServices = demoServices ?? DemoServices()
        #if DEBUG
        liveReaders = offlineQA ? { [] } : service.readersWithCards
        #else
        liveReaders = service.readersWithCards
        #endif
        self.liveActivityStore = activityStore ?? PreferencesActivityStore(defaults: AppPreferencesStore.defaults)
        #if os(macOS) && DEBUG
        if offlineQA {
            accessVault = MemoryPinVault()
            self.previewVault = MemoryPinVault()
        }
        self.liveVault = offlineQA && !(vault is any OfflinePINFixture) ? MemoryPinVault() : vault
        #else
        self.liveVault = vault
        #endif
        #if os(macOS)
        if let documentVault { accessVault = documentVault }
        if let previewVault { self.previewVault = previewVault }
        #endif
        #if DEBUG
        self.transportFactory = offlineQA ? { _ in throw CardError.noCard } : transportFactory
        #else
        self.transportFactory = transportFactory
        #endif
        #if os(iOS)
        // Foreground signing is automatic on iOS. Isolated test profiles may suppress the listener.
        #if DEBUG
        bridgeEnabled = AppDistribution.browserBridge && (!offlineQA || (AppPreferencesStore.defaults.object(forKey: "bridgeEnabled") as? Bool ?? true))
        #else
        bridgeEnabled = AppDistribution.browserBridge
        #endif
        #else
        bridgeEnabled = AppDistribution.browserBridge && (AppPreferencesStore.defaults.object(forKey: "bridgeEnabled") as? Bool ?? true)
        #endif
        let defaults = AppPreferencesStore.defaults
        let savedTokens = defaults.object(forKey: "experimentalTokensEnabled") as? Bool
        // Preserve an explicit old native-USB opt-out. The new stable switch never grants a client.
        let nativeTokens = defaults.object(forKey: "nativeTokensEnabled") as? Bool ?? savedTokens ?? true
        defaults.set(nativeTokens, forKey: "nativeTokensEnabled")
        nativeTokensEnabled = nativeTokens
        service.nativeTokensEnabled = nativeTokens
        #if os(macOS)
        let mpassLogin = defaults.object(forKey: Self.safeNetMPassDefaultsKey) as? Bool ?? true
        safeNetMPassEnabled = mpassLogin
        service.safeNetMPassEnabled = nativeTokens && mpassLogin
        #else
        service.safeNetMPassEnabled = nativeTokens
        #endif
        if savedTokens != true {
            defaults.set(false, forKey: "safeNetClientEnabled")
            defaults.set(false, forKey: "cryptoMateClientEnabled")
        }
        let tokens = savedTokens ?? false
        defaults.set(tokens, forKey: "experimentalTokensEnabled")
        defaults.set(1, forKey: "nativeTokenDefaultsVersion")
        experimentalTokens = tokens
        service.experimentalTokens = tokens
        #if os(macOS)
        // Client grants require a saved experimental choice and never follow the native setting.
        let client = savedTokens == true && defaults.bool(forKey: "safeNetClientEnabled")
        safeNetClientOptIn = client
        service.safeNetClientEnabled = client
        #if APP_STORE
        service.cryptoMateClientEnabled = false
        #else
        let cryptoMate = savedTokens == true && defaults.bool(forKey: "cryptoMateClientEnabled")
        cryptoMateClientOptIn = cryptoMate
        service.cryptoMateClientEnabled = cryptoMate
        #endif
        #endif
        library = DocumentLibraryModel(store: demo ? demoActivityStore : self.liveActivityStore,
                                       onDocumentsChanged: demo ? {} : { DocumentDiscovery.refresh() })
        restoreSavedCards()
        #if os(iOS)
        restoreSigningMethod()
        #else
        signingSource = AppPreferencesStore.defaults.string(forKey: "signingSource").flatMap(SigningSource.init) ?? .reader
        #endif
        pruneMissingFiles()
    }

    /// The read-only report about the device in the selected reader, or nil when there is none
    /// (spec/diagnostics.md §2). No PIN and no authentication.
    func deviceReport() async -> String? {
        let service = service
        let reader = selectedReaderName
        let line = AppDiagnostics.appLine
        return await Task.detached {
            (try? service.probeDevice(reader: reader)).map { line + "\n" + $0 }
        }.value
    }

    nonisolated static func defaultTransport(_ reader: String?) throws -> CardTransport {
        #if APP_STORE
        return try TKSmartCardTransport.connect(slotName: reader)
        #else
        return try CardTransports.connect(reader: reader)
        #endif
    }

    func start() {
        guard !started else { return }
        started = true
        MSLog.sink = nil   // SEC-04: no SM traces or session keys in app logs
        AppDiagnostics.startIfWanted()
        let selected = selectedReader
        let gate = hardwareGate
        func gated(_ connect: @escaping (String?) throws -> CardTransport) -> (String?) throws -> CardTransport {
            { reader in
                guard gate.begin() else { throw CardError.noCard }
                do { return GatedCardTransport(base: try connect(reader ?? selected.name), gate: gate) }
                catch { gate.end(); throw error }
            }
        }
        service.transportFactory = gated(transportFactory ?? AppModel.defaultTransport)
        #if os(macOS) && !APP_STORE
        // The contact reader can refuse the travel application on a shared connection even
        // inside a transaction. Reserve it across both resets, certificate binding and chip read.
        // An injected transport (including offline QA) must still handle both operations.
        service.identityTransportFactory = gated(transportFactory ?? { [monitor] reader in
            guard let reader, let live = monitor as? ReaderMonitor else { throw CardError.noReader }
            return try IdentityReaderTransport(reader: reader, monitor: live)
        })
        #elseif os(iOS) || APP_STORE
        // Reset the dongle's chip state at both boundaries of the details-only session.
        service.identityTransportFactory = gated(transportFactory ?? { reader in
            guard let reader else { throw CardError.noReader }
            return try TKSmartCardTransport.connect(slotName: reader, sensitive: true)
        })
        #endif
        #if os(macOS)
        observeIdentitySession()
        phoneSigner.preview.onClearRomanian = { [weak self] in self?.lockRomanianImages() }
        phoneSigner.setWanted(usesPhone)
        #else
        computerSigner.certificate = { [weak self] in
            guard let self, !self.demoMode else { return nil }
            return self.signingCertificate?.der
        }
        computerSigner.tokenFamily = { [weak self] der in
            guard let current = self?.signingCertificate, current.der == der else { return nil }
            return current.isEPass2003 ? .ePass2003 : current.isIDPrime ? .idPrime : nil
        }
        computerSigner.registeredCertificates = { [weak self] in self?.knownSigningCertificates.map(\.der) ?? [] }
        computerSigner.canSharePreview = { [weak self] in
            guard let self, self.signingCertificate?.isUSBToken != true else { return false }
            if self.signingCertificate?.country == .romania {
                return self.canReadRomanianImages && !self.batchRunner.isRunning && !self.stampDecision.isPending
            }
            return !self.identityOffline && self.canReadCardDetails && !self.batchRunner.isRunning && !self.stampDecision.isPending
        }
        computerSigner.sign = { [weak self] request, computer, progress in
            guard let self else { throw PhoneSignerFailure(.busy) }
            return try await self.signForComputer(request, computer: computer, progress: progress)
        }
        #endif
        let readers = liveReaders
        service.readersWithCards = {
            guard gate.begin() else { return [] }
            defer { gate.end() }
            #if APP_STORE
            guard let manager = TKSmartCardSlotManager.default else { return [] }
            return manager.slotNames.filter { manager.slotNamed($0)?.state == .validCard }
            #else
            return readers()
            #endif
        }
        if demoMode {
            #if DEBUG
            if let demo = ProcessInfo.processInfo.environment["MSIGN_DEMO_CARDS"] {
                loadDemoCards(min(max(Int(demo == "none" ? "0" : demo) ?? 0, 0), 8))
                let env = ProcessInfo.processInfo.environment
                if env["MSIGN_QA_NO_HARDWARE"] == "1",
                   env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
                   env["MSIGN_QA_CEI"] == "1" {
                    #if os(iOS)
                    let contactless = env["MSIGN_CAPTURE_METHOD"] != "reader"
                    #else
                    let contactless = false
                    #endif
                    pinRequest = PinRequest(holder: "Popescu Ana", attemptsLeft: nil, canRemember: true,
                                            documentNames: ["contract.pdf"], country: .romania,
                                            asksAccessNumber: contactless)
                    #if os(macOS)
                    presentAuthUI?()
                    #endif
                }
                runDemoCardTransitionsIfRequested()
                return
            }
            #endif
            loadDemoCards(2)
            signItems = (try? demoFiles.inputs().map(SignItem.init)) ?? []
            return
        }
        #if os(iOS) && DEBUG && targetEnvironment(simulator)
        if let mode = identitySample, ["home-no-reader", "home-empty-reader", "home-empty-slot"].contains(mode) {
            self.readers = mode == "home-no-reader" ? [] : ["Test reader"]
            // The empty-slot layout starts directly on the reader without a saved identity.
            signingMethod = mode == "home-empty-slot" ? .reader : .nfc
            recomputeStatus()
            return
        }
        if identitySample == "home-saved-card" {
            // A saved card with a linked document, and an empty reader.
            let certificate = MobileIdentitySample.readerCertificate()
            knownCertificates = [certificate.sha1Hex: certificate]
            self.readers = ["Test reader"]
            signingMethod = .reader
            recomputeStatus()
            return
        }
        if let mode = identitySample, ["home-reader", "home-reader-other", "home-reader-saved"].contains(mode) {
            let certificates = mode == "home-reader-saved" ? [MobileIdentitySample.readerCertificate()] : nil
            cards = demoServices.cards(count: 1, certificates: certificates)
            self.readers = cards.map(\.reader)
            selectedReaderName = self.readers.first
            return
        }
        #endif
        startLiveMonitoring()
    }

    private func startLiveMonitoring() {
        monitor.onChange = { [weak self] snapshot in self?.apply(snapshot) }
        monitor.start()
        if bridgeEnabled { startBridge() }
    }

    /// The transport gate rejects changing modes while a connected operation is active. No pending
    /// PIN/consent, selected real input, credentials or demo results cross this boundary.
    @discardableResult
    func setDemoMode(_ enabled: Bool) -> Bool {
        guard enabled != demoMode else { return true }
        guard canChangeDemoMode, hardwareGate.changeMode(demo: enabled) else {
            lastError = PresentedError(messageText: .localized(.ui_demo_mode), recoveryText: .localized(.demo_switch_unavailable))
            return false
        }
        monitor.stop()
        monitor.onChange = nil
        stopBridge()
        #if os(macOS)
        lockIdentityDetails()
        demoIdentity = MacDemoIdentity()
        #endif
        demoMode = enabled
        #if os(macOS)
        MacMCPService.shared.refresh()
        #endif
        #if os(macOS) && APP_STORE
        ReaderActivationService.publishDemoMode(enabled)
        #endif
        AppPreferencesStore.defaults.set(enabled, forKey: "demoModeEnabled")
        cards = []; readers = []; selectedReaderName = nil
        knownCertificates = [:]
        homeReaderChoice = nil
        #if os(iOS)
        documentNFCChoice = .automatic
        browserNFC.error = nil
        nfcChoice = .automatic
        defaultNFCAccount = nil
        explicitReader = nil
        restoreSigningMethod()
        setComputerSigningActive(!enabled)
        #else
        phoneSigner.setWanted(usesPhone)
        #endif
        restoreSavedCards()
        signItems = []; lastSigned = []; lastError = nil
        verification.clear(); browserURL = nil
        vaultRevision += 1
        library.reload(store: activityStore,
                       onDocumentsChanged: enabled ? {} : { DocumentDiscovery.refresh() })
        if enabled {
            loadDemoCards(2)
            signItems = (try? demoFiles.inputs().map(SignItem.init)) ?? []
        } else {
            status = .noReader
            startLiveMonitoring()
        }
        return true
    }

    // MARK: - Reader state

    private var pendingReaderSnapshot: ReaderMonitor.Snapshot?
    private var latestReaderSnapshot: ReaderMonitor.Snapshot?
    @ObservationIgnored private var browserTokenSlot: CardSlot?
    // The decision retains only one opt-in PIN while its matching signature is in flight.
    // The ID is generated by the host and never taken from the web request.
    private struct BrowserPINSave {
        let id: UUID
        let certificate: SigningService.CertificateSummary
        let authority: PINSaveAuthority
        let pin: String
        let expires: ContinuousClock.Instant
    }
    @ObservationIgnored private var browserPINSave: BrowserPINSave?
    @ObservationIgnored private var browserPINExpiry: Task<Void, Never>?

    private func stageBrowserPIN(_ pin: String, request: BridgeRequest, certificate: SigningService.CertificateSummary,
                                 authority: PINSaveAuthority) {
        guard let account = authority.account,
              account == certificate.pinAccount(mpass: request.usesIDPrimeMPassProvider),
              pinPersistence.permits(authority, account: account), !demoMode, !Task.isCancelled else { return }
        let id = request.approvalID
        let expires = ContinuousClock.now + .seconds(120)
        browserPINSave = BrowserPINSave(id: id, certificate: certificate, authority: authority, pin: pin, expires: expires)
        browserPINExpiry?.cancel()
        browserPINExpiry = Task { [weak self] in
            try? await Task.sleep(until: expires, clock: .continuous)
            if !Task.isCancelled, self?.browserPINSave?.id == id { self?.browserPINSave = nil }
        }
    }

    private func finishBrowserPIN(_ request: BridgeRequest, verifiedDER: Data?) {
        guard let save = browserPINSave, save.id == request.approvalID else { return }
        browserPINExpiry?.cancel()
        browserPINSave = nil
        let certificate = save.certificate
        guard !demoMode, save.expires > .now, certificate.der == verifiedDER,
              certificate.sha1Hex == request.certificateSHA1,
              certificate.isUSBToken == request.isUSBToken, !request.remoteCard,
              certificate.isCurrentlyValid, certificate.acceptsSigningPIN(save.pin),
              let account = save.authority.account, !hasStoredPIN(certID: account),
              !AppPreferencesStore.defaults.bool(forKey: "pendingPINDeletion." + account) else { return }
        try? savePIN(save.pin, for: certificate, authority: save.authority, newOnly: true, verified: true,
                     mpass: request.usesIDPrimeMPassProvider)
    }

    @ObservationIgnored private var approvedBrowserToken: (id: UUID, scope: TokenPINScope, certificate: SigningService.CertificateSummary, authority: PINSaveAuthority, usesIDPrimeMPassProvider: Bool)?
    private func apply(_ snapshot: ReaderMonitor.Snapshot) {
        latestReaderSnapshot = snapshot
        #if os(iOS)
        if computerSignRequest != nil, let token = selectedCard, token.isToken, !snapshot.containsInsertion(token) {
            computerDecision.resolve(false)
        }
        #endif
        // A browser request can target a different reader than the visible wallet.
        // Stop either native sheet when its particular token is removed or replaced.
        if let token = browserTokenSlot ?? (pinRequest?.isUSBToken == true ? selectedCard : nil),
           !snapshot.containsInsertion(token) {
            if let consent = consentRequest, consent.request.isUSBToken { answerConsent(consent, approved: false) }
            if let prompt = pinRequest, prompt.isUSBToken { cancelPIN(for: prompt) }
        }
        #if os(macOS)
        // Signing freezes the card selector, but must not extend the life of a removed card's portrait.
        if let documentCard, !snapshot.available || !snapshot.slots.contains(where: {
            $0.name == documentCard.reader && $0.state == .card && $0.generation == documentCard.generation
        }) { clearIdentityDocument() }
        #endif
        if signing { pendingReaderSnapshot = snapshot; return }
        guard !demoMode else { return }
        tokenPINAttempts = tokenPINAttempts.filter { scope, _ in
            snapshot.available && snapshot.slots.contains {
                $0.name == scope.reader && $0.generation == scope.generation && $0.state == .card
            }
        }
        guard snapshot.available else {
            cards = []
            readers = []
            selectedReader.name = nil
            status = .unavailable
            return
        }
        let previousReaders = Set(readers)
        readers = snapshot.slots.map(\.name)
        muteCard = snapshot.slots.contains { $0.state == .mute }
        var next: [CardSlot] = []
        var toRead: [CardSlot] = []
        for slot in snapshot.slots where slot.state == .card {
            if let known = cards.first(where: { $0.reader == slot.name }), known.generation == slot.generation {
                next.append(known)
            } else {
                // new card, or the same reader got a card again (removed + reinserted / swapped): forget the old one
                let fresh = CardSlot(reader: slot.name, generation: slot.generation)
                next.append(fresh)
                toRead.append(fresh)
            }
        }
        if signing {
            // PC/SC probes can temporarily lose the card while its exclusive signing session is active.
            return
        }
        if let images = romanianImages, cards.contains(where: { slot in
            slot.certificate?.der == images.certificate.der && !next.contains(slot)
        }) { lockRomanianImages() }
        cards = next
        // Reader state can briefly become probing or empty during a signing session. Keep the
        // user's preference through that transient absence; selectedCard supplies a safe fallback.
        selectedReaderName = ReaderSelectionPolicy.preferredReader(previous: selectedReaderName,
                                                                    available: next.map(\.reader))
        #if os(iOS)
        if let explicitReader, !next.contains(where: {
            $0.reader == explicitReader.name && $0.generation == explicitReader.generation
        }) { self.explicitReader = nil }
        preferMatchingReader()
        #endif
        followHomeReaderChoice()
        selectedReader.name = selectedCard?.reader
        recomputeStatus()
        for card in toRead { Task { await readCertificate(of: card) } }
        if (!toRead.isEmpty || !Set(readers).subtracting(previousReaders).isEmpty),
           AppPreferencesStore.defaults.bool(forKey: "openOnCardInsertion") {
            #if os(macOS) && APP_STORE
            guard !ReaderActivationService().active else { return }
            #endif
            presentInsertedCard?()
        }
    }

    #if os(iOS)
    @ObservationIgnored private var readerRecovery: Task<Void, Never>?

    /// Back on screen: find a token or card that lost power while the phone was locked, and repeat a public
    /// certificate read that failed meanwhile. It can take the reader a few seconds to return.
    func recoverReaders(after delays: [Duration] = [.zero, .seconds(1), .seconds(3)]) {
        readerRecovery?.cancel()
        guard !demoMode else { return }
        readerRecovery = Task { [weak self] in
            for (attempt, delay) in delays.enumerated() {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, !self.demoMode else { return }
                if self.signing { continue }
                if attempt > 0, self.cards.contains(where: { $0.certificate != nil || !$0.tokenCertificates.isEmpty }) { return }
                self.monitor.refresh()
                for card in self.cards where card.problemText != nil && self.certificateReads[card.reader] == nil {
                    Task { await self.readCertificate(of: card) }
                }
            }
        }
    }

    func pauseReaderRecovery() { readerRecovery?.cancel() }
    #endif

    /// A newer scan, a removal or an explicit choice invalidates an outstanding read.
    @ObservationIgnored private var certificateReads: [String: UUID] = [:]

    private func readCertificate(of card: CardSlot) async {
        guard !demoMode, cards.contains(card) else { return }
        let reader = card.reader
        let readID = UUID()
        certificateReads[reader] = readID
        readingCount += 1
        defer {
            readingCount -= 1
            if certificateReads[reader] == readID { certificateReads[reader] = nil }
        }
        let tokensEnabled = experimentalTokens
        let nativeEnabled = nativeTokensEnabled
        let result: Result<[SigningService.CertificateSummary], Error>
        do {
            result = .success(try await certificateReader.readCertificates(reader: reader))
        }
        catch { result = .failure(error) }
        guard certificateReads[reader] == readID, tokensEnabled == experimentalTokens, nativeEnabled == nativeTokensEnabled,
              let index = cards.firstIndex(of: card) else { return }
        defer { recomputeStatus() }
        do {
            let certificates = try result.get()
            guard cryptoMateClientEnabled || !certificates.contains(where: \.isCryptoMateClient) else {
                throw UnsupportedTokenError(family: .cryptoMate64)
            }
            guard service.safeNetClientEnabled || !certificates.contains(where: \.isSafeNetClient) else {
                throw CardError.cardChanged
            }
            try cards[index].setCertificates(certificates)
            followHomeReaderChoice()
            guard let summary = cards[index].certificate, !summary.isUSBToken else { return }
            // Rediscovery keeps the physical reader usable without restoring a forgotten NFC identity.
            if hasLegacyItem(summary.sha1Hex) { rememberCard(summary) }
            #if os(iOS)
            if !identityOffline, knownCertificates[summary.sha1Hex] == nil,
               MobileIdentityVault.hasRegistration(for: summary.der, in: MobileIdentityVault().cardIndex()) {
                rememberCard(summary)
                mobileCopiesChanged()
            }
            if explicitReader?.name == reader, explicitReader?.generation == card.generation,
               signingMethod == .reader, status != .unavailable {
                setDefaultSigningCard(summary)
            } else {
                preferMatchingReader()
            }
            #endif
        } catch {
            cards[index].problemText = Self.describe(error).messageText
        }
    }

    /// Fictional cards for the user-controlled demo and Debug screenshot scenarios.
    /// Opt-in, isolated simulator fixture for Safari interoperability checks. No signing or hardware.
    private var simulatorBridgeCertificates: [SigningService.CertificateSummary]? {
        #if DEBUG && targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        guard fixtureMode, demoMode, env["MSIGN_SIMULATOR_BRIDGE"] == "1",
              env["MSIGN_QA_NO_HARDWARE"] == "1",
              env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
              let encoded = env["MSIGN_SIMULATOR_CERTIFICATES"] else { return nil }
        let certificates = encoded.split(separator: ":").compactMap { value -> SigningService.CertificateSummary? in
            guard let der = Data(base64Encoded: String(value)), der.first == 0x30 else { return nil }
            let certificate = SigningService.CertificateSummary(der: der)
            return certificate.holder.hasPrefix("DEMO ") ? certificate : nil
        }
        return certificates.isEmpty ? nil : certificates
        #else
        return nil
        #endif
    }

    private func loadDemoCards(_ count: Int) {
        demoMode = true
        cards = demoServices.cards(count: count, certificates: simulatorBridgeCertificates)
        // Staged fixtures choose their tokens; the demo a person turns on shows one of each.
        if !fixtureMode || ProcessInfo.processInfo.environment["MSIGN_DEMO_TOKENS"] == "1" {
            cards += DemoServices.tokens()
            if let account = cards.last?.certificate?.pinAccount() { try? demoVault.save("12345678", certID: account) }
        }
        #if os(macOS)
        demoIdentity = MacDemoIdentity(cards: cards)
        for cert in cards.compactMap(\.certificate) where !cert.isUSBToken && demoIdentity.documents[cert.sha1Hex] != nil {
            rememberCard(cert)
        }
        #elseif os(iOS)
        // Seed only fictional identities. Empty-wallet tests and bridge fixtures opt out.
        if simulatorBridgeCertificates == nil,
           ProcessInfo.processInfo.environment["MSIGN_DEMO_SHARED_PINS"] != "0" {
            for cert in cards.compactMap(\.certificate) where !cert.isUSBToken { rememberCard(cert) }
        }
        #endif
        readers = cards.map(\.reader)
        #if DEBUG
        if let files = ProcessInfo.processInfo.environment["MSIGN_DEMO_FILES"] {
            if ["fixture", "fixture-single"].contains(files), isScreenshotCapture {
                let inputs = (try? demoFiles.inputs()) ?? []
                addFiles(files == "fixture-single" ? Array(inputs.prefix(1)) : inputs)
            } else if isScreenshotCapture {
                // Only the isolated guide harness supplies prebuilt, named PDF fixtures.
                // User-selected, dropped or shared files always go through addFiles.
                signItems = files.split(separator: ":").map { SignItem(url: URL(filePath: String($0))) }
            }
        }
        let selected = ProcessInfo.processInfo.environment["MSIGN_DEMO_SELECTED"].flatMap(Int.init) ?? 0
        selectedReaderName = cards.isEmpty ? nil : cards[min(max(selected, 0), cards.count - 1)].reader
        bridgeState = fixtureMode && AppDistribution.browserBridge ? .running : .stopped
        #if os(macOS) && DEBUG
        if fixtureMode, ProcessInfo.processInfo.environment["MSIGN_DEMO_BRIDGE_NAME"] == "blocked" {
            BridgeNameWatch.shared.showFixture(blocked: true)
            SettingsSelection.shared.tab = .browser
        }
        if fixtureMode, let state = ProcessInfo.processInfo.environment["MSIGN_DEMO_BRIDGE"] {
            bridgeState = state == "off" ? .stopped : state == "busy" ? .portBusy : .running
        }
        #endif
        recomputeStatus()
        if isScreenshotCapture, ProcessInfo.processInfo.environment["MSIGN_DEMO_SHARED_PINS"] == "1" {
            // Fictional accounts only; exercises disconnected card management without Keychain access.
            for card in demoServices.cards(count: 2, certificates: nil) {
                if let certificate = card.certificate {
                    try? demoVault.save("1234", certID: certificate.sha1Hex)
                    rememberCard(certificate)
                }
            }
            vaultRevision += 1
        }
        #if os(iOS)
        if isScreenshotCapture {
            let env = ProcessInfo.processInfo.environment
            // Preserve an explicit fixture choice when switching from NFC to the reader.
            if env["MSIGN_DEMO_SELECTED"] != nil, let certificate { setDefaultSigningCard(certificate) }
            if let method = env["MSIGN_CAPTURE_METHOD"].flatMap(SigningMethod.init(rawValue:)) {
                selectSigningMethod(method)
            }
        }
        #endif
        applyDemoScenario(ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] ?? "ready")
        if simulatorBridgeCertificates != nil {
            bridgeState = .stopped
            if bridgeEnabled { startBridge() }
        }
        FileHandle.standardOutput.write(Data("MSIGN_DEMO_READY\n".utf8))
        #else
        selectedReaderName = cards.first?.reader
        bridgeState = .stopped
        recomputeStatus()
        #endif
    }

    #if DEBUG
    /// Exercise reader removal/reinsertion against a rendered wallet without touching hardware.
    /// Only an explicitly isolated QA fixture can enable the sequence.
    private func runDemoCardTransitionsIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MSIGN_QA_NO_HARDWARE"] == "1",
              environment["MSIGN_DEMO_CARD_TRANSITIONS"] == "1",
              environment["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
              cards.count >= 3 else { return }
        let initialCards = cards
        Task { @MainActor in
            for count in [2, 1, 0, 3] {
                try? await Task.sleep(for: .seconds(2))
                guard self.demoMode else { return }
                self.cards = Array(initialCards.prefix(count))
                self.readers = self.cards.map(\.reader)
                self.selectedReaderName = ReaderSelectionPolicy.preferredReader(
                    previous: self.selectedReaderName, available: self.cards.map(\.reader))
                self.selectedReader.name = self.selectedCard?.reader
                self.recomputeStatus()
                FileHandle.standardOutput.write(Data("MSIGN_QA_CARD_COUNT=\(count)\n".utf8))
            }
        }
    }

    /// Presentation fixtures never connect a reader, start a listener, or submit a PIN.
    private func applyDemoScenario(_ scenario: String) {
        let state = DemoScenarioState(scenario: scenario, screenshot: isScreenshotCapture,
            cards: cards, readers: readers, status: status, items: signItems,
            holder: certificate?.holder, directory: demoFiles.directory)
        cards = state.cards
        readers = state.readers
        status = state.status
        signItems = state.signItems
        if state.recomputeReaderStatus { recomputeStatus() }
        if let step = state.currentStep { currentStep = step }
        if let outputs = state.lastSigned { lastSigned = outputs }
        if let preview = state.verification {
            verifyFile = preview.url
            verifyReports = preview.loading ? nil : preview.reports
            verifiedDocuments = preview.loading ? [] : [(preview.url, preview.reports)]
            verifying = preview.loading
        }
        if let records = state.activity {
            savedDocuments = records.filter(\.isSavedDocument)
            activity = records
            demoActivityStore.save(records)
            demoActivityStore.saveDocuments(savedDocuments)
        }
        if let consent = state.consent { consentRequest = consent; presentAuthUI?() }
        if var pin = state.pin {
            // A fictional CEI gets the sheet a real one would: its own PIN rule, and the access number over NFC.
            if let card = documentCertificate, card.country == .romania {
                #if os(iOS)
                let contactless = signingMethod == .nfc && accessNumbers.number(for: card.der) == nil
                #else
                let contactless = false
                #endif
                pin = PinRequest(holder: card.holder, attemptsLeft: nil, canRemember: true,
                                 documentNames: pin.documentNames, country: .romania, asksAccessNumber: contactless)
            }
            pinRequest = pin; presentAuthUI?()
        }
    }

    #endif

    /// "Recitește cardul": forget what we know about the inserted cards and read them again.
    func rereadCards() {
        #if os(macOS)
        clearIdentityDocument()
        #endif
        guard !demoMode, !signing else { return }
        // Invalidate in-flight reads even if a setting is switched back before they finish.
        certificateReads.removeAll()
        for index in cards.indices {
            cards[index].certificate = nil
            cards[index].tokenCertificates = []
            cards[index].problemText = nil
        }
        recomputeStatus()
        for card in cards { Task { await readCertificate(of: card) } }
    }

    /// A menu can outlive the insertion that created it. Never apply an old choice to a replacement.
    @discardableResult
    func selectTokenCertificate(_ certificate: SigningService.CertificateSummary, in slot: CardSlot) -> Bool {
        guard canChangeSigningMethod, !batchRunner.isRunning, status != .unavailable,
              let index = cards.firstIndex(of: slot), slot.problemText == nil, certificate.isUSBToken,
              nativeTokensEnabled || !(certificate.isEPass2003 || certificate.isIDPrime),
              !certificate.isSafeNetClient || service.safeNetClientEnabled,
              !certificate.isCryptoMateClient || cryptoMateClientEnabled,
              certificate.isCurrentlyValid, slot.tokenCertificates.contains(certificate) else { return false }
        #if os(iOS)
        guard signingMethod == .reader else { return false }
        #else
        guard !usesPhone else { return false }
        #endif
        cards[index].certificate = certificate
        selectCard(slot.reader)
        recomputeStatus()
        lastError = nil
        return true
    }

    func selectCard(_ reader: String) {
        #if os(iOS)
        guard canChangeSigningMethod, status != .unavailable,
              let slot = cards.first(where: { $0.reader == reader }) else { return }
        if signingMethod == .reader {
            explicitReader = (reader, slot.generation)
            if slot.problemText == nil, let card = slot.certificate { setDefaultSigningCard(card) }
        }
        #endif
        homeReaderChoice = nil
        guard selectedReaderName != reader else { return }
        lockRomanianImages()
        selectedReaderName = reader
    }

    private func recomputeStatus() {
        guard !signing else { return }
        guard let firstReader = readers.first else { status = .noReader; return }
        guard let card = selectedCard else {
            status = muteCard
                ? .error(message: .localized(.ui_the_card_does_not_respond), recovery: .localized(.ui_remove_and_re_insert_the_card))
                : .empty(reader: firstReader)
            return
        }
        if card.needsCertificateChoice {
            status = .choosingCertificate(reader: card.reader)
        } else if let cert = card.certificate {
            status = .ready(reader: card.reader, holder: cert.holder, validUntil: cert.notAfter)
        } else if let problem = card.problemText {
            status = .error(message: problem, recovery: .localized(.ui_remove_and_re_insert_the_card))
        } else {
            status = .reading(reader: card.reader)
        }
    }

    // MARK: - Signing

    private static let ceiIndex = "cei.2025.copies"
    private var ceiCopies = AppPreferencesStore.defaults.dictionary(forKey: ceiIndex) as? [String: Data] ?? [:]
    private(set) var romanianImages: RomanianCEIImages?
    #if os(iOS)
    private(set) var romanianThumbnail: CGImage?
    #endif
    private var ceiGeneration = 0

    private func ceiAccount(_ part: RomanianCEIImages.Part, _ der: Data) -> String {
        part.rawValue + "." + der.sha256().hexString.lowercased()
    }

    var romanianCards: [SigningService.CertificateSummary] {
        knownSigningCertificates.filter { $0.country == .romania }
    }

    /// The CEI in a reader, the selected one first. HUB MAI signs in with it.
    var romanianReaderCard: CardSlot? {
        if let card = selectedCard, card.certificate?.country == .romania { return card }
        return cards.first { $0.certificate?.country == .romania && $0.problemText == nil }
    }

    /// A Romanian CEI is known here, in a reader now or as a saved card: what is only for that card is offered.
    var knowsRomanianCard: Bool { romanianReaderCard != nil || !romanianCards.isEmpty }

    /// The Romanian card the next operation uses, if that is what is selected.
    var romanianCard: SigningService.CertificateSummary? {
        guard let card = documentCertificate, card.country == .romania else { return nil }
        return card
    }

    func hasRomanianCopy(_ part: RomanianCEIImages.Part, _ der: Data) -> Bool {
        ceiCopies[ceiAccount(part, der)] == der
    }

    func romanianPortrait(for der: Data?) -> Data? {
        guard let der, romanianImages?.certificate.der == der else { return nil }
        return romanianImages?.document?.portrait
    }

    func lockRomanianImages() {
        ceiGeneration += 1
        if !signing {
            for index in signItems.indices where signItems[index].stamp?.isHandwritten == true {
                signItems[index].stamp = nil
            }
        }
        romanianImages = nil
        #if os(iOS)
        romanianThumbnail = nil
        #endif
    }

    func revealRomanianImages(_ images: RomanianCEIImages) {
        if romanianImages?.certificate.der != images.certificate.der || romanianImages?.handwriting != images.handwriting {
            lockRomanianImages()
        } else {
            ceiGeneration += 1
        }
        romanianImages = images
        #if os(iOS)
        let generation = ceiGeneration
        if let portrait = images.document?.portrait {
            Task { [weak self] in
                let image = await Task.detached { IDCardFace.thumbnail(portrait) }.value
                guard let self, self.ceiGeneration == generation else { return }
                self.romanianThumbnail = image
            }
        }
        #endif
    }

    func saveRomanianCopy(_ part: RomanianCEIImages.Part) throws {
        guard let images = romanianImages, !demoMode, !fixtureMode else { throw RomanianCEIError.unavailable }
        let der = images.certificate.der
        let account = ceiAccount(part, der)
        guard ceiCopies[account] == nil else { return }
        let data = try images.savedPreview(part)
        try PinVault.romanianPreview.saveNewPIN(data.base64EncodedString(), certID: account)
        ceiCopies[account] = der
        AppPreferencesStore.defaults.set(ceiCopies, forKey: Self.ceiIndex)
    }

    func deleteRomanianCopy(_ part: RomanianCEIImages.Part, der: Data) throws {
        let account = ceiAccount(part, der)
        guard ceiCopies[account] == der, PinVault.romanianPreview.delete(certID: account) else {
            throw RomanianCEIError.unavailable
        }
        ceiCopies[account] = nil
        AppPreferencesStore.defaults.set(ceiCopies, forKey: Self.ceiIndex)
        lockRomanianImages()
    }

    func unlockRomanianCopy(_ der: Data) async throws {
        let generation = ceiGeneration
        let context = LAContext()
        defer { context.invalidate() }
        var parts: [RomanianCEIImages.Part: Data] = [:]
        for part in RomanianCEIImages.Part.allCases where hasRomanianCopy(part, der) {
            guard let value = try await PinVault.romanianPreview.loadRomanianPreview(
                certID: ceiAccount(part, der), reason: L10n.text(.ro_unlock), context: context, authenticated: !parts.isEmpty),
                  let data = Data(base64Encoded: value), generation == ceiGeneration else {
                throw RomanianCEIError.unavailable
            }
            parts[part] = data
        }
        try Task.checkCancellation()
        revealRomanianImages(try .restore(certificateDER: der, details: parts[.details], signature: parts[.signature]))
    }

    /// Over NFC, or with the card in a reader. Through a reader it is an attempt: a card may keep its photo
    /// and handwritten signature for the contactless channel, and then says so (`contactlessOnly`).
    var canReadRomanianImages: Bool { canReadRomanianImages(forPhone: false) }

    func canReadRomanianImages(forPhone: Bool) -> Bool {
        guard cardCountry == .romania, !demoMode, !fixtureMode else { return false }
        #if os(iOS)
        if forPhone {
            guard let request = computerSigner.imageRequest, request.certificate == romanianCard?.der,
                  cardOperationAvailable, readingCount == 0, !hardwareGate.isBusy else { return false }
        } else if !canChangeCardCountry { return false }
        #else
        guard !forPhone, canChangeCardCountry else { return false }
        #endif
        #if os(iOS)
        if signingMethod == .nfc { return nfcAvailable }
        #else
        if usesPhone { return livePhoneCard?.supportsImport == true }
        #endif
        return !waitingForHomeCard && selectedCard?.certificate?.country == .romania
    }

    #if os(iOS)
    /// HUB owns the foreground hardware gate for a single presentation, including cancellation.
    func presentHUBCard<Result: Sendable>(
        _ operation: @escaping @Sendable (CardTransport) throws -> Result
    ) async throws -> Result {
        guard hubLoginInProgress, nfcAvailable, !demoMode, !fixtureMode, hardwareGate.begin() else {
            throw RomanianCEIError.unavailable
        }
        defer { hardwareGate.end() }
        let session = NFCSigningSession(purpose: "identity", sensitive: true)
        do {
            let transport = try await session.open(message: L10n.text(.identity_nfc_hold))
            let worker = Task.detached { try operation(transport) }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: {
                worker.cancel()
                Task { @MainActor in session.finish(error: CancellationError()) }
            }
            await session.close()
            try Task.checkCancellation()
            return result
        } catch {
            await session.close(error: error)
            throw error
        }
    }
    #endif

    var canRegisterCEI: Bool {
        #if os(iOS)
        signingMethod == .nfc && nfcAvailable && documentNFCCertificate == nil &&
            canChangeCardCountry && !demoMode && !fixtureMode
        #else
        false
        #endif
    }

    func readRomanianImages(can: String, registration: Bool = false, forPhone: Bool = false) async throws -> RomanianCEIImages {
        guard registration ? (!forPhone && canRegisterCEI) : canReadRomanianImages(forPhone: forPhone), RomanianCEIProfile.acceptsCAN(can) else { throw RomanianCEIError.unavailable }
        readingCEIImages = true
        defer { readingCEIImages = false }
        #if os(iOS)
        if signingMethod == .nfc {
            guard hardwareGate.begin() else { throw RomanianCEIError.unavailable }
            defer { hardwareGate.end() }
            let expected = romanianCard?.der
            let session = NFCSigningSession(purpose: "identity", sensitive: true)
            do {
                let transport = try await session.open(message: L10n.text(.identity_nfc_hold))
                let worker = Task.detached {
                    try RomanianCEIImages.read(on: transport, access: .nfc, can: can, expectedCertificate: expected, forPhone: forPhone)
                }
                let images = try await withTaskCancellationHandler { try await worker.value } onCancel: {
                    worker.cancel()
                    Task { @MainActor in session.finish(error: CancellationError()) }
                }
                await session.close()
                try Task.checkCancellation()
                guard romanianCard?.der == expected else { throw RomanianCEIError.identityMismatch }
                // The number opened this card: keep it with the card, as after a signature.
                guard rememberCard(images.certificate) else { throw RomanianCEIError.unavailable }
                accessNumbers.save(can, for: images.certificate.der)
                if registration { documentNFCChoice = .selected(images.certificate) }
                return images
            } catch {
                await session.close(error: error)
                throw error
            }
        }
        #endif
        guard let card = selectedCard, let expected = card.certificate?.der else { throw RomanianCEIError.unavailable }
        let service = service
        let worker = Task.detached {
            try service.readRomanianImages(reader: card.reader, expectedCertificate: expected, can: can, forPhone: forPhone)
        }
        let images = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        try Task.checkCancellation()
        guard selectedCard == card else { throw RomanianCEIError.identityMismatch }
        return images
    }

    func addDemoInputs() {
        guard demoMode else { return }
        do { addFiles(try demoFiles.inputs()) }
        catch { lastError = Self.describe(error) }
    }

    func rejectDemoInput() {
        guard demoMode else { return }
        lastError = PresentedError(messageText: .localized(.demo_fixture_only),
                                   recoveryText: .localized(.demo_settings_description))
    }

    func addFiles(_ urls: [URL]) {
        guard !demoMode || demoFiles.acceptsInputs(urls) else { rejectDemoInput(); return }
        signItems += DocumentImportPolicy.newFiles(urls, excluding: signItems.map(\.url)).map(SignItem.init)
        normalizeFormats(for: cardCountry)
    }

    func remove(_ item: SignItem) {
        signItems.removeAll { $0.id == item.id }
    }

    /// Freeze the files and card before authorization. Dedicated signature and client PINs cover one file.
    /// Completed files leave the queue and card or credential failures stop the batch.
    func signAll(only itemID: UUID? = nil) async {
        if demoMode { await signDemoBatch(only: itemID); return }
        defer { typedAccessNumber = nil; unannouncedCardPIN = nil }
        await signBatch(only: itemID)
        #if os(iOS)
        // The card presented was a Romanian CEI nobody had announced. Its access number is asked for
        // with its PIN, once, and the same documents are signed: the person presents the card again.
        if romanianCardAwaitsAccessNumber {
            await signBatch(only: itemID)
            romanianCardAwaitsAccessNumber = false
        }
        #endif
    }

    private func signBatch(only itemID: UUID?) async {
        guard canSignDocuments, !batchRunner.isRunning else { return }
        normalizeFormats(for: cardCountry)
        let items = signItems.filter { itemID == nil || $0.id == itemID }
        guard !items.isEmpty else { return }
        for index in signItems.indices where items.contains(where: { $0.id == signItems[index].id }) {
            signItems[index].signingError = nil
            signItems[index].needsInternet = false
        }
        lastError = nil
        if itemID == nil { lastSigned = [] }
        signingCards = cards
        signing = true
        currentStep = .connecting
        defer {
            currentStep = nil
            signing = false
            if let snapshot = pendingReaderSnapshot { pendingReaderSnapshot = nil; apply(snapshot) }
            signingCards = nil
            recomputeStatus()
        }
        let context: BatchContext
        do {
            context = try prepareSigningContext(documentNames: items.map { $0.url.lastPathComponent })
        } catch is CancellationError {
            return
        } catch {
            lastError = Self.describe(error)
            return
        }
        currentStep = nil
        status = .busy(reader: context.reader, holder: context.certificate?.holder ?? L10n.text(.nfc_card_title))
        let credentialAuthority = pinSaveAuthority(for: context.certificate)
        var cardRegistrationAttempted = false
        var cardRegistrationSucceeded = false
        var pinSaveAttempted = false
        _ = await batchRunner.run(
            items: items, context: context,
            authorizeEachItem: context.certificate?.requiresPINPerSignature == true,
            authorize: { context, batch -> (pin: String, remember: Bool)? in
                // The PIN is asked for and stays on the phone; this Mac never sees it.
                if context.remote { return (pin: "", remember: false) }
                guard self.pinSaveAuthorityIsCurrent(credentialAuthority, for: context.certificate) else { return nil }
                // A Romanian CEI has its own signing PIN and, over NFC, an access number this
                // device keeps after the first signature.
                let romanian = context.certificate?.country == .romania || context.expectsRomanianCard
                let asksNumber = romanian && context.contactless &&
                    context.certificate.flatMap({ self.accessNumbers.number(for: $0.der) }) == nil
                let entry = await self.obtainPIN(certID: context.certificate?.sha1Hex,
                                     holder: context.certificate?.signingLabel ?? L10n.text(.nfc_pin_for_card),
                                     allowRemember: true, tokenPIN: context.certificate?.tokenPIN,
                                     documentNames: batch.map { $0.url.lastPathComponent },
                                     country: romanian ? .romania : .moldova, asksAccessNumber: asksNumber)
                if context.contactless, context.certificate == nil, !context.expectsRomanianCard, let pin = entry?.pin,
                   RomanianCEIProfile.PINRole.signing.accepts(pin) {
                    self.unannouncedCardPIN = pin
                } else {
                    self.unannouncedCardPIN = nil
                }
                return self.pinSaveAuthorityIsCurrent(credentialAuthority, for: context.certificate) ? entry : nil
            },
            sign: { item, context, entry in
                // The core checks this original certificate before every VERIFY, including after a card swap.
                try Task.checkCancellation()
                guard context.remote || self.pinSaveAuthorityIsCurrent(credentialAuthority, for: context.certificate)
                else { throw CancellationError() }
                let output = try await context.signer.sign(item, pin: entry.pin, reader: context.reader,
                                                           expectedCertificate: context.certificate) { [weak self] step in
                    Task { @MainActor in self?.currentStep = step }
                }
                #if os(macOS) && APP_STORE
                do { try await StoreExportFolder.exportCopy(of: output, original: item.url) }
                catch { self.exportErrors[output] = error.localizedDescription }
                #endif
                return output
            },
            didSign: { item, output, entry in
                if let kind = context.certificate?.tokenPIN, let card = self.selectedCard {
                    self.tokenPINAttempts[TokenPINScope(card, kind)] = nil
                }
                self.lastSigned.append(output)
                self.remove(item)
                self.log(ActivityItem(title: output.lastPathComponent,
                                      subtitle: L10n.text(.ui_signed_value, item.format.label), ok: true, fileURL: output, signedOutput: true))
                if !context.remote, let certificate = context.resolvedCertificate {
                    if !cardRegistrationAttempted {
                        cardRegistrationAttempted = true
                        // NFC binds a certificate before signing can fail or be cancelled.
                        // Only share a successfully registered choice with Browser.
                        cardRegistrationSucceeded = certificate.isUSBToken || self.rememberCard(certificate)
                        #if os(iOS)
                        if cardRegistrationSucceeded && context.contactless {
                            if self.hasHomeNFCChoice { self.documentNFCChoice = .selected(certificate) }
                            else { self.nfcChoice = .selected(certificate) }
                            // The number that opened this card is kept with it: the next signature asks for the PIN only.
                            if certificate.country == .romania, let number = self.typedAccessNumber {
                                self.accessNumbers.save(number, for: certificate.der)
                            }
                        }
                        #endif
                    }
                    guard cardRegistrationSucceeded else { return }
                    // Signature roles authorize each item separately; a later
                    // approval's explicit Save choice belongs to that item.
                    if entry.remember && (!pinSaveAttempted || certificate.requiresPINPerSignature) &&
                       self.pinSaveAuthorityIsCurrent(credentialAuthority, for: certificate) {
                        pinSaveAttempted = true
                        do {
                            try self.savePIN(entry.pin, for: certificate, authority: credentialAuthority, verified: true)
                        } catch { /* Signing succeeded; a PIN that could not be saved is requested next time. */ }
                    }
                    self.confirmSavedTokenPIN(certificate, authority: credentialAuthority)
                }
            },
            didFail: { item, error in
                if error is CancellationError { return }
                #if os(iOS)
                if context.contactless, let failure = error as? ContactlessEID.Failure {
                    switch failure {
                    case .accessNumberRequired:
                        // Not a failure of the document: the card is asked again, with its number.
                        if !context.expectsRomanianCard {
                            if let der = context.certificate?.der { self.accessNumbers.forget(der) }
                            self.romanianCardAwaitsAccessNumber = true
                            return
                        }
                    case .accessNumberRejected:
                        if let der = context.resolvedCertificate?.der { self.accessNumbers.forget(der) }
                    }
                }
                #endif
                // A PIN mistyped on the phone says nothing about a PIN saved on this Mac.
                if context.remote { self.lastError = Self.describe(error) }
                else {
                    self.handleCardError(error, certID: context.resolvedCertificate?.sha1Hex,
                                         tokenPIN: context.resolvedCertificate?.tokenPIN)
                }
                #if os(iOS)
                if context.contactless, case CardError.cardChanged = error {
                    self.lastError = PresentedError(messageText: .localized(.nfc_card_changed),
                                                    recoveryText: .localized(.ui_check_the_holder_and_sign_again))
                }
                #endif
                if let index = self.signItems.firstIndex(where: { $0.id == item.id }) {
                    self.signItems[index].signingError = self.lastError?.message
                    self.signItems[index].needsInternet = self.lastError?.needsInternet == true
                }
                self.log(ActivityItem(title: item.url.lastPathComponent, subtitle: self.lastError?.message ?? L10n.text(.ui_), ok: false))
                if !context.contactless, !context.remote, case CardError.cardChanged = error { self.rereadCards() }
            },
            shouldContinue: { error in
                // NFC and USB tokens require a fresh owner decision after any failure, including a lost reply.
                guard !context.contactless, context.certificate?.isUSBToken != true else { return false }
                if case CardError.signFailed = error { return true }
                return error is CocoaError || error is TrustServices.NetworkError
            }
        )
        // An NFC batch keeps one sheet for all its documents: release it however the batch ended.
        await context.signer.endBatch()
    }

    #if os(macOS)
    enum AgentSigningError: Error {
        case busy, noCard, cancelled
    }

    /// A separate foreground approval is mandatory even when a PIN is saved. The exact
    /// bytes and certificate are frozen before approval; no request can reuse this decision.
    func signAgentPDF(_ pdf: Data, name: String,
                      approve: (SigningService.CertificateSummary) async -> MacAgentDecision,
                      stillAuthorized: () -> Bool, trackPIN: ((() -> Void)?) -> Void,
                      willSign: () -> Void) async throws -> Data {
        var result: Data?
        try await signAgentDocuments([(name, pdf)], approve: approve, stillAuthorized: stillAuthorized,
                                     trackPIN: trackPIN, willSign: willSign) { _, data in result = data }
        guard let result else { throw AgentSigningError.cancelled }
        return result
    }

    /// Keep the approved bytes, signing route and certificate fixed until every output has
    /// been handed off. A failed signature, revoked grant or failed write ends the batch.
    func signAgentDocuments(_ documents: [(name: String, pdf: Data)],
                            approve: (SigningService.CertificateSummary) async -> MacAgentDecision,
                            stillAuthorized: () -> Bool, trackPIN: ((() -> Void)?) -> Void,
                            willSign: () -> Void,
                            signed: @MainActor (Int, Data) async throws -> Void) async throws {
        guard (1...10).contains(documents.count) else { throw AgentSigningError.cancelled }
        guard !demoMode, !signing, !readingIdentityDocument, !readingCEIImages, !phoneSigner.preview.busy,
              !batchRunner.isRunning, !obtainingPIN, consentRequest == nil, bridgeStampRequest == nil else {
            throw AgentSigningError.busy
        }
        let remote = usesPhone
        let card = remote ? nil : selectedCard
        guard let cert = remote ? phoneSigner.certificate : card?.certificate, remote || status.canSign else {
            throw AgentSigningError.noCard
        }
        guard !cert.isCryptoMateClient || cryptoMateClientEnabled else { throw AgentSigningError.noCard }
        let credentialAuthority = pinSaveAuthority(for: cert)
        signing = true
        if let card {
            signingCards = cards
            status = .busy(reader: card.reader, holder: cert.holder)
        }
        defer {
            signing = false
            signingCards = nil
            currentStep = nil
            if remote { phoneSigner.report(nil) }
            if let snapshot = pendingReaderSnapshot { pendingReaderSnapshot = nil; apply(snapshot) }
            recomputeStatus()
        }
        guard stillAuthorized(), let stamps = await approve(cert).stamps(for: documents.count),
              stillAuthorized(), pinSaveAuthorityIsCurrent(credentialAuthority, for: cert) else { throw AgentSigningError.cancelled }
        let names = documents.map { $0.name }
        guard let card else {
            // Never fall back to a local card if the phone disappeared during review.
            guard let session = phoneSigner.liveSession else { throw AgentSigningError.noCard }
            guard phoneSigner.certificate?.der == cert.der else { throw CardError.cardChanged }
            let batch = PhoneSignerBatch(documents: names)
            for (index, document) in documents.enumerated() {
                guard stillAuthorized() else { throw AgentSigningError.cancelled }
                let output = try await signAgentPDFWithPhone(document.pdf, stamp: stamps[index],
                                                              certificate: cert.der, session: session, batch: batch,
                                                              first: index == 0, stillAuthorized: stillAuthorized,
                                                              willSign: willSign)
                try await signed(index, output)
            }
            return
        }

        let service = service
        let digest = cert.der.sha256().hexString
        var batchPIN: String?
        for (index, document) in documents.enumerated() {
            guard stillAuthorized(), pinSaveAuthorityIsCurrent(credentialAuthority, for: cert) else { throw AgentSigningError.cancelled }
            if cert.isUSBToken, pendingReaderSnapshot?.containsInsertion(card) == false {
                throw AgentSigningError.noCard
            }
            let pin: String
            var optedIn = false
            if let batchPIN {
                pin = batchPIN
            } else {
                // Cancel only the current acquisition, including later signature PIN prompts.
                let acquisition = Task {
                    await self.obtainPIN(certID: cert.sha1Hex, holder: cert.signingLabel,
                                         allowRemember: true, tokenPIN: cert.tokenPIN,
                                         documentNames: cert.requiresPINPerSignature ? [document.name] : names, country: cert.country)
                }
                trackPIN { acquisition.cancel() }
                let entry = await acquisition.value
                trackPIN(nil)
                guard let entry, stillAuthorized(), pinSaveAuthorityIsCurrent(credentialAuthority, for: cert)
                else { throw AgentSigningError.cancelled }
                pin = entry.pin
                optedIn = entry.remember
                if !cert.requiresPINPerSignature { batchPIN = pin }
            }
            if index == 0 { willSign() }
            guard pinSaveAuthorityIsCurrent(credentialAuthority, for: cert) else { throw AgentSigningError.cancelled }
            let output: Data
            do {
                output = try await Task.detached {
                    try service.signPDF(document.pdf, pin: pin, reader: card.reader,
                                        expectedCertificateSHA1: cert.sha1Hex, expectedCertificate: cert, appearance: stamps[index],
                                        expectedCertificateSHA256: digest)
                }.value
            } catch {
                handleCardError(error, certID: cert.sha1Hex, tokenPIN: cert.tokenPIN)
                throw error
            }
            if let kind = cert.tokenPIN { tokenPINAttempts[TokenPINScope(card, kind)] = nil }
            if index == 0 { rememberCard(cert) }
            try await signed(index, output)
            if optedIn && !Task.isCancelled && stillAuthorized() && cards.contains(card) {
                try? savePIN(pin, for: cert, authority: credentialAuthority, newOnly: true, verified: true)
            }
        }
    }

    /// Only the phone collects the PIN. The first digest starts one approval listing
    /// every filename. Later digests use the same session, batch ID and ordered list.
    private func signAgentPDFWithPhone(_ pdf: Data, stamp: PDFStampPlacement?, certificate: Data,
                                       session: PhoneSignerComputerSession, batch: PhoneSignerBatch,
                                       first: Bool, stillAuthorized: () -> Bool, willSign: () -> Void) async throws -> Data {
        let watch = PhoneAgentRequestWatch()
        let phone = phoneSigner, service = service
        let operation = Task.detached { () throws -> Data in
            defer { watch.finish() }
            return try service.signPDF(pdf, certificateDER: certificate, appearance: stamp) { digestInfo in
                let signature = try session.signature(for: digestInfo, certificateDER: certificate, batch: batch) { stage in
                    watch.reached(stage)
                    Task { @MainActor in phone.report(stage) }
                }
                watch.approved()
                return signature
            }
        }
        if first {
            while !watch.isFinished && !watch.isApproved {
                if !stillAuthorized() { session.cancelPending() }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if watch.isApproved { willSign() }
        }
        do {
            return try await operation.value
        } catch {
            if case .cancelled? = PhoneSignerAgentFailure(error) { throw AgentSigningError.cancelled }
            throw error
        }
    }
    #endif

    private func signDemoBatch(only itemID: UUID? = nil) async {
        guard canSignDocuments else { return }
        signing = true
        lastError = nil
        if itemID == nil { lastSigned = [] }
        let batch = signItems.filter { itemID == nil || $0.id == itemID }
        let signer = documentSigner
        defer { signing = false; currentStep = nil; recomputeStatus() }
        _ = await batchRunner.run(
            items: batch, context: (), authorize: { _, _ in Optional(()) },
            sign: { item, _, _ in
                try await signer.sign(item, pin: "", reader: "", expectedCertificate: nil) { [weak self] step in
                    Task { @MainActor in self?.currentStep = step }
                }
            },
            didSign: { item, output, _ in
                self.lastSigned.append(output)
                self.remove(item)
                self.log(ActivityItem(title: output.lastPathComponent, subtitle: L10n.text(.demo_simulation_complete), ok: true, fileURL: output, signedOutput: true))
            },
            didFail: { item, error in
                if let index = self.signItems.firstIndex(where: { $0.id == item.id }) {
                    self.signItems[index].signingError = Self.describe(error).message
                    self.signItems[index].needsInternet = Self.describe(error).needsInternet
                }
                self.lastError = Self.describe(error)
                self.log(ActivityItem(title: item.url.lastPathComponent, subtitle: Self.describe(error).message, ok: false))
            },
            shouldContinue: { error in
                if case CardError.signFailed = error { return true }
                return error is CocoaError || error is TrustServices.NetworkError
            }
        )
    }

    private struct BatchContext {
        let reader: String
        let certificate: SigningService.CertificateSummary?
        let signer: any DocumentSigning
        var contactless = false
        /// The card is with a paired phone, which also owns approval and the PIN.
        var remote = false
        /// Nothing is known of the card yet except that it is a Romanian CEI (it said so when presented).
        var expectsRomanianCard = false
        var scannedCertificate: @Sendable () -> SigningService.CertificateSummary? = { nil }
        var resolvedCertificate: SigningService.CertificateSummary? { scannedCertificate() ?? certificate }
    }

    private func prepareSigningContext(documentNames: [String]) throws -> BatchContext {
        #if os(macOS)
        if usesPhone {
            guard let session = phoneSigner.liveSession, let certificate = phoneSigner.certificate else {
                throw PhoneSignerFailure(.connectionLost)
            }
            let phone = phoneSigner
            let signer = PhoneDocumentSigner(service: service, session: session, certificate: certificate.der,
                                             batch: PhoneSignerBatch(documents: documentNames)) { stage in
                Task { @MainActor in phone.report(stage) }
            }
            return BatchContext(reader: session.phoneName, certificate: certificate, signer: signer, remote: true)
        }
        #endif
        #if os(iOS)
        if signingMethod == .nfc {
            guard nfcAvailable else { throw NFCSigningError.unavailable }
            let identity = NFCSigningIdentity(expectedCertificate: documentNFCCertificate?.der)
            // After a card said it is Romanian, the next presentation opens it with the number just typed.
            let awaited = romanianCardAwaitsAccessNumber
            let romanian = documentNFCCertificate?.country == .romania || awaited
            let signer = NFCDocumentSigner(hardwareGate: hardwareGate, identity: identity,
                                           batch: NFCBatch(documents: documentNames.count),
                                           expecting: romanian ? .romania : nil) { [weak self] in
                await MainActor.run {
                    self?.typedAccessNumber ?? identity.certificateDER.flatMap { self?.accessNumbers.number(for: $0) }
                }
            }
            return BatchContext(reader: "Core NFC", certificate: documentNFCCertificate, signer: signer,
                                contactless: true, expectsRomanianCard: awaited, scannedCertificate: {
                identity.certificateDER.map { SigningService.CertificateSummary(eid: $0) }
            })
        }
        #endif
        guard let card = selectedCard, let cert = card.certificate else { throw CardError.cardNotResponding }
        guard !cert.isCryptoMateClient || cryptoMateClientEnabled else { throw UnsupportedTokenError(family: .cryptoMate64) }
        return BatchContext(reader: card.reader, certificate: cert, signer: documentSigner)
    }

    private func handleCardError(_ error: Error, certID: String?, tokenPIN: USBTokenPIN?, tokenSlot: CardSlot? = nil) {
        if let tokenPIN {
            if let slot = tokenSlot ?? selectedCard, slot.isToken {
                let scope = TokenPINScope(slot, tokenPIN)
                switch error {
                case CardError.wrongPIN(let remaining): tokenPINAttempts[scope] = remaining
                case CardError.pinBlocked: tokenPINAttempts[scope] = 0
                default: break
                }
                // A failed or uncertain login is never offered again from Keychain. Only this
                // exact certificate/family/PIN role is affected; no card operation is retried.
                if Self.invalidatesSavedTokenPIN(error), let certificate = slot.tokenCertificates.first(where: {
                    $0.sha1Hex == certID && $0.tokenPIN == tokenPIN
                }) ?? slot.certificate, certificate.sha1Hex == certID, certificate.tokenPIN == tokenPIN,
                   let account = certificate.pinAccount() {
                    forgetPIN(certID: account)
                }
            }
            if case CardError.pinBlocked = error {
                lastError = PresentedError(messageText: .localized(.ui_pin_blocked), recoveryText: .localized(.ui_))
            } else { lastError = Self.describe(error) }
            return
        }
        if case CardError.wrongPIN(let remaining) = error {
            lastPINCertificateID = certID
            lastAttemptsLeft = remaining
            if let certID { forgetPIN(certID: certID) }
        }
        if case CardError.pinBlocked = error {
            if let certID { forgetPIN(certID: certID) }
        }
        lastError = Self.describe(error)
    }

    private static func invalidatesProviderPIN(_ error: Error) -> Bool {
        switch error {
        #if os(macOS)
        case IDPrimeMPassError.authenticationFailed: return true
        #endif
        case IDPrimeMPassError.outcomeUnknown, IDPrimeMPassError.invalidSignature: return true
        default: return false
        }
    }

    static func invalidatesSavedTokenPIN(_ error: Error) -> Bool {
        switch error {
        case CardError.wrongPIN, CardError.pinBlocked: return true
        case CardError.signFailed(let message):
            return ["ePass2003", "SafeNet", "CryptoMate64"].contains {
                message.hasPrefix($0 + " PIN outcome unknown") || message.hasPrefix($0 + " PIN rejected")
            }
        default: return false
        }
    }

    // MARK: - PIN

    private func obtainPIN(certID: String?, holder: String, allowRemember: Bool, tokenPIN: USBTokenPIN?,
                           documentNames: [String] = [], origin: String? = nil,
                           usesIDPrimeMPassProvider: Bool = false, country: CardCountry = .moldova,
                           asksAccessNumber: Bool = false) async -> (pin: String, remember: Bool)? {
        #if os(macOS)
        guard !readingIdentityDocument, tokenPIN != .safeNetClient || safeNetClientEnabled else { return nil }
        guard !usesIDPrimeMPassProvider || (safeNetMPassEnabled && nativeTokensEnabled && service.safeNetMPassEnabled && tokenPIN == .safeNetUser)
        else { return nil }
        #if !APP_STORE
        guard tokenPIN != .cryptoMateClient || cryptoMateClientEnabled else { return nil }
        #endif
        #else
        guard !usesIDPrimeMPassProvider else { return nil }
        guard !computerSigner.sharingPreview else { return nil }
        #endif
        let promptIdentity: PINPromptIdentity?
        let attemptsLeft: Int?
        let credentialID: String?
        if let tokenPIN {
            guard !tokenPIN.isNative || nativeTokensEnabled else { return nil }
            guard let slot = browserTokenSlot ?? selectedCard, slot.isToken,
                  pendingReaderSnapshot?.containsInsertion(slot) != false else { return nil }
            let identities = browserTokenSlot == nil ? [slot.certificate].compactMap { $0 } : slot.tokenCertificates
            let matches = identities.filter { $0.sha1Hex == certID && $0.tokenPIN == tokenPIN }
            guard matches.count == 1, let certificate = matches.first else { return nil }
            promptIdentity = certificate.pinPromptIdentity
            credentialID = certificate.pinAccount(mpass: usesIDPrimeMPassProvider)
            attemptsLeft = usesIDPrimeMPassProvider ? nil : tokenPINAttempts[TokenPINScope(slot, tokenPIN)]
        } else {
            promptIdentity = nil
            credentialID = certID
            if lastPINCertificateID != certID { lastAttemptsLeft = nil }
            lastPINCertificateID = certID
            attemptsLeft = lastAttemptsLeft
        }
        let authority = pinPersistence.capture(account: credentialID)
        // A failed deletion must never offer a PIN rejected by the card on a later signing request.
        if !demoMode, let credentialID, AppPreferencesStore.defaults.bool(forKey: "pendingPINDeletion." + credentialID) {
            let entry = await pinCoordinator.obtain(certID: nil, holder: holder, allowRemember: false,
                                              tokenPIN: tokenPIN, documentNames: documentNames, origin: origin,
                                              usesIDPrimeMPassProvider: usesIDPrimeMPassProvider,
                                              identity: promptIdentity, vault: vault, attemptsLeft: attemptsLeft,
                                              country: country, asksAccessNumber: asksAccessNumber,
                                              present: { [weak self] in self?.presentAuthUI?() })
            return pinPersistence.permits(authority, account: credentialID) ? entry : nil
        }
        let entry = await pinCoordinator.obtain(certID: credentialID, holder: holder, allowRemember: allowRemember,
                                           tokenPIN: tokenPIN, documentNames: documentNames, origin: origin,
                                           usesIDPrimeMPassProvider: usesIDPrimeMPassProvider,
                                           identity: promptIdentity, vault: vault, attemptsLeft: attemptsLeft,
                                           country: country, asksAccessNumber: asksAccessNumber,
                                           present: { [weak self] in self?.presentAuthUI?() })
        return pinPersistence.permits(authority, account: credentialID) ? entry : nil
    }

    /// What the sheet starts with when it appears a second time only to ask a CEI's access number.
    func carriedSigningPIN(for prompt: PinRequest) -> String? {
        prompt.asksAccessNumber && prompt.country == .romania ? unannouncedCardPIN : nil
    }

    func submitPIN(_ pin: String, remember: Bool, accessNumber: String? = nil, for prompt: PinRequest) {
        if prompt.asksAccessNumber {
            guard let accessNumber, RomanianCEIProfile.acceptsCAN(accessNumber) else { return }
            typedAccessNumber = accessNumber
        }
        pinCoordinator.submitPIN(pin, remember: remember, for: prompt)
    }
    func cancelPIN(for prompt: PinRequest? = nil) { pinCoordinator.cancelPIN(for: prompt) }

    // MARK: - PIN change (a card in a reader of this device)

    /// The step of a running PIN change, for its sheet.
    private(set) var pinChangeStep: PINChangeStep?

    /// A saved NFC identity or a phone may have the same certificate as a card in a reader.
    /// Require the local reader to be selected and ready, even if a previous card is still displayed.
    var pinChangeCard: CardSlot? {
        guard cardCountry == .moldova else { return nil }
        guard let card = readyReaderCard, card.certificate?.isUSBToken == false else { return nil }
        return card
    }

    private var readyReaderCard: CardSlot? {
        #if os(iOS)
        guard signingMethod == .reader else { return nil }
        #endif
        guard !cardIsOnPhone, case .ready(let reader, _, _) = status, !reader.isEmpty, readers.contains(reader),
              let card = selectedCard, card.reader == reader, cards.contains(card), card.problemText == nil,
              let certificate = card.certificate, demoMode || !certificate.der.isEmpty else { return nil }
        return card
    }

    func canChangeCardPIN(for card: CardSlot) -> Bool { pinChangeCard == card && readyForPINChange }

    private var readyForPINChange: Bool {
        canChangeSigningMethod && readingCount == 0 &&
            pinRequest == nil && !batchRunner.isRunning && !stampDecision.isPending
    }

    // MARK: PIN change of a USB token

    private(set) var tokenPINChangeStep: TokenPINChangeStep?
    @ObservationIgnored private var tokenPINChangeRun: TokenPINChangeRun?
    /// Set only by a change the token confirmed; the one new PIN that may be saved from the result.
    @ObservationIgnored private var confirmedTokenPINChange: PINSaveAuthority?
    @ObservationIgnored lazy var tokenPINChanger: any TokenPINChanging = CoreTokenPINChanger(service: service)
    private var activeTokenPINChanger: any TokenPINChanging {
        guard demoMode else { return tokenPINChanger }
        #if DEBUG
        if let result = ProcessInfo.processInfo.environment["MSIGN_DEMO_TOKEN_PIN"].flatMap(TokenPINChangeResultKind.init) {
            return DemoTokenPINChanger(result: result)
        }
        #endif
        return DemoTokenPINChanger()
    }

    func changesPIN(_ certificate: SigningService.CertificateSummary) -> Bool {
        guard nativeTokensEnabled, let kind = certificate.tokenPIN, kind == .ePass2003 || kind == .safeNetUser else { return false }
        return activeTokenPINChanger.isAvailable(kind)
    }

    /// The selected token in a local reader, when its user PIN can be changed here.
    var tokenPINChangeCard: CardSlot? {
        guard let card = readyReaderCard, let certificate = card.certificate, changesPIN(certificate) else { return nil }
        return card
    }

    func canChangeTokenPIN(for card: CardSlot) -> Bool { tokenPINChangeCard == card && readyForPINChange }

    func canOpenTokenPINChange(_ row: SavedTokenRow) -> Bool {
        row.connected && (row.family == .ePass2003 || row.family == .idPrime) && changesPIN(row.certificate) && readyForPINChange
    }

    /// A row can name a connected token that is not the selected one. Select exactly it, then bind the sheet to it.
    func openTokenPINChange(_ row: SavedTokenRow) -> CardSlot? {
        guard canOpenTokenPINChange(row), let slot = row.slot, cards.contains(slot) else { return nil }
        #if os(iOS)
        if signingMethod != .reader { selectSigningMethod(.reader) }
        #else
        if cardIsOnPhone { selectSigningSource(.reader) }
        #endif
        if slot.certificate != row.certificate {
            guard let live = slot.tokenCertificates.first(where: { $0.der == row.certificate.der }),
                  selectTokenCertificate(live, in: slot) else { return nil }
        } else {
            selectCard(slot.reader)
            recomputeStatus()
        }
        guard let card = tokenPINChangeCard, card.reader == slot.reader, card.generation == slot.generation,
              canChangeTokenPIN(for: card) else { return nil }
        return card
    }

    func tokenMenu(for card: CardSlot) -> TokenMenuContent {
        guard let certificate = card.certificate, let kind = certificate.tokenPIN, kind.isNative else {
            return TokenMenuContent(items: [.changePIN(enabled: false, reason: nil), .newPINWithPUK])
        }
        var items: [TokenMenuContent.Item] = [
            .changePIN(enabled: canChangeTokenPIN(for: card), reason: kind == .safeNetSignature ? .token_signature_pin_fixed
                       : changesPIN(certificate) ? nil : .token_change_unsupported),
            .newPINWithPUK
        ]
        if let account = certificate.pinAccount() {
            if hasStoredPIN(certID: account) {
                items += [.changeSavedPIN(enabled: canReplaceSavedPIN(for: certificate)), .deleteSavedPIN(account: account)]
            }
            else {
                #if os(iOS)
                items.append(.savePIN(enabled: canSaveMobilePIN(for: certificate)))
                #else
                items.append(.savePIN(enabled: canSaveSigningPIN(for: card)))
                #endif
            }
        }
        if TokenPINHelpContext(certificate: certificate) != nil { items.append(.help) }
        return TokenMenuContent(items: items)
    }

    /// Public status, read without a PIN. nil when the token does not answer; the core reads it again before a change.
    func readTokenPINAttempts(for card: CardSlot) async -> TokenPINAttempts? {
        guard canChangeTokenPIN(for: card), let certificate = card.certificate, let kind = certificate.tokenPIN else { return nil }
        let changer = activeTokenPINChanger
        return await Task.detached { (try? changer.attempts(kind, reader: card.reader, certificate: certificate.der)) ?? nil }.value
    }

    func tokenPINInputIssue(_ kind: USBTokenPIN, current: String, new: String, repeated: String) -> TokenPINInputIssue? {
        switch kind {
        case .ePass2003: return service.validateEPassPINChange(current: current, new: new, confirmation: repeated)
        case .safeNetUser: return service.validateSafeNetPINChange(current: current, new: new, confirmation: repeated)
        default: return .invalidPolicy
        }
    }

    /// Every account on this device that holds the PIN about to change.
    private func savedAccounts(sharingPINOf certificate: SigningService.CertificateSummary, on card: CardSlot) -> Set<String> {
        guard let kind = certificate.tokenPIN else { return [] }
        var accounts = Set<String>()
        for item in card.tokenCertificates + [certificate] where item.tokenPIN == kind {
            if let account = item.pinAccount() { accounts.insert(account) }
            #if os(macOS)
            // The installed client asks for the same physical user PIN.
            if kind == .safeNetUser {
                if let account = item.pinAccount(mpass: true) { accounts.insert(account) }
                accounts.insert(SavedTokenIdentityStore.Entry(certificateDER: item.der, family: .safeNetClient, signaturePIN: false).id)
            }
            #endif
        }
        return accounts
    }

    /// True until the token is about to receive the PIN.
    var canCancelTokenPINChange: Bool {
        tokenPINChangeStep == .checkingCard || tokenPINChangeStep == .readingStatus
    }

    /// Accepted only before the PIN is sent; the running change then ends at its next step with nothing sent.
    @discardableResult func cancelTokenPINChange() -> Bool {
        guard let run = tokenPINChangeRun, !run.sending, run.stop == nil else { return false }
        run.cancelled = true
        return true
    }

    /// The core's last question before it sends a PIN. Saved copies are deleted here and not earlier, so a change
    /// that stops while the token is checked keeps them; a copy that cannot be deleted stops the change.
    private func advanceTokenPINChange(_ step: TokenPINChangeStep, run: TokenPINChangeRun, card: CardSlot,
                                       certificate: SigningService.CertificateSummary, authority: PINSaveAuthority,
                                       authorityChanged: ((PINSaveAuthority) -> Void)?) throws {
        if !run.sending {
            if run.cancelled { run.stop = .cancelled }
            // Deleting the PINs or withdrawing support elsewhere ends this form's permission too.
            else if !nativeTokensEnabled || !pinSaveAuthorityIsCurrent(authority, for: certificate) { run.stop = .unavailable }
            guard run.stop == nil else { throw TokenPINChangeRun.Stopped() }
        }
        if step == .changing, !run.sending {
            var deleted = true
            for account in savedAccounts(sharingPINOf: certificate, on: card) where vault.hasPIN(certID: account) {
                if forgetPIN(certID: account) { run.removedSavedPIN = true } else { deleted = false }
            }
            // Also ends anything still waiting to use or save the previous PIN of this account.
            if let account = certificate.pinAccount() { revokePINAuthority(certID: account) }
            let next = pinSaveAuthority(for: certificate)
            run.authority = next
            authorityChanged?(next)
            guard deleted else {
                run.stop = .notSent(.token_change_removal_failed)
                throw TokenPINChangeRun.Stopped()
            }
            run.sending = true
        }
        tokenPINChangeStep = step
    }

    /// Changes the user PIN of exactly this insertion and certificate, once. The new PIN is never saved here.
    func changeTokenPIN(for card: CardSlot, current: String, new: String, repeated: String, authority: PINSaveAuthority,
                        onPINStorageAuthorityChanged: ((PINSaveAuthority) -> Void)? = nil) async -> TokenPINChangeReport {
        guard canChangeTokenPIN(for: card), let certificate = card.certificate, let kind = certificate.tokenPIN,
              pinSaveAuthorityIsCurrent(authority, for: certificate) else { return .init(.unavailable) }
        guard tokenPINInputIssue(kind, current: current, new: new, repeated: repeated) == nil else {
            return .init(.notSent(.token_change_check_fields))
        }
        confirmedTokenPINChange = nil
        signing = true
        signingCards = cards
        tokenPINChangeStep = .checkingCard
        status = .busy(reader: card.reader, holder: certificate.holder)
        defer {
            signing = false
            signingCards = nil
            tokenPINChangeStep = nil
            if let snapshot = pendingReaderSnapshot { pendingReaderSnapshot = nil; apply(snapshot) }
            recomputeStatus()
        }
        let run = TokenPINChangeRun()
        tokenPINChangeRun = run
        defer { tokenPINChangeRun = nil }

        let changer = activeTokenPINChanger
        let scope = TokenPINScope(card, kind)
        do {
            let outcome = try await Task.detached { [self] in
                try changer.change(kind, current: current, new: new, reader: card.reader, certificate: certificate.der,
                                   insertion: "\(card.reader)#\(card.generation)") { step in
                    // The core waits for the answer. The main actor is suspended in this function, never blocked on
                    // the worker or its card lock, so the synchronous hop cannot deadlock.
                    try DispatchQueue.main.sync {
                        try MainActor.assumeIsolated {
                            try self.advanceTokenPINChange(step, run: run, card: card, certificate: certificate,
                                                           authority: authority, authorityChanged: onPINStorageAuthorityChanged)
                        }
                    }
                }
            }.value
            for account in outcome.affectedAccounts where vault.hasPIN(certID: account) { forgetPIN(certID: account) }
            let report = TokenPINChangeReport(outcome.result, removedSavedPIN: run.removedSavedPIN)
            switch report.end {
            case .changed:
                tokenPINAttempts[scope] = nil
                confirmedTokenPINChange = run.authority
            case .wrongCurrent(let left): tokenPINAttempts[scope] = left
            case .blocked: tokenPINAttempts[scope] = 0
            default: break
            }
            return report
        } catch {
            let removed = run.removedSavedPIN
            // The callback stopped it: the core sent nothing.
            if let stop = run.stop { return .init(stop, removedSavedPIN: removed) }
            // Once the callback let the change go on, an error no longer proves that nothing was sent.
            if run.sending { return .init(.unknown, removedSavedPIN: removed) }
            if let stop = error as? TokenPINChangeStop { return .init(stop, removedSavedPIN: removed) }
            return .init(.notSent(.token_change_status_unreadable), removedSavedPIN: removed)
        }
    }

    /// A separate choice on the result of a confirmed change. The PIN goes through the usual protected storage.
    func saveChangedTokenPIN(_ pin: String, for card: CardSlot, authority: PINSaveAuthority) -> Bool {
        guard let confirmed = confirmedTokenPINChange, confirmed == authority, canChangeSigningMethod,
              let certificate = card.certificate, certificate.acceptsSigningPIN(pin),
              pinSaveAuthorityIsCurrent(authority, for: certificate), let account = certificate.pinAccount(),
              !hasStoredPIN(certID: account) else { return false }
        if demoMode {
            guard (try? demoVault.save(pin, certID: account)) != nil else { return false }
            vaultRevision += 1
        } else {
            guard (try? savePIN(pin, for: certificate, authority: authority, newOnly: true, verified: true)) != nil else { return false }
        }
        confirmedTokenPINChange = nil
        return true
    }

    /// Changes the PIN of the selected card. Nothing is retried. A PIN saved for this card follows the PIN that
    /// signs (`PINChangeError.savedPINAction`).
    func changeCardPIN(for card: CardSlot, current: String, new: String, authority: PINSaveAuthority,
                       onPINStorageAuthorityChanged: ((PINSaveAuthority) -> Void)? = nil) async -> PINChangeOutcome {
        guard canChangeCardPIN(for: card), let certificate = card.certificate,
              pinSaveAuthorityIsCurrent(authority, for: certificate) else { return .unavailable }
        do { try CardPINRules.validateChange(current: current, new: new) }
        catch let error as PINChangeError { return .stopped(error, saved: .keep) }
        catch { return .failed(Self.describe(error)) }
        let certID = certificate.sha1Hex
        signing = true
        signingCards = cards
        pinChangeStep = .checkingCard
        status = .busy(reader: card.reader, holder: certificate.holder)
        defer {
            signing = false
            signingCards = nil
            pinChangeStep = nil
            if let snapshot = pendingReaderSnapshot { pendingReaderSnapshot = nil; apply(snapshot) }
            recomputeStatus()
        }
        if demoMode {
            // Fictional cards: the steps are shown and nothing is sent anywhere.
            for step in [PINChangeStep.checkingCurrentPIN, .changing(.signature), .changing(.encryption), .changing(.main)] {
                try? await Task.sleep(for: .milliseconds(350))
                pinChangeStep = step
            }
            return .changed(CardPINStatus(triesLeft: 10, maxTries: 10), saved: updateSavedPINAfterChange(
                .replace, new: new, certificate: certificate, authority: authority,
                onAuthorityChanged: onPINStorageAuthorityChanged))
        }
        let service = service
        do {
            let counters = try await Task.detached {
                try service.changePIN(current: current, new: new, reader: card.reader,
                                      expectedCertificateDER: certificate.der) { [weak self] step in
                    Task { @MainActor in self?.pinChangeStep = step }
                }
            }.value
            if lastPINCertificateID == certID { lastAttemptsLeft = nil }
            return .changed(counters, saved: updateSavedPINAfterChange(
                .replace, new: new, certificate: certificate, authority: authority,
                onAuthorityChanged: onPINStorageAuthorityChanged))
        } catch let error as PINChangeError {
            if case .wrongPIN(let remaining) = error {
                lastPINCertificateID = certID
                lastAttemptsLeft = remaining
            }
            return .stopped(error, saved: updateSavedPINAfterChange(
                error.savedPINAction, new: new, certificate: certificate, authority: authority,
                onAuthorityChanged: onPINStorageAuthorityChanged))
        } catch {
            // No card, another card, a lost reader: nothing was changed.
            return .failed(Self.describe(error))
        }
    }

    /// Only a card that already has a saved PIN gets the new one saved; a PIN that cannot be replaced is deleted.
    func updateSavedPINAfterChange(_ action: SavedPINAction, new: String,
                                  certificate: SigningService.CertificateSummary, authority: PINSaveAuthority,
                                  onAuthorityChanged: ((PINSaveAuthority) -> Void)? = nil) -> PINChangeOutcome.Storage {
        // A delayed result belongs to the authority captured when its form opened,
        // never to a credential saved after Forget/Delete all.
        guard action != .keep, !certificate.isUSBToken,
              pinSaveAuthorityIsCurrent(authority, for: certificate) else { return .keep }
        let certID = certificate.sha1Hex
        let saved = vault.hasPIN(certID: certID)
        // End any batch using the previous PIN, even if the PIN was only in memory.
        // The Mac Keychain inserts new records only, so remove the previous one first.
        let deleted = forgetPIN(certID: certID)
        // Only this current operation may advance its own form authority after
        // invalidating the old PIN. Do it synchronously, before another request.
        defer { onAuthorityChanged?(pinSaveAuthority(for: certificate)) }
        guard deleted else { return .deleteFailed }
        guard saved else { return .keep }
        guard action == .replace, (try? vault.save(new, certID: certID)) != nil else { return .delete }
        vaultRevision += 1
        return .replace
    }

    /// Remove all references to this identity while preserving the physical reader's current card.
    @discardableResult func forgetCard(certID: String) -> Bool {
        guard canChangeSigningMethod else {
            revokePINAuthority(certID: certID)
            return false
        }
        #if os(macOS)
        if certID == certificate?.sha1Hex, identityResult?.fromSavedPreview != true { clearIdentityDocument() }
        guard demoMode || forgetIdentityPreview(certID: certID) else {
            return false
        }
        guard demoMode || phoneSigner.forgetCard(certID: certID) else { return false }
        #else
        if !demoMode && !identityOffline {
            let copies = MobileIdentityVault()
            guard let index = try? copies.checkedCardIndex() else { return false }
            let certificates = knownSigningCertificates.map(\.der) + cards.filter { !$0.isToken }.compactMap { $0.certificate?.der }
            let records = CardRecord.aggregate(certificates: certificates, pins: [], access: [], previews: [],
                                               documents: index)
            defer { mobileCopiesChanged() }
            if let record = records.first(where: { $0.id == certID }) {
                for account in record.documentAccounts {
                    guard copies.delete(account: account) else { return false }
                }
                if MobileIdentityVault.validAccount(certID) { return true }
            } else if MobileIdentityVault.validAccount(certID) { return false }
        }
        #endif
        if !demoMode {
            // Remove protected parts before the registration. A leftover copy would register it on launch.
            let certificates = Set(ceiCopies.values.filter { SavedCardIdentityStore.account(for: $0) == certID })
            for der in certificates {
                for part in RomanianCEIImages.Part.allCases where hasRomanianCopy(part, der) {
                    do { try deleteRomanianCopy(part, der: der) }
                    catch { return false }
                }
            }
            if romanianImages?.certificate.sha1Hex == certID { lockRomanianImages() }
            if let card = knownCertificates[certID], card.country == .romania,
               !accessNumbers.forget(card.der) { return false }
        }
        guard forgetPIN(certID: certID) else { return false }
        if !demoMode, !savedCardIdentities.remove(account: certID) { return false }
        if lastPINCertificateID == certID { lastPINCertificateID = nil; lastAttemptsLeft = nil }
        lastRemoval[certID] = .now
        #if os(iOS)
        let wasSelected = nfcCertificate?.sha1Hex == certID
        let wasDefault = defaultNFCAccount == certID
        #endif
        if homeReaderChoice?.sha1Hex == certID { homeReaderChoice = nil }
        #if os(iOS)
        if documentNFCCertificate?.sha1Hex == certID { documentNFCChoice = .automatic }
        #endif
        knownCertificates.removeValue(forKey: certID)
        #if os(macOS)
        if demoMode { demoIdentity.remove(certID) }
        #endif
        #if os(iOS)
        if wasDefault || defaultNFCAccount == nil {
            defaultNFCAccount = nil
            restoreNFCDefault()
            preferMatchingReader()
        }
        nfcChoice.forgotCard(selected: wasSelected, hasRemainingCards: !knownCertificates.isEmpty, wasDefault: wasDefault)
        if wasSelected { lastError = nil }
        #endif
        return true
    }

    @discardableResult func deleteSavedPIN(certID: String) -> Bool {
        guard certID.hasPrefix("token-v1:") || canChangeSigningMethod else {
            revokePINAuthority(certID: certID)
            return false
        }
        return forgetPIN(certID: certID)
    }

    /// Revoke pending prompts as well as stored items. A new credential may not appear in
    /// the list captured when the confirmation opened, so every pending grant loses its epoch.
    @discardableResult func deleteAllSavedPINs(certIDs: [String]) -> Bool {
        #if os(macOS)
        revokeSafeNetMPassApproval()
        #endif
        browserPINSave = nil
        approvedBrowserToken = nil
        pinPersistence.revokeAll()
        pinCoordinator.revoke()
        authorization.revokePINApproval()
        #if os(iOS)
        computerBatch = nil
        computerDecision.resolve(false)
        #endif
        vaultRevision += 1
        var success = true
        for account in Set(certIDs + savedPINAccounts) where !forgetPIN(certID: account) { success = false }
        return success
    }

    private func revokePINAuthority(certID: String) {
        #if os(macOS)
        revokeSafeNetMPassAccountApproval(certID)
        #endif
        if browserPINSave?.authority.account == certID { browserPINSave = nil }
        pinPersistence.revoke(account: certID)
        pinCoordinator.revoke(certID: certID)
        authorization.resetTrust()
        authorization.revokePINApproval(account: certID)
        vaultRevision += 1
    }

    @discardableResult private func forgetPIN(certID: String) -> Bool {
        revokePINAuthority(certID: certID)
        let token = savedTokenEntries.first { $0.id == certID }?.certificate
        server?.forgetCard(certificateSHA1: token?.sha1Hex ?? certID)
        #if os(iOS)
        if computerBatch?.key.hasSuffix("|" + certID) == true { computerBatch = nil }
        #endif
        let deleted = vault.delete(certID: certID)
        if deleted && !demoMode && certID.hasPrefix("token-v1:") { _ = savedTokenIdentities.remove(account: certID) }
        vaultRevision += 1
        if !demoMode {
            let key = "pendingPINDeletion." + certID
            if deleted { AppPreferencesStore.defaults.removeObject(forKey: key) }
            else { AppPreferencesStore.defaults.set(true, forKey: key) }
        }
        return deleted
    }

    var hasStoredPIN: Bool {
        signingCertificate.flatMap { $0.pinAccount() }.map { hasStoredPIN(certID: $0) } ?? false
    }

    func hasStoredPIN(certID: String) -> Bool {
        _ = vaultRevision
        if !demoMode, AppPreferencesStore.defaults.bool(forKey: "pendingPINDeletion." + certID) { return false }
        return vault.hasPIN(certID: certID)
    }

    /// Whether this device can write a saved PIN now. Nothing reaches the card or the token, so it may be disconnected.
    func canWriteSavedPIN(for certificate: SigningService.CertificateSummary) -> Bool {
        guard certificate.savedPINCredentialID != nil, canChangeSigningMethod, !batchRunner.isRunning,
              pinRequest == nil, !stampDecision.isPending else { return false }
        #if os(iOS)
        guard demoMode || !identityOffline else { return false }
        #endif
        return demoMode || !fixtureMode
    }

    /// Replace the PIN kept on this device. The PIN in the card or token stays as it is.
    func canReplaceSavedPIN(for certificate: SigningService.CertificateSummary) -> Bool {
        guard let account = certificate.savedPINCredentialID else { return false }
        return canWriteSavedPIN(for: certificate) && hasStoredPIN(certID: account)
    }

    /// The new value has not been checked by the card or token, so an earlier "verified" mark is dropped.
    func replaceSavedPIN(_ pin: String, for certificate: SigningService.CertificateSummary, authority: PINSaveAuthority) throws {
        guard canWriteSavedPIN(for: certificate), certificate.acceptsSigningPIN(pin),
              pinSaveAuthorityIsCurrent(authority, for: certificate), let account = certificate.pinAccount()
        else { throw PinVault.VaultError.keychain(errSecParam) }
        if demoMode {
            try demoVault.save(pin, certID: account)
            vaultRevision += 1
        } else {
            try savePIN(pin, for: certificate, authority: authority)
        }
    }

    var savedPINAccounts: [String] {
        _ = vaultRevision
        return savedAccounts(in: vault)
    }

    /// A protected item can predate its index or disallow an unscoped list.
    /// Probe only missing, known accounts and never request their values.
    private func savedAccounts(in store: any PinStoring) -> [String] {
        var ids = Set(store.savedAccounts())
        for id in knownCertificates.keys where !ids.contains(id) && store.hasPIN(certID: id) {
            ids.insert(id)
        }
        return ids.sorted()
    }

    // MARK: - Verify

    var verificationGeneration: UUID { verification.generation }
    func clearVerification() { verification.clear() }

    var verificationSampleName: String { demoFiles.samplePDF.lastPathComponent }

    /// A simulated check does not open, name, or record the caller's document.
    func verifySample() {
        guard demoMode else { return }
        verification.clear()
        let sample = demoFiles.samplePDF
        verification.file = sample
        verification.reports = []
        verification.documents = [(sample, [])]
        log(ActivityItem(title: verificationSampleName, subtitle: L10n.text(.demo_verify_success), ok: true))
    }

    func verifyFiles(_ urls: [URL]) async {
        if demoMode { verifySample(); return }
        await verification.verify(urls, using: documentVerifier) { [weak self] url, reports in
            let verdict = Verdict(reports)
            self?.log(ActivityItem(title: url.lastPathComponent, subtitle: L10n.text(.ui_verified),
                                  ok: { if case .valid = verdict { return true } else { return false } }(),
                                  fileURL: url, signedOutput: false))
        }
    }

    func verify(_ url: URL) async { await verifyFiles([url]) }

    // MARK: - Bridge (MAC-07, IOS-06)

    func startBridge() {
        guard AppDistribution.browserBridge, !demoMode || simulatorBridgeCertificates != nil else { return }
        guard server == nil else { return }
        #if os(macOS) && APP_STORE
        // Store uses the packaged identity only, without probing vendor or development paths.
        let identity = Bundle.main.url(forResource: "localhost", withExtension: "p12")
            .flatMap { try? Data(contentsOf: $0) }
        let server = MoldSignServer(tlsP12: identity, allowsFileSystemRoutes: AppDistribution.bridgeFileAccess)
        #else
        #if os(macOS)
        let legacyDesktop = AppPreferencesStore.defaults.bool(forKey: "legacyDesktopClientEnabled")
        #else
        let legacyDesktop = false
        #endif
        let server = MoldSignServer(allowsFileSystemRoutes: simulatorBridgeCertificates == nil && AppDistribution.bridgeFileAccess,
                                    allowsLegacyDesktopClient: legacyDesktop,
                                    previewCertificates: simulatorBridgeCertificates)
        #endif
        #if os(iOS)
        server.errorMessage = { error in
            (try? NFCBrowserResult<String>.wait {
                let message = Self.describe(error)
                return [message.message, message.recovery].filter { !$0.isEmpty }.joined(separator: " ")
            }) ?? L10n.text(.operation_failed_safe)
        }
        server.readerCertificatesEnabled = { [weak self, weak server] in
            (try? NFCBrowserResult<Bool>.wait {
                guard let self, let server, self.server === server, !self.demoMode else { return false }
                return self.signingMethod == .reader
            }) ?? false
        }
        server.contactlessCertificates = { [weak self, weak server] in
            (try? NFCBrowserResult<[SigningService.CertificateSummary]>.wait {
                guard let self, let server, self.server === server,
                      let certificate = self.browserNFCCertificate else { return [] }
                return [certificate]
            }) ?? []
        }
        server.openContactlessCard = { [weak self, weak server] expected in
            try NFCBrowserResult<CardTransport>.wait {
                guard let self, let server, self.server === server, self.canChangeSigningMethod,
                      self.browserNFCCertificate?.der == expected else { throw CancellationError() }
                let transport = try await self.browserNFC.open()
                guard self.server === server, self.browserNFCCertificate?.der == expected else {
                    transport.finish(error: CancellationError())
                    throw CancellationError()
                }
                return transport
            }
        }
        #endif
        #if os(macOS)
        // The phone handles its PIN and signature. The Mac also confirms local file paths for desktop callers.
        server.remoteCard = { [weak self] in
            try Self.onMain { try self?.bridgePhoneCard() } ?? nil
        }
        #endif
        // UserDefaults reads are thread-safe; the setting must also apply to cached batches.
        server.previewPDFEnabled = { AppPreferencesStore.defaults.bool(forKey: "browserStampsEnabled") }
        server.previewPDF = { [weak self, weak server] request, data in
            let answer = StampDecisionBox()
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in
                if let self, let server, self.server === server {
                    answer.value = await self.bridgeRequests.run(fallback: .cancel) {
                        await self.previewBridgePDF(request, data: data)
                    }
                }
                done.signal()
            }
            done.wait(); return answer.value
        }
        server.authorize = { [weak self, weak server] request in
            let box = BridgeDecisionBox()
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in
                if let self, let server, self.server === server {
                    box.value = await self.bridgeRequests.run(fallback: .deny) { await self.authorize(request) }
                }
                done.signal()
            }
            done.wait()
            return box.value
        }
        server.onLocalCardSigned = { [weak self, weak server] der in
            let signedAt = ContinuousClock.now
            Task { @MainActor in
                guard let self, let server, self.server === server, !self.demoMode,
                      Self.validCardCertificate(der) else { return }
                let card = SigningService.CertificateSummary(der: der)
                if let removed = self.lastRemoval[card.sha1Hex], removed >= signedAt { return }
                self.rememberCard(card)
            }
        }
        server.onSignResult = { [weak self, weak server] request, error in
            Task { @MainActor in
                guard let self, let server, self.server === server, !self.demoMode else { return }
                if error != nil { self.authorization.resetTrust() }
                self.log(Self.bridgeActivity(request, error))   // MAC-10: outcome, not just "request received"
                // A stored PIN the card rejected during a browser request must go, like in the UI flow (MAC-05).
                // A PIN mistyped on the phone says nothing about a PIN saved on this Mac.
                guard !request.remoteCard, let certID = request.certificateSHA1 else { return }
                if request.isUSBToken {
                    self.handleBrowserTokenResult(request, error: error)
                    return
                }
                self.finishBrowserPIN(request, verifiedDER: error == nil ? request.signedCertificateDER : nil)
                guard let error else { return }
                switch error {
                case CardError.wrongPIN, CardError.pinBlocked:
                    self.handleCardError(error, certID: certID, tokenPIN: nil)
                default: break
                }
            }
        }
        server.onListenerError = { [weak self, weak server] _, error in
            Task { @MainActor in
                guard let self, let server, self.server === server, !self.demoMode || self.simulatorBridgeCertificates != nil else { return }
                self.bridgeState = MoldSignServer.isAddressInUse(error) ? .portBusy : .failed("\(error)")
                if self.bridgeState == .portBusy { self.scheduleBridgeRecovery() }
            }
        }
        do {
            // Government portals use HTTPS on localhost.cts.md:18443 on both Apple platforms.
            // Refuse HTTP-only startup so a missing identity cannot look like a working bridge.
            try server.start(requireHTTPS: true)
            bridgeState = .running
            self.server = server
            #if os(macOS)
            BridgeNameWatch.shared.start()
            #endif
        } catch {
            bridgeState = MoldSignServer.isAddressInUse(error) ? .portBusy : .failed(error.localizedDescription)
            if bridgeState == .portBusy { scheduleBridgeRecovery() }
        }
    }

    #if os(macOS)
    /// The bridge asks from its own queues; the answer lives on the main actor.
    private nonisolated static func onMain<T: Sendable>(_ work: @MainActor () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try MainActor.assumeIsolated(work) }
        return try DispatchQueue.main.sync { try MainActor.assumeIsolated(work) }
    }

    /// The phone's card for web pages while "Phone" is chosen (PS-08). Nil: the readers sign. Throws while the
    /// phone is chosen but not connected, so a page hears why instead of being sent to a reader.
    private func bridgePhoneCard() throws -> MoldSignServer.RemoteCard? {
        guard usesPhone else { return nil }
        guard let session = phoneSigner.liveSession, let certificate = phoneSigner.certificate else {
            throw PhoneSignerFailure(.connectionLost)
        }
        guard certificate.country == .moldova else { return nil }
        let phone = phoneSigner
        return MoldSignServer.RemoteCard(phone: session, certificate: certificate) { stage in
            Task { @MainActor in phone.report(stage) }
        }
    }
    #endif

    private func scheduleBridgeRecovery() {
        guard bridgeRecovery == nil else { return }
        bridgeRecovery = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, self.bridgeEnabled, !self.demoMode, self.bridgeState == .portBusy else { break }
                self.authorization.resetTrust()
                self.server?.stop()
                self.server = nil
                self.startBridge()
            }
            self?.bridgeRecovery = nil
        }
    }

    func stopBridge() {
        browserPINSave = nil
        approvedBrowserToken = nil
        browserPINExpiry?.cancel()
        #if os(iOS)
        browserNFC.cancel()
        #endif
        bridgeRequests.cancelAll()
        authorization.resetTrust()
        pendingStampDecision = nil
        answerBridgeStamp(.cancel)
        bridgeRecovery?.cancel()
        bridgeRecovery = nil
        server?.stop()
        server = nil
        bridgeState = .stopped
        #if os(macOS)
        BridgeNameWatch.shared.stop()
        #endif
    }

    private func previewBridgePDF(_ request: BridgeRequest, data: Data) async -> PDFStampDecision {
        #if os(macOS)
        guard !readingIdentityDocument else { return .cancel }
        #else
        guard !computerSigner.sharingPreview else { return .cancel }
        #endif
        guard browserStampsEnabled else { return .proceed(nil) }
        guard !demoMode, !signing, !stampDecision.isPending, pinRequest == nil, consentRequest == nil else { return .cancel }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("document.pdf")
            try data.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            #if os(iOS)
            let holder = request.certificateHolder ?? signingCertificate?.holder ?? ""
            #else
            let holder = request.certificateHolder ?? certificate?.holder ?? ""
            #endif
            return await stampDecision.request(fallback: .cancel, present: {
                bridgeStampRequest = BridgeStampRequest(url: url, holder: holder, origin: request.origin)
                presentAuthUI?()
            }, dismiss: { [weak self] in self?.bridgeStampRequest = nil })
        } catch { return .cancel }
    }

    func answerBridgeStamp(_ decision: PDFStampDecision, afterDismissal: Bool = false) {
        if afterDismissal { pendingStampDecision = decision; bridgeStampRequest = nil; return }
        bridgeStampRequest = nil
        stampDecision.resolve(decision)
    }

    #if os(iOS)
    private var browserNFCCertificate: SigningService.CertificateSummary? {
        guard !demoMode, signingMethod == .nfc, nfcAvailable, browserNFC.visible,
              let card = nfcCertificate, knownCertificates[card.sha1Hex]?.der == card.der else { return nil }
        return card
    }

    var browserElectronicSignatureAvailable: Bool {
        guard cardCountry == .moldova, !demoMode, bridgeState == .running else { return false }
        if signingMethod == .nfc {
            return MobilePortalLoginPolicy.available(device: .eid, nativeTokensEnabled: nativeTokensEnabled,
                ready: nfcAvailable && nfcCertificate?.isCurrentlyValid == true)
        }
        guard status != .unavailable, let card = selectedCard, card.problemText == nil,
              let certificate = card.certificate, !certificate.der.isEmpty else { return false }
        guard !certificate.isUSBToken || certificate.supportsSavedPIN else { return false }
        let device: MobilePortalLoginPolicy.Device
        if certificate.isEPass2003 && !certificate.isIDPrime { device = .ePass2003 }
        else if certificate.isIDPrime && !certificate.isEPass2003 { device = .idPrime }
        else { device = certificate.isUSBToken ? .unsupported : .eid }
        return MobilePortalLoginPolicy.available(device: device, nativeTokensEnabled: nativeTokensEnabled,
                                                  ready: certificate.isCurrentlyValid)
    }
    #endif

    /// The bridge serializes requests. Attribute its result to the approved insertion
    /// even if the wallet has since selected a different reader or certificate.
    func handleBrowserTokenResult(_ request: BridgeRequest, error: Error?) {
        // Provider preflight can fail before any consent/approved tuple exists.
        // Its typed outcome is still useful to the user and never concerns a stored PIN.
        if error is IDPrimeMPassError, request.origin == "https://mpass.gov.md", request.operation == .signData,
           request.isIDPrime, !request.usesSignaturePIN, request.algorithm == "SHA-1", request.format == "XAdES-T",
           request.tokenReader != nil, request.tokenCertificateDER?.isEmpty == false, let error {
            lastError = Self.describe(error)
        }
        guard let approved = approvedBrowserToken, approved.id == request.approvalID, approved.scope.reader == request.tokenReader,
              approved.certificate.sha1Hex == request.certificateSHA1,
              approved.certificate.der == request.tokenCertificateDER,
              request.matchesToken(approved.certificate),
              approved.usesIDPrimeMPassProvider == request.usesIDPrimeMPassProvider else { return }
        approvedBrowserToken = nil
        let provider = approved.usesIDPrimeMPassProvider
        let certificate = approved.certificate
        guard pinSaveAuthorityIsCurrent(approved.authority, for: certificate, mpass: provider) else {
            finishBrowserPIN(request, verifiedDER: nil)
            return
        }
        let slot = cards.first { $0.reader == approved.scope.reader && $0.generation == approved.scope.generation }
        let current = slot?.browserToken(request)?.tokenPIN == approved.scope.kind &&
            slot.map { pendingReaderSnapshot?.containsInsertion($0) != false } == true
        let enabled: Bool
        #if os(macOS)
        enabled = provider ? safeNetMPassEnabled && service.safeNetMPassEnabled && nativeTokensEnabled :
            certificate.isSafeNetClient ? service.safeNetClientEnabled :
            certificate.isCryptoMateClient ? cryptoMateClientEnabled : nativeTokensEnabled
        #else
        enabled = !provider && nativeTokensEnabled
        #endif
        finishBrowserPIN(request, verifiedDER: current && enabled && error == nil ? request.signedCertificateDER : nil)
        if provider {
            // Never attribute SAC failures to the native user or signature PIN.
            if let error {
                lastError = Self.describe(error)
                if let account = approved.authority.account, hasStoredPIN(certID: account),
                   Self.invalidatesSavedTokenPIN(error) || Self.invalidatesProviderPIN(error) {
                    forgetPIN(certID: account)
                }
            }
            return
        }
        guard let slot, current && enabled else {
            if let error, Self.invalidatesSavedTokenPIN(error), let account = approved.authority.account {
                forgetPIN(certID: account)
            }
            return
        }
        if let error {
            handleCardError(error, certID: approved.certificate.sha1Hex, tokenPIN: approved.scope.kind, tokenSlot: slot)
        } else {
            guard request.signedCertificateDER == certificate.der else { return }
            tokenPINAttempts[approved.scope] = nil
            confirmSavedTokenPIN(approved.certificate, authority: approved.authority)
        }
    }

    func authorize(_ request: BridgeRequest) async -> BridgeDecision {
        #if os(macOS)
        guard !readingIdentityDocument else { return .deny }
        #else
        guard canChangeSigningMethod else { return .deny }
        #endif
        guard !demoMode, !signing, !obtainingPIN, consentRequest == nil, request.remoteCard == usesPhone else { return .deny }
        browserPINSave = nil
        approvedBrowserToken = nil
        if request.isUSBToken {
            #if os(iOS)
            guard signingMethod == .reader else { return .deny }
            #else
            guard !usesPhone else { return .deny }
            #endif
            guard status != .unavailable,
                  nativeTokensEnabled || !(request.isEPass2003 || request.isIDPrime),
                  !request.isSafeNetClient || service.safeNetClientEnabled,
                  !request.isCryptoMateClient || cryptoMateClientEnabled,
                  let slot = cards.first(where: { $0.reader == request.tokenReader }),
                  let token = slot.browserToken(request), let kind = token.tokenPIN else { return .deny }
            #if os(macOS)
            let providerRevision = safeNetMPassAuthorizationRevision
            #else
            guard !request.usesIDPrimeMPassProvider else { return .deny }
            #endif
            let accountRevision = vaultRevision
            func providerApprovalIsCurrent() -> Bool {
                guard request.usesIDPrimeMPassProvider else { return true }
                #if os(macOS)
                return safeNetMPassEnabled && service.safeNetMPassEnabled && nativeTokensEnabled && kind == .safeNetUser &&
                    providerRevision == safeNetMPassAuthorizationRevision && accountRevision == vaultRevision
                #else
                return false
                #endif
            }
            guard providerApprovalIsCurrent() else { return .deny }
            // Web selection is independent of the local picker. Bind to this insertion through both sheets.
            browserTokenSlot = slot
            defer { browserTokenSlot = nil }
            let provider = request.usesIDPrimeMPassProvider
            let credentialAuthority = pinSaveAuthority(for: token, mpass: provider)
            var optedIn = false
            let decision = await authorization.authorize(request, target: token, vault: vault,
                present: { [weak self] in self?.presentAuthUI?() },
                obtainPIN: { [weak self] certID, holder in
                    guard let self, self.cards.contains(slot),
                          self.pinSaveAuthorityIsCurrent(credentialAuthority, for: token, mpass: provider), providerApprovalIsCurrent() else { return nil }
                    let entry = await self.obtainPIN(certID: certID, holder: holder, allowRemember: true, tokenPIN: kind,
                                                     documentNames: request.documentNames, origin: request.origin,
                                                     usesIDPrimeMPassProvider: request.usesIDPrimeMPassProvider)
                    guard self.cards.contains(slot), token.isCurrentlyValid,
                          self.pinSaveAuthorityIsCurrent(credentialAuthority, for: token, mpass: provider), providerApprovalIsCurrent() else { return nil }
                    optedIn = entry?.remember == true
                    return entry?.pin
                })
            guard pinSaveAuthorityIsCurrent(credentialAuthority, for: token, mpass: provider), providerApprovalIsCurrent() else { return .deny }
            if case .allow(let pin?, _, _) = decision {
                approvedBrowserToken = (request.approvalID, TokenPINScope(slot, kind), token, credentialAuthority, provider)
                if optedIn { stageBrowserPIN(pin, request: request, certificate: token, authority: credentialAuthority) }
            }
            return decision
        }
        #if os(iOS)
        // The bridge freezes the transport before approval. A stale page must
        // never borrow a PIN for another card or silently fall back to USB.
        let target: SigningService.CertificateSummary
        if signingMethod == .nfc {
            guard request.contactlessCard, !request.isUSBToken, let selected = browserNFCCertificate,
                  request.certificateSHA1 == selected.sha1Hex else { return .deny }
            target = selected
        } else {
            guard !request.contactlessCard, status != .unavailable else { return .deny }
            let slot: CardSlot?
            if let id = request.certificateSHA1 {
                slot = cards.first { $0.certificate?.sha1Hex == id }
            } else { slot = selectedCard }
            guard let slot, slot.problemText == nil, let selected = slot.certificate else { return .deny }
            target = selected
        }
        #else
        let target: SigningService.CertificateSummary?
        if request.remoteCard {
            guard let session = phoneSigner.liveSession, session.isOpen, let selected = phoneSigner.certificate,
                  selected.country == .moldova, selected.sha1Hex == request.certificateSHA1, session.certificate == selected.der else { return .deny }
            let result = await authorization.authorize(request, target: selected, vault: vault,
                present: { [weak self] in self?.presentAuthUI?() }, obtainPIN: { _, _ in nil })
            guard usesPhone, phoneSigner.liveSession === session, session.isOpen,
                  session.certificate == selected.der else { return .deny }
            return result
        }
        if let id = request.certificateSHA1 {
            guard !cards.contains(where: { $0.tokenCertificates.contains(where: { $0.sha1Hex == id }) }) else { return .deny }
        } else if selectedCard?.isToken == true { return .deny }
        target = request.certificateSHA1.flatMap { sha in cards.first { $0.certificate?.sha1Hex == sha }?.certificate }
            ?? (request.certificateSHA1 == nil ? certificate : nil)
        #endif
        let authority = pinSaveAuthority(for: target)
        var optedIn = false
        let result = await authorization.authorize(request, target: target, vault: vault,
            present: { [weak self] in self?.presentAuthUI?() },
            obtainPIN: { [weak self] certID, holder in
                let entry = await self?.obtainPIN(certID: certID, holder: holder,
                    allowRemember: authority.account == certID, tokenPIN: nil,
                    documentNames: request.documentNames, origin: request.origin)
                optedIn = entry?.remember == true
                return entry?.pin
            })
        if optedIn, let certificate = target as SigningService.CertificateSummary?,
           case .allow(let pin?, _, _) = result {
            stageBrowserPIN(pin, request: request, certificate: certificate, authority: authority)
        }
        return result
    }

    func finishBridgeStampDismissal() {
        let decision = pendingStampDecision ?? .cancel; pendingStampDecision = nil
        answerBridgeStamp(decision)
    }

    /// "msign.gov.md · Semnat · XAdES-T (SHA-1) · lot" or the failure reason.
    static func bridgeActivity(_ request: BridgeRequest, _ error: Error?) -> ActivityItem {
        let host = request.origin.flatMap { URL(string: $0)?.host } ?? "localhost"
        var what = request.format ?? "?"
        if XAdESSigner.DigestAlgorithm(requested: request.algorithm) == .sha1, request.format?.hasPrefix("XAdES") == true {
            what += " (SHA-1)"
        }
        if let document = request.documentName { what += " · \(document)" }
        if request.batchSession != nil { what += L10n.text(.ui_batch) }
        guard let error else { return ActivityItem(title: host, subtitle: L10n.text(.ui_signed_value, what), ok: true) }
        return ActivityItem(title: host, subtitle: L10n.text(.ui_failed_value_value, what, describe(error).message), ok: false)
    }

    func answerConsent(_ consent: ConsentRequest, approved: Bool, trust: Bool = false) {
        authorization.answer(consent, approved: approved, trust: trust)
    }

    // MARK: - Activity

    /// Details are checked independently of the Verify workspace and do not create a history entry.
    func inspectDocument(_ url: URL, companions: [URL] = []) async throws -> [Validator.Report] {
        #if DEBUG
        if isScreenshotCapture {
            return ScreenshotFixtures.reports(ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] ?? "documents-valid")
        }
        #endif
        return try await documentVerifier.inspect(url, companions: companions)
    }

    func log(_ item: ActivityItem) { library.log(item) }
    var recentDocuments: [ActivityItem] { library.recentDocuments }
    var recentsClearedAt: Date { library.recentsClearedAt }
    func clearRecents() { library.clearRecents() }
    func pruneMissingFiles() { library.pruneMissingFiles() }
    func deleteSavedDocuments(_ items: [ActivityItem]) -> Bool { library.deleteSavedDocuments(items) }
    func clearActivity() { library.clearActivity() }

    /// Sign shows the signed documents alone until the person clears them or adds another document.
    /// A document that failed stays in the queue, with everything needed to try again.
    var showsOnlySignedDocuments: Bool { signItems.isEmpty && !lastSigned.isEmpty }

    // MARK: - Errors (docs/09 §3.3)

    static func describe(_ error: Error) -> PresentedError {
        if let error = error as? RomanianCEIError {
            return PresentedError(messageText: .localized(error == .unsupportedPACE ? .ro_pace_unsupported : .ro_operation_failed),
                                  recoveryText: .localized(.ro_check_card))
        }
        if let error = error as? ContactlessEID.Failure {
            return PresentedError(messageText: .localized(error == .accessNumberRequired ? .ro_access_number_needed : .ro_access_number_wrong),
                                  recoveryText: .localized(.ro_access_number_where))
        }
        DiagnosticLog.shared.record("ui.error", error: error)
        switch error {
        #if os(iOS)
        case IDPrimeMPassError.mobileUnsupported:
            return PresentedError(messageText: .localized(.token_mpass_mobile_unsupported), recoveryText: .localized(.ui_))
        #elseif os(macOS)
        case IDPrimeMPassError.authenticationFailed:
            return PresentedError(messageText: .localized(.token_mpass_authentication_failed), recoveryText: .localized(.ui_))
        #endif
        case IDPrimeMPassError.unavailable:
            return PresentedError(messageText: .localized(.token_mpass_unavailable), recoveryText: .localized(.ui_))
        case IDPrimeMPassError.outcomeUnknown:
            return PresentedError(messageText: .localized(.token_mpass_outcome_unknown), recoveryText: .localized(.ui_))
        case IDPrimeMPassError.invalidSignature:
            return PresentedError(messageText: .localized(.token_mpass_invalid_signature), recoveryText: .localized(.ui_))
        case CardError.wrongPIN(let remaining):
            return PresentedError(messageText: .localized(.ui_incorrect_pin),
                                  recoveryText: remaining.map { .count(.ui_attempts_left_count, $0) } ?? .localized(.ui_))
        case CardError.pinBlocked:
            return PresentedError(messageText: .localized(.ui_pin_blocked), recoveryText: .localized(.ui_unblock_it_at_cev))
        case CardError.noReader:
            return PresentedError(messageText: .localized(.ui_connect_the_reader), recoveryText: .localized(.ui_))
        case CardError.noCard:
            return PresentedError(messageText: .localized(.ui_insert_the_card), recoveryText: .localized(.ui_))
        case CardError.cardChanged:
            return PresentedError(messageText: .localized(.ui_the_card_in_the_reader_changed), recoveryText: .localized(.ui_check_the_holder_and_sign_again))
        case CardError.apduError(0x6985):
            return PresentedError(messageText: .localized(.ui_the_card_is_in_an_invalid_state), recoveryText: .localized(.ui_remove_and_re_insert_the_card))
        case CardError.apduError(0x6988), CardError.macVerificationFailed:
            return PresentedError(messageText: .localized(.ui_the_secure_session_was_interrupted), recoveryText: .localized(.ui_try_again))
        case CardError.signFailed(PDFSigningFailure.encrypted):
            return PresentedError(messageText: .localized(.error_pdf_encrypted), recoveryText: .localized(.error_pdf_encrypted_recovery))
        case CardError.signFailed(PDFSigningFailure.damaged):
            return PresentedError(messageText: .localized(.error_pdf_damaged), recoveryText: .localized(.error_pdf_damaged_recovery))
        case CardError.signFailed(PDFSigningFailure.emblem):
            return PresentedError(messageText: .localized(.error_stamp_picture), recoveryText: .localized(.error_stamp_picture_recovery))
        case CardError.signFailed("CryptoMate64 PIN rejected"):
            // The installed client does not report a remaining-attempt count.
            return PresentedError(messageText: .localized(.ui_incorrect_pin), recoveryText: .localized(.ui_))
        case CardError.signFailed(let message) where message.hasPrefix("ePass2003 PIN outcome unknown") ||
                                                   message.hasPrefix("SafeNet PIN outcome unknown") ||
                                                   message.hasPrefix("CryptoMate64 PIN outcome unknown"):
            return PresentedError(messageText: .localized(.token_epass_pin_unknown), recoveryText: .localized(.ui_))
        case CardError.signFailed(let message) where message.hasPrefix("TSA"):
            return PresentedError(messageText: .localized(.timestamp_failed), recoveryText: .localized(.ui_))
        case CardError.signFailed:
            return PresentedError(messageText: .localized(.error_sign_failed), recoveryText: .localized(.ui_try_again))
        case is TrustServices.NetworkError:
            return PresentedError(messageText: .localized(.ui_pki_services_are_not_responding), recoveryText: .localized(.ui_check_the_connection_and_try_again))
        case let failure as PhoneSignerFailure:
            switch failure.code {
            case .busy:
                return PresentedError(messageText: .localized(.phone_error_busy), recoveryText: .localized(.phone_error_busy_recovery))
            case .noCard:
                return PresentedError(messageText: .localized(.phone_error_no_card), recoveryText: .localized(.phone_error_no_card_recovery))
            case .unsupported, .invalidRequest:
                return PresentedError(messageText: .localized(.phone_error_update), recoveryText: .localized(.ui_))
            case .cardError:
                return PresentedError(messageText: .localized(.phone_error_card), recoveryText: .localized(.ui_try_again))
            default:
                return PresentedError(messageText: .localized(.phone_error_connection), recoveryText: .localized(.phone_error_connection_recovery))
            }
        case is PhoneSignerLinkFailure, is PhoneSignerHandshakeFailure:
            return PresentedError(messageText: .localized(.phone_error_connection), recoveryText: .localized(.phone_error_connection_recovery))
        case let token as UnsupportedTokenError:
            return PresentedError(messageText: .formatted(.token_recognized_unsupported, token.family.displayName), recoveryText: .localized(.ui_))
        #if os(iOS)
        case NFCSigningError.unavailable:
            return PresentedError(messageText: .localized(.nfc_unavailable), recoveryText: .localized(.ui_))
        case NFCSigningError.connectionLost:
            return PresentedError(messageText: .localized(.nfc_connection_lost), recoveryText: .localized(.ui_))
        case NFCSigningError.multipleCards:
            return PresentedError(messageText: .localized(.nfc_one_card), recoveryText: .localized(.ui_))
        case NFCSigningError.busy:
            return PresentedError(messageText: .localized(.nfc_busy), recoveryText: .localized(.ui_))
        case is CancellationError:
            return PresentedError(messageText: .localized(.nfc_cancelled), recoveryText: .localized(.ui_))
        #endif
        default:
            return PresentedError(messageText: .localized(.operation_failed_safe), recoveryText: .localized(.ui_))
        }
    }
}
