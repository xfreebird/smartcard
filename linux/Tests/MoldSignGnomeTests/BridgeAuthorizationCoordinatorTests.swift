import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

final class BridgeAuthorizationCoordinatorTests: GnomeTestCase {
    func testStoppedSessionIgnoresLateConsentAndNeverRequestsPin() {
        let coordinator = BridgeAuthorizationCoordinator()
        var reply: ((ConsentAnswer) -> Void)?
        var completions = 0
        coordinator.authorize(BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "fixture.pdf", format: "PAdES-T", pinIncluded: false),
            certID: "fixture", holder: "Fictional", hasStoredPIN: false,
            ask: { _, answer in reply = answer },
            obtainPIN: { _, _, _, _, _ in XCTFail("Cancelled consent must not request PIN") },
            completion: { decision in
                completions += 1
                if case .deny = decision {} else { XCTFail("Expected denial") }
            })
        coordinator.cancel()
        reply?(.signAndTrust)
        XCTAssertEqual(completions, 1)
    }

    func testDuplicatePinCallbackCompletesOnlyOnce() {
        let coordinator = BridgeAuthorizationCoordinator()
        var completions = 0
        coordinator.authorize(BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf", format: "PAdES-T", pinIncluded: false),
            certID: "fixture", holder: "Fictional", hasStoredPIN: false,
            ask: { _, answer in answer(.sign) },
            obtainPIN: { _, _, _, _, answer in answer(nil); answer(nil) },
            completion: { _ in completions += 1 })
        XCTAssertEqual(completions, 1)
    }
    func testDuplicateConsentDoesNotStartTwoPinReadsAndStopInvalidatesLookup() {
        let coordinator = BridgeAuthorizationCoordinator()
        var consent: ((ConsentAnswer) -> Void)?
        var current: (() -> Bool)?
        var pin: ((String?) -> Void)?
        var reads = 0
        var decisions = 0
        coordinator.authorize(BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf", format: "PAdES-T", pinIncluded: false),
            certID: "fixture", holder: "Fictional", hasStoredPIN: true,
            ask: { _, answer in consent = answer },
            obtainPIN: { _, _, _, isCurrent, answer in reads += 1; current = isCurrent; pin = answer },
            completion: { decision in
                decisions += 1
                if case .deny = decision {} else { XCTFail("Stopped request authorized") }
            })
        consent?(.sign)
        consent?(.sign)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(current?(), true)
        coordinator.cancel()
        XCTAssertEqual(current?(), false)
        pin?(nil)
        XCTAssertEqual(decisions, 1)
    }

    func testOnlyAllowedWebDataWithAKnownReaderAndNoPINOffersTrust() {
        let origin = "https://msign.gov.md"
        func web(_ site: String? = "https://msign.gov.md", operation: BridgeRequest.Operation = .signData,
                 pin: Bool = false, session: String? = nil, paths: [String] = []) -> BridgeRequest {
            BridgeRequest(origin: site, operation: operation, documentName: nil, format: nil,
                          pinIncluded: pin, batchSession: session, inputPaths: paths)
        }
        func consent(_ request: BridgeRequest, card: String? = "cert0", stored: Bool = false) -> ConsentRequest {
            ConsentRequest(request: request, holder: "ION", hasStoredPIN: stored, localCertificateID: card)
        }
        XCTAssertEqual(consent(web()).trustOrigin, origin)
        XCTAssertNil(consent(web(), card: nil).trustOrigin)
        XCTAssertNil(consent(web(), stored: true).trustOrigin)
        for request in [web(nil), web("http://siaas.gov.md"), web("https://example.org"),
                        web(operation: .signPDF), web(operation: .signFile), web(pin: true),
                        web(session: "previous"), web(paths: ["/tmp/document"])] {
            XCTAssertNil(consent(request).trustOrigin)
        }
        var otherCard = web()
        otherCard.certificateSHA1 = "cert1"
        XCTAssertNil(consent(otherCard).trustOrigin)
        var phone = web()
        phone.remoteCard = true
        XCTAssertNil(consent(phone).trustOrigin)
        var native = web()
        native.requiresNativePIN = true
        XCTAssertNil(consent(native).trustOrigin)
        var manual = web(pin: true)
        manual.requiresManualPIN = true
        XCTAssertFalse(consent(manual).usesPagePIN)
    }

    func testTrustIsScopedAndARefusalOrStopClearsIt() {
        let coordinator = BridgeAuthorizationCoordinator()
        func request(site: String = "https://msign.gov.md", card: String = "cert0",
                     stored: Bool = false, supplied: Bool = false, answer: ConsentAnswer?) {
            let request = BridgeRequest(origin: site, operation: .signData, documentName: nil,
                                        format: nil, pinIncluded: supplied)
            var asked = false
            coordinator.authorize(request, certID: card, holder: "ION", hasStoredPIN: stored,
                ask: { _, respond in asked = true; respond(answer ?? .deny) },
                obtainPIN: { _, _, manual, _, respond in
                    XCTAssertTrue(manual)
                    respond("1234")
                }, completion: { result in
                    if case .deny = result { XCTAssertEqual(answer, .deny) }
                    else { XCTAssertNotEqual(answer, .deny) }
                })
            XCTAssertEqual(asked, answer != nil)
        }
        request(answer: .signAndTrust)
        request(answer: nil)
        request(site: "https://mpass.gov.md", answer: .deny)
        request(answer: .signAndTrust)
        request(card: "cert1", answer: .deny)
        request(answer: .signAndTrust)
        request(stored: true, answer: .deny)
        request(answer: .signAndTrust)
        request(supplied: true, answer: .deny)
        request(answer: .signAndTrust)
        coordinator.cancel()
        request(answer: .deny)
    }
}
