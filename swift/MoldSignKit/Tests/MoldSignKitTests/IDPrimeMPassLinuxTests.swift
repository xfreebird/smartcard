#if os(Linux)
import CPCSC
import XCTest
@testable import MoldSignKit

/// Pure result mapping; no module loading, PC/SC or provider calls.
final class IDPrimeMPassLinuxTests: XCTestCase {
    func testLowCountHasADistinctPrePINErrorAtBindingAndSigningRevalidation() {
        for check in [LinuxIDPrimeMPassProvider.checkBindingResult, LinuxIDPrimeMPassProvider.checkResult] {
            XCTAssertThrowsError(try check(SAC_PIN_COUNT_LOW)) { error in
                guard case IDPrimeMPassError.pinCountLow = error else { return XCTFail("Expected low-count refusal") }
            }
            XCTAssertNoThrow(try check(SAC_OK))
        }
    }

    func testOtherPreflightRefusalsRemainUnavailableAndUnknownAfterDispatchRemainsDistinct() {
        for status in [SAC_UNAVAILABLE, SAC_CHANGED, SAC_PIN_REJECTED, SAC_PIN_BLOCKED, SAC_PIN_UNKNOWN, SAC_FAILED] {
            XCTAssertThrowsError(try LinuxIDPrimeMPassProvider.checkBindingResult(status)) { error in
                guard case IDPrimeMPassError.unavailable = error else { return XCTFail("No PIN was dispatched") }
            }
        }
        XCTAssertThrowsError(try LinuxIDPrimeMPassProvider.checkResult(SAC_PIN_UNKNOWN)) { error in
            guard case IDPrimeMPassError.outcomeUnknown = error else { return XCTFail("Unknown dispatch must stop") }
        }
    }
}
#endif
