import XCTest
@testable import AppBatch

final class MobilePortalLoginPolicyTests: XCTestCase {
    private let posted = URL(string: "https://mpass.gov.md/login/saml?request=fixture")!
    private let list = URL(string: "https://mpass.gov.md/login")!
    private let instrument = URL(string: "https://mpass.gov.md/moldsign/login?authenticationType=MoldSign")!

    func testOnlyTrustedHTTPSMethodListsQualify() {
        for address in ["https://mpass.gov.md/login", "https://MPASS.gov.md/login/?lang=ru",
                        "https://testmpass.gov.md/login/saml", "https://mpass.staging.egov.md:443/login"] {
            XCTAssertNotNil(MobilePortalLoginPolicy.methodList(URL(string: address)!), address)
        }
        for address in [instrument.absoluteString, "https://evms.md/login", "https://mpass.gov.md/",
                        "https://mpass.gov.md/login/cancel", "http://mpass.gov.md/login",
                        "https://mpass.gov.md.example.com/login", "https://user@mpass.gov.md/login",
                        "https://mpass.gov.md:8443/login", "about:blank"] {
            XCTAssertNil(MobilePortalLoginPolicy.methodList(URL(string: address)!), address)
        }
    }

    func testSelectedReadyEIDAndBothNativeTokenFamiliesCanOfferTheOption() {
        for device in [MobilePortalLoginPolicy.Device.eid, .ePass2003, .idPrime] {
            XCTAssertTrue(MobilePortalLoginPolicy.available(device: device, nativeTokensEnabled: true, ready: true))
            XCTAssertFalse(MobilePortalLoginPolicy.available(device: device, nativeTokensEnabled: true, ready: false))
        }
        XCTAssertTrue(MobilePortalLoginPolicy.available(device: .eid, nativeTokensEnabled: false, ready: true))
        XCTAssertFalse(MobilePortalLoginPolicy.available(device: .ePass2003, nativeTokensEnabled: false, ready: true))
        XCTAssertFalse(MobilePortalLoginPolicy.available(device: .idPrime, nativeTokensEnabled: false, ready: true))
        XCTAssertFalse(MobilePortalLoginPolicy.available(device: .unsupported, nativeTokensEnabled: true, ready: true))
    }

    func testCompletedPOSTIsFollowedByOneMethodListGETThenMobileModeIsRestored() {
        var policy = MobilePortalLoginPolicy()
        XCTAssertFalse(policy.usesDesktop(for: posted), "The portal's original POST keeps its mobile configuration")
        policy.started()
        XCTAssertEqual(policy.finished(posted, available: true), .requestDesktop(posted))
        XCTAssertTrue(policy.usesDesktop(for: posted))
        XCTAssertFalse(policy.usesDesktop(for: instrument))
        XCTAssertFalse(policy.usesDesktop(for: URL(string: "https://evms.md/")))
        XCTAssertEqual(policy.finished(posted, available: true), .none, "A duplicate callback cannot start another request")
        policy.started()
        XCTAssertEqual(policy.finished(list, available: true), .restoreStock)
        XCTAssertFalse(policy.usesDesktop(for: list))
        XCTAssertEqual(policy.finished(list, available: true), .none, "No refresh loop")
        policy.started()
        XCTAssertEqual(policy.finished(instrument, available: true), .none)
        XCTAssertFalse(policy.usesDesktop(for: instrument), "The site's challenge is sent unchanged as a mobile page")
    }

    func testConnectingAReadyDeviceRefreshesOnlyTheMethodsPageAndOptOutRestoresStock() {
        var policy = MobilePortalLoginPolicy()
        XCTAssertEqual(policy.finished(posted, available: false), .none)
        XCTAssertEqual(policy.finished(posted, available: true), .requestDesktop(posted))
        XCTAssertEqual(policy.finished(posted, available: false), .restoreStock)
        XCTAssertFalse(policy.usesDesktop(for: posted))
        XCTAssertEqual(policy.finished(instrument, available: true), .none)
        XCTAssertEqual(policy.finished(URL(string: "https://evms.md/")!, available: true), .none)
        XCTAssertEqual(policy.finished(list, available: true), .requestDesktop(list))
        XCTAssertEqual(policy.reset(), .restoreStock)
        XCTAssertFalse(policy.usesDesktop(for: list))
    }
}
