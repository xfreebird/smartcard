import Foundation

/// A short-lived shortcut to manual PIN entry. The host must still ask for a
/// fresh PIN. A stored or caller-supplied PIN requires the full consent sheet.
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
        guard let approval, approval.origin == origin, approval.certificate == certificate,
              now() < approval.deadline else { return true }
        return false
    }

    public mutating func trust(origin: String, certificate: String) {
        guard !certificate.isEmpty, !BridgeOriginPolicy.vendorDefault.isLegacyOrigin(origin),
              BridgeOriginPolicy.vendorDefault.allows(origin: origin) else {
            reset()
            return
        }
        approval = Approval(origin: origin, certificate: certificate, deadline: now() + .seconds(600))
    }

    public mutating func reset() { approval = nil }
}
