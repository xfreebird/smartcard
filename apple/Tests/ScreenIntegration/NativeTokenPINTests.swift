import XCTest
@testable import MoldSignKit

@MainActor
final class NativeTokenPINTests: XCTestCase {
    func testSigningInputDistinguishesIncompleteValuesFromInvalidPaste() {
        let eid = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: false)
        XCTAssertTrue(eid.accepts("4071"))
        XCTAssertFalse(eid.accepts("4071a"))
        XCTAssertFalse(eid.accepts("407140719"))
        XCTAssertFalse(eid.accepts("٤٠٧١"))
        for kind in USBTokenPIN.allCases {
            let digitsOnly = kind == .safeNetUser || kind == .safeNetSignature
            let maximum = kind.isNative ? 16 : 64
            XCTAssertNil(kind.formatError("", editing: false))
            XCTAssertNil(kind.formatError("27", editing: true))
            XCTAssertEqual(kind.formatError("27", editing: false), .pin_wrong_length)
            XCTAssertEqual(kind.formatError("٢", editing: true), digitsOnly ? .pin_digits_only : .pin_ascii_only)
            XCTAssertEqual(kind.formatError("9046\n", editing: true), digitsOnly ? .pin_digits_only : .pin_ascii_only)
            XCTAssertEqual(kind.formatError("9? 3", editing: true), digitsOnly ? .pin_digits_only : nil)
            let full = String(repeating: "6", count: maximum)
            XCTAssertNil(kind.formatError(full, editing: true))
            XCTAssertTrue(kind.accepts(full))
            XCTAssertEqual(kind.formatError(full + "7", editing: true), .pin_wrong_length)
            XCTAssertFalse(kind.accepts(full + "7"))
        }
    }

    func testManualSigningPromptUsesStructuredIdentityWithoutParsingDisplayName() async {
        let identity = PINPromptIdentity(holder: "Test · Holder", organization: "Lab · Example",
                                         expiry: "Expiry", fingerprint: "SHA-256 ABCD")
        let coordinator = PINCoordinator()
        let result = await coordinator.obtain(certID: nil, holder: "Display summary", allowRemember: false,
            tokenPIN: .safeNetSignature, documentNames: ["First.pdf", "Second.pdf"], identity: identity,
            vault: MemoryPinVault(), attemptsLeft: 1) {
                defer { coordinator.cancelPIN() }
                XCTAssertEqual(coordinator.request?.identity, identity)
                XCTAssertEqual(coordinator.request?.tokenPIN, .safeNetSignature)
                XCTAssertEqual(coordinator.request?.attemptsLeft, 1)
                XCTAssertEqual(coordinator.request?.documentNames.count, 2)
                XCTAssertEqual(coordinator.request?.canRemember, false)
            }
        XCTAssertNil(result)
        XCTAssertNil(coordinator.request)
        XCTAssertNil(PinRequest(holder: "Card", attemptsLeft: nil, canRemember: true, identity: identity).identity)
    }

    private func certificate(signature: Bool = false) -> SigningService.CertificateSummary {
        .init(der: Data([1]), holder: "Fixture", subjectDN: "", issuer: "", issuerName: "", serialDecimal: "1",
              sha1Hex: String(repeating: "a", count: 40), notAfter: nil, isIDPrime: true, usesSignaturePIN: signature)
    }

    func testTokenPINHelpKeepsExactNativeFamilyRoleAndNeverEnablesMutation() throws {
        let user = certificate(), signature = certificate(signature: true)
        let userHelp = try XCTUnwrap(TokenPINHelpContext(certificate: user))
        let signatureHelp = try XCTUnwrap(TokenPINHelpContext(certificate: signature))
        XCTAssertEqual(userHelp.certificate, user)
        XCTAssertEqual(signatureHelp.certificate, signature)
        XCTAssertEqual(userHelp.role, .safeNetUser)
        XCTAssertEqual(signatureHelp.role, .safeNetSignature)
        XCTAssertEqual(userHelp.detail, .token_pin_change_help_safenet_user)
        XCTAssertEqual(signatureHelp.detail, .token_pin_change_help_safenet_signature)
        XCTAssertNotEqual(userHelp.id, signatureHelp.id)
        XCTAssertTrue(userHelp.warnsAboutLinkedPINs)
        XCTAssertTrue(signatureHelp.warnsAboutLinkedPINs)
        XCTAssertFalse(TokenPINChangeCapability().isAvailable)

        func summary(der: Data = Data([1]), epass: Bool = false, idPrime: Bool = false,
                     client: Bool = false, cryptoMate: Bool = false, signature: Bool = false) -> SigningService.CertificateSummary {
            .init(der: der, holder: "Fixture", subjectDN: "", issuer: "", issuerName: "", serialDecimal: "1",
                  sha1Hex: String(repeating: "a", count: 40), notAfter: nil, isEPass2003: epass,
                  isIDPrime: idPrime, isSafeNetClient: client, isCryptoMateClient: cryptoMate, usesSignaturePIN: signature)
        }
        let epass = try XCTUnwrap(TokenPINHelpContext(certificate: summary(epass: true)))
        XCTAssertEqual(epass.role, .ePass2003)
        XCTAssertEqual(epass.detail, .token_pin_change_help_epass)
        XCTAssertFalse(epass.warnsAboutLinkedPINs)
        for unsupported in [summary(), summary(client: true), summary(cryptoMate: true),
                            summary(epass: true, idPrime: true), summary(epass: true, signature: true),
                            summary(der: Data(), idPrime: true)] {
            XCTAssertNil(TokenPINHelpContext(certificate: unsupported))
        }
    }

    private final class Vault: PinStoring {
        var values: [String: String] = [:]
        var loads: [String] = []
        var existenceQueries: [String] = []
        var cancelled = false
        var pauseLoad = false
        var loadIsPaused = false
        private var continuation: CheckedContinuation<Void, Never>?
        func savedAccounts() -> [String] { Array(values.keys) }
        func hasPIN(certID: String) -> Bool { existenceQueries.append(certID); return values[certID] != nil }
        func save(_ pin: String, certID: String) { values[certID] = pin }
        func load(certID: String, reason: String) async -> String? {
            loads.append(certID)
            if pauseLoad {
                await withCheckedContinuation { continuation = $0; loadIsPaused = true }
                loadIsPaused = false
            }
            return cancelled ? nil : values[certID]
        }
        func resumeLoad() { continuation?.resume(); continuation = nil }
        func delete(certID: String) -> Bool { values[certID] = nil; return true }
    }

    #if os(macOS)
    func testMPassProviderErrorsNeverOfferGenericRetryOrInvalidateStoredNativePINs() {
        let cases: [(IDPrimeMPassError, L10n.Key)] = [(.unavailable, .token_mpass_unavailable),
            (.authenticationFailed, .token_mpass_authentication_failed),
            (.outcomeUnknown, .token_mpass_outcome_unknown), (.invalidSignature, .token_mpass_invalid_signature)]
        for (error, key) in cases {
            let presentation = AppModel.describe(error)
            XCTAssertEqual(presentation.message, L10n.text(key))
            XCTAssertTrue(presentation.recovery.isEmpty)
            XCTAssertFalse(AppModel.invalidatesSavedTokenPIN(error))
        }
    }

    private func mpassRequest(_ certificate: SigningService.CertificateSummary,
                              origin: String = "https://mpass.gov.md") -> BridgeRequest {
        var request = BridgeRequest(origin: origin, operation: .signData, documentName: "MPass login",
                                    contentBytes: 64, format: "XAdES-T", pinIncluded: false, algorithm: "SHA-1",
                                    isIDPrime: true, usesSignaturePIN: certificate.usesSignaturePIN)
        request.certificateSHA1 = certificate.sha1Hex
        request.tokenCertificateDER = certificate.der
        request.tokenReader = "Fixture reader"
        request.usesIDPrimeMPassProvider = true
        return request
    }

    func testMPassProviderRequiresFreshConsentAndNeverConsultsTheNativeAccount() async throws {
        let coordinator = BridgeAuthorizationCoordinator(), pins = PINCoordinator(), vault = Vault()
        let target = certificate(), account = try XCTUnwrap(target.savedPINCredentialID)
        let provider = try XCTUnwrap(target.pinAccount(mpass: true))
        XCTAssertNotEqual(account, provider)
        XCTAssertNil(certificate(signature: true).pinAccount(mpass: true))
        XCTAssertFalse(USBTokenPIN.safeNetUser.acceptsCredentialID(provider))
        XCTAssertFalse(USBTokenPIN.safeNetUser.acceptsCredentialID(account, mpass: true))
        vault.values[account] = "existing-fixture-value"
        var consents = 0, manualEntries = 0
        for _ in 0..<2 {
            let request = mpassRequest(target)
            let result = await coordinator.authorize(request, target: target, vault: vault, present: {
                guard let consent = coordinator.request else { return XCTFail("Fresh provider consent required") }
                consents += 1
                XCTAssertTrue(consent.request.usesIDPrimeMPassProvider)
                XCTAssertFalse(consent.hasStoredPIN)
                XCTAssertFalse(consent.canTrust)
                coordinator.answer(consent, approved: true, trust: true)
            }, obtainPIN: { _, holder in
                let entry = await pins.obtain(certID: provider, holder: holder, allowRemember: true, tokenPIN: .safeNetUser,
                    usesIDPrimeMPassProvider: true, vault: vault, attemptsLeft: nil, present: {
                        guard let prompt = pins.request else { return XCTFail("Manual provider PIN required") }
                        manualEntries += 1
                        XCTAssertTrue(prompt.usesIDPrimeMPassProvider)
                        XCTAssertTrue(prompt.canRemember)
                        pins.submitPIN("001234", remember: true, for: prompt)
                    })
                XCTAssertEqual(entry?.remember, true)
                return entry?.pin
            })
            guard case .allow(let pin, let selected, let trustDeadline) = result else { return XCTFail("Expected manual approval") }
            XCTAssertEqual(pin, "001234")
            XCTAssertEqual(selected, target.sha1Hex)
            XCTAssertNil(trustDeadline)
        }
        XCTAssertEqual(consents, 2)
        XCTAssertEqual(manualEntries, 2)
        XCTAssertEqual(Set(vault.existenceQueries), [provider])
        XCTAssertTrue(vault.loads.isEmpty)
        XCTAssertEqual(vault.values, [account: "existing-fixture-value"])
    }

    func testMPassProviderRefusesWrongOriginRoleBindingAndRequestBeforeConsentOrPIN() async {
        let target = certificate(), vault = Vault()
        var requests = [mpassRequest(target, origin: "https://msign.gov.md"), mpassRequest(certificate(signature: true))]
        var missingReader = mpassRequest(target); missingReader.tokenReader = nil; requests.append(missingReader)
        var swapped = mpassRequest(target); swapped.tokenCertificateDER = Data([2]); requests.append(swapped)
        var phone = mpassRequest(target); phone.remoteCard = true; requests.append(phone)
        var contactless = mpassRequest(target); contactless.contactlessCard = true; requests.append(contactless)
        var files = mpassRequest(target); files.inputPaths = ["/fixture/document.pdf"]; requests.append(files)
        var algorithm = mpassRequest(target); algorithm.algorithm = "SHA-256"; requests.append(algorithm)
        for request in requests {
            let coordinator = BridgeAuthorizationCoordinator()
            let result = await coordinator.authorize(request, target: target, vault: vault,
                present: { XCTFail("Ineligible requests stop before consent") },
                obtainPIN: { _, _ in XCTFail("Ineligible requests stop before PIN"); return nil })
            guard case .deny = result else { return XCTFail("Expected denial") }
        }
        XCTAssertTrue(vault.existenceQueries.isEmpty)
        XCTAssertTrue(vault.loads.isEmpty)
    }

    func testRevokingManualMPassPINRejectsItsLateReplyWithoutReadingOrChangingSavedPINs() async throws {
        let pins = PINCoordinator(), vault = Vault(), target = certificate()
        let account = try XCTUnwrap(target.savedPINCredentialID)
        vault.values[account] = "existing-fixture-value"
        let acquisition = Task {
            await pins.obtain(certID: account, holder: "Fixture", allowRemember: true, tokenPIN: .safeNetUser,
                              usesIDPrimeMPassProvider: true, vault: vault, attemptsLeft: nil, present: {})
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while pins.request == nil, ContinuousClock.now < deadline { await Task.yield() }
        let prompt = try XCTUnwrap(pins.request)
        pins.revoke(certID: account)
        pins.submitPIN("001234", remember: true, for: prompt)
        let result = await acquisition.value
        XCTAssertNil(result)
        XCTAssertTrue(vault.existenceQueries.isEmpty)
        XCTAssertTrue(vault.loads.isEmpty)
        XCTAssertEqual(vault.values, [account: "existing-fixture-value"])
    }
    #endif

    func testNewTokenPINsRequireAnExplicitSaveChoiceForEachRole() {
        for role in [USBTokenPIN.ePass2003, .safeNetUser, .safeNetSignature] {
            let request = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: true, tokenPIN: role)
            XCTAssertTrue(request.canRemember)
            XCTAssertFalse(request.savePINSelectedByDefault)
        }
        let eid = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: true)
        XCTAssertTrue(eid.savePINSelectedByDefault, "Keep the existing eID preference")
    }

    #if os(iOS)
    func testMobileMPassUnsupportedHasActionableMobileCopyWithoutRetryOrDesktopInstructions() {
        let presentation = AppModel.describe(IDPrimeMPassError.mobileUnsupported)
        XCTAssertEqual(presentation.message, L10n.text(.token_mpass_mobile_unsupported))
        XCTAssertTrue(presentation.recovery.isEmpty)
        XCTAssertFalse(AppModel.invalidatesSavedTokenPIN(IDPrimeMPassError.mobileUnsupported))
    }
    #endif

    func testCEIApprovalDiscardsAuthenticationPINAndPreservesCancellation() async {
        let coordinator = PINCoordinator(), vault = Vault()
        vault.values["cei"] = "1234"
        let manual = await coordinator.obtain(certID: "cei", holder: "Fixture", allowRemember: true,
            tokenPIN: nil, documentNames: ["test.pdf"], vault: vault, attemptsLeft: nil, country: .romania) {
                guard let prompt = coordinator.request else { return XCTFail("Missing CEI signing prompt") }
                XCTAssertEqual(prompt.country, .romania)
                XCTAssertFalse(prompt.accepts("1234"))
                coordinator.submitPIN("012345", remember: false, for: prompt)
            }
        XCTAssertEqual(manual?.pin, "012345")
        vault.cancelled = true
        let cancelled = await coordinator.obtain(certID: "cei", holder: "Fixture", allowRemember: true,
            tokenPIN: nil, documentNames: ["test.pdf"], vault: vault, attemptsLeft: nil, country: .romania) {
                XCTFail("Cancelling device authentication cancels signing")
                coordinator.cancelPIN()
            }
        XCTAssertNil(cancelled)
    }

    func testNativeSavedPINRequiresFreshVaultAuthenticationForEveryOperation() async throws {
        let coordinator = PINCoordinator(), vault = Vault()
        let certificate = certificate(signature: true)
        let account = try XCTUnwrap(certificate.savedPINCredentialID)
        vault.values[account] = "001234"
        for name in ["first.pdf", "second.pdf"] {
            let entry = await coordinator.obtain(certID: account, holder: "Fixture", allowRemember: true,
                tokenPIN: .safeNetSignature, documentNames: [name], vault: vault, attemptsLeft: nil,
                present: { XCTFail("A stored PIN uses the protected vault") })
            XCTAssertEqual(entry?.pin, "001234")
            XCTAssertEqual(entry?.remember, false)
        }
        XCTAssertEqual(vault.loads, [account, account])
        vault.cancelled = true
        let cancelled = await coordinator.obtain(certID: account, holder: "Fixture", allowRemember: true,
            tokenPIN: .safeNetSignature, vault: vault, attemptsLeft: nil,
            present: { XCTFail("Cancelling authentication must not open a manual prompt") })
        XCTAssertNil(cancelled)
    }

    func testWrongFamilyOrRoleCannotReadOrOverwriteAnExistingAccount() async {
        let coordinator = PINCoordinator(), vault = Vault()
        let certificate = certificate()
        let accounts = [certificate.savedPINCredentialID!, certificate.sha1Hex,
                        "token-v1:epass2003:user:" + String(repeating: "a", count: 64)]
        for account in accounts {
            vault.values[account] = "001234"
            let result = await coordinator.obtain(certID: account, holder: "Fixture", allowRemember: true,
                tokenPIN: .safeNetSignature, vault: vault, attemptsLeft: nil, present: {
                    guard let prompt = coordinator.request else { return XCTFail("Expected manual PIN") }
                    XCTAssertFalse(prompt.canRemember)
                    coordinator.submitPIN("000001", remember: true, for: prompt)
                })
            XCTAssertEqual(result?.pin, "000001")
            XCTAssertEqual(result?.remember, false)
        }
        XCTAssertTrue(vault.loads.isEmpty)
    }

    func testRevokingAProtectedLookupRejectsItsLateSuccessfulValue() async throws {
        let coordinator = PINCoordinator(), vault = Vault(), certificate = certificate()
        let account = try XCTUnwrap(certificate.savedPINCredentialID)
        vault.values[account] = "001234"
        vault.pauseLoad = true
        let acquisition = Task {
            await coordinator.obtain(certID: account, holder: "Fixture", allowRemember: true, tokenPIN: .safeNetUser,
                vault: vault, attemptsLeft: nil, present: { XCTFail("No manual prompt after protected authentication") })
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while !vault.loadIsPaused, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(vault.loadIsPaused)
        coordinator.revoke(certID: account)
        vault.resumeLoad() // A provider may complete successfully after cancellation; its value is still revoked.
        let result = await acquisition.value
        XCTAssertNil(result)
        XCTAssertNil(coordinator.request)
    }

    func testTokenStorageNeverApprovesARefusedBrowserRequest() async {
        let coordinator = BridgeAuthorizationCoordinator(), vault = Vault()
        let certificate = certificate()
        vault.values[certificate.savedPINCredentialID!] = "001234"
        var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData,
                                    documentName: "fixture.pdf", format: "PAdES-T", pinIncluded: true, isIDPrime: true)
        request.certificateSHA1 = certificate.sha1Hex
        request.tokenCertificateDER = certificate.der
        request.tokenReader = "Fixture reader"
        let result = await coordinator.authorize(request, target: certificate, vault: vault, present: {
            guard let consent = coordinator.request else { return XCTFail("Native approval is required") }
            XCTAssertFalse(consent.canTrust)
            XCTAssertTrue(consent.hasStoredPIN)
            coordinator.answer(consent, approved: false)
        }, obtainPIN: { _, _ in XCTFail("Refusal stops before protected credential lookup"); return nil })
        guard case .deny = result else { return XCTFail("A saved token PIN cannot authorize signing") }
        XCTAssertTrue(vault.loads.isEmpty)
    }

    func testWrongBlockedAndUnknownPINOutcomesInvalidateNativeCredentials() {
        XCTAssertTrue(AppModel.invalidatesSavedTokenPIN(CardError.wrongPIN(remaining: 2)))
        XCTAssertTrue(AppModel.invalidatesSavedTokenPIN(CardError.pinBlocked))
        XCTAssertTrue(AppModel.invalidatesSavedTokenPIN(CardError.signFailed("ePass2003 PIN outcome unknown")))
        XCTAssertTrue(AppModel.invalidatesSavedTokenPIN(CardError.signFailed("SafeNet PIN outcome unknown")))
        XCTAssertFalse(AppModel.invalidatesSavedTokenPIN(CardError.cardChanged))
        XCTAssertFalse(AppModel.invalidatesSavedTokenPIN(CardError.cardNotResponding))
    }
}
