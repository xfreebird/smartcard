import Dispatch
import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// Real controller callbacks with synthetic certificates, fake Secret Service and no card commands.
final class BrowserTokenPINTests: GnomeTestCase {
    private var harness: ControllerHarness?
    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        super.tearDown()
    }

    private func make(_ cert: SigningService.CertificateSummary = Fixtures.tokenChoices[0]) -> ControllerHarness {
        var settings = TestSettings.defaults
        settings.experimentalTokensEnabled = true
        settings.safeNetClientEnabled = true
        settings.cryptoMateClientEnabled = true
        let h = ControllerHarness(settings: settings)
        harness = h
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.controller.rereadCards()
        h.controller.setBridgeEnabled(true)
        return h
    }

    private func request(_ h: ControllerHarness) throws -> BridgeRequest {
        let cert = try XCTUnwrap(h.controller.certificate)
        var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "sample.pdf",
            contentBytes: 123, format: "PAdES", pinIncluded: true,
            isEPass2003: cert.isEPass2003, isIDPrime: cert.isIDPrime,
            isSafeNetClient: cert.isSafeNetClient, isCryptoMateClient: cert.isCryptoMateClient,
            usesSignaturePIN: cert.usesSignaturePIN)
        request.certificateSHA1 = cert.sha1Hex
        request.tokenCertificateDER = cert.der
        request.tokenReader = Fixtures.readers[0]
        request.requiresNativePIN = true
        return request
    }

    private func approve(_ h: ControllerHarness, _ request: BridgeRequest, remember: Bool = true) throws {
        let consentCount = h.consents.count
        let promptCount = h.pinRequests.count
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, consentCount + 1)
        XCTAssertNil(h.consents.last?.request.trustOrigin)
        XCTAssertFalse(h.consents.last!.request.usesPagePIN)
        h.consents.last!.answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == promptCount + 1 }))
        let prompt = try XCTUnwrap(h.pinRequests.last)
        XCTAssertTrue(prompt.request.canRemember)
        prompt.answer(PinEntry(pin: "12345678", remember: remember))
        guard case .allow(let pin, _, nil)? = decision else { return XCTFail("Expected one approved token operation") }
        XCTAssertEqual(pin, "12345678")
    }

    func testEverySupportedBrowserTokenSavesOnlyAfterItsMatchingVerifiedResult() throws {
        for cert in [Fixtures.tokenChoices[0], Fixtures.safeNetChoices[0], Fixtures.safeNetChoices[1],
                     Fixtures.safeNetClientChoices[0], Fixtures.cryptoMateChoices[0]] {
            let h = make(cert)
            let account = try XCTUnwrap(cert.linuxPINCredentialID)
            let request = try request(h)
            try approve(h, request)
            XCTAssertTrue(h.vault.saves.isEmpty)
            var unrelated = request
            unrelated.tokenReader = "Another reader"
            h.bridge.onSignResult?(unrelated, nil)
            h.settle()
            XCTAssertTrue(h.vault.saves.isEmpty)
            h.bridge.onSignResult?(request, nil)
            XCTAssertTrue(h.settle(until: { h.vault.saves.count == 1 && h.controller.identityCards.tokenPINs.contains { $0.id == account } }))
            XCTAssertEqual(h.vault.saves.map(\.certID), [account])
            XCTAssertEqual(h.controller.identityCards.tokenPINs.map(\.id), [account])
            h.bridge.onSignResult?(request, nil)
            h.settle()
            XCTAssertEqual(h.vault.saves.count, 1, "Duplicate completion cannot save twice")
            XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
            h.controller.shutdown()
        }
    }

    func testNoSaveChoiceAndFailureNeverStoreBrowserCredentials() throws {
        for remember in [false, true] {
            let h = make(Fixtures.safeNetClientChoices[0])
            let request = try request(h)
            try approve(h, request, remember: remember)
            h.bridge.onSignResult?(request, remember ? CardError.signFailed("unavailable") : nil)
            h.settle()
            XCTAssertTrue(h.vault.saves.isEmpty)
            XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
            h.controller.shutdown()
        }
    }

    func testForgetDisableAndShutdownRevokeAnApprovedLateBrowserSave() throws {
        for action in 0..<4 {
            let h = make(Fixtures.safeNetClientChoices[0])
            let account = try XCTUnwrap(h.controller.certificate?.linuxPINCredentialID)
            let request = try request(h)
            try approve(h, request)
            switch action {
            case 0: h.controller.forgetPIN(forCertificateID: account)
            case 1: h.controller.forgetAllPINs()
            case 2: h.controller.setSafeNetClientEnabled(false)
            default: h.controller.shutdown()
            }
            h.bridge.onSignResult?(request, nil)
            h.settle()
            XCTAssertTrue(h.vault.saves.isEmpty)
            XCTAssertNil(h.vault.stored[account])
            XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
            h.controller.shutdown()
        }
    }

    func testRevocationDuringBrowserKeyringSaveRollsBackTheLateWriteAndMetadata() throws {
        for action in 0..<3 {
            let h = make()
            let account = try XCTUnwrap(h.controller.certificate?.linuxPINCredentialID)
            let request = try request(h)
            let entered = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            h.vault.afterSave = { entered.signal(); _ = release.wait(timeout: .now() + 5) }
            defer { release.signal() }
            try approve(h, request)
            h.bridge.onSignResult?(request, nil)
            XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
            switch action {
            case 0: h.controller.forgetPIN(forCertificateID: account)
            case 1: h.controller.setNativeTokensEnabled(false)
            default: h.controller.shutdown()
            }
            release.signal()
            XCTAssertTrue(h.settle(until: { h.vault.deleted.contains(account) }))
            h.settle()
            XCTAssertNil(h.vault.stored[account])
            XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
            h.controller.shutdown()
        }
    }

    func testProviderLookupRequiresFreshLocalConsentAndSeparateReuseConfirmation() throws {
        let h = make(Fixtures.cryptoMateChoices[0])
        let account = try XCTUnwrap(h.controller.certificate?.linuxPINCredentialID)
        let request = try request(h)
        h.vault.stored[account] = "12345678"
        h.cardData.stored.insert(account)
        h.controller.rereadCards()
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertTrue(h.vault.loads.isEmpty)
        XCTAssertTrue(h.consents[0].request.hasStoredPIN)
        h.consents[0].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertNil(decision)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.confirmations[0].body.contains(L10n.text(.token_saved_cryptomate_client_title)))
        h.confirmations[0].answer(false)
        guard case .deny? = decision else { return XCTFail("Cancelled saved-PIN confirmation must deny") }
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.stored[account], "12345678")
    }

    func testSaveFailureDoesNotReportStoredPINOrFailTheSuccessfulSignature() throws {
        let h = make()
        h.vault.saveFails = true
        let request = try request(h)
        try approve(h, request)
        h.bridge.onSignResult?(request, nil)
        XCTAssertTrue(h.settle(until: { h.toasts.contains(L10n.text(.token_saved_pin_save_failed)) }))
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
        XCTAssertEqual(h.controller.activity.first?.kind, .bridge)
        XCTAssertTrue(h.controller.activity.first?.ok == true)
    }

    func testUncertainSecretServiceWriteRollsBackOnlyTheExactAccount() throws {
        let queue = DispatchQueue(label: "test.uncertain-save")
        let authority = PINSaveAuthority(queue: queue)
        let account = "token-v1:safenet-client:user:" + String(repeating: "a", count: 64)
        let other = "token-v1:idprime:user:" + String(repeating: "b", count: 64)
        var stored = [other: "unrelated"]
        let permit = authority.permit(for: account)
        let saved = permit.perform({
            stored[account] = "test credential"
            throw NSError(domain: "SecretService", code: 1)
        }, ifRevoked: { stored.removeValue(forKey: account) })
        XCTAssertFalse(saved)
        XCTAssertNil(stored[account])
        XCTAssertEqual(stored[other], "unrelated")
    }

    func testInstalledClientAccountsAreIsolatedFromNativeAndOtherProvidersForSameCertificate() throws {
        let cert = Fixtures.safeNetChoices[0]
        func identity(epass: Bool = false, idprime: Bool = false, safenet: Bool = false, crypto: Bool = false) -> SigningService.CertificateSummary {
            SigningService.CertificateSummary(der: cert.der, holder: cert.holder, subjectDN: cert.subjectDN,
                issuer: cert.issuer, issuerName: cert.issuerName, serialDecimal: cert.serialDecimal,
                sha1Hex: cert.sha1Hex, notAfter: cert.notAfter,
                isEPass2003: epass, isIDPrime: idprime, isSafeNetClient: safenet, isCryptoMateClient: crypto)
        }
        let accounts = try [identity(epass: true), identity(idprime: true), identity(safenet: true), identity(crypto: true)]
            .map { try XCTUnwrap($0.linuxPINCredentialID) } + [try XCTUnwrap(cert.linuxPINCredentialID(mpass: true))]
        XCTAssertEqual(Set(accounts).count, 5)
        for id in accounts {
            let metadata = try XCTUnwrap(SavedTokenPIN(id: id))
            XCTAssertTrue(metadata.valid)
            XCTAssertEqual(metadata.fingerprint, cert.der.sha256().hexString.lowercased())
        }
        XCTAssertNil(identity(safenet: true, crypto: true).linuxPINCredentialID)
        XCTAssertNil(identity(idprime: true, safenet: true).linuxPINCredentialID)
    }
}
