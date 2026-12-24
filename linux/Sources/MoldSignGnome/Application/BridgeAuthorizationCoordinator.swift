import Foundation
import MoldSignKit

/// Main-loop consent lifecycle. Pending callbacks cannot authorize a stopped/replaced bridge session.
final class BridgeAuthorizationCoordinator {
    private var pending: (id: UUID, completion: (BridgeDecision) -> Void)?
    private var policy = BridgeConsentPolicy()

    func resetTrust() { policy.reset() }

    func cancel() {
        resetTrust()
        guard let current = pending else { return }
        pending = nil
        current.completion(.deny)
    }

    func authorize(_ request: BridgeRequest, certID: String?, holder: String, hasStoredPIN: Bool,
                   ask: (ConsentRequest, @escaping (ConsentAnswer) -> Void) -> Void,
                   obtainPIN: @escaping (String, String, Bool, @escaping () -> Bool, @escaping (String?) -> Void) -> Void,
                   completion: @escaping (BridgeDecision) -> Void) {
        guard pending == nil else { resetTrust(); completion(.deny); return }
        let id = UUID()
        pending = (id, completion)
        let consent = ConsentRequest(request: request, holder: holder, hasStoredPIN: hasStoredPIN,
                                     localCertificateID: request.remoteCard ? nil : certID)
        let needsConsent: Bool
        if let origin = consent.trustOrigin, let certID {
            needsConsent = policy.requiresConsent(origin: origin, certificate: certID)
        } else { needsConsent = true }
        var consentAnswered = false
        let proceed: (ConsentAnswer) -> Void = { [weak self] answer in
            guard let self, self.pending?.id == id, !consentAnswered else { return }
            consentAnswered = true
            guard answer != .deny else { self.finish(.deny, id: id); return }
            let certID = certID ?? request.certificateSHA1
            if request.remoteCard || consent.usesPagePIN {
                self.finish(.allow(pin: nil, certificateSHA1: certID), id: id)
                return
            }
            guard let certID else { self.finish(.deny, id: id); return }
            // Only the explicit switch starts the clock. Every shortcut goes straight to a fresh PIN.
            var manual = !needsConsent || request.requiresManualPIN
            if answer == .signAndTrust, let origin = consent.trustOrigin {
                self.policy.trust(origin: origin, certificate: certID)
                manual = true
            }
            obtainPIN(certID, holder, manual, { [weak self] in self?.pending?.id == id }) { [weak self] pin in
                guard let pin, !pin.isEmpty else { self?.finish(.deny, id: id); return }
                self?.finish(.allow(pin: pin, certificateSHA1: certID), id: id)
            }
        }
        if needsConsent { ask(consent, proceed) } else { proceed(.sign) }
    }

    private func finish(_ answer: BridgeDecision, id: UUID) {
        guard let current = pending, current.id == id else { return }
        if case .deny = answer { resetTrust() }
        pending = nil
        current.completion(answer)
    }
}
