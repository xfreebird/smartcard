#if DEBUG
import SwiftUI
import XCTest
@testable import MoldSignKit

/// Records what the app sends: like the core, a step refused by the app ends the change before that. It never opens a reader.
final class FakeTokenPINChanger: TokenPINChanging, @unchecked Sendable {
    var available = true
    var result: Result<TokenPINChangeResult, Error> = .success(TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success))
    var steps: [TokenPINChangeStep] = [.checkingCard, .readingStatus, .changing]
    var affected: Set<String> = []
    var calls: [(kind: USBTokenPIN, reader: String, certificate: Data, insertion: String)] = []
    var beforeSending: (() -> Void)?
    /// Runs on the worker before a step is reported.
    var beforeStep: ((TokenPINChangeStep) -> Void)?
    func isAvailable(_ kind: USBTokenPIN) -> Bool { available }
    func attempts(_ kind: USBTokenPIN, reader: String, certificate: Data) throws -> TokenPINAttempts? {
        kind == .ePass2003 ? .upTo(10) : .remaining(5)
    }
    func change(_ kind: USBTokenPIN, current: String, new: String, reader: String, certificate: Data, insertion: String,
                progress: @escaping (TokenPINChangeStep) throws -> Void) throws -> TokenPINChangeOutcome {
        for step in steps {
            beforeStep?(step)
            try progress(step)
        }
        if steps.contains(.changing) { calls.append((kind, reader, certificate, insertion)) }
        beforeSending?()
        return TokenPINChangeOutcome(result: try result.get(), affectedAccounts: affected)
    }
}

final class TokenVault: PinStoring {
    var values: [String: String] = [:]
    var loads: [String] = []
    var refusesDeletion = false
    func savedAccounts() -> [String] { values.keys.sorted() }
    func hasPIN(certID: String) -> Bool { values[certID] != nil }
    func save(_ pin: String, certID: String) { values[certID] = pin }
    func load(certID: String, reason: String) async -> String? { loads.append(certID); return values[certID] }
    func delete(certID: String) -> Bool {
        if refusesDeletion { return false }
        values[certID] = nil
        return true
    }
}

#if os(macOS)
extension TokenVault: OfflinePINFixture {}
#endif

/// The token PIN change, its storage rules and its screens, with a fake token side and a memory vault.
/// Part of the offline fixture class so that both platforms' offline configurations run it.
extension TokenSettingsFixtureTests {
    struct Bench {
        let model: AppModel
        let card: CardSlot
        let changer: FakeTokenPINChanger
        let vault: TokenVault
        let certificate: SigningService.CertificateSummary
        let account: String
    }

    @MainActor func bench(epass: Bool = false, signature: Bool = false) throws -> Bench {
        let vault = TokenVault(), monitor = MockReaderMonitor()
        let (model, base) = try fixture(vault: vault, monitor: monitor)
        let certificate = SigningService.CertificateSummary(der: base.der, isEPass2003: epass, isIDPrime: !epass, usesSignaturePIN: signature)
        let second = SigningService.CertificateSummary(der: Data([9, 9]), holder: "Second", subjectDN: "", issuer: "", issuerName: "",
            serialDecimal: "2", sha1Hex: String(repeating: "c", count: 40), notAfter: nil, isEPass2003: epass, isIDPrime: !epass,
            usesSignaturePIN: signature)
        let card = CardSlot(reader: epass ? "Fixture ePass2003" : "Fixture SafeNet", generation: 3, certificate: certificate,
                            tokenCertificates: [certificate, second])
        let changer = FakeTokenPINChanger()
        model.tokenPINChanger = changer
        model.start()
        #if os(iOS)
        model.selectSigningMethod(.reader)
        #else
        model.selectSigningSource(.reader)
        #endif
        model.cards = [card]
        model.selectedReaderName = card.reader
        monitor.send(.init(slots: [.init(name: card.reader, state: .card, generation: card.generation)]))
        model.status = .ready(reader: card.reader, holder: certificate.holder, validUntil: certificate.notAfter)
        XCTAssertEqual(model.selectedCard, card)
        return Bench(model: model, card: card, changer: changer, vault: vault, certificate: certificate,
                     account: try XCTUnwrap(certificate.pinAccount()))
    }

    @MainActor private func change(_ b: Bench, current: String = "12345678", new: String = "87654321",
                                   authorityChanged: ((AppModel.PINSaveAuthority) -> Void)? = nil) async -> TokenPINChangeReport {
        await b.model.changeTokenPIN(for: b.card, current: current, new: new, repeated: new,
            authority: b.model.pinSaveAuthority(for: b.certificate), onPINStorageAuthorityChanged: authorityChanged)
    }

    @MainActor func testReplacingASavedPINNeverReachesTheTokenAndWorksWhileItIsDisconnected() throws {
        #if os(iOS)
        throw XCTSkip("The iPhone app's no-hardware mode never writes a PIN; SharedCardPINUITests covers its forms")
        #else
        for epass in [false, true] {
            let b = try bench(epass: epass)
            XCTAssertFalse(b.model.canReplaceSavedPIN(for: b.certificate), "Nothing is saved yet")
            b.vault.save("12345678", certID: b.account)
            XCTAssertTrue(b.model.canReplaceSavedPIN(for: b.certificate))
            b.model.cards = []
            XCTAssertTrue(b.model.canReplaceSavedPIN(for: b.certificate))
            let authority = b.model.pinSaveAuthority(for: b.certificate)
            XCTAssertThrowsError(try b.model.replaceSavedPIN("12", for: b.certificate, authority: authority))
            XCTAssertEqual(b.vault.values[b.account], "12345678")
            try b.model.replaceSavedPIN("87654321", for: b.certificate, authority: authority)
            XCTAssertEqual(b.vault.values[b.account], "87654321")
            XCTAssertFalse(b.model.savedTokenPINIsVerified(for: b.certificate), "The token has not checked the new value")
            XCTAssertTrue(b.changer.calls.isEmpty)
            XCTAssertTrue(b.vault.loads.isEmpty, "The old value is never read")
            // A deletion elsewhere withdraws an open form.
            XCTAssertTrue(b.model.deleteSavedPIN(certID: b.account))
            XCTAssertThrowsError(try b.model.replaceSavedPIN("11112222", for: b.certificate, authority: authority))
            XCTAssertNil(b.vault.values[b.account])
        }
        #endif
    }

    @MainActor func testTokenPINChangeOutcomesDeleteEveryAffectedSavedPINBeforeSending() async throws {
        let sent = TokenPINChangeStage.changeDispatched
        let cases: [(TokenPINChangeResult, TokenPINChangeReport.End, Bool)] = [
            (TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success), .changed(checked: true), true),
            (TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success, postcheckUnavailable: true), .changed(checked: false), true),
            (TokenPINChangeContract.classify(stage: sent, reply: .wrongCurrent, trusted: true, refusalProvesNoMutation: true, remaining: 3), .wrongCurrent(3), false),
            (TokenPINChangeContract.classify(stage: sent, reply: .blocked, trusted: true, refusalProvesNoMutation: true), .blocked, false),
            (TokenPINChangeContract.classify(stage: sent, reply: .transportFailure), .unknown, false),
            (TokenPINChangeContract.classify(stage: .authenticationDispatched, reply: .transportFailure), .unknown, false)
        ]
        for epass in [false, true] {
            for (result, end, changed) in cases {
                let b = try bench(epass: epass)
                let other = try XCTUnwrap(b.card.tokenCertificates[1].pinAccount())
                let unrelated = "token-v1:idprime:signature:" + String(repeating: "0", count: 64)
                var shared = [b.account, other]
                #if os(macOS)
                if !epass { shared.append(try XCTUnwrap(b.certificate.pinAccount(mpass: true))) }
                #endif
                for account in shared + [unrelated, b.certificate.sha1Hex] { b.vault.save("12345678", certID: account) }
                b.changer.result = .success(result)
                var atSending: [String]?
                b.changer.beforeSending = { atSending = b.vault.savedAccounts() }
                var authority: AppModel.PINSaveAuthority?
                let report = await change(b) { authority = $0 }
                XCTAssertEqual(report, TokenPINChangeReport(end, removedSavedPIN: true))
                XCTAssertEqual(atSending, [unrelated, b.certificate.sha1Hex].sorted(), "Saved copies go before the PIN is sent; others stay")
                XCTAssertEqual(b.changer.calls.count, 1, "One attempt, never repeated")
                XCTAssertEqual(b.changer.calls.first?.kind, epass ? .ePass2003 : .safeNetUser)
                XCTAssertEqual(b.changer.calls.first?.certificate, b.certificate.der)
                XCTAssertEqual(b.changer.calls.first?.reader, b.card.reader)
                XCTAssertFalse(b.vault.hasPIN(certID: b.account), "A new PIN is never saved on its own")
                let saved = b.model.saveChangedTokenPIN("87654321", for: b.card, authority: try XCTUnwrap(authority))
                XCTAssertEqual(saved, changed)
                XCTAssertEqual(b.vault.values[b.account], changed ? "87654321" : nil)
                XCTAssertFalse(b.model.saveChangedTokenPIN("11112222", for: b.card, authority: try XCTUnwrap(authority)), "Only once")
                XCTAssertNil(b.model.tokenPINChangeStep)
            }
        }
    }

    @MainActor func testTokenPINChangeSendsNothingWhenASavedPINCannotBeDeleted() async throws {
        let b = try bench()
        b.vault.save("12345678", certID: b.account)
        b.vault.refusesDeletion = true
        // The refused deletion is remembered and retried; the next test must not inherit it.
        defer { AppPreferencesStore.defaults.removeObject(forKey: "pendingPINDeletion." + b.account) }
        let report = await change(b)
        XCTAssertEqual(report.end, .notSent(.token_change_removal_failed), "Stopped by the app, so never unknown")
        XCTAssertFalse(report.removedSavedPIN)
        XCTAssertTrue(b.changer.calls.isEmpty)
    }

    @MainActor func testTokenPINChangeStoppedEarlyKeepsTheSavedPIN() async throws {
        for steps in [[TokenPINChangeStep.checkingCard], [.checkingCard, .readingStatus]] {
            let b = try bench()
            b.vault.save("12345678", certID: b.account)
            b.changer.steps = steps
            b.changer.result = .failure(TokenPINChangeStop.cardChanged)
            var authority = b.model.pinSaveAuthority(for: b.certificate)
            let report = await change(b) { authority = $0 }
            XCTAssertEqual(report, TokenPINChangeReport(.notSent(.token_change_other_token)))
            XCTAssertEqual(b.vault.values, [b.account: "12345678"])
            XCTAssertTrue(b.changer.calls.isEmpty)
            XCTAssertTrue(b.model.pinSaveAuthorityIsCurrent(authority, for: b.certificate), "The form can try again")
        }
    }

    @MainActor func testTokenPINChangeCanBeCancelledOnlyBeforeThePINIsSent() async throws {
        for step in [TokenPINChangeStep.checkingCard, .readingStatus, .changing] {
            let b = try bench()
            b.vault.save("12345678", certID: b.account)
            b.changer.beforeStep = { current in
                guard current == step else { return }
                DispatchQueue.main.sync { MainActor.assumeIsolated {
                    XCTAssertTrue(b.model.canCancelTokenPINChange)
                    XCTAssertTrue(b.model.cancelTokenPINChange())
                } }
            }
            let report = await change(b)
            XCTAssertEqual(report, TokenPINChangeReport(.cancelled))
            XCTAssertEqual(b.vault.values, [b.account: "12345678"])
            XCTAssertTrue(b.changer.calls.isEmpty)
            XCTAssertFalse(b.model.cancelTokenPINChange(), "Nothing is running")
        }
        let late = try bench()
        late.changer.beforeSending = {
            DispatchQueue.main.sync { MainActor.assumeIsolated {
                XCTAssertFalse(late.model.canCancelTokenPINChange || late.model.cancelTokenPINChange())
            } }
        }
        let report = await change(late)
        XCTAssertEqual(report.end, .changed(checked: true))
        XCTAssertEqual(late.changer.calls.count, 1)
    }

    @MainActor func testTurningTokensOffDuringTheCheckStopsTheChange() async throws {
        let b = try bench()
        b.vault.save("12345678", certID: b.account)
        b.changer.beforeStep = { step in
            guard step == .changing else { return }
            DispatchQueue.main.sync { MainActor.assumeIsolated { b.model.nativeTokensEnabled = false } }
        }
        let report = await change(b)
        XCTAssertEqual(report.end, .unavailable)
        XCTAssertTrue(b.changer.calls.isEmpty)
        b.model.nativeTokensEnabled = true
    }

    /// The core's own capability and rules, on Mac and iPhone. Neither opens a reader.
    @MainActor func testTheCoreOffersThePINChangeForBothTokensOnThisPlatform() throws {
        for epass in [false, true] {
            let b = try bench(epass: epass), kind = try XCTUnwrap(b.certificate.tokenPIN)
            b.model.tokenPINChanger = CoreTokenPINChanger(service: b.model.service)
            XCTAssertEqual(b.model.tokenMenu(for: b.card).items.first, .changePIN(enabled: true, reason: nil))
            XCTAssertNil(b.model.tokenPINInputIssue(kind, current: "12345678", new: "87654321", repeated: "87654321"))
            XCTAssertNotNil(b.model.tokenPINInputIssue(kind, current: "12345678", new: "8765432", repeated: "8765432"))
        }
    }

    @MainActor func testTokenPINChangeErrorsAreOnlyHarmlessBeforeTheChangingStep() async throws {
        let b = try bench()
        b.changer.steps = [.checkingCard, .readingStatus]
        for (error, key) in [(TokenPINChangeStop.retryBudgetUnsafe(remaining: 1), L10n.Key.token_attempts_low),
                             (.cardChanged, .token_change_other_token), (.statusUnknown, .token_change_status_unreadable),
                             (.unsupportedProfile, .token_change_unsupported)] {
            b.changer.result = .failure(error)
            let report = await change(b)
            XCTAssertEqual(report.end, .notSent(key))
        }
        b.changer.result = .failure(CardError.noCard)
        let lost = await change(b)
        XCTAssertEqual(lost.end, .notSent(.token_change_status_unreadable))
        b.changer.steps = [.checkingCard, .readingStatus, .changing]
        let unknown = await change(b)
        XCTAssertEqual(unknown.end, .unknown, "An error after the change was announced proves nothing")
    }

    @MainActor func testTokenPINChangeRefusesOldFormsBadInputAndOtherInsertions() async throws {
        let b = try bench()
        for (current, new) in [("12345678", "1234567"), ("12345678", "12345678"), ("12345678", "8765432a"),
                               ("12345678", "12345678901234567")] {
            let report = await change(b, current: current, new: new)
            XCTAssertEqual(report.end, .notSent(.token_change_check_fields))
        }
        let authority = b.model.pinSaveAuthority(for: b.certificate)
        let old = CardSlot(reader: b.card.reader, generation: b.card.generation - 1, certificate: b.certificate,
                           tokenCertificates: b.card.tokenCertificates)
        let stale = await b.model.changeTokenPIN(for: old, current: "12345678", new: "87654321", repeated: "87654321", authority: authority)
        XCTAssertEqual(stale.end, .unavailable)
        XCTAssertFalse(b.model.saveChangedTokenPIN("87654321", for: b.card, authority: authority), "Nothing was changed, so nothing is saved")
        XCTAssertTrue(b.changer.calls.isEmpty)
    }

    @MainActor func testTokenMenuKeepsOneOrderAndOffersTheChangeOnlyForAUserPIN() throws {
        for epass in [false, true] {
            let b = try bench(epass: epass)
            XCTAssertNil(b.model.pinChangeCard, "The identity card's change never takes a token")
            var items = b.model.tokenMenu(for: b.card).items
            XCTAssertEqual(items.count, 4)
            XCTAssertEqual(items[0], .changePIN(enabled: true, reason: nil))
            XCTAssertEqual(items[1], .newPINWithPUK)
            if case .savePIN = items[2] {} else { XCTFail("Expected Save PIN") }
            XCTAssertEqual(items[3], .help)
            b.vault.save("12345678", certID: b.account)
            items = b.model.tokenMenu(for: b.card).items
            guard case .changeSavedPIN = items[2] else { return XCTFail("Expected Change saved PIN") }
            XCTAssertEqual(items[3], .deleteSavedPIN(account: b.account))
            b.changer.available = false
            XCTAssertEqual(b.model.tokenMenu(for: b.card).items[0], .changePIN(enabled: false, reason: .token_change_unsupported))
        }
        let signature = try bench(signature: true)
        XCTAssertEqual(signature.model.tokenMenu(for: signature.card).items.first,
                       .changePIN(enabled: false, reason: .token_signature_pin_fixed))
        XCTAssertEqual(PINChangeRule.rules(current: "", new: "", repeated: "", token: false).map(\.met), [nil, nil, nil])
        XCTAssertEqual(PINChangeRule.rules(current: "12345678", new: "1234", repeated: "12", token: true).map(\.met), [false, true, false])
        XCTAssertEqual(PINChangeRule.rules(current: "1234", new: "87654321", repeated: "87654321", token: true).map(\.met), [true, true, true])
    }

    /// Native MPass login: the PIN belongs to the token's own account, is saved after a verified signature
    /// only, and is offered again only after a fresh approval.
    @MainActor func testNativeSafeNetMPassSavesUnderTheTokenAccountAndReusesAfterFreshApproval() async throws {
        let b = try bench(), model = b.model
        XCTAssertTrue(model.service.safeNetMPassEnabled, "On whenever USB tokens are on")
        func login() -> BridgeRequest {
            var request = BridgeRequest(origin: "https://mpass.gov.md", operation: .signData, documentName: "MPass login",
                contentBytes: 64, format: "XAdES-T", pinIncluded: false, algorithm: "SHA-1", isIDPrime: true)
            request.tokenReader = b.card.reader
            request.tokenCertificateDER = b.certificate.der
            request.certificateSHA1 = b.certificate.sha1Hex
            request.usesNativeIDPrimeMPass = true
            request.requiresNativePIN = true
            return request
        }
        var consents = 0, prompts = 0
        model.presentAuthUI = { [weak model] in
            if let consent = model?.consentRequest {
                consents += 1
                XCTAssertEqual(consent.hasStoredPIN, consents > 2)
                model?.answerConsent(consent, approved: true)
            } else if let prompt = model?.pinRequest {
                prompts += 1
                XCTAssertTrue(prompt.canRemember)
                XCTAssertFalse(prompt.savePINSelectedByDefault || prompt.usesIDPrimeMPassProvider)
                XCTAssertEqual(prompt.tokenPIN, .safeNetUser)
                model?.submitPIN("271828", remember: true, for: prompt)
            }
        }
        let failed = login()
        guard case .allow = await model.authorize(failed) else { return XCTFail("Expected approval") }
        model.handleBrowserTokenResult(failed, error: CardError.noCard)
        XCTAssertTrue(b.vault.values.isEmpty, "Nothing is saved for a login that did not verify")
        var first = login()
        guard case .allow(let typed, _, _) = await model.authorize(first) else { return XCTFail("Expected approval") }
        XCTAssertEqual(typed, "271828")
        XCTAssertTrue(b.vault.values.isEmpty)
        first.signedCertificateDER = b.certificate.der
        model.handleBrowserTokenResult(first, error: nil)
        XCTAssertEqual(b.vault.values, [b.account: "271828"])
        XCTAssertTrue(b.account.hasPrefix("token-v1:idprime:user:"))
        guard case .allow(let reused, _, _) = await model.authorize(login()) else { return XCTFail("Expected approval") }
        XCTAssertEqual(reused, "271828")
        XCTAssertEqual([consents, prompts], [3, 2])
        XCTAssertEqual(b.vault.loads, [b.account])
        model.nativeTokensEnabled = false
        XCTAssertFalse(model.service.safeNetMPassEnabled)
        model.nativeTokensEnabled = true
        XCTAssertTrue(model.service.safeNetMPassEnabled)
    }

    @MainActor func testTokenPINChangeSheetPromptAndListFixtures() async throws {
        #if os(macOS)
        let sheet = CGSize(width: 460, height: 720), prompt = CGSize(width: 440, height: 560), list = CGSize(width: 560, height: 820)
        #else
        let sheet = CGSize(width: 390, height: 844), prompt = sheet, list = CGSize(width: 390, height: 960)
        #endif
        func shoot(_ content: some View, _ model: AppModel, _ name: String, _ size: CGSize, dark: Bool = false) async throws {
            AppPreferencesStore.defaults.set(dark ? "dark" : "light", forKey: "appTheme")
            try await capture(content, model: model, name: name + (dark ? "-dark" : ""), size: size, appearance: dark ? .dark : .light)
        }
        func sheetView(_ card: CardSlot, _ preview: PINChangePreview) -> some View {
            #if os(iOS)
            NavigationStack { ChangePINView(card: card, preview: preview) }
            #else
            ChangePINView(card: card, preview: preview)
            #endif
        }
        for epass in [false, true] {
            let b = try bench(epass: epass), name = epass ? "epass" : "safenet"
            for preview in PINChangePreview.allCases where !epass || preview == .form || preview == .typed {
                try await shoot(sheetView(b.card, preview), b.model, "token-change-\(name)-\(preview.rawValue)", sheet)
            }
            try await shoot(sheetView(b.card, .typed), b.model, "token-change-\(name)-typed", sheet, dark: true)
            let request = PinRequest(holder: b.certificate.signingLabel, attemptsLeft: epass ? nil : 2, canRemember: true,
                documentNames: ["Contract.pdf"], tokenPIN: b.certificate.tokenPIN, origin: epass ? nil : "https://mpass.gov.md",
                identity: b.certificate.pinPromptIdentity)
            for dark in [false, true] {
                try await shoot(PinEntryView(request: request, onSubmit: { _, _, _ in }, onCancel: {}), b.model, "token-prompt-\(name)", prompt, dark: dark)
            }
            let store = SavedTokenIdentityStore(defaults: AppPreferencesStore.defaults)
            for family in [SavedTokenIdentityStore.Entry.Family.ePass2003, .idPrime] {
                let entry = SavedTokenIdentityStore.Entry(certificateDER: b.certificate.der, family: family, signaturePIN: false, verified: true)
                XCTAssertTrue(store.remember(entry))
                b.vault.save("fixture-only", certID: entry.id)
            }
            XCTAssertEqual(b.model.savedTokenRows.map(\.connected), [true, false], "Connected tokens come first")
            for dark in [false, true] {
                try await shoot(NavigationStack { USBTokenSettingsView() }, b.model, "token-list-\(name)", list, dark: dark)
            }
            #if os(iOS)
            try await shoot(NavigationStack { ComputerSigningScreen() }, b.model, "computer-signing-\(name)", sheet)
            #endif
            XCTAssertTrue(b.changer.calls.isEmpty)
        }
    }
}
#endif
