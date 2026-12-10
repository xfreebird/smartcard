import Foundation

/// How a local agent's signing job ended when the card is with a paired phone, in the terms of the approval
/// broker (docs/15). The computer shows the document and asks for approval as it does with a reader; the phone
/// then asks its owner again, takes the PIN and signs.
public enum PhoneSignerAgentFailure: Equatable, Sendable {
    /// Declined or stopped, on the phone or on the computer.
    case cancelled
    /// One of the broker's error codes.
    case code(String)

    /// nil when `error` is neither the phone's nor the card's (the timestamp service, the document itself).
    ///
    /// The computer cannot see the card: a link lost after the request left, or a card error the phone could
    /// not name, is `OUTCOME_UNKNOWN`, which an agent must never answer by sending the request again.
    public init?(_ error: Error) {
        switch error {
        case is CancellationError: self = .cancelled
        case CardError.wrongPIN: self = .code("PIN_INCORRECT")
        case CardError.pinBlocked: self = .code("PIN_BLOCKED")
        case CardError.cardChanged: self = .code("CARD_CHANGED")
        case let failure as PhoneSignerFailure:
            switch failure.code {
            case .declined, .cancelled: self = .cancelled
            case .busy: self = .code("BUSY")
            case .noCard: self = .code("NO_CARD")
            case .cardChanged: self = .code("CARD_CHANGED")
            case .wrongPIN: self = .code("PIN_INCORRECT")
            case .pinBlocked: self = .code("PIN_BLOCKED")
            // Refused before the card was involved: the request, or the phone's version of the protocol.
            case .invalidRequest, .unsupported, .wrongCode: self = .code("SIGNING_FAILED")
            case .cardError, .connectionLost: self = .code("OUTCOME_UNKNOWN")
            }
        default: return nil
        }
    }
}
