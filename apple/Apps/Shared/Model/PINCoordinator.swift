import Foundation
import Observation
import MoldSignKit

/// PIN presentation and saved-credential acquisition, independent of signing and bridge routing.
@MainActor @Observable
final class PINCoordinator {
    var request: PinRequest?
    private(set) var isObtaining = false
    @ObservationIgnored private let pinDecision = DecisionChannel<(pin: String, remember: Bool)?>()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var credentialID: String?
    @ObservationIgnored private var protectedLoad: Task<String?, Error>?

    func obtain(certID: String?, holder: String, allowRemember: Bool, tokenPIN: USBTokenPIN? = nil,
                documentNames: [String] = [], origin: String? = nil,
                usesIDPrimeMPassProvider: Bool = false, identity: PINPromptIdentity? = nil,
                vault: any PinStoring,
                attemptsLeft: Int?, country: CardCountry = .moldova, asksAccessNumber: Bool = false,
                present: () -> Void) async -> (pin: String, remember: Bool)? {
        // A browser request may arrive while the manual batch is authorizing. Never replace its continuation.
        guard !isObtaining else { return nil }
        if usesIDPrimeMPassProvider {
            #if os(macOS)
            guard tokenPIN == .safeNetUser else { return nil }
            #else
            return nil
            #endif
        }
        isObtaining = true
        let current = generation
        credentialID = certID
        defer { isObtaining = false; credentialID = nil; protectedLoad = nil }
        let reason: String
        if documentNames.isEmpty {
            reason = L10n.text(.ui_signing_with_certificate_value, holder)
        } else {
            let action = documentNames.count == 1 ? L10n.text(.ui_sign)
                : L10n.text(.ui_sign_count_documents, documentNames.count)
            reason = [action, documentNames.joined(separator: ", "), holder].joined(separator: " · ")
        }
        let canUseSavedPIN = tokenPIN.map { kind in
            certID.map { kind.acceptsCredentialID($0, mpass: usesIDPrimeMPassProvider) } == true
        } ?? true
        // The access number is typed on the sheet, so the sheet is shown even when the PIN is kept.
        if canUseSavedPIN, !asksAccessNumber, let certID, vault.hasPIN(certID: certID) {
            // Cancelling device-owner authentication cancels this batch instead of opening another prompt.
            let purpose = usesIDPrimeMPassProvider ? L10n.text(.token_safenet_mpass_pin_context) : origin
            let unlockReason = [purpose, reason].compactMap { $0 }.joined(separator: " · ")
            let loading = Task { try await vault.load(certID: certID, reason: unlockReason) }
            protectedLoad = loading
            let value = try? await withTaskCancellationHandler {
                try await loading.value
            } onCancel: { loading.cancel() }
            guard let stored = value, tokenPIN?.accepts(stored) != false, !Task.isCancelled, generation == current else { return nil }
            if country != .romania || RomanianCEIProfile.PINRole.signing.accepts(stored) {
                return (stored, false)
            }
            // An obsolete CEI credential must never reach VERIFY. Let the owner enter the signing PIN.
            protectedLoad = nil
        }
        let entry = await pinDecision.request(fallback: nil, present: {
            request = PinRequest(holder: holder, attemptsLeft: attemptsLeft,
                                 canRemember: allowRemember && canUseSavedPIN,
                                 documentNames: documentNames, tokenPIN: tokenPIN, origin: origin,
                                 usesIDPrimeMPassProvider: usesIDPrimeMPassProvider, identity: identity,
                                 country: country, asksAccessNumber: asksAccessNumber)
            present()
        }, dismiss: { [weak self] in self?.request = nil })
        return generation == current && !Task.isCancelled ? entry : nil
    }

    func submitPIN(_ pin: String, remember: Bool, for prompt: PinRequest) {
        guard request?.id == prompt.id, prompt.accepts(pin) else { return }
        request = nil
        pinDecision.resolve((pin, remember && prompt.canRemember))
    }

    func cancelPIN(for prompt: PinRequest? = nil) {
        if let prompt, request?.id != prompt.id { return }
        // Closing a sheet after a successful submit is cleanup, not a new revocation.
        // Explicit deletion uses revoke(), including in the submit-to-resume interval.
        guard request != nil || protectedLoad != nil else { return }
        revoke()
    }

    /// A protected lookup can finish after deletion or cancellation. Revoke its result and
    /// invalidate the LocalAuthentication task as well as any visible manual prompt.
    func revoke(certID: String? = nil) {
        if let certID, credentialID != certID { return }
        generation = UUID()
        protectedLoad?.cancel()
        request = nil
        pinDecision.resolve(nil)
    }

}
