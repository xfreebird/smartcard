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
            }, obtainPIN: { id, holder in
                events.append("lookup")
                XCTAssertEqual(id, self.card.sha1Hex)
                XCTAssertEqual(holder, self.card.holder)
                return credential
            })
            XCTAssertNil(coordinator.request)
            if name == "first.pdf" {
                guard case .allow(let pin, let id, _) = result else { return XCTFail("Expected approval") }
                XCTAssertEqual(pin, credential)
                XCTAssertEqual(id, card.sha1Hex)
            } else {
                guard case .deny = result else { return XCTFail("Refusal must stop the request") }
            }
        }
        XCTAssertEqual(events, ["first.pdf", "lookup", "second.pdf"])
    }

    @MainActor func testPageSuppliedPINRequiresConsentUnlessTheUserTrustsTheSite() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: true)
        var prompts = 0
        for approve in [true, false] {
            let result = await coordinator.authorize(request, target: card, vault: MemoryPinVault(), present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                XCTAssertTrue(consent.canTrust)
                prompts += 1
                coordinator.answer(consent, approved: approve)
            }, obtainPIN: { _, _ in
                XCTFail("A PIN supplied by the page cannot access a local PIN")
                return nil
            })
            if approve {
                guard case .allow(let pin, let id, _) = result else { return XCTFail("Expected approval") }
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
        }, obtainPIN: { _, _ in
            XCTFail("Refusing local access must stop before PIN lookup")
            return nil
        })
        guard case .deny = result else { return XCTFail("Local refusal ignored") }
    }

    @MainActor func testWithoutSavedPINTrustStillPromptsForPINAndCancellationRestoresConsent() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let entry = PINCoordinator()
        let vault = MemoryPinVault()
        let origin = "https://msign.gov.md"
        var prompts: [Int] = []
        var pins: [Int] = []
        var previous: PinRequest?
        for index in 0...3 {
            let request = BridgeRequest(origin: origin, operation: .signData, documentName: "document-\(index).pdf",
                                        format: "PAdES-T", pinIncluded: false)
            let credential = String(repeating: String(index + 1), count: 6)
            let result = await coordinator.authorize(request, target: card, vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts.append(index)
                XCTAssertTrue(consent.canTrust)
                coordinator.answer(consent, approved: index == 0, trust: true)
            }, obtainPIN: { id, holder in
                return await entry.obtain(certID: id, holder: holder, allowRemember: false, origin: request.origin,
                                          vault: vault, attemptsLeft: nil) {
                    guard let prompt = entry.request else { return XCTFail("No manual PIN prompt") }
                    pins.append(index)
                    XCTAssertEqual(prompt.origin, origin)
                    XCTAssertFalse(prompt.canRemember)
                    if let previous {
                        entry.submitPIN(credential, remember: false, for: previous)
                        XCTAssertEqual(entry.request?.id, prompt.id)
                    }
                    previous = prompt
                    if index == 2 { entry.cancelPIN(for: prompt) }
                    else { entry.submitPIN(credential, remember: false, for: prompt) }
                }?.pin
            })
            if index < 2 {
                guard case .allow(let pin, _, let deadline) = result else { return XCTFail("Missing approval") }
                XCTAssertEqual(deadline != nil, index == 1)
                XCTAssertEqual(pin, credential)
            } else {
                guard case .deny = result else { return XCTFail("Cancellation or refusal ignored") }
            }
        }
        XCTAssertEqual(prompts, [0, 3])
        XCTAssertEqual(pins, [0, 1, 2])
    }

    private final class SavedVault: PinStoring {
        let credential = UUID().uuidString
        var loads = 0
        var cancel = false
        func savedAccounts() -> [String] { [] }
        func hasPIN(certID: String) -> Bool { true }
        func save(_ pin: String, certID: String) throws { XCTFail("Browser must not save a PIN") }
        func load(certID: String, reason: String) async -> String? {
            loads += 1
            return cancel ? nil : credential
        }
        func delete(certID: String) -> Bool { XCTFail("Unexpected deletion"); return false }
    }

    @MainActor func testTrustedSiteUsesDeviceAuthenticationForEverySavedPINLookupWithoutRetyping() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let entry = PINCoordinator()
        let vault = SavedVault()
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                    documentName: "contract.pdf", format: "PAdES-T", pinIncluded: false)
        var prompts: [Int] = []
        var deadline: ContinuousClock.Instant?
        for index in 0...4 {
            vault.cancel = index == 3
            let result = await coordinator.authorize(request, target: card, vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts.append(index)
                XCTAssertTrue(consent.canTrust)
                XCTAssertTrue(consent.hasStoredPIN)
                coordinator.answer(consent, approved: true, trust: true)
            }, obtainPIN: { id, holder in
                await entry.obtain(certID: id, holder: holder, allowRemember: false, origin: request.origin,
                                   vault: vault, attemptsLeft: nil) {
                    XCTFail("A saved PIN must not require retyping, even after cancelling authentication")
                    entry.cancelPIN()
                }?.pin
            })
            if vault.cancel {
                guard case .deny = result else { return XCTFail("Device authentication was cancelled") }
            } else {
                guard case .allow(let pin, let id, let end) = result else { return XCTFail("Expected approval") }
                XCTAssertEqual(id, card.sha1Hex)
                XCTAssertEqual(pin, vault.credential)
                if index == 1 { deadline = end; XCTAssertNotNil(end) }
                if index == 2 { XCTAssertEqual(end, deadline) }
                if index == 0 || index == 4 { XCTAssertNil(end) }
            }
        }
        XCTAssertEqual(prompts, [0, 4])
        XCTAssertEqual(vault.loads, 5)
    }

    @MainActor func testTrustedPagePINIsBoundToTheExactOriginAndCertificate() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let vault = SavedVault()
        // Exercise the certificate bytes independently of the legacy account identifier.
        let other = SigningService.CertificateSummary(der: Data([2]), holder: card.holder, subjectDN: "",
            issuer: "", issuerName: "", serialDecimal: "2", sha1Hex: card.sha1Hex, notAfter: nil)
        let http = "http://bic.infodebit.md"
        let https = "https://bic.infodebit.md"
        var prompts: [Int] = []
        for (index, origin) in [http, http, https, https, https, https, https].enumerated() {
            let request = BridgeRequest(origin: origin, operation: .signData,
                                        documentName: "contract.pdf", format: "PAdES-T", pinIncluded: true)
            if index == 6 { coordinator.resetTrust() }
            let result = await coordinator.authorize(request, target: index == 4 ? other : card,
                                                     vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Missing consent") }
                prompts.append(index)
                XCTAssertTrue(consent.canTrust)
                coordinator.answer(consent, approved: true, trust: index != 4)
            }, obtainPIN: { _, _ in
                XCTFail("The website supplied a PIN")
                return nil
            })
            guard case .allow(nil, let id, let deadline) = result else { return XCTFail("Expected page PIN") }
            XCTAssertEqual(id, card.sha1Hex)
            XCTAssertEqual(deadline != nil, index == 1 || index == 3)
        }
        XCTAssertEqual(prompts, [0, 2, 4, 5, 6])
        XCTAssertEqual(vault.loads, 0)
    }
}
