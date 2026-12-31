import CAdwaita
import Dispatch
import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// Native-token credential policy with synthetic certificates, an in-memory keyring and a fake signer.
final class NativeTokenPINTests: GnomeTestCase {
    private var harness: ControllerHarness?
    private let epass = Fixtures.certificate(sha1: "native-epass", isEPass2003: true)

    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        super.tearDown()
    }

    private func make(_ certificate: SigningService.CertificateSummary,
                      settings: AppSettings = TestSettings.defaults) -> ControllerHarness {
        let h = ControllerHarness(settings: settings)
        harness = h
        h.cardData.certificates[Fixtures.readers[0]] = certificate
        h.controller.rereadCards()
        return h
    }

    private func addFile(_ h: ControllerHarness) throws {
        let url = try Fixtures.file(in: TestEnvironment.directory(), name: "example.pdf", contents: "%PDF-1.4")
        h.controller.addFiles([url.path])
    }

    func testNativeSupportAndAttachmentDoNotRequireOptionalClientOptIn() {
        var settings = TestSettings.defaults
        settings.experimentalTokensEnabled = false
        settings.showOnCardInsertion = true
        let h = ControllerHarness(cards: 0, settings: settings)
        harness = h
        h.cardData.certificates[Fixtures.readers[0]] = epass
        h.monitor.emit(ReaderSnapshot())
        h.insert(1)
        XCTAssertEqual(h.controller.certificate, epass)
        XCTAssertTrue(h.controller.canSign == false, "No document has been chosen")
        XCTAssertTrue(PinRequest.TokenPIN.ePass2003.enabled(in: h.controller.settings))
        XCTAssertTrue(PinRequest.TokenPIN.safeNetUser.enabled(in: h.controller.settings))
        XCTAssertFalse(PinRequest.TokenPIN.safeNetClient.enabled(in: h.controller.settings))
        XCTAssertEqual(h.presented, 1, "A USB token opens the running app just like a card insertion")
    }

    func testStableNativePreferenceMigratesAnExplicitOffAndKeepsClientsIndependent() throws {
        let cases: [(String, Bool, Bool)] = [
            ("{}", true, true),
            (#"{"experimentalTokensEnabled":false}"#, false, false),
            (#"{"experimentalTokensEnabled":true}"#, true, true),
            (#"{"nativeTokensEnabled":false,"experimentalTokensEnabled":true}"#, false, true),
            (#"{"nativeTokensEnabled":true,"experimentalTokensEnabled":false}"#, true, false)
        ]
        for (json, native, clients) in cases {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertEqual(settings.nativeTokensEnabled, native)
            XCTAssertEqual(settings.experimentalTokensEnabled, clients)
            XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)), settings)
        }
        var settings = TestSettings.defaults
        settings.nativeTokensEnabled = false
        let h = make(epass, settings: settings)
        XCTAssertFalse(h.controller.service.nativeTokensEnabled)
        XCTAssertNil(h.controller.certificate)
        XCTAssertFalse(PinRequest.TokenPIN.ePass2003.enabled(in: h.controller.settings))
        XCTAssertFalse(PinRequest.TokenPIN.safeNetSignature.enabled(in: h.controller.settings))
        h.controller.setNativeTokensEnabled(true)
        XCTAssertTrue(h.controller.service.nativeTokensEnabled)
        XCTAssertEqual(h.controller.certificate, epass)
        h.controller.setExperimentalTokensEnabled(false)
        XCTAssertTrue(h.controller.service.nativeTokensEnabled)
        XCTAssertEqual(h.controller.certificate, epass)
    }

    func testDeletingTokenPINWhileItsPromptIsPendingRejectsTheLateAnswer() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        try addFile(h)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.controller.forgetPIN(forCertificateID: account)
        h.pinRequests[0].answer(PinEntry(pin: "Example A#9", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }))
        h.settle()
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertNil(h.vault.stored[account])
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
    }

    func testDeleteAllWhileKeyringLookupIsPendingRejectsItsLateStoredPIN() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        h.vault.stored[account] = "Example A#9"
        let enteredLookup = DispatchSemaphore(value: 0)
        let releaseLookup = DispatchSemaphore(value: 0)
        h.vault.beforeLoad = { id in
            if id == account { enteredLookup.signal(); releaseLookup.wait() }
        }
        defer { releaseLookup.signal() }
        try addFile(h)
        h.controller.signAll()
        XCTAssertEqual(enteredLookup.wait(timeout: .now() + 2), .success)
        h.controller.forgetAllPINs()
        releaseLookup.signal()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning && h.vault.deletedAll == 1 }, timeout: 3))
        h.settle()
        XCTAssertTrue(h.confirmations.isEmpty)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertTrue(h.vault.stored.isEmpty)
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
    }

    func testRevocationBeforeQueuedLookupStartsSkipsProtectedLookup() throws {
        for deleteAll in [false, true] {
            let h = ControllerHarness(start: false)
            harness = h
            let account = try XCTUnwrap(epass.savedPINCredentialID)
            h.cardData.certificates[Fixtures.readers[0]] = epass
            h.cardData.stored.insert(account)
            h.vault.stored[account] = "Example A#9"
            let enteredEarlierWork = DispatchSemaphore(value: 0)
            let releaseEarlierWork = DispatchSemaphore(value: 0)
            let timedOut = Locked(false)
            h.vault.beforeAvailability = {
                enteredEarlierWork.signal()
                if releaseEarlierWork.wait(timeout: .now() + 5) == .timedOut { timedOut.value = true }
            }
            defer { releaseEarlierWork.signal() }
            h.start(cards: 1)
            XCTAssertEqual(enteredEarlierWork.wait(timeout: .now() + 2), .success)
            try addFile(h)
            h.controller.signAll()
            XCTAssertTrue(h.controller.isSigning)
            if deleteAll { h.controller.forgetAllPINs() }
            else { h.controller.forgetPIN(forCertificateID: account) }
            releaseEarlierWork.signal()
            XCTAssertTrue(h.settle(until: {
                !h.controller.isSigning && (deleteAll ? h.vault.deletedAll == 1 : h.vault.deleted == [account])
            }, timeout: 3))
            h.settle()
            XCTAssertFalse(timedOut.value)
            // Forget-one intentionally reads the account to remove it; the cancelled signing lookup
            // must add no protected read. Delete-all needs no account lookup at all.
            XCTAssertEqual(h.vault.loads, deleteAll ? [] : [account])
            XCTAssertTrue(h.confirmations.isEmpty)
            XCTAssertTrue(h.pinRequests.isEmpty)
            XCTAssertTrue(h.signer.signed.isEmpty)
            XCTAssertTrue(h.vault.stored.isEmpty)
            XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
            h.controller.shutdown()
            harness = nil
        }
    }

    func testDeletingOneTokenPINWhileSigningRevokesTheLateRememberSave() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        let reachedSignature = DispatchSemaphore(value: 0)
        let releaseSignature = DispatchSemaphore(value: 0)
        h.signer.beforeSignReturns = { reachedSignature.signal(); releaseSignature.wait() }
        defer { releaseSignature.signal() }
        try addFile(h)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "Example A#9", remember: true))
        XCTAssertEqual(reachedSignature.wait(timeout: .now() + 2), .success)
        h.controller.forgetPIN(forCertificateID: account)
        releaseSignature.signal()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 1, "The approved signature can finish")
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertNil(h.vault.stored[account])
        XCTAssertFalse(h.controller.hasStoredPIN)
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
    }

    func testForgettingNativePINBetweenDocumentsStopsRemainingBatch() throws {
        for cert in [epass, Fixtures.safeNetChoices[0]] {
            for deleteAll in [false, true] {
                let h = make(cert)
                let account = try XCTUnwrap(cert.savedPINCredentialID)
                h.vault.stored[account] = cert.isIDPrime ? "123456" : "Example A#9"
                h.cardData.stored.insert(account)
                h.controller.rereadCards()
                let folder = TestEnvironment.directory()
                h.controller.addFiles(try ["first.pdf", "second.pdf"].map {
                    try Fixtures.file(in: folder, name: $0, contents: "%PDF-1.4").path
                })
                let reachedSignature = DispatchSemaphore(value: 0)
                let releaseSignature = DispatchSemaphore(value: 0)
                let timedOut = Locked(false)
                h.signer.beforeSignReturns = {
                    reachedSignature.signal()
                    if releaseSignature.wait(timeout: .now() + 5) == .timedOut { timedOut.value = true }
                }
                defer { releaseSignature.signal() }
                h.controller.signAll()
                XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
                h.confirmations[0].answer(true)
                XCTAssertEqual(reachedSignature.wait(timeout: .now() + 2), .success)
                if deleteAll { h.controller.forgetAllPINs() }
                else { h.controller.forgetPIN(forCertificateID: account) }
                releaseSignature.signal()
                XCTAssertTrue(h.settle(until: {
                    !h.controller.isSigning && (deleteAll ? h.vault.deletedAll == 1 : h.vault.deleted == [account])
                }, timeout: 3))
                h.settle()
                XCTAssertFalse(timedOut.value)
                XCTAssertEqual(h.signer.signed.map(\.file), ["first.pdf"])
                XCTAssertEqual(h.controller.lastSigned.count, 1, "The current signature may finish")
                XCTAssertEqual(h.controller.signItems.map { $0.url.lastPathComponent }, ["second.pdf"])
                XCTAssertTrue(h.vault.saves.isEmpty)
                XCTAssertTrue(h.vault.stored.isEmpty)
                XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
                h.controller.shutdown()
                harness = nil
            }
        }
    }

    func testForgettingNativePINWhileAgentReviewIsPendingCancelsBeforeLookup() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        h.vault.stored[account] = "Example A#9"
        let documents = (0..<2).map { index in
            let bytes = Data("%PDF-1.4 document \(index)".utf8)
            return MCPDocument(filename: "file-\(index).pdf", hash: bytes.sha256().hexString, stamp: nil, bytes: bytes)
        }
        var review: (([PDFStampPlacement?]?) -> Void)?
        var failure: Error?
        h.controller.askAgentBatch = { _, _, _, _, answer in review = answer; return {} }
        h.controller.signAgentBatch(documents, folder: TestEnvironment.directory(), client: "Editor",
            authorized: { true }, willSign: { XCTFail("Revoked review cannot start signing") }, mayStart: { true },
            save: { _, _ in XCTFail("Revoked review cannot save an output") }) { failure = $0 }
        let approve = try XCTUnwrap(review)
        h.controller.forgetAllPINs()
        approve([nil, nil])
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning && h.vault.deletedAll == 1 }))
        guard case AppController.AgentSigningError.cancelled? = failure else { return XCTFail("Expected cancellation") }
        XCTAssertTrue(h.vault.loads.isEmpty)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.confirmations.isEmpty)
    }

    func testDeleteAllDuringAKeyringSavePreventsLateMetadataAndLeavesNoPIN() throws {
        let h = make(epass)
        let reachedSave = DispatchSemaphore(value: 0)
        let releaseSave = DispatchSemaphore(value: 0)
        h.vault.afterSave = { reachedSave.signal(); releaseSave.wait() }
        defer { releaseSave.signal() }
        try addFile(h)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "Example A#9", remember: true))
        XCTAssertEqual(reachedSave.wait(timeout: .now() + 2), .success)
        h.controller.forgetAllPINs()
        releaseSave.signal()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning && h.vault.deletedAll == 1 }, timeout: 3))
        h.settle()
        XCTAssertEqual(h.signer.signed.count, 1)
        XCTAssertTrue(h.vault.stored.isEmpty)
        XCTAssertFalse(h.controller.hasStoredPIN)
        XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
    }

    func testSuccessfulNativeSignatureSavesOneBoundAccountAndReuseNeedsConfirmation() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        h.vault.stored[epass.sha1Hex] = "eID account is unrelated"
        try addFile(h)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertEqual(h.pinRequests[0].request.tokenPIN, .ePass2003)
        XCTAssertTrue(h.pinRequests[0].request.canRemember)
        XCTAssertEqual(h.pinRequests[0].request.certificateFingerprint, epass.der.sha256().hexString.lowercased())
        h.pinRequests[0].answer(PinEntry(pin: "Example A#9", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.vault.saves.map(\.certID), [account])
        XCTAssertEqual(h.vault.stored[epass.sha1Hex], "eID account is unrelated")
        XCTAssertTrue(h.controller.hasStoredPIN)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
        XCTAssertEqual(h.controller.identityCards.tokenPINs.first?.holder, epass.holder)

        try addFile(h)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertEqual(h.signer.signed.count, 1)
        XCTAssertEqual(h.pinRequests.count, 1)
        h.confirmations[0].answer(true)
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.pin), ["Example A#9", "Example A#9"])
        XCTAssertEqual(h.vault.saves.count, 1, "Reusing a saved PIN does not save it again")
    }

    func testWrongAndUnknownPINOutcomesDeleteOnlyTheExactTokenAccountWithoutRetry() throws {
        for failure in [CardError.wrongPIN(remaining: 2), CardError.signFailed("ePass2003 PIN outcome unknown.")] {
            let h = make(epass)
            let account = try XCTUnwrap(epass.savedPINCredentialID)
            let other = try XCTUnwrap(Fixtures.safeNetChoices[1].savedPINCredentialID)
            h.vault.stored[account] = "Example A#9"
            h.vault.stored[other] = "123456"
            h.cardData.stored.insert(account)
            h.controller.rereadCards()
            h.signer.failures["example.pdf"] = failure
            try addFile(h)
            h.controller.signAll()
            XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
            h.confirmations[0].answer(true)
            XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
            XCTAssertEqual(h.signer.signed.count, 1)
            XCTAssertEqual(h.vault.deleted, [account])
            XCTAssertNil(h.vault.stored[account])
            XCTAssertEqual(h.vault.stored[other], "123456")
            XCTAssertFalse(h.controller.hasStoredPIN)
            XCTAssertTrue(h.controller.identityCards.tokenPINs.isEmpty)
            h.controller.shutdown()
        }
    }

    func testSafeNetRolesHaveSeparateAccountsAndOnlyChosenCertificateReportsSavedPIN() throws {
        let choices = Fixtures.safeNetChoices
        let h = make(choices[0])
        let signatureAccount = try XCTUnwrap(choices[1].savedPINCredentialID)
        h.cardData.multiple[Fixtures.readers[0]] = choices
        h.cardData.stored.insert(signatureAccount)
        h.controller.rereadCards()
        let key = try XCTUnwrap(h.controller.selectedCard?.key)
        h.controller.selectCertificate(choices[0].der, on: key)
        XCTAssertFalse(h.controller.hasStoredPIN)
        h.controller.selectCertificate(choices[1].der, on: key)
        XCTAssertTrue(h.controller.hasStoredPIN)
        XCTAssertEqual(h.controller.identityCards.tokenPINs.map(\.id), [signatureAccount])
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
        let sameDERUser = Fixtures.certificate(sha1: choices[1].sha1Hex, isIDPrime: true)
        XCTAssertNotEqual(sameDERUser.savedPINCredentialID, signatureAccount)
    }

    func testSavedTokenCanBeManagedWhileDisconnectedWithoutSelectingAnotherReader() throws {
        let h = make(epass)
        let account = try XCTUnwrap(epass.savedPINCredentialID)
        h.vault.stored[account] = "Example A#9"
        h.cardData.stored.insert(account)
        h.controller.rereadCards()
        h.monitor.emit(ReaderSnapshot())
        XCTAssertEqual(h.controller.identityCards.tokenPINs.map(\.id), [account])
        let metadata = try XCTUnwrap(h.controller.identityCards.tokenPINs.first)
        let encoded = try JSONEncoder().encode(metadata)
        XCTAssertEqual(try JSONDecoder().decode(SavedTokenPIN.self, from: encoded), metadata)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Example A#9"))
        h.controller.forgetPIN(forCertificateID: account)
        XCTAssertTrue(h.settle(until: { h.controller.identityCards.tokenPINs.isEmpty }))
        XCTAssertNil(h.vault.stored[account])
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testSavedNativeBrowserPINRequiresFreshLocalConsentAndIgnoresPagePIN() throws {
        let h = make(Fixtures.safeNetChoices[0])
        let cert = try XCTUnwrap(h.controller.certificate)
        let account = try XCTUnwrap(cert.savedPINCredentialID)
        h.vault.stored[account] = "123456"
        h.cardData.stored.insert(account)
        h.controller.rereadCards()
        h.controller.setBridgeEnabled(true)
        var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "example.pdf",
                                    format: "PAdES", pinIncluded: true, isIDPrime: true)
        request.certificateSHA1 = cert.sha1Hex
        request.tokenCertificateDER = cert.der
        request.tokenReader = Fixtures.readers[0]
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertNil(decision)
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertTrue(h.consents[0].request.hasStoredPIN)
        XCTAssertFalse(h.consents[0].request.usesPagePIN)
        XCTAssertNil(h.consents[0].request.trustOrigin)
        h.consents[0].answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertNil(decision, "Saved token PIN reuse needs separate local confirmation")
        h.confirmations[0].answer(true)
        XCTAssertTrue(h.settle(until: { decision != nil }))
        guard case .allow(let pin, let sha1, nil)? = decision else { return XCTFail("Expected one locally approved signature") }
        XCTAssertEqual(pin, "123456")
        XCTAssertEqual(sha1, cert.sha1Hex)
        XCTAssertTrue(h.pinRequests.isEmpty)
        h.bridge.onSignResult?(request, nil)
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2)
        XCTAssertNil(decision)
        h.consents[1].answer(.deny)
    }

    func testTokenAccountParserRejectsEIDClientAndAmbiguousRoles() {
        let hash = String(repeating: "a", count: 64)
        for id in [String(repeating: "a", count: 40), "token:epass2003:user:" + hash,
                   "token-v1:epass2003:signature:" + hash, "token-v1:safenetjava:user:" + hash,
                   "token-v1:idprime:admin:" + hash, "token-v1:idprime:user:" + hash.uppercased()] {
            XCTAssertNil(SavedTokenPIN(id: id))
        }
        XCTAssertNotNil(SavedTokenPIN(id: "token-v1:epass2003:user:" + hash))
        XCTAssertNotNil(SavedTokenPIN(id: "token-v1:idprime:signature:" + hash))
    }
}
