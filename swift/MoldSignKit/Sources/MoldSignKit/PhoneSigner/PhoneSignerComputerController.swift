import Foundation

/// What this computer's Bluetooth allows.
public enum PhoneSignerRadio: Equatable, Sendable { case unknown, ready, poweredOff, unauthorized, unsupported }

/// Computer side of the Bluetooth profile (spec/phone-signer.md §4): finds phones that offer the
/// phone-signer service and hands each connected one over as a link. Which phone is the owner's is decided
/// above, by the handshake. The callbacks may arrive on any thread.
public protocol PhoneSignerScanning: AnyObject {
    var radioChanged: ((PhoneSignerRadio) -> Void)? { get set }
    /// A phone whose characteristics are ready; nothing about it is trusted yet. The string names the
    /// device for `ignore`.
    var connected: ((PhoneSignerCarrierLink, String) -> Void)? { get set }
    /// Scan and connect to one phone at a time. Bluetooth is used only between `start` and `stop`.
    func start()
    func stop()
    /// A fresh QR code invites phones that previously declined an automatic reconnect.
    func resetDiscoveryBackoff()
    /// This phone did not complete the handshake: do not connect to it again before `seconds` pass.
    func ignore(_ phone: String, for seconds: TimeInterval)
}

/// This computer's long-term key and the phones it is paired with.
public protocol PhoneSignerPeerStoring: AnyObject {
    var peers: [PhoneSignerPeer] { get }
    func save(_ peers: [PhoneSignerPeer])
    /// The key, created on first use. Nil when the protected storage of this device refuses.
    func identity() -> PhoneSignerIdentityKey?
    /// Forgets the key and every phone: a later pairing starts from a fresh key.
    func reset()
}

/// The computer's view of its phone without any UI toolkit: the paired devices, the live link and the card
/// the phone signs with. Nothing here holds a PIN; the computer only ever receives finished signatures
/// (spec/phone-signer.md). The GNOME app drives it, and the Mac app observes it through an `@Observable` wrapper.
///
/// Every member is used on one thread, the one `home` runs its blocks on (the UI thread). `onChange` is
/// called there too.
public final class PhoneSignerComputerController: @unchecked Sendable {
    public enum Connection: Equatable, Sendable { case off, searching, connected, bluetoothOff, bluetoothDenied, unsupported }

    /// The connection dialog: a code to scan, then digits to type on the phone.
    public struct Pairing: Equatable, Sendable {
        public enum Stage: Equatable, Sendable {
            case waiting
            /// A phone scanned the code: its owner types `code` there. `attemptsLeft` after a wrong one.
            case code(phone: String, code: String, attemptsLeft: Int?)
            case connected(String)
            case expired
            case failed
        }
        /// Nil when this computer could not create its identity key; the stage is then `failed`.
        public let url: URL?
        public fileprivate(set) var stage: Stage
    }

    /// Most recently used first.
    public private(set) var phones: [PhoneSignerPeer]
    public private(set) var connection: Connection = .off
    /// The card announced by the connected phone; while searching, the one it announced last time.
    public private(set) var certificate: SigningService.CertificateSummary?
    /// The USB token that holds `certificate`; nil: an identity card, or a phone too old to say. Kept apart from the
    /// summary, whose token flags belong to tokens in this computer's readers.
    public private(set) var tokenFamily: TokenFamily?
    /// Where the phone is with the request in flight.
    public private(set) var stage: PhoneSignerStage?
    public private(set) var pairing: Pairing?
    public var onChange: (() -> Void)?

    public var phone: PhoneSignerPeer? { phones.first }
    public var canSign: Bool { connection == .connected && certificate != nil }
    /// The authenticated link, for the document signer.
    public var liveSession: PhoneSignerComputerSession? { connection == .connected ? session : nil }

    private let store: PhoneSignerPeerStoring
    private let makeCentral: () -> PhoneSignerScanning
    private let computerName: String
    private let pairingLifetime: TimeInterval
    private let home: (@escaping () -> Void) -> Void
    private var central: PhoneSignerScanning?
    private var session: PhoneSignerComputerSession?
    private var handshake: PhoneSignerComputerPairing?
    private var wanted = false
    /// Exactly one pending handshake. Late completions must not affect a new scan.
    private var connectingLink: PhoneSignerCarrierLink?
    private var radio = PhoneSignerRadio.unknown
    private var expiry: Task<Void, Never>?
    /// Counts connection dialogs, so a handshake that outlives its dialog cannot finish the next one.
    private var pairingRound = 0
    /// Links that broke before a phone was recognised, per phone: the next try waits a little longer.
    private var misses: [String: Int] = [:]

    /// - Parameters:
    ///   - central: creates the Bluetooth side on first use, so nothing touches Bluetooth before the owner asks.
    ///   - home: runs a block on the thread that owns this object.
    public init(store: PhoneSignerPeerStoring, central: @escaping () -> PhoneSignerScanning, computerName: String,
                pairingLifetime: TimeInterval = PhoneSignerPairingOffer.lifetime,
                home: @escaping (@escaping () -> Void) -> Void) {
        self.store = store
        makeCentral = central
        self.computerName = computerName
        self.pairingLifetime = pairingLifetime
        self.home = home
        phones = store.peers
        restoreCachedCertificate()
    }

    /// The owner chose "Phone" on the Sign screen (or left it). Bluetooth is used only while that holds.
    public func setWanted(_ wanted: Bool) {
        self.wanted = wanted
        refresh()
    }

    public func report(_ stage: PhoneSignerStage?) {
        guard self.stage != stage else { return }
        self.stage = stage
        onChange?()
    }

    // MARK: Pairing

    public func beginPairing() {
        stopPairing()
        pairingRound += 1
        guard let identity = store.identity() else {
            pairing = Pairing(url: nil, stage: .failed)
            refresh()
            return
        }
        let handshake = PhoneSignerComputerPairing(identity: identity, computerName: computerName)
        self.handshake = handshake
        pairing = Pairing(url: handshake.pairing.url, stage: .waiting)
        // The phone about to scan may have just refused our automatic reconnect.
        // Only a new offer clears the discovery delay. Code checks still apply.
        cancelHandshake()
        session?.close()
        session = nil
        restoreCachedCertificate()
        stage = nil
        misses.removeAll()
        central?.resetDiscoveryBackoff()
        let round = pairingRound, lifetime = pairingLifetime, home = home
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled else { return }
            home {
                guard let self, self.pairingRound == round, self.pairing?.stage == .waiting else { return }
                self.cancelHandshake()
                self.handshake = nil
                self.pairing?.stage = .expired
                self.refresh()
            }
        }
        refresh()
    }

    public func endPairing() {
        stopPairing()
        refresh()
    }

    private func stopPairing() {
        expiry?.cancel()
        expiry = nil
        if handshake != nil { cancelHandshake() }
        handshake = nil
        pairing = nil
    }

    private func cancelHandshake() {
        let link = connectingLink
        connectingLink = nil
        link?.close()
    }

    public func forget(_ phone: PhoneSignerPeer) {
        phones.removeAll { $0.key == phone.key }
        if session?.phoneKey == phone.key { session?.close() }
        if phones.isEmpty {
            // A later pairing starts from a fresh key: nothing links it to the forgotten phone.
            store.reset()
            certificate = nil
        } else {
            store.save(phones)
            if session == nil { restoreCachedCertificate() }
        }
        refresh()
    }

    /// Remove this card from every phone's history. Its live announcement can still
    /// be used for signing until the phone changes cards or disconnects.
    @discardableResult public func forgetCard(certID: String) -> Bool {
        let id = certID.lowercased()
        func removeMatches(from peers: inout [PhoneSignerPeer]) -> Bool {
            var changed = false
            for i in peers.indices {
                guard let der = peers[i].certificate,
                      SigningService.CertificateSummary(der: der).sha1Hex == id else { continue }
                peers[i].certificate = nil
                changed = true
            }
            return changed
        }

        // Scrub the display even if persistence fails. Check storage independently
        // so a retry still finds a certificate that is already gone from memory.
        let changed = removeMatches(from: &phones)
        let stale = certificate?.sha1Hex == id && liveSession == nil
        if stale { restoreCachedCertificate() }
        defer { if changed || stale { onChange?() } }
        var stored = store.peers
        guard removeMatches(from: &stored) else { return true }
        store.save(stored)
        return store.peers == stored
    }

    private func restoreCachedCertificate() {
        tokenFamily = phone?.tokenFamily
        guard certificate?.der != phone?.certificate else { return }
        certificate = phone?.certificate.map { SigningService.CertificateSummary(der: $0) }
    }

    // MARK: Link

    private func refresh() {
        defer { onChange?() }
        let active = handshake != nil || (wanted && !phones.isEmpty)
        guard active else {
            central?.stop()
            cancelHandshake()
            session?.close()
            session = nil
            restoreCachedCertificate()
            stage = nil
            connection = .off
            return
        }
        if central == nil {
            let created = makeCentral()
            let home = home
            created.radioChanged = { [weak self] value in home { self?.radioChanged(value) } }
            created.connected = { [weak self] link, phone in
                home {
                    guard let self else { return link.close() }
                    self.candidate(link, phone: phone)
                }
            }
            central = created
        }
        central?.start()
        if session == nil { connection = idle }
    }

    private var idle: Connection {
        switch radio {
        case .poweredOff: return .bluetoothOff
        case .unauthorized: return .bluetoothDenied
        case .unsupported: return .unsupported
        default: return .searching
        }
    }

    private func radioChanged(_ value: PhoneSignerRadio) {
        radio = value
        guard session == nil, connection != .off else { return }
        connection = idle
        onChange?()
    }

    /// A phone offering the service is connected. The handshake decides whether it is ours.
    private func candidate(_ link: PhoneSignerCarrierLink, phone id: String) {
        guard session == nil, connectingLink == nil else { return link.close() }
        if let handshake, pairing?.stage == .waiting {
            pair(link, phone: id, handshake: handshake)
            return
        }
        guard handshake == nil, wanted, !phones.isEmpty, let identity = store.identity() else { return link.close() }
        connectingLink = link
        let known = phones, name = computerName, home = home
        Task { [weak self] in
            var refused = 0
            var opened: PhoneSignerComputerSession?
            for phone in known where link.isOpen {
                do {
                    opened = try await PhoneSignerComputerSession.open(link: link, identity: identity, phone: phone,
                                                                       computerName: name)
                    break
                } catch is PhoneSignerHandshakeFailure {
                    refused += 1   // another phone, or one that no longer knows this computer
                } catch {
                    break
                }
            }
            let session = opened, stranger = refused == known.count
            home {
                guard let self, self.connectingLink === link else {
                    session?.close()
                    return link.close()
                }
                self.connectingLink = nil
                if let session {
                    // The owner left "Phone" or asked for a connection code while the handshake ran.
                    guard self.wanted, self.handshake == nil, self.session == nil else { return session.close() }
                    self.misses[id] = nil
                    self.adopt(session)
                    self.onChange?()
                    return
                }
                link.close()
                if stranger {
                    // It answered for every phone this computer knows and is none of them.
                    self.central?.ignore(id, for: 300)
                } else {
                    // The link broke or the phone was not ready (app just opened, Bluetooth hiccup): try
                    // again soon, and more slowly if it keeps happening.
                    let count = self.misses[id, default: 0]
                    self.misses[id] = count + 1
                    self.central?.ignore(id, for: min(1.5 * pow(2, Double(count)), 120))
                }
            }
        }
    }

    private func pair(_ link: PhoneSignerCarrierLink, phone id: String, handshake: PhoneSignerComputerPairing) {
        connectingLink = link
        let round = pairingRound, name = computerName, home = home
        Task { [weak self] in
            let outcome: Result<PhoneSignerComputerSession, Error>
            do {
                outcome = .success(try await PhoneSignerComputerSession.pair(
                    link: link, pairing: handshake, computerName: name) { [weak self] phone, code, attemptsLeft in
                    await withCheckedContinuation { (shown: CheckedContinuation<Void, Never>) in
                        home { [weak self] in
                            self?.show(code: code, phone: phone, attemptsLeft: attemptsLeft, round: round)
                            shown.resume()
                        }
                    }
                })
            } catch {
                outcome = .failure(error)
            }
            home {
                guard let self, self.connectingLink === link else {
                    if case .success(let session) = outcome { session.close() }
                    return link.close()
                }
                self.connectingLink = nil
                switch outcome {
                case .success(let session):
                    // Cancelled here at the last moment, or another code is already on screen.
                    guard self.pairing != nil, self.pairingRound == round else { return session.close() }
                    self.expiry?.cancel()
                    self.handshake = nil
                    self.misses[id] = nil
                    self.adopt(session)
                    self.pairing?.stage = .connected(session.phoneName)
                    self.onChange?()
                case .failure:
                    link.close()
                    guard self.pairing != nil, self.pairingRound == round else { return }
                    if self.pairing?.stage == .waiting {
                        // Not the phone that scanned this code, or not yet: look again in a moment.
                        self.central?.ignore(id, for: 3)
                    } else {
                        // A phone saw the digits and did not finish: this scanned code is spent.
                        self.handshake = nil
                        self.pairing?.stage = .failed
                        self.refresh()
                    }
                }
            }
        }
    }

    /// Only a phone that scanned this computer's code gets this far.
    private func show(code: String, phone: String, attemptsLeft: Int?, round: Int) {
        guard pairing != nil, handshake != nil, pairingRound == round else { return }
        pairing?.stage = .code(phone: phone, code: code, attemptsLeft: attemptsLeft)
        onChange?()
    }

    private func adopt(_ session: PhoneSignerComputerSession) {
        self.session = session
        connection = .connected
        identityChanged(of: session)
        let home = home
        session.observe(identityChanged: { [weak self, weak session] _ in
            home {
                guard let self, let session, self.session === session else { return }
                self.identityChanged(of: session)
                self.onChange?()
            }
        }, ended: { [weak self, weak session] in
            home {
                guard let self, let session, self.session === session else { return }
                self.session = nil
                self.restoreCachedCertificate()
                self.stage = nil
                if self.connection == .connected { self.connection = self.idle }
                self.onChange?()
            }
        })
    }

    private func identityChanged(of session: PhoneSignerComputerSession) {
        let (der, token) = session.announcement
        var peer = phones.first { $0.key == session.phoneKey } ?? PhoneSignerPeer(key: session.phoneKey, name: session.phoneName)
        peer.name = session.phoneName
        // A repeated announcement on this link must not cache a forgotten card again.
        if phone?.key != peer.key || certificate?.der != der { peer.certificate = der }
        // An app updated on the phone names the token for a card it announced before.
        peer.token = peer.certificate == nil ? nil : token?.rawValue
        certificate = der.map { SigningService.CertificateSummary(der: $0) }
        tokenFamily = token
        phones.removeAll { $0.key == peer.key }
        phones.insert(peer, at: 0)
        store.save(phones)
    }
}

// MARK: What the screens show

/// What the Sign screen shows in place of the card reader's cards while "Phone" is chosen.
public struct PhoneSignerPanel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// No phone is paired yet: what the feature is and one button.
        case intro
        /// A paired phone is not in reach or its app is closed.
        case searching
        /// The phone is connected and has no card chosen.
        case chooseCard
        /// The phone is connected and announced its card: documents can be signed.
        case connected
        case bluetoothOff, bluetoothDenied, noBluetooth
    }

    public let kind: Kind
    /// Name of the phone the line is about; empty for `intro`.
    public let phone: String
    /// The phone's card; while searching, the one it announced last time.
    public let certificate: SigningService.CertificateSummary?
    /// The USB token to draw instead of an identity card.
    public let token: TokenFamily?

    public var canSign: Bool { kind == .connected }

    public init(kind: Kind, phone: String = "", certificate: SigningService.CertificateSummary? = nil,
                token: TokenFamily? = nil) {
        self.kind = kind
        self.phone = phone
        self.certificate = certificate
        self.token = certificate == nil ? nil : token
    }

    public init(_ computer: PhoneSignerComputerController) {
        let phone = computer.phone?.name ?? ""
        guard !computer.phones.isEmpty else {
            self.init(kind: .intro)
            return
        }
        switch computer.connection {
        case .bluetoothOff: self.init(kind: .bluetoothOff, phone: phone)
        case .bluetoothDenied: self.init(kind: .bluetoothDenied, phone: phone)
        case .unsupported: self.init(kind: .noBluetooth, phone: phone)
        case .connected:
            if let card = computer.certificate {
                self.init(kind: .connected, phone: phone, certificate: card, token: computer.tokenFamily)
            }
            else { self.init(kind: .chooseCard, phone: phone) }
        case .off, .searching: self.init(kind: .searching, phone: phone, certificate: computer.certificate, token: computer.tokenFamily)
        }
    }
}

/// What the connection dialog shows.
public struct PhoneSignerPairingView: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The code to scan with the phone's camera.
        case scan
        /// The digits to type on the phone.
        case code
        /// The phone is paired: the dialog closes.
        case done
        case expired, failed
        /// This computer could not create or protect its key.
        case unavailable
        case bluetoothOff, bluetoothDenied, noBluetooth
    }

    public let kind: Kind
    public let url: URL?
    public let phone: String
    public let code: String
    public let attemptsLeft: Int?

    /// The six digits in two groups, easier to read across a desk: "121 052".
    public var spacedCode: String { code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code }

    public init(kind: Kind, url: URL? = nil, phone: String = "", code: String = "", attemptsLeft: Int? = nil) {
        self.kind = kind
        self.url = url
        self.phone = phone
        self.code = code
        self.attemptsLeft = attemptsLeft
    }

    /// Nil when no connection dialog is wanted.
    public init?(_ computer: PhoneSignerComputerController) {
        guard let pairing = computer.pairing else { return nil }
        switch pairing.stage {
        case .failed: self.init(kind: pairing.url == nil ? .unavailable : .failed)
        case .expired: self.init(kind: .expired)
        case .connected(let phone): self.init(kind: .done, phone: phone)
        case .code(let phone, let code, let attemptsLeft):
            self.init(kind: .code, url: pairing.url, phone: phone, code: code, attemptsLeft: attemptsLeft)
        case .waiting:
            // A code nobody can answer is worse than saying why: Bluetooth comes first while waiting.
            switch computer.connection {
            case .bluetoothOff: self.init(kind: .bluetoothOff)
            case .bluetoothDenied: self.init(kind: .bluetoothDenied)
            case .unsupported: self.init(kind: .noBluetooth)
            default: self.init(kind: .scan, url: pairing.url)
            }
        }
    }
}
