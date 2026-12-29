import Dispatch
import Foundation
import MoldSignKit

/// Owns card discovery, insertion generations and selection. It ignores stale certificate reads.
final class ReaderSession {
    var status: ReaderStatus = .noReader
    var cards: [CardSlot] = []
    private(set) var selectedReaderName: String?
    var selectedCard: CardSlot? { cards.first { $0.reader == selectedReaderName } ?? cards.first }
    var isSigning: Bool { isBusy?() ?? false }
    var isBusy: (() -> Bool)?
    var onChange: (() -> Void)?
    var onInsertion: (() -> Void)?
    var onSelection: (() -> Void)?
    var showOnCardInsertion: (() -> Bool)?
    private var lastSnapshot = ReaderSnapshot()
    private var hasReceivedSnapshot = false
    private var pendingReads = [String: UUID]()
    private var storedPINRevision = 0
    private(set) var tokenSettingsRevision = 0
    private var tokenReloadPending = false
    private let service: SigningService
    private let cardData: any CardDataProviding
    private let monitor: any CardMonitoring
    private let transportFactory: ((String?) throws -> CardTransport)?
    private let selectedReader = SelectedReader()
    private let demo: DemoMode?

    init(service: SigningService, vault: any PINStoring, monitor: any CardMonitoring,
         transportFactory: ((String?) throws -> CardTransport)?,
         cardData: (any CardDataProviding)? = nil, demo: DemoMode? = DemoMode.current) {
        self.service = service; self.monitor = monitor; self.transportFactory = transportFactory; self.demo = demo
        self.cardData = cardData ?? LiveCardDataProvider(service: service, vault: vault)
    }

    func start() {
        let selected = selectedReader
        service.transportFactory = transportFactory ?? { reader in try CardTransports.connect(reader: reader ?? selected.name) }
        monitor.onChange = { [weak self] in self?.apply($0) }
        monitor.start(interval: .seconds(1))
    }

    func stop() { monitor.stop() }
    func refreshSnapshot() { apply(lastSnapshot) }
    private func changed() { onChange?() }

    /// A setting change invalidates every previous picker and in-flight read.
    /// Wait for a busy signing worker to release its card before rediscovery.
    func tokenSettingsChanged() {
        tokenSettingsRevision += 1
        pendingReads.removeAll()
        tokenReloadPending = true
        reloadTokensIfNeeded()
    }

    func reloadTokensIfNeeded() {
        guard tokenReloadPending, !isSigning else { return }
        tokenReloadPending = false
        rereadCards()
    }

    private func freshSlot(reader: String, generation: Int) -> CardSlot {
        CardSlot(reader: reader, generation: generation, tokenSettingsRevision: tokenSettingsRevision)
    }

    // MARK: - Reader state (LNX-08)

    func apply(_ snapshot: ReaderSnapshot) {
        lastSnapshot = snapshot
        if isSigning { return }
        var next: [CardSlot] = []
        var toRead: [CardSlot] = []
        for slot in snapshot.slots where slot.state == .card {
            if let known = cards.first(where: { $0.reader == slot.name }), known.generation == slot.generation {
                next.append(known)
            } else {
                // new card, or the same reader got a card again (removed + reinserted / swapped): forget the old one
                let fresh = freshSlot(reader: slot.name, generation: slot.generation)
                next.append(fresh)
                toRead.append(fresh)
            }
        }
        let inserted = hasReceivedSnapshot && !toRead.isEmpty
        hasReceivedSnapshot = true
        cards = next
        // Preserve the user's pick across a temporary reader disappearance (for example, while
        // signing). selectedCard still falls back to an available card until the pick returns.
        if selectedReaderName == nil {
            selectedReaderName = next.first?.reader
        }
        selectedReader.name = selectedCard?.reader
        recomputeStatus()
        for card in toRead { readCertificate(of: card) }
        if inserted && (showOnCardInsertion?() ?? false) { onInsertion?() }
    }

    /// PIN-less certificate read so the UI can greet the holder (MAC-02 equivalent). Ignored if the card changed meanwhile.
    func readCertificate(of card: CardSlot) {
        let id = UUID()
        let pinRevision = storedPINRevision
        pendingReads[card.reader] = id
        cardData.read(reader: card.reader) { [weak self] result in
            guard let self, self.pendingReads[card.reader] == id else { return }
            self.pendingReads[card.reader] = nil
            guard let index = self.cards.firstIndex(where: { $0.key == card.key }) else { return }
            let disabled = result.certificates.first {
                (($0.isEPass2003 || $0.isIDPrime) && !self.service.nativeTokensEnabled)
                    || ($0.isSafeNetClient && !self.service.safeNetClientEnabled)
                    || ($0.isCryptoMateClient && !self.service.cryptoMateClientEnabled)
            }
            if let family = disabled?.tokenFamily {
                self.cards[index].problem = UserFacingError.describe(UnsupportedTokenError(family: family)).message
                self.recomputeStatus()
                return
            }
            self.cards[index].certificate = result.certificate
            self.cards[index].certificateChoices = result.certificates.count > 1 ? result.certificates : []
            self.cards[index].problem = result.problem
            if self.storedPINRevision == pinRevision {
                self.cards[index].storedPINCredentialIDs = result.storedPINCredentialIDs
            }
            self.cards[index].hasStoredPIN = result.certificate?.linuxPINCredentialID.map {
                self.cards[index].storedPINCredentialIDs.contains($0) ||
                    (self.storedPINRevision == pinRevision && result.hasStoredPIN)
            } ?? false
            self.recomputeStatus()
        }
    }

    /// "Recitește cardul": forget what we know about the inserted cards and read them again.
    func rereadCards() {
        guard !isSigning else { return }
        for index in cards.indices {
            cards[index] = freshSlot(reader: cards[index].reader, generation: cards[index].generation)
        }
        recomputeStatus()
        for card in cards { readCertificate(of: card) }
    }

    /// "Recitește cardul" on one card of the wallet (its context menu).
    func rereadCard(reader: String) {
        guard !isSigning, let index = cards.firstIndex(where: { $0.reader == reader }) else { return }
        cards[index] = freshSlot(reader: reader, generation: cards[index].generation)
        recomputeStatus()
        readCertificate(of: cards[index])
    }

    /// "Reîncearcă" / the header's re-read button: re-read the inserted cards, or re-poll the readers when there are none.
    func retryCard() {
        if let demo, cards.isEmpty { return apply(demo.snapshot) }
        if cards.isEmpty { monitor.refresh() } else { rereadCards() }
    }

    func selectCard(_ reader: String) {
        guard !isSigning, reader != selectedReaderName, cards.contains(where: { $0.reader == reader }) else { return }
        selectedReaderName = reader
        selectedReader.name = reader
        onSelection?()
        recomputeStatus()
    }

    func selectCertificate(_ der: Data?, on key: String) {
        guard !isSigning, key == selectedCard?.key, let index = cards.firstIndex(where: { $0.key == key }),
              !cards[index].certificateChoices.isEmpty, der != cards[index].certificate?.der else { return }
        let choice = cards[index].certificateChoices.first { $0.der == der }
        guard der == nil || choice != nil else { return }
        cards[index].certificate = choice
        cards[index].hasStoredPIN = choice?.linuxPINCredentialID.map { cards[index].storedPINCredentialIDs.contains($0) } ?? false
        onSelection?()
        recomputeStatus()
    }

    func setStoredPIN(_ stored: Bool, certID: String) {
        storedPINRevision += 1
        for index in cards.indices where cards[index].availableCertificates.contains(where: { $0.linuxPINCredentialIDs.contains(certID) }) {
            if stored { cards[index].storedPINCredentialIDs.insert(certID) }
            else { cards[index].storedPINCredentialIDs.remove(certID) }
            cards[index].hasStoredPIN = cards[index].certificate?.linuxPINCredentialID.map { cards[index].storedPINCredentialIDs.contains($0) } ?? false
        }
    }

    func clearStoredPINs() {
        storedPINRevision += 1
        for index in cards.indices {
            cards[index].hasStoredPIN = false
            cards[index].storedPINCredentialIDs.removeAll()
        }
    }

    func recomputeStatus() {
        guard !isSigning else { return changed() }
        let snapshot = lastSnapshot
        guard let firstReader = snapshot.readers.first else {
            status = snapshot.serviceAvailable
                ? .noReader
                : .error(message: L10n.text(.ui_the_pc_sc_service_is_not_running), recovery: L10n.text(.ui_start_it_sudo_systemctl_enable_now_pcscd_socket))
            return changed()
        }
        guard let card = selectedCard else {
            status = snapshot.muteCard
                ? .error(message: L10n.text(.ui_the_card_does_not_respond), recovery: L10n.text(.ui_remove_and_re_insert_the_card))
                : .empty(reader: firstReader)
            return changed()
        }
        if let cert = card.certificate {
            status = .ready(reader: card.reader, holder: cert.holder, validUntil: cert.notAfter)
        } else if card.needsCertificateChoice {
            status = .chooseCertificate(reader: card.reader)
        } else if let problem = card.problem {
            status = .error(message: problem, recovery: L10n.text(.ui_remove_and_re_insert_the_card))
        } else {
            status = .reading(reader: card.reader)
        }
        changed()
    }

}
/// Reader of the UI-selected card, read by the transport factory on the card queue.
private final class SelectedReader: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    var name: String? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
