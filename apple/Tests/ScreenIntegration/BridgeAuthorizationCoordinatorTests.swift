import MoldSignKit
import XCTest

final class BridgeAuthorizationCoordinatorTests: XCTestCase {
    private let card = SigningService.CertificateSummary(
        der: Data(), holder: "Fixture", subjectDN: "", issuer: "", issuerName: "",
        serialDecimal: "1", sha1Hex: String(repeating: "a", count: 40), notAfter: nil)

    @MainActor func testNewDocumentFromSameSiteRequiresNewConsentBeforePINLookup() async {
        let coordinator = BridgeAuthorizationCoordinator()
        var first: ConsentRequest?
        var events: [String] = []
        let credential = UUID().uuidString
        for name in ["first.pdf", "second.pdf"] {
            let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                        documentName: name, format: "PAdES-T", pinIncluded: false)
            let result = await coordinator.authorize(request, target: card, present: {
                guard let current = coordinator.request else { return XCTFail("Missing consent") }
                events.append(name)
                XCTAssertEqual(current.documentNames, [name])
                if let previous = first {
                    // A delayed answer from the first sheet must not approve the second document.
                    coordinator.answer(previous, approved: true)
                    XCTAssertEqual(coordinator.request?.id, current.id)
                    coordinator.answer(current, approved: false)
                } else {
                    first = current
                    coordinator.answer(current, approved: true)
                }
            }, obtainPIN: { id, holder in
                events.append("lookup")
                XCTAssertEqual(id, self.card.sha1Hex)
                XCTAssertEqual(holder, self.card.holder)
                return credential
            })
            XCTAssertNil(coordinator.request)
            if name == "first.pdf" {
                guard case .allow(let pin, let id) = result else { return XCTFail("Expected approval") }
                XCTAssertEqual(pin, credential)
                XCTAssertEqual(id, card.sha1Hex)
            } else {
                guard case .deny = result else { return XCTFail("Refusal must stop the request") }
            }
        }
        XCTAssertEqual(events, ["first.pdf", "lookup", "second.pdf"])
    }

    @MainActor func testPageSuppliedPINStillRequiresConsentAndNeverQueriesTheVault() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: true)
        var prompts = 0
        for approve in [true, false] {
            let result = await coordinator.authorize(request, target: card, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts += 1
                coordinator.answer(consent, approved: approve)
            }, obtainPIN: { _, _ in
                XCTFail("A PIN supplied by the page cannot access a local PIN")
                return nil
            })
            if approve {
                guard case .allow(let pin, let id) = result else { return XCTFail("Expected approval") }
                XCTAssertNil(pin)
                XCTAssertEqual(id, card.sha1Hex)
            } else {
                guard case .deny = result else { return XCTFail("Page PIN bypassed refusal") }
            }
        }
        XCTAssertEqual(prompts, 2)
    }

    @MainActor func testLocalFileConsentDistinguishesSameNamedInputsAndShowsDestination() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let inputs = ["/first/report.pdf", "/second/report.pdf"]
        let output = "/third/report.xml"
        let request = BridgeRequest(origin: nil, operation: .signFile, documentName: "report.pdf",
                                    documentNames: ["report.pdf", "report.pdf"], format: "XAdES-T",
                                    pinIncluded: false, inputPaths: inputs, outputPath: output)
        let result = await coordinator.authorize(request, target: card, present: {
            guard let consent = coordinator.request else { return XCTFail("Missing local consent") }
            XCTAssertEqual(consent.documentNames, inputs)
            XCTAssertEqual(consent.request.outputPath, output)
            coordinator.answer(consent, approved: false)
        }, obtainPIN: { _, _ in
            XCTFail("Refusing local access must stop before PIN lookup")
            return nil
        })
        guard case .deny = result else { return XCTFail("Local refusal ignored") }
    }
}
