import Foundation
import Observation
import MoldSignKit

/// Each new bridge request needs its own decision before any PIN lookup.
@MainActor @Observable
final class BridgeAuthorizationCoordinator {
    var request: ConsentRequest?
    @ObservationIgnored private let decision = DecisionChannel<Bool>()

    func answer(_ consent: ConsentRequest, approved: Bool) {
        guard request?.id == consent.id else { return }
        request = nil
        decision.resolve(approved)
    }

    func authorize(_ incoming: BridgeRequest, target: SigningService.CertificateSummary?,
                   present: () -> Void,
                   obtainPIN: (String, String) async -> String?) async -> BridgeDecision {
        guard request == nil else { return .deny }
        let certID = incoming.certificateSHA1 ?? target?.sha1Hex
        let holder = target?.holder ?? incoming.certificateHolder ?? "—"
        let approved = await decision.request(fallback: false, present: {
            request = ConsentRequest(request: incoming, holder: holder)
            present()
        }, dismiss: { [weak self] in self?.request = nil })
        guard approved, !Task.isCancelled else { return .deny }
        // Phone PINs stay on the phone. A PIN included by a page never replaces consent.
        let pagePIN = incoming.pinIncluded && !incoming.requiresNativePIN &&
            incoming.inputPaths.isEmpty && incoming.outputPath == nil
        if incoming.remoteCard || pagePIN {
            return .allow(pin: nil, certificateSHA1: certID)
        }
        guard let certID, let pin = await obtainPIN(certID, holder), !Task.isCancelled else { return .deny }
        return .allow(pin: pin, certificateSHA1: certID)
    }
}
