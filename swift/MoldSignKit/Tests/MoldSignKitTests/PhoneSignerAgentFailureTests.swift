import XCTest
@testable import MoldSignKit

/// What a local agent is told when its job went to the phone's card (docs/15).
final class PhoneSignerAgentFailureTests: XCTestCase {
    func testThePhonesAnswersBecomeTheBrokersCodes() {
        let codes: [(PhoneSignerFailureCode, PhoneSignerAgentFailure)] = [
            (.declined, .cancelled), (.cancelled, .cancelled),
            (.busy, .code("BUSY")), (.noCard, .code("NO_CARD")), (.cardChanged, .code("CARD_CHANGED")),
            (.wrongPIN, .code("PIN_INCORRECT")), (.pinBlocked, .code("PIN_BLOCKED")),
            (.invalidRequest, .code("SIGNING_FAILED")), (.unsupported, .code("SIGNING_FAILED")),
            (.wrongCode, .code("SIGNING_FAILED")),
            // Nothing says whether the card was used: an agent must not repeat such a request by itself.
            (.cardError, .code("OUTCOME_UNKNOWN")), (.connectionLost, .code("OUTCOME_UNKNOWN")),
        ]
        XCTAssertEqual(Set(codes.map(\.0)), Set(PhoneSignerFailureCode.allCases))
        for (code, expected) in codes {
            XCTAssertEqual(PhoneSignerAgentFailure(PhoneSignerFailure(code)), expected, code.rawValue)
            // The session hands the PIN and card answers over in the local card taxonomy.
            XCTAssertEqual(PhoneSignerAgentFailure(PhoneSignerFailure(code, attemptsLeft: 2).cardError), expected, code.rawValue)
        }
        XCTAssertEqual(PhoneSignerAgentFailure(CancellationError()), .cancelled)
    }

    func testOtherErrorsAreLeftToTheBroker() {
        XCTAssertNil(PhoneSignerAgentFailure(TrustServices.NetworkError.http("http://tsa.invalid", 503)))
        XCTAssertNil(PhoneSignerAgentFailure(CocoaError(.fileReadNoSuchFile)))
        // A reader's card error has its own handling; it is not the phone's.
        XCTAssertNil(PhoneSignerAgentFailure(CardError.cardNotResponding))
    }
}
