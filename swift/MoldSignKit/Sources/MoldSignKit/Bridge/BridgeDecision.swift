import Foundation

public enum BridgeDecision: Sendable {
    case deny
    /// `pin`: a host PIN is required for local signing unless the host accepts a website PIN.
    /// `certificateSHA1`: the card that PIN belongs to; the server refuses a different card before VERIFY.
    case allow(pin: String?, certificateSHA1: String? = nil)
}
