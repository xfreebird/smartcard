import Foundation
import MoldSignKit
import XCTest
@testable import MobileServices

/// In-memory only. No camera, keychain or Bluetooth manager is used.
final class PhonePairingLifecycleTests: XCTestCase {
    private let scan = PhoneSignerPairingOffer(computerKey: Data(repeating: 1, count: 33),
                                              secret: Data(repeating: 0, count: 16), computerName: "Test")

    func testRescanningSameOfferInvalidatesOldCodeAndLinkCallbacks() {
        let first = NSObject(), replacement = NSObject()
        var attempt = PhonePairingAttempt(scan)
        let old = attempt.id
        XCTAssertTrue(attempt.claim(ObjectIdentifier(first), round: old))
        attempt = PhonePairingAttempt(scan)
        let current = attempt.id
        XCTAssertFalse(attempt.owns(ObjectIdentifier(first), round: old))
        XCTAssertFalse(attempt.claim(ObjectIdentifier(first), round: old))
        XCTAssertFalse(attempt.claim(ObjectIdentifier(first), round: nil))
        XCTAssertTrue(attempt.claim(ObjectIdentifier(replacement), round: current))
        XCTAssertFalse(attempt.owns(ObjectIdentifier(replacement), round: old))
        XCTAssertTrue(attempt.owns(ObjectIdentifier(replacement), round: current))
    }

    func testOnlyOriginalConversationMayRetryOrFinishTheCode() {
        let first = NSObject(), other = NSObject()
        var attempt = PhonePairingAttempt(scan)
        let round = attempt.id
        XCTAssertFalse(attempt.owns(ObjectIdentifier(first), round: round))
        XCTAssertTrue(attempt.claim(ObjectIdentifier(first), round: round))
        XCTAssertFalse(attempt.claim(ObjectIdentifier(other), round: round))
        XCTAssertFalse(attempt.owns(ObjectIdentifier(other), round: round))
        XCTAssertTrue(attempt.claim(ObjectIdentifier(first), round: round))
        XCTAssertTrue(attempt.owns(ObjectIdentifier(first), round: round))
    }

    func testAlreadyAdvertisingForSavedComputerDoesNotAddDuplicateService() {
        var cycle = PhoneAdvertisingCycle()
        XCTAssertTrue(cycle.begin(retryFailure: false))
        cycle.advertised()
        XCTAssertEqual(cycle.phase, .adding)
        XCTAssertFalse(cycle.begin(retryFailure: true))
        cycle.serviceAdded()
        XCTAssertEqual(cycle.phase, .starting)
        cycle.advertised()
        XCTAssertEqual(cycle.phase, .live)
        XCTAssertFalse(cycle.begin(retryFailure: true))
    }

    func testFailedRegistrationAndAdvertisingRetryTwiceThenRequireExplicitAction() throws {
        var cycle = PhoneAdvertisingCycle()
        XCTAssertTrue(cycle.begin(retryFailure: false))
        for _ in 0..<2 {
            let ticket = try XCTUnwrap(cycle.failed())
            XCTAssertFalse(cycle.begin(retryFailure: false))
            XCTAssertTrue(cycle.retry(ticket))
            XCTAssertFalse(cycle.retry(ticket))
            XCTAssertTrue(cycle.begin(retryFailure: false))
            cycle.serviceAdded()
        }
        XCTAssertNil(cycle.failed())
        XCTAssertEqual(cycle.phase, .failed)
        XCTAssertFalse(cycle.begin(retryFailure: false))
        XCTAssertTrue(cycle.begin(retryFailure: true))
        cycle.serviceAdded()
        cycle.advertised()
        XCTAssertEqual(cycle.phase, .live)
    }

    func testStaleRetryCannotRestartAdvertisingAfterBackgroundOrInterruptANewPublication() throws {
        var cycle = PhoneAdvertisingCycle()
        XCTAssertTrue(cycle.begin(retryFailure: false))
        let stale = try XCTUnwrap(cycle.failed())
        cycle = PhoneAdvertisingCycle()
        XCTAssertFalse(cycle.retry(stale))
        XCTAssertEqual(cycle.phase, .idle)
        XCTAssertTrue(cycle.begin(retryFailure: false))
        let current = try XCTUnwrap(cycle.failed())
        XCTAssertFalse(cycle.retry(stale))
        XCTAssertTrue(cycle.retry(current))
    }
}
