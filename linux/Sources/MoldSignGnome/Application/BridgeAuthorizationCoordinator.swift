import Foundation
import MoldSignKit

/// Main-loop consent lifecycle. Pending callbacks cannot authorize a stopped/replaced bridge session.
final class BridgeAuthorizationCoordinator {
    private var pending: (id: UUID, completion: (BridgeDecision) -> Void)?
    private var policy = BridgeConsentPolicy()
    private var activeCard: CardSlot?

    func resetTrust() { policy.reset() }

    /// A new insertion of the same certificate also needs a new approval.
    private func matches(_ card: CardSlot?) -> Bool {
        activeCard?.key == card?.key && activeCard?.certificate?.der == card?.certificate?.der
    }

    func cardsChanged(_ cards: [CardSlot]) {
        guard let activeCard else { return }
        // A browser can select a different certificate from the same USB token
        // without changing the wallet. An unrelated reader event must preserve it.
        if activeCard.isUSBToken, let certificate = activeCard.certificate {
            if !cards.contains(where: { $0.key == activeCard.key && $0.availableCertificates.contains(certificate) }) {
                cancel()
            }
        } else if !cards.contains(where: { matches($0) }) { cancel() }
    }

    func cancel() {
        resetTrust()
        activeCard = nil
        guard let current = pending else { return }
        pending = nil
        current.completion(.deny)
    }

    func authorize(_ request: BridgeRequest, card: CardSlot?, holder: String,
                   ask: (ConsentRequest, @escaping (ConsentAnswer) -> Void) -> Void,
                   obtainPIN: @escaping (String, String, @escaping () -> Bool, @escaping (String?) -> Void) -> Void,
                   completion: @escaping (BridgeDecision) -> Void) {
        guard pending == nil else { resetTrust(); completion(.deny); return }
        if !matches(card) { resetTrust() }
        activeCard = card
        let id = UUID()
        pending = (id, completion)
        let certID = card?.certificate?.sha1Hex
        let fingerprint = card?.certificate?.der.sha256().hexString
        let consent = ConsentRequest(request: request, holder: holder,
                                     hasStoredPIN: card?.hasStoredPIN == true,
                                     localCertificateID: certID)
        let trustDeadline: ContinuousClock.Instant?
        if let origin = consent.trustOrigin, let fingerprint {
            trustDeadline = policy.trustedUntil(origin: origin, certificate: fingerprint)
        } else { trustDeadline = nil }
        var consentAnswered = false
        let proceed: (ConsentAnswer) -> Void = { [weak self] answer in
            guard let self, self.pending?.id == id, !consentAnswered else { return }
            consentAnswered = true
            guard answer != .deny else { self.finish(.deny, id: id); return }
            // Only explicit opt-in starts the ten minutes. Reuse neither extends it nor stores a PIN.
            if answer == .signAndTrust, let origin = consent.trustOrigin, let fingerprint {
                self.policy.trust(origin: origin, certificate: fingerprint)
            }
            let certID = certID ?? request.certificateSHA1
            if request.remoteCard || consent.usesPagePIN {
                self.finish(.allow(pin: nil, certificateSHA1: certID, trustDeadline: trustDeadline), id: id)
                return
            }
            guard let certID else { self.finish(.deny, id: id); return }
            obtainPIN(certID, holder, { [weak self] in self?.pending?.id == id }) { [weak self] pin in
                guard let pin, !pin.isEmpty else { self?.finish(.deny, id: id); return }
                self?.finish(.allow(pin: pin, certificateSHA1: certID, trustDeadline: trustDeadline), id: id)
            }
        }
        if trustDeadline == nil { ask(consent, proceed) } else { proceed(.sign) }
    }

    private func finish(_ answer: BridgeDecision, id: UUID) {
        guard let current = pending, current.id == id else { return }
        if case .deny = answer { resetTrust() }
        pending = nil
        current.completion(answer)
    }
}
