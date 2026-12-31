import Foundation
import Observation
import MoldSignKit

/// The computer's view of its phone for SwiftUI: the core's `PhoneSignerComputerController` (the GNOME app
/// drives the same one, and its tests cover the rules), observed. The optional
/// document preview is independent of signing and never receives a PIN.
@MainActor @Observable
final class PhoneSignerComputer {
    typealias Connection = PhoneSignerComputerController.Connection

    /// The connection sheet: a code to scan, then digits to type on the phone.
    struct Pairing: Equatable {
        typealias Stage = PhoneSignerComputerController.Pairing.Stage
        /// Nil when this Mac could not create its identity key; the sheet then shows `failed`.
        let url: URL?
        var stage: Stage
    }

    /// Most recently used first.
    private(set) var phones: [PhoneSignerPeer] = []
    private(set) var connection: Connection = .off
    /// The card announced by the connected phone; while searching, the one it announced last time.
    private(set) var certificate: SigningService.CertificateSummary?
    /// The USB token that holds `certificate`; nil: an identity card.
    private(set) var tokenFamily: TokenFamily?
    /// Where the phone is with the request in flight.
    private(set) var stage: PhoneSignerStage?
    private(set) var pairing: Pairing?
    // Settings and the workspace can both be visible. Only the requesting
    // window should present the pairing code or dismiss it.
    private(set) var pairingInSettings = false

    var phone: PhoneSignerPeer? { phones.first }
    var canSign: Bool { connection == .connected && certificate != nil }
    /// The authenticated link, for the document signer.
    var liveSession: PhoneSignerComputerSession? { controller.liveSession }

    let preview = PhoneIdentityPreview()
    @ObservationIgnored private weak var previewSession: PhoneSignerComputerSession?

    func session(for selection: PhoneIdentityPreview.Card) -> PhoneSignerComputerSession? {
        guard preview.card == selection, let liveSession, liveSession === previewSession,
              liveSession.isOpen, liveSession.certificate == selection.certificate.der,
              liveSession.phoneKey == phone?.key, pairing == nil else { return nil }
        return liveSession
    }

    @ObservationIgnored private let controller: PhoneSignerComputerController
    /// Screenshots only (MSIGN_DEMO_PAIRING): a sheet without a phone, which the controller does not know about.
    @ObservationIgnored private var screenshotPairing: Pairing?

    init() {
        controller = PhoneSignerComputerController(store: KeychainPeerStore(), central: { PhoneSignerScanner() },
                                                   computerName: Self.computerName,
                                                   home: { block in DispatchQueue.main.async(execute: block) })
        controller.onChange = { [weak self] in MainActor.assumeIsolated { self?.update() } }
        update()
        #if DEBUG
        // Screenshots: MSIGN_DEMO_PAIRING shows the digits step of the connection sheet without a phone.
        switch ProcessInfo.processInfo.environment["MSIGN_DEMO_PAIRING"] {
        case "code"?: screenshotPairing = Pairing(url: nil, stage: .code(phone: "iPhone", code: "482913", attemptsLeft: nil))
        case "wrong"?: screenshotPairing = Pairing(url: nil, stage: .code(phone: "iPhone", code: "482913", attemptsLeft: 2))
        default: break
        }
        update()
        #endif
    }

    #if DEBUG
    /// Screen tests only: the panel of a phone, without Bluetooth, the keychain or a paired session.
    func showForScreenTest(_ certificate: SigningService.CertificateSummary, token: TokenFamily?, connected: Bool, stage: PhoneSignerStage? = nil) {
        phones = [PhoneSignerPeer(key: Data([4]), name: "Telefon", certificate: certificate.der, token: token)]
        connection = connected ? .connected : .searching
        self.certificate = certificate
        tokenFamily = token
        self.stage = stage
    }
    #endif

    static var computerName: String { Host.current().localizedName ?? "Mac" }

    /// The owner chose "Phone" on the Sign screen (or left it). Bluetooth is used only while that holds.
    func setWanted(_ wanted: Bool) { controller.setWanted(wanted) }
    func report(_ stage: PhoneSignerStage?) { controller.report(stage) }
    func beginPairing(inSettings: Bool = false) {
        guard pairing == nil || pairingInSettings == inSettings else { return }
        pairingInSettings = inSettings
        screenshotPairing = nil
        controller.beginPairing()
    }
    func endPairing() {
        screenshotPairing = nil
        controller.endPairing()
        update()
    }
    func forget(_ phone: PhoneSignerPeer) { controller.forget(phone) }

    @discardableResult func forgetCard(certID: String) -> Bool {
        if preview.card?.certificate.sha1Hex == certID.lowercased() { preview.clear() }
        return controller.forgetCard(certID: certID)
    }

    private func update() {
        phones = controller.phones
        connection = controller.connection
        certificate = controller.certificate
        tokenFamily = controller.tokenFamily
        stage = controller.stage
        pairing = controller.pairing.map { Pairing(url: $0.url, stage: $0.stage) } ?? screenshotPairing
        // Never unlock using the cached certificate shown while reconnecting. A USB token has no document to
        // show and is never registered as an identity card.
        guard tokenFamily == nil, let current = liveSession, current.isOpen, let certificate,
              current.phoneKey == phone?.key, current.certificate == certificate.der,
              pairing == nil else {
            previewSession = nil
            preview.connect(nil)
            return
        }
        if previewSession !== current || preview.card?.certificate.der != certificate.der
            || preview.card?.supportsImport != current.supportsPreview {
            previewSession = current
            preview.connect(.init(id: UUID(), certificate: certificate, supportsImport: current.supportsPreview))
        }
    }
}

/// The Keychain store (shared with the iPhone) as the controller's storage.
private final class KeychainPeerStore: PhoneSignerPeerStoring {
    private let store = PhoneSignerKeyStore()
    var peers: [PhoneSignerPeer] { store.peers }
    func save(_ peers: [PhoneSignerPeer]) { store.save(peers) }
    func identity() -> PhoneSignerIdentityKey? { store.identity() }
    func reset() { store.reset() }
}

/// Builds the document on the computer and asks the connected phone for the card signature.
/// One agent request on the phone, followed from the Mac's side: whether the phone's owner approved it
/// (the phone asks for the card, or the signature is here) and whether the document is finished.
final class PhoneAgentRequestWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var approval = false
    private var done = false

    var isApproved: Bool { lock.withLock { approval } }
    var isFinished: Bool { lock.withLock { done } }

    func reached(_ stage: PhoneSignerStage?) {
        if stage == .waitingForCard || stage == .signing { approved() }
    }
    func approved() { lock.withLock { approval = true } }
    func finish() { lock.withLock { done = true } }
}

struct PhoneDocumentSigner: DocumentSigning {
    let service: SigningService
    let session: PhoneSignerComputerSession
    let certificate: Data
    let batch: PhoneSignerBatch
    let stage: @Sendable (PhoneSignerStage?) -> Void

    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary?,
              progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL {
        guard expectedCertificate?.der == certificate else { throw CardError.cardChanged }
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
                                             appearance: item.stamp, reason: StampPreferences.reason, progress: progress,
                                             remoteSignature: remote)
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
