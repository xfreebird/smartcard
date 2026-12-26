import Foundation

public enum BridgeDecision: Sendable {
    case deny
    /// `pin`: a host PIN is required for local signing unless the host accepts a website PIN.
    /// `certificateSHA1`: the card that PIN belongs to; the server refuses a different card before VERIFY.
    /// `trustDeadline`: only set if the user already approved this site and card.
    case allow(pin: String?, certificateSHA1: String? = nil, trustDeadline: ContinuousClock.Instant? = nil)

    /// The standalone browser server accepts PINs from an allowed portal and then
    /// falls back to its configured PIN or a local prompt. No native file access.
    public static func browserCLI(for request: BridgeRequest, configuredPIN: String?,
                                   silent: Bool, prompt: () -> String?) -> BridgeDecision {
        guard request.operation == .signData, request.origin != nil, !request.remoteCard,
              !request.requiresNativePIN, request.inputPaths.isEmpty, request.outputPath == nil else { return .deny }
        if request.pinIncluded { return .allow(pin: nil, certificateSHA1: request.certificateSHA1) }
        if let configuredPIN, !configuredPIN.isEmpty {
            return .allow(pin: configuredPIN, certificateSHA1: request.certificateSHA1)
        }
        guard !silent, let pin = prompt(), !pin.isEmpty else { return .deny }
        return .allow(pin: pin, certificateSHA1: request.certificateSHA1)
    }
}
