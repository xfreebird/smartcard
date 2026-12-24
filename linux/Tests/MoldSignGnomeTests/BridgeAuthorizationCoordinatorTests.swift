import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

final class BridgeAuthorizationCoordinatorTests: GnomeTestCase {
    private func card(_ holder: String = "ION", stored: Bool = false) -> CardSlot {
        CardSlot(reader: "Reader", generation: 1, certificate: Fixtures.certificate(holder, sha1: "cert0"), hasStoredPIN: stored)
    }

    func testStoppedSessionIgnoresLateConsentAndNeverRequestsPin() {
        let coordinator = BridgeAuthorizationCoordinator()
        var reply: ((ConsentAnswer) -> Void)?
        var completions = 0
        coordinator.authorize(BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "fixture.pdf", format: "PAdES-T", pinIncluded: false),
            card: card(), holder: "Fictional",
            ask: { _, answer in reply = answer },
            obtainPIN: { _, _, _, _ in XCTFail("Cancelled consent must not request PIN") },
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
            card: card(), holder: "Fictional",
            ask: { _, answer in answer(.sign) },
            obtainPIN: { _, _, _, answer in answer(nil); answer(nil) },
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
            card: card(stored: true), holder: "Fictional",
            ask: { _, answer in consent = answer },
            obtainPIN: { _, _, isCurrent, answer in reads += 1; current = isCurrent; pin = answer },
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

    func testRemovingTheCardInvalidatesPendingKeyringReadAndItsApproval() {
        let coordinator = BridgeAuthorizationCoordinator()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: nil,
                                    format: nil, pinIncluded: false)
        var pin: ((String?) -> Void)?
        var decisions = 0
        coordinator.authorize(request, card: card(stored: true), holder: "ION",
            ask: { _, respond in respond(.signAndTrust) },
            obtainPIN: { _, _, _, respond in pin = respond },
            completion: { decision in
                decisions += 1
                if case .allow = decision { XCTFail("Card removed before the PIN arrived") }
            })
        coordinator.cardsChanged([card(stored: true)])
        XCTAssertEqual(decisions, 0)
        coordinator.cardsChanged([])
        pin?("1234")
        XCTAssertEqual(decisions, 1)
        coordinator.authorize(request, card: card(stored: true), holder: "ION",
            ask: { _, respond in respond(.deny) },
            obtainPIN: { _, _, _, _ in XCTFail("Trust cannot survive reinsertion") },
            completion: { _ in decisions += 1 })
        XCTAssertEqual(decisions, 2)
    }

    func testOnlyAllowedWebDataWithAKnownReaderOffersTrustRegardlessOfPINSource() {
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
        XCTAssertEqual(consent(web(), stored: true).trustOrigin, origin)
        XCTAssertEqual(consent(web(pin: true)).trustOrigin, origin)
        XCTAssertEqual(consent(web("http://siaas.gov.md")).trustOrigin, "http://siaas.gov.md")
        for request in [web(nil), web("https://example.org"),
                        web(operation: .signPDF), web(operation: .signFile),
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
    }

    func testTrustIsScopedToOriginAndDERAndARefusalOrStopClearsIt() {
        let coordinator = BridgeAuthorizationCoordinator()
        func request(site: String = "https://msign.gov.md", holder: String = "ION",
                     operation: BridgeRequest.Operation = .signData, answer: ConsentAnswer?) {
            let request = BridgeRequest(origin: site, operation: operation, documentName: nil,
                                        format: nil, pinIncluded: false)
            var asked = false
            coordinator.authorize(request, card: card(holder, stored: true), holder: holder,
                ask: { _, respond in asked = true; respond(answer ?? .deny) },
                obtainPIN: { _, _, _, respond in respond("1234") },
                completion: { result in
                    if case .allow(_, _, let deadline) = result {
                        XCTAssertNotEqual(answer, .deny)
                        XCTAssertEqual(deadline == nil, answer != nil)
                    } else { XCTAssertEqual(answer, .deny) }
                })
            XCTAssertEqual(asked, answer != nil)
        }
        request(answer: .signAndTrust)
        request(answer: nil)
        request(site: "https://mpass.gov.md", answer: .deny)
        request(answer: .signAndTrust)
        request(holder: "MARIA", answer: .sign)  // Same reader, generation and routing ID, different DER.
        request(answer: .signAndTrust)
        request(operation: .signPDF, answer: .deny)
        request(answer: .signAndTrust)
        request(operation: .signFile, answer: .deny)
        request(answer: .signAndTrust)
        coordinator.cancel()
        request(answer: .deny)
    }
}
