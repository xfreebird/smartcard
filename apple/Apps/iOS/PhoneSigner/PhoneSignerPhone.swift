import Foundation
import Observation
import Security
import UIKit
import MoldSignKit

/// The phone's side of "sign on a computer": which computers may ask, whether one is connected, and the
/// pairing sheet. Approval, PIN and the card stay with `AppModel`, which uses its ordinary flows.
@MainActor @Observable
final class PhoneSignerPhone {
    /// The connection sheet, opened by scanning the computer's code with the Camera.
    enum Pairing: Identifiable, Equatable {
        case confirm(PhoneSignerPairingOffer)
        /// Accepted here: looking for the computer, or the computer is checking the typed code.
        case waiting(String)
        /// The computer shows a code; the owner types it here. `attemptsLeft` after a wrong one.
        case code(computer: String, attemptsLeft: Int?)
        case connected(String)
        case failed
        /// One sheet for the whole flow: its content changes, the sheet stays up.
        var id: String { "pairing" }
    }

    private(set) var computers: [PhoneSignerPeer]
    /// A paired computer has proven its key on a live link.
    private(set) var connected: PhoneSignerPeer?
    private(set) var availability = PhoneSignerBluetooth.Availability.unknown
    var pairing: Pairing?
    private(set) var previewRequest: MobileIdentityShare?
    private(set) var unlockingPreview = false
    var sharingPreview: Bool { previewOperation != nil || previewRequest != nil }

    /// Public certificate of the card this phone signs with.
    @ObservationIgnored var certificate: @MainActor () -> Data? = { nil }
    @ObservationIgnored var registeredCertificates: @MainActor () -> [Data] = { [] }
    @ObservationIgnored var canSharePreview: @MainActor () -> Bool = { false }
    @ObservationIgnored private let previewDecision = DecisionChannel<String?>()
    private var previewOperation: Task<Data, Error>?
    /// Approval, PIN and card for one request.
    @ObservationIgnored var sign: (@MainActor (PhoneSignerSignRequest, PhoneSignerPeer,
                                               @escaping @Sendable (PhoneSignerStage) -> Void) async throws -> Data)?

    @ObservationIgnored private let store = PhoneSignerKeyStore()
    @ObservationIgnored private var peripheral: PhoneSignerPeripheral?
    @ObservationIgnored private var foreground = false
    @ObservationIgnored private var offer: (pairing: PhoneSignerPairingOffer, accepted: Date)?
    @ObservationIgnored private var live: [ObjectIdentifier: PhoneSignerPeer] = [:]
    @ObservationIgnored private var patience: Task<Void, Never>?
    /// The owner is typing the computer's code: who waits for it, and on which link.
    @ObservationIgnored private var codeEntry: (token: UUID, answer: CheckedContinuation<String?, Never>)?
    @ObservationIgnored private var codeLink: ObjectIdentifier?
    /// Live sessions that want to hear when the phone signs with another card.
    @ObservationIgnored private var announcers: [UUID: AsyncStream<Void>.Continuation] = [:]

    init() {
        computers = store.peers
        #if DEBUG
        // Screenshots: MSIGN_DEMO_PAIRING shows one step of the connection sheet without a computer.
        switch ProcessInfo.processInfo.environment["MSIGN_DEMO_PAIRING"] {
        case "code"?: pairing = .code(computer: "MacBook Air", attemptsLeft: nil)
        case "wrong"?: pairing = .code(computer: "MacBook Air", attemptsLeft: 2)
        case "waiting"?: pairing = .waiting("MacBook Air")
        case "connected"?: pairing = .connected("MacBook Air")
        default: break
        }
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if env["MSIGN_QA_NO_HARDWARE"] == "1",
           env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
           let mode = env["MSIGN_QA_IDENTITY"], ["share", "share-multiple"].contains(mode) {
            let count = mode == "share" ? 1 : 2
            let accounts = (0..<count).compactMap { try? MobileIdentitySample.copy($0).account }
            previewRequest = MobileIdentityShare(computer: "MacBook Air", accounts: accounts)
        }
        #endif
        #endif
    }

    var isListening: Bool { foreground && availability == .ready && (!computers.isEmpty || offer != nil) }

    /// `esemnbun://pair?…` from the Camera. True when the link was a pairing link, valid or not.
    func receive(_ url: URL) -> Bool {
        guard url.scheme == PhoneSignerPairingOffer.scheme, url.host == PhoneSignerPairingOffer.host else { return false }
        guard !sharingPreview else { return true }
        if let offer = PhoneSignerPairingOffer(url: url) { pairing = .confirm(offer) } else { pairing = .failed }
        return true
    }

    func acceptPairing() {
        guard case .confirm(let scanned) = pairing else { return }
        guard store.identity() != nil else { pairing = .failed; return }
        offer = (scanned, Date())
        pairing = .waiting(scanned.computerName)
        patience?.cancel()
        patience = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PhoneSigner.pairingConfirmationTimeout))
            guard !Task.isCancelled, let self, case .waiting = self.pairing else { return }
            self.offer = nil
            self.pairing = .failed
            self.refresh()
        }
        refresh()
    }

    /// The six digits from the computer's screen, typed by the owner.
    func submitCode(_ code: String) {
        guard case .code(let computer, _)? = pairing, let entry = codeEntry else { return }
        codeEntry = nil
        pairing = .waiting(computer)
        entry.answer.resume(returning: code)
    }

    func endPairing() {
        patience?.cancel()
        patience = nil
        offer = nil
        pairing = nil
        codeLink = nil
        codeEntry?.answer.resume(returning: nil)   // the computer is told that the owner gave up
        codeEntry = nil
        refresh()
    }

    func forget(_ computer: PhoneSignerPeer) {
        cancelPreview()
        computers.removeAll { $0.key == computer.key }
        if computers.isEmpty { store.reset() } else { store.save(computers) }
        // A forgotten computer must lose its live link too.
        peripheral?.restart()
        refresh()
    }

    /// iOS suspends the app in the background: the phone signs only while it is on screen.
    func setForeground(_ active: Bool) {
        foreground = active
        if !active { cancelPreview() }
        refresh()
    }

    /// The phone now signs with another card: connected computers are told over the link they have.
    func cardChanged() {
        cancelPreview()
        announcers.values.forEach { $0.yield() }
    }

    // MARK: Share a saved card

    func answerPreview(_ id: UUID, account: String?) {
        guard previewRequest?.id == id else { return }
        #if DEBUG && targetEnvironment(simulator)
        // A screenshot fixture can only close. It never opens the vault.
        if previewOperation == nil { previewRequest = nil; return }
        #endif
        if unlockingPreview {
            if account == nil { cancelPreview() }
            return
        }
        guard previewDecision.isPending else { return }
        unlockingPreview = account != nil
        previewDecision.resolve(account)
    }

    func cancelPreview() {
        previewOperation?.cancel()
        #if DEBUG && targetEnvironment(simulator)
        if previewOperation == nil { previewRequest = nil }
        #endif
    }

    private func sharePreview(_ der: Data, from computer: PhoneSignerPeer, on link: BluetoothRecordLink) async throws -> Data {
        try Task.checkCancellation()
        let app = UIApplication.shared
        guard foreground, app.applicationState == .active, app.isProtectedDataAvailable,
              !sharingPreview, pairing == nil, canSharePreview(),
              let scene = app.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.keyWindow?.rootViewController, root.presentedViewController == nil else {
            throw PhoneSignerFailure(.busy)
        }
        // The greeting can change the peer's display name. Show the name saved at pairing.
        guard let paired = computers.first(where: { $0.key == computer.key }),
              link.isOpen, live[ObjectIdentifier(link)]?.key == paired.key else {
            throw PhoneSignerFailure(.connectionLost)
        }
        let vault = MobileIdentityVault()
        let saved = MobileIdentityIndex(vault.cardIndex(), certificates: registeredCertificates())
        let request = MobileIdentityShare(computer: paired.name, accounts: saved.candidates(for: der))
        defer {
            previewOperation = nil
            previewRequest = nil
            unlockingPreview = false
        }
        let operation = Task { @MainActor in
            try await request.payload(for: der, currentCertificate: {
                guard self.foreground, app.applicationState == .active, app.isProtectedDataAvailable,
                      link.isOpen, self.live[ObjectIdentifier(link)]?.key == paired.key,
                      self.computers.contains(paired) else { throw PhoneSignerFailure(.connectionLost) }
                return self.certificate()
            }, approve: {
                await self.previewDecision.request(fallback: nil, present: { self.previewRequest = request })
            }, unlock: { account in
                let copy = try await vault.load(account: account, reason: L10n.text(.computer_preview_unlock, paired.name))
                let current = MobileIdentityIndex(vault.cardIndex(), certificates: self.registeredCertificates())
                guard current.candidates(for: der).contains(account) else { throw PhoneSignerFailure(.cardChanged) }
                // The system prompt may still be leaving the screen. A real background
                // transition cancels the operation, including this wait.
                if app.applicationState == .inactive {
                    for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                        break
                    }
                }
                return copy
            })
        }
        previewOperation = operation
        let payload = try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: { operation.cancel() }
        try Task.checkCancellation()
        guard !operation.isCancelled else { throw CancellationError() }
        return payload
    }

    // MARK: Link

    private func refresh() {
        guard foreground, !computers.isEmpty || offer != nil else {
            peripheral?.stop()
            live = [:]
            connected = nil
            return
        }
        if peripheral == nil {
            peripheral = PhoneSignerPeripheral(availabilityChanged: { [weak self] value in
                Task { @MainActor in self?.availability = value }
            }, accepted: { [weak self] link in
                Task { @MainActor in
                    guard let self else { return link.close() }
                    self.serve(link)
                }
            })
        }
        peripheral?.start()
    }

    private func serve(_ link: BluetoothRecordLink) {
        guard foreground, let identity = store.identity() else { return link.close() }
        var scanned: PhoneSignerPairingOffer?
        if let offer, Date().timeIntervalSince(offer.accepted) < PhoneSignerPairingOffer.lifetime { scanned = offer.pairing }
        let id = ObjectIdentifier(link)
        let host = PhoneSignerPhoneHost(
            phoneName: UIDevice.current.name,
            certificate: { [weak self] in await self?.currentCertificate() },
            sign: { [weak self] request, computer, progress in
                guard let self else { throw PhoneSignerFailure(.busy) }
                return try await self.handle(request, from: computer, progress: progress)
            },
            pairingCode: { [weak self] computer, attemptsLeft in
                await self?.askCode(for: computer, attemptsLeft: attemptsLeft, link: id)
            },
            paired: { [weak self] computer in await self?.paired(computer) },
            connected: { [weak self] computer in
                Task { @MainActor in
                    guard let self else { return }
                    self.live[id] = computer
                    self.connected = self.live.values.first
                }
            },
            identityChanges: { [weak self] in
                AsyncStream { continuation in
                    let token = UUID()
                    Task { @MainActor in self?.announcers[token] = continuation }
                    continuation.onTermination = { _ in Task { @MainActor in self?.announcers[token] = nil } }
                }
            },
            sharePreview: { [weak self] der, computer in
                guard let self else { throw PhoneSignerFailure(.busy) }
                return try await self.sharePreview(der, from: computer, on: link)
            })
        let known = computers
        Task.detached { [weak self] in
            try? await PhoneSignerPhoneSession.serve(link: link, identity: identity, computers: known,
                                                     pairing: scanned, host: host)
            await self?.linkEnded(id)
        }
    }

    /// The computer whose code was scanned now shows its digits. Returns what the owner typed, or nil
    /// when they gave up, the tries are used up or the computer went away.
    private func askCode(for computer: PhoneSignerPeer, attemptsLeft: Int?, link id: ObjectIdentifier) async -> String? {
        guard pairing != nil, offer != nil else { return nil }
        guard attemptsLeft != 0 else {
            failPairing()
            return nil
        }
        patience?.cancel()   // the computer answered; from here it keeps the time
        codeLink = id
        pairing = .code(computer: computer.name, attemptsLeft: attemptsLeft)
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (answer: CheckedContinuation<String?, Never>) in
                codeEntry?.answer.resume(returning: nil)
                codeEntry = (token, answer)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.codeEntryEnded(token) }
        }
    }

    /// The computer went away while the owner was typing.
    private func codeEntryEnded(_ token: UUID) {
        guard let entry = codeEntry, entry.token == token else { return }
        codeEntry = nil
        entry.answer.resume(returning: nil)
        if case .code? = pairing { failPairing() }
    }

    /// A link ended. If it was the one pairing ran on and pairing did not complete, say so.
    private func linkEnded(_ id: ObjectIdentifier) {
        guard codeLink == id else { return }
        codeLink = nil
        switch pairing {
        case .code?, .waiting?: failPairing()
        default: break
        }
    }

    private func failPairing() {
        patience?.cancel()
        offer = nil
        codeLink = nil
        pairing = .failed
        refresh()
    }

    private func currentCertificate() -> Data? {
        // The core checks again before each outgoing chunk. Stop immediately even if
        // the Bluetooth queue has not yet processed the foreground change.
        foreground && UIApplication.shared.applicationState != .background ? certificate() : nil
    }

    private func handle(_ request: PhoneSignerSignRequest, from computer: PhoneSignerPeer,
                        progress: @escaping @Sendable (PhoneSignerStage) -> Void) async throws -> Data {
        guard let sign else { throw PhoneSignerFailure(.busy) }
        return try await sign(request, computer, progress)
    }

    private func paired(_ computer: PhoneSignerPeer) {
        computers.removeAll { $0.key == computer.key }
        computers.insert(computer, at: 0)
        store.save(computers)
        patience?.cancel()
        offer = nil
        codeLink = nil
        if pairing != nil { pairing = .connected(computer.name) }
    }
}

/// One card signature over NFC for a paired computer: same session rules as a document signed on the
/// phone (docs/16): the card is identified and compared before authentication, one attempt, no retry.
struct NFCDigestSigner {
    let hardwareGate: DemoHardwareGate

    func sign(_ digestInfo: Data, pin: String, certificate: Data, message: String,
              cardFound: @escaping @Sendable () -> Void) async throws -> Data {
        guard hardwareGate.begin() else { throw NFCSigningError.unavailable }
        defer { hardwareGate.end() }
        let session = await NFCSigningSession(purpose: "computerSign")
        return try await withTaskCancellationHandler {
            do {
                let transport = try await session.open(message: message)
                cardFound()
                let signature = try await Task.detached {
                    let der = try ContactlessCertificateReader.read(using: transport)
                    guard der == certificate else { throw CardError.cardChanged }
                    let service = SigningService()
                    service.transportFactory = { _ in transport }
                    return try service.signDigestInfo(digestInfo, pin: pin, expectedCertificateDER: certificate)
                }.value
                await session.close()
                return signature
            } catch {
                await session.close(error: error)
                throw error
            }
        } onCancel: {
            Task { @MainActor in session.finish(error: CancellationError()) }
        }
    }
}
