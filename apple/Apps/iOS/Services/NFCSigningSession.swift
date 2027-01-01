import Foundation
@preconcurrency import CoreNFC
import MoldSignKit
import Security

enum NFCSigningError: LocalizedError {
    case unavailable, connectionLost, multipleCards, busy
    /// The system refused the sheet before any card was reached (it was still closing another one).
    case systemBusy
    var errorDescription: String? {
        switch self {
        case .unavailable: return L10n.text(.nfc_unavailable)
        case .connectionLost: return L10n.text(.nfc_connection_lost)
        case .multipleCards: return L10n.text(.nfc_one_card)
        case .busy, .systemBusy: return L10n.text(.nfc_busy)
        }
    }
}

/// The system needs a short pause between NFC sheets, even for different operations.
@MainActor
enum NFCSheetTiming {
    private static var lastClosed: Date?
    static var elapsed: TimeInterval? { lastClosed.map { Date().timeIntervalSince($0) } }
    static func didClose() { lastClosed = Date() }
}

/// Owns one foreground NFC sheet and one card. It never chooses a connected USB reader.
@MainActor
final class NFCSigningSession: NSObject, NFCTagReaderSessionDelegate {
    static var available: Bool { NFCReaderSession.readingAvailable }
    let diagnostics: NFCSessionDiagnostics
    private var session: NFCTagReaderSession?
    private var transport: NFCISO7816Transport?
    private var connecting = false
    private var connectingTag: NFCISO7816Tag?
    private var ending = false
    private var opened: CheckedContinuation<NFCISO7816Transport, Error>?
    private var closed: [CheckedContinuation<Void, Never>] = []
    private var shownAt: Date?

    init(purpose: String, sensitive: Bool = false) {
        diagnostics = NFCSessionDiagnostics(purpose: purpose, sensitive: sensitive)
        super.init()
    }

    static var sinceLastSheetClosed: TimeInterval? { NFCSheetTiming.elapsed }
    /// Seconds since this sheet was shown, while its card is connected and usable.
    var liveAge: TimeInterval? {
        guard session != nil, !ending, transport != nil, let shownAt else { return nil }
        return Date().timeIntervalSince(shownAt)
    }

    func show(message: String) {
        guard !ending else { return }
        session?.alertMessage = message
    }

    /// Shows the sheet and waits for one card. The system can refuse a sheet that follows another one too
    /// closely: that is waited out, and tried once more when it still happens. No card command is repeated
    /// by this, because no card was reached.
    func open(message: String) async throws -> NFCISO7816Transport {
        guard Self.available else { throw NFCSigningError.unavailable }
        guard session == nil else { throw NFCSigningError.busy }
        let wait = NFCBatchPlan.wait(sinceLastSheetClosed: Self.sinceLastSheetClosed)
        if wait > 0 {
            diagnostics.record("sheetPause")
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        do {
            return try await begin(message: message)
        } catch NFCSigningError.systemBusy {
            diagnostics.record("sheetRefusedRetry")
            try await Task.sleep(nanoseconds: UInt64(NFCBatchPlan.pause * 1_000_000_000))
            do { return try await begin(message: message) } catch NFCSigningError.systemBusy { throw NFCSigningError.busy }
        }
    }

    private func begin(message: String) async throws -> NFCISO7816Transport {
        guard session == nil else { throw NFCSigningError.busy }
        ending = false
        connecting = false
        diagnostics.record("sessionRequested")
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                opened = continuation
                guard let reader = NFCTagReaderSession(pollingOption: .iso14443, delegate: self, queue: .main) else {
                    opened = nil
                    continuation.resume(throwing: NFCSigningError.unavailable)
                    return
                }
                session = reader
                shownAt = Date()
                reader.alertMessage = message
                reader.begin()
            }
        } onCancel: {
            Task { @MainActor in self.finish(error: CancellationError()) }
        }
    }

    func finish(error: Error? = nil) {
        guard let session, !ending else { return }
        ending = true
        diagnostics.record(error == nil ? "cardStepComplete" : "operationFailed", error: error)
        transport?.invalidate(error ?? CancellationError())
        if let opened { self.opened = nil; opened.resume(throwing: error ?? CancellationError()) }
        if let error {
            session.invalidate(errorMessage: error is CancellationError ? L10n.text(.nfc_cancelled) : [AppModel.describe(error).message, AppModel.describe(error).recovery].filter { !$0.isEmpty }.joined(separator: " "))
        }
        else {
            session.alertMessage = L10n.text(.nfc_card_step_complete)
            session.invalidate()
        }
    }

    func close(error: Error? = nil) async {
        guard session != nil else { return }
        await withCheckedContinuation { continuation in
            closed.append(continuation)
            finish(error: error)
        }
    }

    nonisolated func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {
        Task { @MainActor in
            guard self.session === session else { return }
            self.diagnostics.record("sessionActive")
        }
    }
    nonisolated func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        Task { @MainActor in self.detect(tags, session: session) }
    }
    private func detect(_ tags: [NFCTag], session: NFCTagReaderSession) {
        guard self.session === session, !ending, !connecting, transport == nil else { return }
        guard tags.count == 1, case let .iso7816(tag) = tags[0] else {
            finish(error: NFCSigningError.multipleCards); return
        }
        connecting = true
        diagnostics.record("tagDetected")
        connectingTag = tag
        session.connect(to: tags[0]) { [weak self] error in
            Task { @MainActor in
                guard let self, self.session != nil, !self.ending, let tag = self.connectingTag else { return }
                self.connectingTag = nil
                if let error {
                    self.diagnostics.record("connectFailed", error: error)
                    DiagnosticLog.shared.record("nfc.connect-failed", ["code": .int((error as NSError).code)])
                    self.finish(error: NFCSigningError.connectionLost)
                    return
                }
                self.diagnostics.record("tagConnected")
                DiagnosticLog.shared.record("nfc.connected")
                let transport = NFCISO7816Transport(tag: tag, diagnostics: self.diagnostics) { [weak self] error in
                    Task { @MainActor in self?.finish(error: error) }
                }
                self.transport = transport
                let continuation = self.opened
                self.opened = nil
                continuation?.resume(returning: transport)
            }
        }
    }
    nonisolated func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        Task { @MainActor in
            guard self.session === session else { return }
            self.diagnostics.record("sessionInvalidated", error: error)
            NFCSheetTiming.didClose()
            let code = (error as NSError).code
            // The system's code for why the sheet closed, and whether a card had been reached: nothing of the card.
            DiagnosticLog.shared.record("nfc.ended", ["code": .int(code), "card": .bool(self.transport != nil),
                                                      "ours": .bool(self.ending)])
            // 203: the system is busy. Before a card was reached this only means "not yet".
            let refused = code == 203 && self.transport == nil && !self.connecting && !self.ending
            let failure: Error = code == 200 ? CancellationError() : refused ? NFCSigningError.systemBusy : NFCSigningError.connectionLost
            self.transport?.invalidate(failure)
            if let opened = self.opened { self.opened = nil; opened.resume(throwing: failure) }
            self.session = nil
            self.shownAt = nil
            self.connecting = false
            self.connectingTag = nil
            self.transport = nil
            let waiting = self.closed
            self.closed = []
            waiting.forEach { $0.resume() }
        }
    }
}

/// Synchronous adapter for the existing signing core; Core NFC callbacks stay on the main queue.
final class NFCISO7816Transport: CardTransport, @unchecked Sendable {
    let readerName = "Core NFC"
    /// What the card said of itself when it was selected (its historical bytes). It names the Romanian
    /// CEI before any command is sent, so that card is never asked another card's questions.
    let atr: Data?
    private let tag: NFCISO7816Tag
    private let diagnostics: NFCSessionDiagnostics?
    private let failed: @Sendable (Error) -> Void
    private let lock = NSLock()
    private var failure: Error?
    private var pending: BlockingCardCommand?
    init(tag: NFCISO7816Tag, diagnostics: NFCSessionDiagnostics?, failed: @escaping @Sendable (Error) -> Void) {
        self.tag = tag
        atr = tag.historicalBytes
        self.diagnostics = diagnostics
        self.failed = failed
    }
    func invalidate(_ error: Error) {
        lock.lock()
        if failure == nil { failure = error }
        let command = pending
        lock.unlock()
        command?.complete(.failure(error))
    }
    func disconnect() { invalidate(CancellationError()) }
    private func isCurrent(_ command: BlockingCardCommand) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failure == nil && pending === command
    }
    func transmit(_ apdu: Data) throws -> Data {
        guard !Thread.isMainThread else { throw NFCSigningError.busy }
        guard let request = NFCISO7816APDU(data: apdu) else { throw CardError.cardNotResponding }
        let command = BlockingCardCommand()
        lock.lock()
        if let failure { lock.unlock(); throw failure }
        guard pending == nil else { lock.unlock(); throw NFCSigningError.busy }
        pending = command
        lock.unlock()
        defer { lock.lock(); if pending === command { pending = nil }; lock.unlock() }
        DispatchQueue.main.async { [self] in
            guard isCurrent(command) else { return }
            diagnostics?.record("commandSent", instruction: apdu[1], secure: apdu[0] & 0x0C == 0x0C)
            tag.sendCommand(apdu: request) { data, sw1, sw2, error in
                self.diagnostics?.record("commandResponse", instruction: apdu[1], responseBytes: data.count,
                                         status: error == nil ? UInt16(sw1) << 8 | UInt16(sw2) : nil, error: error)
                if error != nil { command.complete(.failure(NFCSigningError.connectionLost)) }
                else { command.complete(.success(data + Data([sw1, sw2]))) }
            }
        }
        do {
            return try command.wait(until: .now() + 20, timeoutError: NFCSigningError.connectionLost)
        } catch {
            invalidate(error)
            failed(error)
            throw error
        }
    }
}

/// Lets the signing core finish its work with a card without ending the NFC connection, which the batch
/// keeps for the next document. The sheet's owner ends the connection.
final class NFCSharedTransport: CardTransport, @unchecked Sendable {
    private let base: NFCISO7816Transport
    init(_ base: NFCISO7816Transport) { self.base = base }
    var readerName: String { base.readerName }
    var atr: Data? { base.atr }
    func transmit(_ apdu: Data) throws -> Data { try base.transmit(apdu) }
    func disconnect() {}
}

/// The NFC sheet and card connection shared by the documents of one batch (see `NFCBatchPlan`).
@MainActor
final class NFCBatch {
    private(set) var plan: NFCBatchPlan
    private var session: NFCSigningSession?
    private var transport: NFCISO7816Transport?
    /// The card of this presentation, as identified on its first document. A Romanian CEI signs every
    /// document of the batch over the one protected channel opened with its access number.
    private var card: ContactlessEID.Card?

    init(documents: Int) { plan = NFCBatchPlan(total: documents) }

    func adopt(_ card: ContactlessEID.Card) { self.card = card }
    /// What the signing service talks to for the next document.
    func signingTransport(over transport: NFCISO7816Transport) -> CardTransport {
        card?.session ?? NFCSharedTransport(transport)
    }
    var identified: SigningService.CertificateSummary? { card?.certificate }

    private func prompt(_ name: String) -> String {
        let hold = L10n.text(.nfc_hold_to_sign, name)
        return plan.total > 1 ? L10n.text(.nfc_batch_document, plan.current, plan.total) + " " + hold : hold
    }

    /// The connection for the next document. `fresh`: the card was just presented and must be identified.
    func connection(for name: String) async throws -> (session: NFCSigningSession, transport: NFCISO7816Transport, fresh: Bool) {
        let step = plan.connection(sheetAge: transport == nil ? nil : session?.liveAge,
                                   sinceLastSheetClosed: NFCSigningSession.sinceLastSheetClosed)
        if case .reuse = step, let session, let transport {
            session.diagnostics.record("connectionReused")
            session.show(message: prompt(name))
            return (session, transport, false)
        }
        if let session {
            // Too old for another document, or its card is gone: this sheet is done.
            await session.close()
            self.session = nil
            transport = nil
            card?.session?.end()
            card = nil
        }
        let session = NFCSigningSession(purpose: "sign")
        self.session = session
        let transport = try await session.open(message: prompt(name))
        self.transport = transport
        return (session, transport, true)
    }

    /// The card has signed this document. The last one releases the card; before that it stays connected.
    func cardStepComplete(session: NFCSigningSession) {
        guard session === self.session else { return }
        if plan.isLastDocument {
            session.finish()
        } else {
            session.show(message: L10n.text(.nfc_batch_keep_holding, plan.current, plan.total))
        }
    }

    func documentSigned() { plan.documentSigned() }

    func cancel() { session?.finish(error: CancellationError()) }

    func close(error: Error? = nil) async {
        let session = self.session
        self.session = nil
        transport = nil
        card?.session?.end()
        card = nil
        await session?.close(error: error)
    }
}

struct NFCDocumentSigner: DocumentSigning {
    let hardwareGate: DemoHardwareGate
    let identity: NFCSigningIdentity
    let batch: NFCBatch
    /// The country of the identity the person chose, when they chose one.
    var expecting: CardCountry? = nil
    /// The access number typed for this operation or kept for the chosen card. Asked for when a card is met.
    var accessNumber: @Sendable () async -> String? = { nil }

    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary?,
              progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL {
        guard expectedCertificate?.isUSBToken != true else { throw CardError.cardChanged }
        guard hardwareGate.begin() else { throw NFCSigningError.unavailable }
        defer { hardwareGate.end() }
        return try await withTaskCancellationHandler {
            try await signOnCard(item, pin: pin, reader: reader, progress: progress)
        } onCancel: {
            Task { @MainActor in batch.cancel() }
        }
    }

    /// Releases the sheet when the batch stops before its last document.
    func endBatch() async { await batch.close() }

    private func signOnCard(_ item: SignItem, pin: String, reader: String,
                            progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL {
        var diagnostics: NFCSessionDiagnostics?
        do {
            progress(.connecting)
            let (session, transport, fresh) = try await batch.connection(for: item.url.lastPathComponent)
            diagnostics = await session.diagnostics
            if fresh {
                progress(.readingCertificate)
                diagnostics?.record("step.identifyingCard")
                let number = await accessNumber()
                let expecting = expecting
                // The card says which identity card it is. No PIN has been sent to it yet.
                let card = try await Task.detached {
                    let card = try ContactlessEID.identify(using: transport, can: number, expecting: expecting)
                    let der = card.certificate.der
                    guard let cert = SecCertificateCreateWithData(nil, der as CFData), SecCertificateCopyKey(cert) != nil else {
                        throw CardError.cardNotResponding
                    }
                    guard identity.bind(der) else { throw CardError.cardChanged }
                    return card
                }.value
                await batch.adopt(card)
                diagnostics?.record("identityRead")
            }
            try Task.checkCancellation()
            // Bound by this batch's first scan; the core compares it again on the card before every VERIFY.
            guard let bound = identity.certificateDER else { throw CardError.cardNotResponding }
            let service = SigningService()
            let link = await batch.signingTransport(over: transport)
            service.transportFactory = { _ in link }
            let record = diagnostics
            let output = try await CoreDocumentSigner(service: service).sign(
                item, pin: pin, reader: reader, expectedCertificate: SigningService.CertificateSummary(eid: bound)) { step in
                record?.record("step." + step.rawValue)
                progress(step)
                // The card is no longer needed for this document once its signature has been obtained.
                if step == .timestamping || step == .done {
                    Task { @MainActor in batch.cardStepComplete(session: session) }
                }
            }
            diagnostics?.record("documentWritten")
            let last = await batch.plan.isLastDocument
            await batch.documentSigned()
            if last { await batch.close() }
            return output
        } catch {
            diagnostics?.record("documentFailed", error: error)
            await batch.close(error: error)
            throw error
        }
    }
}
