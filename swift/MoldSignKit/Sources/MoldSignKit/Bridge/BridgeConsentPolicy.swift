import Foundation

/// Explicit, in-memory permission to skip the website consent sheet for this card.
/// Saving or retrieving a PIN remains a separate host decision.
public struct BridgeConsentPolicy {
    private struct Approval {
        let origin: String
        let certificate: String
        let deadline: ContinuousClock.Instant
    }
    private var approval: Approval?
    private let now: () -> ContinuousClock.Instant

    public init() { self.init(now: { .now }) }
    init(now: @escaping () -> ContinuousClock.Instant) { self.now = now }

    public func requiresConsent(origin: String, certificate: String) -> Bool {
        trustedUntil(origin: origin, certificate: certificate) == nil
    }

    /// A batch started under site trust must end no later than this original deadline.
    public func trustedUntil(origin: String, certificate: String) -> ContinuousClock.Instant? {
        guard let approval, approval.origin == origin, approval.certificate == certificate,
              now() < approval.deadline else { return nil }
        return approval.deadline
    }

    public mutating func trust(origin: String, certificate: String) {
        guard !certificate.isEmpty,
              BridgeOriginPolicy.vendorDefault.allows(origin: origin) else {
            reset()
            return
        }
        approval = Approval(origin: origin, certificate: certificate, deadline: now() + .seconds(600))
    }

    public mutating func reset() { approval = nil }
}
