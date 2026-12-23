import UIKit
@preconcurrency import CoreNFC
import MoldSignKit

/// One foreground sheet. Read each application once, without signing or checking a PIN.
@MainActor
enum NFCIdentityReader {
    typealias Output = (document: IdentityDocument, certificateDER: Data?)
    private static var reading = false
    #if DEBUG
    private static var lastStep = ""
    #endif

    /// Only a step label, never a tag identifier, card response or document field.
    static func certificateWarning() -> String {
        let text = L10n.text(.mobile_certificate_missing)
        #if DEBUG
        if !lastStep.isEmpty { return "\(text) (\(lastStep))" }
        #endif
        return text
    }

    static func read(documentNumber: String, birthDate: String, expiryDate: String,
                     expectedHolderID: String? = nil) async throws
        -> (document: IdentityDocument, certificateDER: Data?, requiresConfirmation: Bool) {
        try Task.checkCancellation()
        guard UIDevice.current.userInterfaceIdiom == .phone, NFCReaderSession.readingAvailable else {
            throw NFCSigningError.unavailable
        }
        guard !reading else { throw NFCSigningError.busy }
        guard TravelDocumentReader.validInput(documentNumber: documentNumber, birthDate: birthDate, expiryDate: expiryDate) else {
            throw TravelDocumentReader.Failure.invalidInput
        }
        reading = true
        defer { reading = false }
        let sheet = IdentitySheet { transport, selected in
            try TravelDocumentReader.readMobile(
                transport: transport, documentNumber: documentNumber, birthDate: birthDate, expiryDate: expiryDate,
                travelApplicationSelected: selected, expectedHolderID: expectedHolderID)
        }
        let result = try await sheet.run()
        #if DEBUG
        lastStep = result.certificateDER == nil ? sheet.step : ""
        #endif
        return (result.document, result.certificateDER, sheet.requiresConfirmation)
    }

    /// Short review codes distinguish failed steps without retaining card responses or identifiers.
    static func description(for error: Error) -> String {
        let text = L10n.text(message(for: error))
        #if DEBUG
        typealias Failure = TravelDocumentReader.Failure
        let code: String
        switch error {
        case Failure.applicationUnavailable: code = "NFC-02"
        case Failure.authenticationFailed: code = "NFC-03"
        case Failure.invalidResponse: code = "NFC-04"
        case Failure.fileUnavailable: code = "NFC-05"
        case Failure.integrityFailed: code = "NFC-06"
        case Failure.invalidDocument: code = "NFC-07"
        case Failure.wrongCard: code = "NFC-08"
        case Failure.connectionLost: code = "NFC-09"
        case NFCSigningError.connectionLost: code = "NFC-01"
        default: return text
        }
        return "\(text) (\(code))"
        #else
        return text
        #endif
    }

    /// Use the same safe, translated message on the NFC sheet and in the details screen.
    static func message(for error: Error) -> L10n.Key {
        typealias Failure = TravelDocumentReader.Failure
        switch error {
        case is CancellationError: return .nfc_cancelled
        case NFCSigningError.unavailable: return .nfc_unavailable
        case NFCSigningError.multipleCards: return .nfc_one_card
        case NFCSigningError.busy, NFCSigningError.systemBusy, Failure.readerBusy: return .nfc_busy
        case Failure.wrongCard: return .identity_nfc_mismatch
        case Failure.invalidInput: return .identity_invalid
        case Failure.authenticationFailed: return .identity_auth_failed
        case Failure.applicationUnavailable: return .identity_nfc_unavailable
        case Failure.fileUnavailable: return .identity_missing_data
        case Failure.integrityFailed, Failure.invalidDocument, Failure.invalidResponse: return .identity_integrity
        default: return .identity_nfc_lost
        }
    }
}

@MainActor
private final class IdentitySheet: NSObject, NFCTagReaderSessionDelegate {
    typealias Output = NFCIdentityReader.Output
    private static let travelAID = "A0000002471001"
    private let read: @Sendable (NFCISO7816Transport, Bool) throws -> IdentityDocument
    private var pending: (document: IdentityDocument, discovery: MobileCertificateDiscovery)?
    private var deadline: Task<Void, Never>?
    private(set) var step = "NFC-10"
    private(set) var requiresConfirmation = false
    private var reader: NFCTagReaderSession?
    private var tag: NFCISO7816Tag?
    private var transport: NFCISO7816Transport?
    private var worker: Task<Output, Error>?
    private var continuation: CheckedContinuation<Output, Error>?
    private var outcome: Result<Output, Error>?
    private var cancelled = false

    init(read: @escaping @Sendable (NFCISO7816Transport, Bool) throws -> IdentityDocument) {
        self.read = read
    }

    private func makeSession() -> NFCTagReaderSession? {
        // Keep signing discovery separate. Selecting the signing app first can hide the travel app.
        if #available(iOS 26.4, *) {
            let configuration = NFCTagReaderSession.Configuration(pollingOption: .iso14443,
                                                                  iso7816SelectIdentifiers: [Self.travelAID])
            return NFCTagReaderSession(configuration: configuration, delegate: self, queue: .main)
        }
        return NFCTagReaderSession(pollingOption: .iso14443, delegate: self, queue: .main)
    }

    func run() async throws -> Output {
        guard UIApplication.shared.applicationState == .active else { throw CancellationError() }
        // The NFC sheet itself can make the app inactive. Stop only when it actually backgrounds.
        let observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                              object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let wait = NFCBatchPlan.wait(sinceLastSheetClosed: NFCSheetTiming.elapsed)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            guard !cancelled, UIApplication.shared.applicationState == .active else { throw CancellationError() }
            let output = try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Output, Error>) in
                guard let session = makeSession() else {
                    pending.resume(throwing: NFCSigningError.unavailable)
                    return
                }
                continuation = pending
                reader = session
                session.alertMessage = L10n.text(.identity_nfc_hold)
                session.begin()
            }
            try Task.checkCancellation()
            guard !cancelled, UIApplication.shared.applicationState != .background else { throw CancellationError() }
            return output
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    nonisolated func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    nonisolated func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        Task { @MainActor [self] in
            guard self.reader === session, self.outcome == nil, self.tag == nil else { return }
            guard tags.count == 1, case let .iso7816(tag) = tags[0] else {
                if let pending = self.pending {
                    self.step = "NFC-12"
                    self.finish(.success((pending.document, nil)))
                    return
                }
                self.finish(.failure(NFCSigningError.multipleCards))
                return
            }
            if self.pending != nil { self.step = "NFC-14" }
            self.tag = tag
            session.connect(to: tags[0]) { [weak self] error in
                Task { @MainActor in self?.connected(error: error) }
            }
        }
    }

    private func connected(error: Error?) {
        guard let reader, let tag, outcome == nil, transport == nil else { return }
        guard UIApplication.shared.applicationState != .background else { cancel(); return }
        if error != nil {
            if let pending { finish(.success((pending.document, nil))) }
            else { finish(.failure(NFCSigningError.connectionLost)) }
            return
        }
        if let pending {
            switch pending.discovery.selection(identifier: tag.identifier, application: tag.initialSelectedAID) {
            case .sameTag: break
            case .confirmCard: requiresConfirmation = true
            case .wrongApplication:
                step = "NFC-16"
                finish(.success((pending.document, nil)))
                return
            case .missingIdentifier:
                step = "NFC-17"
                finish(.success((pending.document, nil)))
                return
            }
        }
        reader.alertMessage = L10n.text(pending == nil ? .identity_nfc_reading : .identity_nfc_certificate)
        // The worker receives every command failure directly. No diagnostics, even in debug builds.
        let link = NFCISO7816Transport(tag: tag, diagnostics: nil) { _ in }
        transport = link
        let document = pending?.document
        let identifier = tag.identifier
        let selected = tag.initialSelectedAID.uppercased() == Self.travelAID
        if document != nil { step = "NFC-15" }
        let task = Task.detached(priority: .userInitiated) { [read] () throws -> Output in
            if let document {
                let der = try ContactlessCertificateReader.readMatching(document, using: link, iasSelected: true)
                return (document, der)
            }
            let result = try read(link, selected)
            if #available(iOS 26.4, *) { return (result, nil) }
            return (result, try ContactlessCertificateReader.readMatching(result, using: link))
        }
        worker = task
        Task { @MainActor in
            let result = await task.result
            guard self.reader != nil, self.outcome == nil, !self.cancelled else { return }
            if #available(iOS 26.4, *), document == nil, case .success(let output) = result,
               let discovery = MobileCertificateDiscovery(identifier: identifier) {
                self.beginCertificate(output.document, discovery: discovery)
            } else {
                self.finish(result)
            }
        }
    }

    /// A fresh selection by Core NFC ends the document session without asking the
    /// user to move the card. Never repeat the document read or accept a different tag.
    @available(iOS 26.4, *)
    private func beginCertificate(_ document: IdentityDocument, discovery: MobileCertificateDiscovery) {
        guard let reader, pending == nil else { return }
        guard UIApplication.shared.applicationState != .background else { cancel(); return }
        pending = (document, discovery)
        step = "NFC-11"
        transport?.disconnect()
        worker = nil
        transport = nil
        tag = nil
        reader.alertMessage = L10n.text(.identity_nfc_certificate)
        let configuration = NFCTagReaderSession.Configuration(pollingOption: .iso14443,
            iso7816SelectIdentifiers: [MobileCertificateDiscovery.signingAID, MobileCertificateDiscovery.genericAID])
        reader.restartPolling(configuration: configuration)
        // A card without a signing application cannot be rediscovered under IAS.
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            guard let self, let pending = self.pending, self.outcome == nil else { return }
            self.finish(.success((pending.document, nil)))
        }
    }

    private func cancel() {
        cancelled = true
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<Output, Error>) {
        guard let reader, outcome == nil else { return }
        outcome = result
        deadline?.cancel()
        deadline = nil
        worker?.cancel()
        transport?.disconnect()
        switch result {
        case .success:
            reader.alertMessage = L10n.text(.identity_nfc_done)
            reader.invalidate()
        case .failure(let error):
            reader.invalidate(errorMessage: NFCIdentityReader.description(for: error))
        }
    }

    nonisolated func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        Task { @MainActor in
            guard self.reader === session else { return }
            NFCSheetTiming.didClose()
            self.reader = nil
            self.deadline?.cancel()
            self.deadline = nil
            let result: Result<Output, Error>
            if let outcome = self.outcome {
                result = outcome
            } else {
                switch (error as? NFCReaderError)?.code {
                case .readerSessionInvalidationErrorUserCanceled: result = .failure(CancellationError())
                case .readerSessionInvalidationErrorSystemIsBusy: result = .failure(NFCSigningError.busy)
                default:
                    // Card removal can race the optional certificate read. Unblock the worker
                    // and let it return a completed document, or fail if the read was incomplete.
                    self.transport?.invalidate(NFCSigningError.connectionLost)
                    if let worker = self.worker { result = await worker.result }
                    else if let pending = self.pending { result = .success((pending.document, nil)) }
                    else { result = .failure(NFCSigningError.connectionLost) }
                }
            }
            self.worker?.cancel()
            self.transport?.disconnect()
            self.tag = nil
            self.transport = nil
            self.worker = nil
            self.pending = nil
            self.outcome = nil
            self.continuation?.resume(with: self.cancelled ? .failure(CancellationError()) : result)
            self.continuation = nil
        }
    }

}
