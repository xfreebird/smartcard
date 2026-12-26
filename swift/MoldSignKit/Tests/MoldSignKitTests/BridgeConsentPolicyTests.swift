import XCTest
@testable import MoldSignKit

final class BridgeConsentPolicyTests: XCTestCase {
    func testTrustRequiresTheSamePortalAndCardAndDoesNotSlide() {
        var instant = ContinuousClock.now
        var policy = BridgeConsentPolicy(now: { instant })
        let portal = "https://msign.gov.md"
        XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: "first"))
        policy.trust(origin: portal, certificate: "first")
        instant += .seconds(599)
        XCTAssertFalse(policy.requiresConsent(origin: portal, certificate: "first"))
        XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: "second"))
        XCTAssertTrue(policy.requiresConsent(origin: "https://mpass.gov.md", certificate: "first"))
        instant += .seconds(1)
        XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: "first"))
        policy.trust(origin: portal, certificate: "first")
        policy.reset()
        XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: "first"))
        for value in ["http://msign.gov.md", "http://dms", "https://dms"] {
            policy.trust(origin: value, certificate: "first")
            XCTAssertEqual(policy.trustedUntil(origin: value, certificate: "first"), instant + .seconds(600))
            XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: "first"))
        }
        for value in ["", "null", "http://unlisted.example", "https://example.org"] {
            policy.trust(origin: value, certificate: "first")
            XCTAssertTrue(policy.requiresConsent(origin: value, certificate: "first"))
        }
        policy.trust(origin: portal, certificate: "")
        XCTAssertTrue(policy.requiresConsent(origin: portal, certificate: ""))
    }
}
