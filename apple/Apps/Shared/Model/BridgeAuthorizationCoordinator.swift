import Foundation
import Observation
import MoldSignKit

/// Website trust skips only the consent sheet for this exact origin and card.
/// The usual PIN, device authentication and NFC checks still apply.
@MainActor @Observable
final class BridgeAuthorizationCoordinator {
    var request: ConsentRequest?
    @ObservationIgnored private var policy = BridgeConsentPolicy()
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private let decision = DecisionChannel<(approved: Bool, trust: Bool)>()
    @ObservationIgnored private var activeCredentialAccount: String?

    func resetTrust() {
        policy.reset()
        generation = UUID()
    }

    func answer(_ consent: ConsentRequest, approved: Bool, trust: Bool = false) {
        guard request?.id == consent.id else { return }
        request = nil
        decision.resolve((approved, approved && consent.canTrust && trust))
    }

    func revokePINApproval(account: String? = nil) {
        guard account == nil || activeCredentialAccount == account else { return }
        resetTrust()
        request = nil
        decision.resolve((false, false))
    }

    /// A caller-supplied fingerprint alone never establishes which card will sign.
    private func scope(_ request: BridgeRequest, target: SigningService.CertificateSummary?)
        -> (origin: String, fingerprint: String)? {
        guard case .signData = request.operation, !request.remoteCard, !request.isUSBToken,
              request.inputPaths.isEmpty, request.outputPath == nil,
              let origin = request.origin, BridgeOriginPolicy.vendorDefault.allows(origin: origin),
              let target, !target.der.isEmpty, !target.sha1Hex.isEmpty,
              request.certificateSHA1 == nil || request.certificateSHA1 == target.sha1Hex else { return nil }
        return (origin, target.der.sha256().hexString.lowercased())
    }

    func authorize(_ incoming: BridgeRequest, target: SigningService.CertificateSummary?,
                   vault: any PinStoring, present: () -> Void,
                   obtainPIN: (String, String) async -> String?) async -> BridgeDecision {
        guard request == nil, !decision.isPending, !Task.isCancelled,
              incoming.isUSBToken == (target?.isUSBToken == true) else { resetTrust(); return .deny }
        if incoming.usesIDPrimeMPassProvider {
            #if os(macOS)
            guard incoming.operation == .signData, incoming.origin == "https://mpass.gov.md",
                  incoming.isIDPrime, !incoming.isEPass2003, !incoming.isSafeNetClient, !incoming.isCryptoMateClient,
                  !incoming.usesSignaturePIN, incoming.documentCount == 1, !incoming.pinIncluded,
                  incoming.inputPaths.isEmpty, incoming.outputPath == nil,
                  incoming.algorithm == "SHA-1", incoming.format == "XAdES-T" else { resetTrust(); return .deny }
            #else
            resetTrust(); return .deny
            #endif
        }
        if incoming.isUSBToken {
            guard incoming.requiresNativePIN, !incoming.remoteCard, !incoming.contactlessCard,
                  let target, incoming.matchesToken(target), target.tokenPIN != nil,
                  !target.requiresPINPerSignature || incoming.documentCount == 1,
                  incoming.certificateSHA1 == target.sha1Hex,
                  incoming.tokenCertificateDER == target.der, incoming.tokenReader != nil else { resetTrust(); return .deny }
        }
        let certID = incoming.certificateSHA1 ?? target?.sha1Hex
        activeCredentialAccount = target?.pinAccount(mpass: incoming.usesIDPrimeMPassProvider) ?? (!incoming.isUSBToken ? certID : nil)
        defer { activeCredentialAccount = nil }
        let holder = target?.signingLabel ?? incoming.certificateHolder ?? "—"
        let site = scope(incoming, target: target)
        let pagePIN = incoming.pinIncluded && !incoming.requiresNativePIN && !incoming.contactlessCard &&
            incoming.inputPaths.isEmpty && incoming.outputPath == nil
        let current = generation
        let trustDeadline = site.flatMap { policy.trustedUntil(origin: $0.origin, certificate: $0.fingerprint) }
        if trustDeadline == nil {
            // A different card must not inherit or revive a previous website approval.
            if incoming.operation == .signData { policy.reset() }
            let credentialID = activeCredentialAccount
            let saved = (site != nil || incoming.isUSBToken) && !pagePIN &&
                credentialID.map { vault.hasPIN(certID: $0) } == true
            let answer = await decision.request(fallback: (false, false), present: {
                request = ConsentRequest(request: incoming, holder: holder, canTrust: site != nil, hasStoredPIN: saved)
                present()
            }, dismiss: { [weak self] in self?.request = nil })
            guard answer.approved, !Task.isCancelled, current == generation else { resetTrust(); return .deny }
            if answer.trust, let site {
                policy.trust(origin: site.origin, certificate: site.fingerprint)
            }
        }
        if incoming.remoteCard || pagePIN {
            return .allow(pin: nil, certificateSHA1: certID, trustDeadline: trustDeadline)
        }
        guard let certID, let pin = await obtainPIN(certID, holder), !pin.isEmpty,
              !Task.isCancelled, current == generation else { resetTrust(); return .deny }
        return .allow(pin: pin, certificateSHA1: certID, trustDeadline: trustDeadline)
    }
}
