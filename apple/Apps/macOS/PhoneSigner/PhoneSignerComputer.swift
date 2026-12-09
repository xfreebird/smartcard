import Foundation
import Observation
import MoldSignKit

/// The computer's view of its phone: the paired devices, the live link and the card the phone signs with.
/// Nothing here holds a PIN; the computer only ever receives finished signatures (spec/phone-signer.md).
@MainActor @Observable
final class PhoneSignerComputer {
    enum Connection: Equatable { case off, searching, connected, bluetoothOff, bluetoothDenied, unsupported }

    /// The connection sheet: a code to scan, then digits to type on the phone.
    struct Pairing: Identifiable, Equatable {
        enum Stage: Equatable {
            case waiting
            /// A phone scanned the code: its owner types `code` there. `attemptsLeft` after a wrong one.
            case code(phone: String, code: String, attemptsLeft: Int?)
            case connected(String)
            case expired
            case failed
        }
        let id = UUID()
        /// Nil when this Mac could not create its identity key; the sheet then shows `failed`.
        let url: URL?
        var stage: Stage = .waiting
    }

    /// Most recently used first.
    private(set) var phones: [PhoneSignerPeer]
    private(set) var connection: Connection = .off
    /// The card announced by the connected phone; while searching, the one it announced last time.
    private(set) var certificate: SigningService.CertificateSummary?
    /// Where the phone is with the request in flight.
    private(set) var stage: PhoneSignerStage?
    private(set) var pairing: Pairing?

    var phone: PhoneSignerPeer? { phones.first }
    var canSign: Bool { connection == .connected && certificate != nil }
    /// The authenticated link, for the document signer.
    var liveSession: PhoneSignerComputerSession? { connection == .connected ? session : nil }

    @ObservationIgnored private let store = PhoneSignerKeyStore()
    @ObservationIgnored private var central: PhoneSignerCentral?
    @ObservationIgnored private var session: PhoneSignerComputerSession?
    @ObservationIgnored private var handshake: PhoneSignerComputerPairing?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var connecting = false
    @ObservationIgnored private var availability = PhoneSignerBluetooth.Availability.unknown
    @ObservationIgnored private var expiry: Task<Void, Never>?
    /// The link of the phone that is typing the code; closing it withdraws the pairing.
    @ObservationIgnored private var pairingLink: BluetoothRecordLink?
    /// Links that broke before a phone was recognised, per phone: the next try waits a little longer.
    @ObservationIgnored private var misses: [UUID: Int] = [:]

    init() {
        phones = store.peers
        certificate = phones.first?.certificate.map { SigningService.CertificateSummary(der: $0) }
        #if DEBUG
        // Screenshots: MSIGN_DEMO_PAIRING shows the digits step of the connection sheet without a phone.
        switch ProcessInfo.processInfo.environment["MSIGN_DEMO_PAIRING"] {
        case "code"?: pairing = Pairing(url: nil, stage: .code(phone: "iPhone", code: "482913", attemptsLeft: nil))
        case "wrong"?: pairing = Pairing(url: nil, stage: .code(phone: "iPhone", code: "482913", attemptsLeft: 2))
        default: break
        }
        #endif
    }

    static var computerName: String { Host.current().localizedName ?? "Mac" }

    /// The owner chose "Phone" on the Sign screen (or left it). Bluetooth is used only while that holds.
    func setWanted(_ wanted: Bool) {
        self.wanted = wanted
        refresh()
    }

    func report(_ stage: PhoneSignerStage?) { self.stage = stage }

    // MARK: Pairing

    func beginPairing() {
        endPairing()
        guard let identity = store.identity() else {
            pairing = Pairing(url: nil, stage: .failed)
            return
        }
        let handshake = PhoneSignerComputerPairing(identity: identity, computerName: Self.computerName)
        self.handshake = handshake
        pairing = Pairing(url: handshake.pairing.url)
        // The single Bluetooth connection must be free for the phone that scans the code.
        session?.close()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PhoneSignerPairingOffer.lifetime))
            guard !Task.isCancelled, let self, self.pairing?.stage == .waiting else { return }
            self.handshake = nil
            self.pairing?.stage = .expired
            self.refresh()
        }
        refresh()
    }

    func endPairing() {
        expiry?.cancel()
        expiry = nil
        handshake = nil
        pairing = nil
        pairingLink?.close()
        pairingLink = nil
        refresh()
    }

    func forget(_ phone: PhoneSignerPeer) {
        phones.removeAll { $0.key == phone.key }
        if session?.phoneKey == phone.key { session?.close() }
        if phones.isEmpty {
            // A later pairing starts from a fresh key: nothing links it to the forgotten phone.
            store.reset()
            certificate = nil
        } else {
            store.save(phones)
            if session == nil { certificate = phones.first?.certificate.map { SigningService.CertificateSummary(der: $0) } }
        }
        refresh()
    }

    // MARK: Link

    private func refresh() {
        let active = handshake != nil || (wanted && !phones.isEmpty)
        guard active else {
            central?.stop()
            session?.close()
            session = nil
            stage = nil
            connection = .off
            return
        }
        if central == nil {
            central = PhoneSignerCentral(availabilityChanged: { [weak self] value in
                Task { @MainActor in self?.availabilityChanged(value) }
            }, connected: { [weak self] link, phone in
                Task { @MainActor in
                    guard let self else { return link.close() }
                    await self.candidate(link, phone: phone)
                }
            })
        }
        central?.start()
        if session == nil { connection = idle }
    }

    private var idle: Connection {
        switch availability {
        case .poweredOff: return .bluetoothOff
        case .unauthorized: return .bluetoothDenied
        case .unsupported: return .unsupported
        default: return .searching
        }
    }

    private func availabilityChanged(_ value: PhoneSignerBluetooth.Availability) {
        availability = value
        if session == nil, connection != .off { connection = idle }
    }

    /// A phone offering the service is connected. The handshake decides whether it is ours.
    private func candidate(_ link: BluetoothRecordLink, phone id: UUID) async {
        guard session == nil, !connecting else { return link.close() }
        connecting = true
        defer { connecting = false }
        if let handshake, pairing?.stage == .waiting {
            await pair(link, phone: id, handshake: handshake)
            return
        }
        guard handshake == nil, wanted, let identity = store.identity() else { return link.close() }
        var refused = 0
        for phone in phones where link.isOpen {
            do {
                adopt(try await PhoneSignerComputerSession.open(link: link, identity: identity, phone: phone,
                                                                computerName: Self.computerName))
                misses[id] = nil
                return
            } catch is PhoneSignerHandshakeFailure {
                refused += 1   // another phone, or one that no longer knows this computer
            } catch {
                break
            }
        }
        link.close()
        if refused == phones.count {
            // It answered for every phone this computer knows and is none of them.
            central?.ignore(id, for: 300)
        } else {
            // The link broke or the phone was not ready (app just opened, Bluetooth hiccup): try again
            // soon, and more slowly if it keeps happening.
            let count = misses[id, default: 0]
            misses[id] = count + 1
            central?.ignore(id, for: min(1.5 * pow(2, Double(count)), 120))
        }
    }

    private func pair(_ link: BluetoothRecordLink, phone id: UUID, handshake: PhoneSignerComputerPairing) async {
        pairingLink = link
        defer { if pairingLink === link { pairingLink = nil } }
        do {
            let session = try await PhoneSignerComputerSession.pair(
                link: link, pairing: handshake, computerName: Self.computerName) { [weak self] name, code, attemptsLeft in
                await self?.show(code: code, phone: name, attemptsLeft: attemptsLeft)
            }
            guard pairing != nil else { return session.close() }   // cancelled here at the last moment
            expiry?.cancel()
            self.handshake = nil
            misses[id] = nil
            adopt(session)
            pairing?.stage = .connected(session.phoneName)
        } catch {
            link.close()
            if pairing?.stage == .waiting {
                // Not the phone that scanned this code, or not yet: look again in a moment.
                central?.ignore(id, for: 3)
            } else if pairing != nil {
                // A phone saw the digits and did not finish: this scanned code is spent.
                self.handshake = nil
                pairing?.stage = .failed
                refresh()
            }
        }
    }

    /// Only a phone that scanned this computer's code gets this far.
    private func show(code: String, phone: String, attemptsLeft: Int?) {
        guard pairing != nil, handshake != nil else { return }
        pairing?.stage = .code(phone: phone, code: code, attemptsLeft: attemptsLeft)
    }

    private func adopt(_ session: PhoneSignerComputerSession) {
        self.session = session
        connection = .connected
        identityChanged(session.certificate, of: session)
        session.observe(identityChanged: { [weak self, weak session] certificate in
            Task { @MainActor in
                guard let self, let session, self.session === session else { return }
                self.identityChanged(certificate, of: session)
            }
        }, ended: { [weak self, weak session] in
            Task { @MainActor in
                guard let self, let session, self.session === session else { return }
                self.session = nil
                self.stage = nil
                if self.connection == .connected { self.connection = self.idle }
            }
        })
    }

    private func identityChanged(_ der: Data?, of session: PhoneSignerComputerSession) {
        certificate = der.map { SigningService.CertificateSummary(der: $0) }
        var peer = phones.first { $0.key == session.phoneKey } ?? PhoneSignerPeer(key: session.phoneKey, name: session.phoneName)
        peer.name = session.phoneName
        peer.certificate = der
        phones.removeAll { $0.key == peer.key }
        phones.insert(peer, at: 0)
        store.save(phones)
    }
}

/// Builds the document on the computer and asks the connected phone for the card signature.
struct PhoneDocumentSigner: DocumentSigning {
    let service: SigningService
    let session: PhoneSignerComputerSession
    let certificate: Data
    let batch: PhoneSignerBatch
    let stage: @Sendable (PhoneSignerStage?) -> Void

    func sign(_ item: SignItem, pin: String, reader: String, certificateSHA1: String,
              progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL {
        let scoped = item.url.startAccessingSecurityScopedResource()
        defer { if scoped { item.url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let place = batch.next()
        let operation = Task.detached {
            try Task.checkCancellation()
            let output = CoreDocumentSigner.outputURL(for: item.url, format: item.format)
            let remote: (Data) throws -> Data = { digestInfo in
                defer { stage(nil) }
                let request = PhoneSignerSignRequest(batch: place.batch, index: place.index, documents: place.documents,
                                                     certificateSHA256: certificate.sha256().hexString,
                                                     digestInfo: digestInfo)
                return try session.signAndWait(request, certificateDER: certificate) { stage($0) }
            }
            let signed: Data
            if let format = item.format.xades {
                signed = try service.signXAdES(files: [item.url], format: format, certificateDER: certificate,
                                               progress: progress, remoteSignature: remote)
            } else {
                signed = try service.signPDF(Data(contentsOf: item.url), certificateDER: certificate,
                                             appearance: item.stamp, progress: progress, remoteSignature: remote)
            }
            progress(.writing)
            try Task.checkCancellation()
            try signed.write(to: output, options: .withoutOverwriting)
            return output
        }
        return try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
            session.cancelPending()
        }
    }
}
