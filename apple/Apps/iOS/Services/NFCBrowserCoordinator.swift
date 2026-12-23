import Foundation
import Security
import MoldSignKit

/// Owns a foreground NFC operation. AppModel owns both the method and the selected identity.
@MainActor @Observable
final class NFCBrowserCoordinator {
    var visible = false
    private(set) var busy = false
    private var session: NFCSigningSession?
    private var opening: Task<NFCISO7816Transport, Error>?
    private var cancelled = false
    var error: String?

    func cancel() {
        cancelled = true
        opening?.cancel()
        session?.finish(error: CancellationError())
    }

    // Cancellation must also cover the enforced pause before a sheet opens.
    private func connect(_ session: NFCSigningSession, message: String) async throws -> NFCISO7816Transport {
        let task = Task { try await session.open(message: message) }
        opening = task
        defer { opening = nil }
        let link = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        guard !Task.isCancelled, !cancelled else { throw CancellationError() }
        return link
    }

    func identify() async -> SigningService.CertificateSummary? {
        guard !busy else { return nil }
        busy = true
        cancelled = false
        error = nil
        let session = NFCSigningSession(purpose: "browserIdentify")
        self.session = session
        defer { self.session = nil; busy = false }
        do {
            let transport = try await connect(session, message: L10n.text(.browser_nfc_read_hint))
            let der = try await Task.detached { try ContactlessCertificateReader.read(using: transport) }.value
            guard SecCertificateCreateWithData(nil, der as CFData) != nil else { throw CardError.cardNotResponding }
            await session.close()
            guard !cancelled, !Task.isCancelled else { return nil }
            return SigningService.CertificateSummary(der: der)
        } catch {
            let presented = AppModel.describe(error)
            self.error = cancelled || error is CancellationError ? nil : [presented.message, presented.recovery].filter { !$0.isEmpty }.joined(separator: " ")
            await session.close(error: error)
            return nil
        }
    }

    func open() async throws -> NFCBrowserTransport {
        guard !busy, visible else { throw NFCSigningError.busy }
        busy = true
        cancelled = false
        let session = NFCSigningSession(purpose: "browserSign")
        self.session = session
        do {
            let transport = try await connect(session, message: L10n.text(.browser_nfc_sign_hint))
            return NFCBrowserTransport(transport: transport) { [weak self] error in
                Task { @MainActor in
                    await session.close(error: error)
                    if self?.session === session { self?.session = nil; self?.busy = false }
                }
            }
        } catch {
            await session.close(error: error)
            self.session = nil
            busy = false
            throw error
        }
    }
}
