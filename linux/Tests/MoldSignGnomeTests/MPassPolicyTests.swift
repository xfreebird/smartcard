import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// Public bridge callbacks only: fake readers/keyring/UI, with no installed-provider invocation.
final class MPassPolicyTests: GnomeTestCase {
    private var harness: ControllerHarness?

    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        super.tearDown()
    }

    private func make(_ cert: SigningService.CertificateSummary = Fixtures.safeNetChoices[0],
                      enabled: Bool = true) -> ControllerHarness {
        var settings = TestSettings.defaults
        settings.experimentalTokensEnabled = false
        settings.safeNetMPassEnabled = enabled
        let h = ControllerHarness(settings: settings)
        harness = h
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.controller.rereadCards()
        h.controller.setBridgeEnabled(true)
        return h
    }

    private func request(_ h: ControllerHarness, origin: String = "https://mpass.gov.md",
                         operation: BridgeRequest.Operation = .signData, names: [String] = [],
                         pinIncluded: Bool = false, algorithm: String = "SHA-1",
                         batch: String? = nil, paths: [String] = [], output: String? = nil,
                         bytes: Int? = 128, format: String? = "XAdES-T") throws -> BridgeRequest {
        let cert = try XCTUnwrap(h.controller.certificate)
        var result = BridgeRequest(origin: origin, operation: operation, documentName: "MPass sign-in",
            documentNames: names, contentBytes: bytes, format: format, pinIncluded: pinIncluded,
            algorithm: algorithm, batchSession: batch, isIDPrime: cert.isIDPrime,
            usesSignaturePIN: cert.usesSignaturePIN, inputPaths: paths, outputPath: output)
        result.usesIDPrimeMPassProvider = true
        result.certificateSHA1 = cert.sha1Hex
        result.tokenCertificateDER = cert.der
        result.tokenReader = h.controller.selectedCard?.reader
        return result
    }

    func testLateMPassPromptDeniesAfterItsPresentationOwnerWasDisposed() {
        var owner: ControllerHarness? = ControllerHarness(cards: 0, start: false)
        weak var released = owner
        let controller = owner!.controller
        owner = nil
        XCTAssertNil(released)
        var answered = false
        controller.askPIN?(PinRequest(holder: "TEST USER", purpose: "MPass sign-in", attemptsLeft: nil,
            canRemember: false, vaultProblem: nil, tokenPIN: .safeNetMPass)) { entry in
                answered = true
                XCTAssertNil(entry)
            }
        XCTAssertTrue(answered, "A queued prompt must be denied when its presenter no longer exists")
        controller.presentWindow?()
        controller.shutdown()
    }

    func testMPassIsOnByDefaultUnderItsNewKeyAndIndependentOfInstalledClients() throws {
        // On under its new key. The old one meant the installed client and was stored as false.
        for json in ["{}", #"{"safeNetMPassEnabled":false}"#, #"{"experimentalTokensEnabled":true}"#,
                     #"{"nativeTokensEnabled":true,"safeNetClientEnabled":true}"#] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertTrue(settings.safeNetMPassEnabled)
        }
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self,
            from: Data(#"{"safeNetNativeMPassEnabled":false}"#.utf8)).safeNetMPassEnabled)
        let h = make(enabled: false)
        XCTAssertFalse(h.controller.service.safeNetMPassEnabled)
        h.controller.setSafeNetMPassEnabled(true)
        XCTAssertTrue(h.controller.settings.safeNetMPassEnabled)
        XCTAssertTrue(h.controller.service.safeNetMPassEnabled)
        XCTAssertFalse(h.controller.settings.experimentalTokensEnabled)
        XCTAssertFalse(h.controller.service.safeNetClientEnabled)
        h.controller.setExperimentalTokensEnabled(true)
        h.controller.setExperimentalTokensEnabled(false)
        XCTAssertTrue(h.controller.service.safeNetMPassEnabled)
        h.controller.setNativeTokensEnabled(false)
        XCTAssertFalse(h.controller.service.safeNetMPassEnabled)
        XCTAssertTrue(h.controller.settings.safeNetMPassEnabled, "The independent choice is retained")
        h.controller.setNativeTokensEnabled(true)
        XCTAssertTrue(h.controller.service.safeNetMPassEnabled)
        h.controller.setSafeNetMPassEnabled(false)
        XCTAssertFalse(h.controller.service.safeNetMPassEnabled)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(h.controller.settings)),
                       h.controller.settings)
    }

    func testNativeMPassWorksInSandboxedPackagesWithoutInstalledClients() {
        for variable in ["FLATPAK_ID", "SNAP"] {
            let previous = ProcessInfo.processInfo.environment[variable]
            setenv(variable, "fixture-package", 1)
            defer {
                if let previous { setenv(variable, previous, 1) } else { unsetenv(variable) }
            }
            let h = make()
            XCTAssertTrue(h.controller.settings.safeNetMPassEnabled)
            XCTAssertFalse(h.controller.offersTokenClients)
            XCTAssertFalse(h.controller.service.safeNetClientEnabled)
            XCTAssertTrue(h.controller.service.safeNetMPassEnabled)
            XCTAssertTrue(h.controller.service.nativeTokensEnabled)
            XCTAssertTrue(h.vault.loads.isEmpty && h.vault.saves.isEmpty)
            h.controller.shutdown()
        }
    }

    func testMPassSavesOnlyItsProviderAccountAfterSuccessAndReusesWithFreshConsent() throws {
        let h = make()
        let cert = try XCTUnwrap(h.controller.certificate)
        let native = try XCTUnwrap(cert.savedPINCredentialID)
        let account = try XCTUnwrap(cert.linuxPINCredentialID(mpass: true))
        XCTAssertNotEqual(account, native)
        h.vault.stored[native] = "987654"
        h.cardData.stored.insert(native)
        h.controller.rereadCards()
        let request = try request(h)
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertFalse(h.consents[0].request.hasStoredPIN)
        XCTAssertNil(h.consents[0].request.trustOrigin)
        h.consents[0].answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        let prompt = h.pinRequests[0]
        XCTAssertEqual(prompt.request.tokenPIN, .safeNetMPass)
        XCTAssertTrue(prompt.request.canRemember)
        XCTAssertNil(prompt.request.vaultProblem)
        XCTAssertTrue(prompt.request.purpose.contains("mpass.gov.md"))
        XCTAssertEqual(prompt.request.certificateFingerprint, cert.der.sha256().hexString.lowercased())
        prompt.answer(PinEntry(pin: "123456", remember: true))
        guard case .allow(let pin, let certificate, let trust)? = decision else { return XCTFail("Expected approval") }
        XCTAssertEqual(pin, "123456")
        XCTAssertEqual(certificate, cert.sha1Hex)
        XCTAssertNil(trust)
        XCTAssertTrue(h.vault.saves.isEmpty, "Approval alone cannot persist a PIN")
        h.bridge.onSignResult?(request, nil)
        XCTAssertTrue(h.settle(until: { h.vault.saves.count == 1 && h.controller.identityCards.tokenPINs.contains { $0.id == account } }))
        XCTAssertEqual(h.vault.saves.map(\.certID), [account])
        XCTAssertEqual(h.vault.stored[native], "987654")
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
        XCTAssertEqual(Set(h.controller.identityCards.tokenPINs.map(\.id)), Set([native, account]))

        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2, "No website trust or batch approval is reused")
        XCTAssertTrue(h.consents[1].request.hasStoredPIN)
        h.consents[1].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertNil(decision)
        XCTAssertEqual(h.pinRequests.count, 1)
        XCTAssertTrue(h.confirmations[0].body.contains(L10n.text(.token_saved_mpass_title)))
        h.confirmations[0].answer(true)
        guard case .allow(let reused, _, nil)? = decision else { return XCTFail("Expected separately approved reuse") }
        XCTAssertEqual(reused, "123456")
        h.bridge.onSignResult?(request, IDPrimeMPassError.outcomeUnknown)
        XCTAssertTrue(h.settle(until: { h.vault.deleted.contains(account) }))
        XCTAssertNil(h.vault.stored[account])
        XCTAssertEqual(h.vault.stored[native], "987654")
        XCTAssertFalse(h.vault.loads.contains(native))
        XCTAssertEqual(h.vault.saves.count, 1)
    }

    func testNativeMPassRemembersUnderTheTokenAccountAndReusesItAfterFreshApproval() throws {
        let h = make()
        let cert = try XCTUnwrap(h.controller.certificate)
        let account = try XCTUnwrap(cert.savedPINCredentialID)
        var native = try request(h)
        native.usesIDPrimeMPassProvider = false
        native.usesNativeIDPrimeMPass = true
        var decision: BridgeDecision?
        h.bridge.authorize?(native) { decision = $0 }
        XCTAssertFalse(h.consents[0].request.hasStoredPIN)
        XCTAssertNil(h.consents[0].request.trustOrigin)
        h.consents[0].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertEqual(h.pinRequests[0].request.tokenPIN, .safeNetUser, "The PIN that signs documents")
        XCTAssertTrue(h.pinRequests[0].request.canRemember)
        h.pinRequests[0].answer(PinEntry(pin: "123456", remember: true))
        guard case .allow("123456", _, nil)? = decision else { return XCTFail("Expected approval") }
        h.settle()
        XCTAssertTrue(h.vault.saves.isEmpty, "Saved only after the signature verified")
        h.bridge.onSignResult?(native, nil)
        XCTAssertTrue(h.settle(until: { h.controller.identityCards.tokenPINs.contains { $0.id == account } }, timeout: 3))
        XCTAssertEqual(h.vault.stored, [account: "123456"])

        decision = nil
        h.bridge.authorize?(native) { decision = $0 }
        XCTAssertTrue(h.consents[1].request.hasStoredPIN)
        XCTAssertNil(decision)
        h.consents[1].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertNil(decision, "A saved PIN waits for its own approval")
        h.confirmations[0].answer(true)
        guard case .allow("123456", _, nil)? = decision else { return XCTFail("Expected approved reuse") }
        XCTAssertEqual(h.pinRequests.count, 1)
        h.bridge.onSignResult?(native, CardError.wrongPIN(remaining: 2))
        XCTAssertTrue(h.settle(until: { h.vault.stored[account] == nil }, timeout: 3))

        // The next prompt names what the token said, and switching MPass off denies it.
        decision = nil
        h.bridge.authorize?(native) { decision = $0 }
        h.consents[2].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        XCTAssertEqual(h.pinRequests[1].request.attemptsLeft, 2)
        h.controller.setSafeNetMPassEnabled(false)
        h.pinRequests[1].answer(PinEntry(pin: "123456", remember: true))
        guard case .deny? = decision else { return XCTFail("Switched off while the PIN was asked") }
        decision = nil
        h.bridge.authorize?(native) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("MPass is off") }
    }

    func testMPassRefusesBroaderRequestsBeforeConsentOrPIN() throws {
        let h = make()
        let cases = [try request(h, origin: "https://msign.gov.md"),
                     try request(h, operation: .signFile), try request(h, operation: .signPDF),
                     try request(h, names: ["first", "second"]), try request(h, pinIncluded: true),
                     try request(h, algorithm: "SHA-256"), try request(h, batch: "prior-approval"),
                     try request(h, paths: ["/tmp/example.txt"]), try request(h, output: "/tmp/out.xml"),
                     try request(h, bytes: nil), try request(h, bytes: 0), try request(h, format: "PAdES")]
        for request in cases {
            var answer: BridgeDecision?
            h.bridge.authorize?(request) { answer = $0 }
            guard case .deny? = answer else { return XCTFail("Unexpected broader MPass request") }
        }
        for changedIdentity in 0..<5 {
            var changed = try request(h)
            switch changedIdentity {
            case 0: changed.tokenCertificateDER = Data("different-certificate".utf8)
            case 1: changed.tokenReader = "Other reader"
            case 2: changed.requiresNativePIN = false
            case 3: changed.remoteCard = true
            default: changed.contactlessCard = true
            }
            var answer: BridgeDecision?
            h.bridge.authorize?(changed) { answer = $0 }
            guard case .deny? = answer else { return XCTFail("Unexpected changed credential or transport") }
        }
        h.controller.setSafeNetMPassEnabled(false)
        var answer: BridgeDecision?
        h.bridge.authorize?(try request(h)) { answer = $0 }
        guard case .deny? = answer else { return XCTFail("MPass must remain explicit opt-in") }
        XCTAssertTrue(h.consents.isEmpty && h.pinRequests.isEmpty && h.vault.loads.isEmpty)
    }

    func testMPassRefusesSignatureRoleAndRevocationWhileConsentOrPINIsPending() throws {
        var h = make(Fixtures.safeNetChoices[1])
        var decision: BridgeDecision?
        h.bridge.authorize?(try request(h)) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Signature role is not the MPass user role") }
        XCTAssertTrue(h.consents.isEmpty && h.pinRequests.isEmpty)
        h.controller.shutdown()
        h = make()
        let request = try request(h)
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        h.controller.setSafeNetMPassEnabled(false)
        h.consents[0].answer(.sign)
        guard case .deny? = decision else { return XCTFail("Revoked consent") }
        XCTAssertTrue(h.pinRequests.isEmpty)
        h.controller.setSafeNetMPassEnabled(true)
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        h.consents[1].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.controller.setSafeNetMPassEnabled(false)
        h.pinRequests[0].answer(PinEntry(pin: "123456", remember: true))
        guard case .deny? = decision else { return XCTFail("Revoked pending PIN") }
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertTrue(h.vault.loads.allSatisfy { $0 == h.controller.certificate?.linuxPINCredentialID(mpass: true) })
    }

    func testMPassFailuresNeverOfferGenericRetryOrDeleteAnUnrelatedStoredPIN() throws {
        let h = make()
        let account = try XCTUnwrap(h.controller.certificate?.savedPINCredentialID)
        h.vault.stored[account] = "987654"
        let request = try request(h)
        var failures: [(IDPrimeMPassError, L10n.Key)] = [(.unavailable, .token_mpass_sac_unavailable),
            (.outcomeUnknown, .token_mpass_sac_unknown), (.invalidSignature, .token_mpass_sac_invalid_signature)]
        #if os(Linux)
        failures.append((.pinCountLow, .token_mpass_sac_pin_count_low))
        XCTAssertNotEqual(UserFacingError.describe(IDPrimeMPassError.pinCountLow).message,
                          UserFacingError.describe(IDPrimeMPassError.unavailable).message)
        #endif
        for (error, key) in failures {
            let text = UserFacingError.describe(error)
            XCTAssertEqual(text.message, L10n.text(key))
            XCTAssertTrue(text.recovery.isEmpty)
            h.bridge.onSignResult?(request, error)
        }
        h.bridge.onSignResult?(request, CardError.wrongPIN(remaining: 2))
        h.settle()
        XCTAssertTrue(h.vault.loads.isEmpty && h.vault.saves.isEmpty)
        XCTAssertTrue(h.vault.deleted.allSatisfy { $0 != account })
        XCTAssertEqual(h.vault.stored[account], "987654")
    }
}
