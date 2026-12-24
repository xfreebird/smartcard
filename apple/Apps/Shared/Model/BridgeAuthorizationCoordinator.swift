import Foundation
import Observation
import MoldSignKit

/// A website may omit the confirmation sheet only while a fresh PIN is mandatory.
@MainActor @Observable
final class BridgeAuthorizationCoordinator {
    var request: ConsentRequest?
    @ObservationIgnored private var policy = BridgeConsentPolicy()
    @ObservationIgnored private let decision = DecisionChannel<(approved: Bool, trust: Bool)>()

    func resetTrust() { policy.reset() }

    func answer(_ consent: ConsentRequest, approved: Bool, trust: Bool = false) {
        guard request?.id == consent.id else { return }
        request = nil
        decision.resolve((approved, approved && consent.canTrust && trust))
    }

    /// A caller-supplied fingerprint alone never establishes which card is in a reader.
    private func scope(_ request: BridgeRequest, target: SigningService.CertificateSummary?)
        -> (origin: String, fingerprint: String)? {
        guard case .signData = request.operation, !request.remoteCard, !request.contactlessCard, !request.requiresNativePIN,
              !request.pinIncluded, !request.requiresManualPIN, request.inputPaths.isEmpty, request.outputPath == nil,
              let origin = request.origin, origin.hasPrefix("https://"), BridgeOriginPolicy.vendorDefault.allows(origin: origin),
              let target, !target.der.isEmpty, !target.sha1Hex.isEmpty,
              request.certificateSHA1 == nil || request.certificateSHA1 == target.sha1Hex else { return nil }
        return (origin, target.der.sha256().hexString.lowercased())
    }

    func authorize(_ incoming: BridgeRequest, target: SigningService.CertificateSummary?,
                   vault: any PinStoring, present: () -> Void,
                   obtainPIN: (_ certID: String, _ holder: String, _ manualOnly: Bool) async -> String?) async -> BridgeDecision {
        guard request == nil, !Task.isCancelled else { resetTrust(); return .deny }
        let certID = incoming.certificateSHA1 ?? target?.sha1Hex
        let holder = target?.holder ?? incoming.certificateHolder ?? "—"
        let site = scope(incoming, target: target)
        var manualOnly = site.map { !policy.requiresConsent(origin: $0.origin, certificate: $0.fingerprint) } ?? false
        if !manualOnly {
            // Check only for a saved record, never read its value before consent.
            let canTrust = site != nil && certID.map { !vault.hasPIN(certID: $0) } == true
            let answer = await decision.request(fallback: (false, false), present: {
                request = ConsentRequest(request: incoming, holder: holder, canTrust: canTrust)
                present()
            }, dismiss: { [weak self] in self?.request = nil })
            guard answer.approved, !Task.isCancelled else { resetTrust(); return .deny }
            if answer.trust, canTrust, let site {
                policy.trust(origin: site.origin, certificate: site.fingerprint)
                manualOnly = true
            }
        }
        // Phone PINs stay on the phone. A PIN included by a page never replaces consent.
        let pagePIN = incoming.pinIncluded && !incoming.requiresNativePIN && !incoming.requiresManualPIN &&
            incoming.inputPaths.isEmpty && incoming.outputPath == nil
        if incoming.remoteCard || pagePIN {
            return .allow(pin: nil, certificateSHA1: certID)
        }
        guard let certID, let pin = await obtainPIN(certID, holder, manualOnly || incoming.requiresManualPIN),
              !pin.isEmpty, !Task.isCancelled else { resetTrust(); return .deny }
        return .allow(pin: pin, certificateSHA1: certID)
    }
}
