import MoldSignKit
import XCTest

final class BridgeAuthorizationCoordinatorTests: XCTestCase {
    private let card = SigningService.CertificateSummary(
        der: Data([1]), holder: "Fixture", subjectDN: "", issuer: "", issuerName: "",
        serialDecimal: "1", sha1Hex: String(repeating: "a", count: 40), notAfter: nil)

    @MainActor func testNewDocumentFromSameSiteRequiresNewConsentBeforePINLookup() async {
        let coordinator = BridgeAuthorizationCoordinator()
        var first: ConsentRequest?
        var events: [String] = []
        let credential = UUID().uuidString
        for name in ["first.pdf", "second.pdf"] {
            let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                        documentName: name, format: "PAdES-T", pinIncluded: false)
            let result = await coordinator.authorize(request, target: card, vault: MemoryPinVault(), present: {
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
            }, obtainPIN: { id, holder, manualOnly in
                XCTAssertFalse(manualOnly)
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
            let result = await coordinator.authorize(request, target: card, vault: MemoryPinVault(), present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                XCTAssertFalse(consent.canTrust)
                prompts += 1
                coordinator.answer(consent, approved: approve)
            }, obtainPIN: { _, _, _ in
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
        let result = await coordinator.authorize(request, target: card, vault: MemoryPinVault(), present: {
            guard let consent = coordinator.request else { return XCTFail("Missing local consent") }
            XCTAssertFalse(consent.canTrust)
            XCTAssertEqual(consent.documentNames, inputs)
            XCTAssertEqual(consent.request.outputPath, output)
            coordinator.answer(consent, approved: false)
        }, obtainPIN: { _, _, _ in
            XCTFail("Refusing local access must stop before PIN lookup")
            return nil
        })
        guard case .deny = result else { return XCTFail("Local refusal ignored") }
    }

    private final class CountingVault: PinStoring {
        var checks = 0
        func savedAccounts() -> [String] { [] }
        func hasPIN(certID: String) -> Bool { checks += 1; return false }
        func save(_ pin: String, certID: String) throws { XCTFail("Must not save a PIN") }
        func load(certID: String, reason: String) async -> String? { XCTFail("Must not unlock a PIN"); return nil }
        func delete(certID: String) -> Bool { XCTFail("Must not delete a PIN"); return false }
    }

    @MainActor func testTemporaryTrustAlwaysRequiresFreshPINAndCancellationRestoresConsent() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let entry = PINCoordinator()
        let vault = CountingVault()
        let origin = "https://msign.gov.md"
        var prompts: [Int] = []
        var pins: [Int] = []
        var previous: PinRequest?
        for index in 0...3 {
            let request = BridgeRequest(origin: origin, operation: .signData, documentName: "document-\(index).pdf",
                                        format: "PAdES-T", pinIncluded: false)
            let credential = UUID().uuidString
            let result = await coordinator.authorize(request, target: card, vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts.append(index)
                XCTAssertTrue(consent.canTrust)
                coordinator.answer(consent, approved: index == 0, trust: true)
            }, obtainPIN: { id, holder, manualOnly in
                XCTAssertTrue(manualOnly)
                return await entry.obtain(certID: id, holder: holder, allowRemember: false, origin: request.origin,
                                          manualOnly: manualOnly, vault: vault, attemptsLeft: nil) {
                    guard let prompt = entry.request else { return XCTFail("No manual PIN prompt") }
                    pins.append(index)
                    XCTAssertEqual(prompt.origin, origin)
                    XCTAssertFalse(prompt.canRemember)
                    if let previous {
                        entry.submitPIN("stale", remember: false, for: previous)
                        XCTAssertEqual(entry.request?.id, prompt.id)
                    }
                    previous = prompt
                    if index == 2 { entry.cancelPIN(for: prompt) }
                    else { entry.submitPIN(credential, remember: false, for: prompt) }
                }?.pin
            })
            if index < 2 {
                guard case .allow(let pin, _) = result else { return XCTFail("Missing approval") }
                XCTAssertEqual(pin, credential)
            } else {
                guard case .deny = result else { return XCTFail("Cancellation or refusal ignored") }
            }
        }
        XCTAssertEqual(prompts, [0, 3])
        XCTAssertEqual(pins, [0, 1, 2])
        XCTAssertEqual(vault.checks, 2, "Only a full consent sheet checks for a saved record")
    }

    @MainActor func testStoredPINAlwaysRequiresConsentEvenIfCallbackRequestsTrust() async throws {
        let coordinator = BridgeAuthorizationCoordinator()
        let vault = MemoryPinVault()
        try vault.save(UUID().uuidString, certID: card.sha1Hex)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: false)
        var prompts = 0
        for _ in 0..<2 {
            let result = await coordinator.authorize(request, target: card, vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts += 1
                XCTAssertFalse(consent.canTrust)
                coordinator.answer(consent, approved: true, trust: true)
            }, obtainPIN: { id, _, manualOnly in
                XCTAssertFalse(manualOnly)
                return await vault.load(certID: id, reason: "Fixture")
            })
            guard case .allow = result else { return XCTFail("Explicit approval ignored") }
        }
        XCTAssertEqual(prompts, 2)
    }
}
