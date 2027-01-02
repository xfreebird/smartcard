#if os(macOS)
import Foundation
import MoldSignKit
import Observation

/// The phone's last certificate can stay in preferences between connections. A
/// photo is scoped more narrowly, to a live connection and one card selection.
@MainActor @Observable
final class PhoneIdentityPreview {
    struct Card: Identifiable, Equatable {
        let id: UUID
        let certificate: SigningService.CertificateSummary
        let supportsImport: Bool
    }

    enum Source { case keychain, phone }

    private(set) var card: Card?
    private(set) var romanian: RomanianCEIImages?
    var onClearRomanian: (() -> Void)?
    private(set) var document: IdentityDocument?
    private(set) var source: Source?
    private(set) var shouldAutoUnlock = false
    private var request: Task<Data, Error>?
    var busy: Bool { request != nil }

    func connect(_ next: Card?) {
        guard next != card else { return }
        clear()
        card = next
        shouldAutoUnlock = next != nil
    }

    func clear() {
        request?.cancel()
        if romanian != nil { romanian = nil; onClearRomanian?() }
        document = nil
        source = nil
        shouldAutoUnlock = false
    }

    func load(for selected: Card, source: Source,
              acquire: @escaping @MainActor () async throws -> Data) async throws {
        try Task.checkCancellation()
        guard selected == card else { throw CancellationError() }
        guard !busy, document == nil else { throw PhoneSignerFailure(.busy) }
        guard source != .phone || selected.supportsImport else { throw PhoneSignerFailure(.unsupported) }
        // A cancelled biometric prompt must not be retried on re-render or navigation.
        shouldAutoUnlock = false
        let task = Task { @MainActor in
            try Task.checkCancellation()
            return try await acquire()
        }
        request = task
        defer { request = nil }
        let bytes = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
        try Task.checkCancellation()
        guard !task.isCancelled, selected == card else { throw CancellationError() }
        let der = selected.certificate.der
        if selected.certificate.country == .romania && source == .phone {
            let images = try await Task.detached { try RomanianCEIImages.fromPhone(bytes, certificateDER: der) }.value
            try Task.checkCancellation()
            guard !task.isCancelled, selected == card else { throw CancellationError() }
            romanian = images
            document = images.document
            self.source = source
            return
        }
        let copy = try IdentityDocument(savedPreview: bytes, certificateDER: der)
        // A remote payload is provided by a peer. Its embedded certificate digest
        // alone cannot establish that it belongs to the selected holder.
        guard copy.issuingState == "MDA", source != .phone || copy.matchesSigningCertificate(der)
        else { throw PhoneSignerFailure(.cardChanged) }
        document = copy
        self.source = source
    }
}
#endif
