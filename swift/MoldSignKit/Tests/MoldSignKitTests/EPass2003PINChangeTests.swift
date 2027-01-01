#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Native ePass2003 user-PIN change adapter, COS 40 08 18 and 40 30 18 (TOK-18, TOK-23). Synthetic card only:
/// wrong PINs, loss and interruption are never performed on hardware (spec/token-pin-change.md).
final class EPass2003PINChangeTests: XCTestCase {
    private let evidence = TokenPINChangeEvidence(
        policyID: "fixture-policy", methodID: "fixture-method", statusID: "fixture-status",
        nonConsumingStatus: true, maximumPreservation: .authoritativeMaximum)
    private let newPIN = "12345678"
    /// Independent vector: [(7<<4)|7] || SHA1("12345678") || uint32be(8).
    private let expectedPayload = Data(hex: "777C222FB2927D828AF22F592134E8932480637C0D00000008")

    private var currentPIN: String {
        struct Fixture: Decodable { let syntheticPIN: String }
        let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/epass2003.json")
        return (try? JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).syntheticPIN) ?? "Test-42!"
    }

    private func fixture(cipher: EPass2003Cipher = .aes128, maximum: UInt8 = 7,
                         configure: (inout EPass2003Fixture) -> Void = { _ in }) throws
        -> (token: SimulatedEPass2003, card: EPass2003Card, cert: Data) {
        let identity = TestIdentity.shared
        let token = try SimulatedEPass2003(identities: [identity], cipher: cipher) { files in
            files.files[0x9F00] = Data([maximum, 1])
            configure(&files)
        }
        token.isLocalReader = true
        let card = try EPass2003Card(transport: token, eligible: { _ in true }, signingEnabled: { true })
        return (token, card, identity.certDER)
    }

    private func change(_ card: EPass2003Card, _ token: SimulatedEPass2003, cert: Data,
                        current: String? = nil, new: String? = nil, confirmation: String? = nil,
                        consent: Bool = true, reader: String? = nil,
                        evidence: TokenPINChangeEvidence? = nil,
                        progress: ((TokenPINChangeStep) throws -> Void)? = nil) throws -> TokenPINChangeOutcome {
        try card.changeUserPIN(current: current ?? currentPIN, new: new ?? newPIN,
                               confirmation: confirmation ?? new ?? newPIN,
                               reader: reader ?? token.readerName, insertion: "fixture-insertion",
                               expectedCertificate: cert, holderConsent: consent,
                               evidence: evidence ?? self.evidence, progress: progress)
    }

    private func account(_ cert: Data) -> String {
        "token-v1:epass2003:user:" + cert.sha256().hexString.lowercased()
    }

    func testSuccessWireBytesProbeAndSingleChange() throws {
        let (token, card, cert) = try fixture()
        token.expectedChangePayload = expectedPayload
        var steps: [TokenPINChangeStep] = []
        let outcome = try change(card, token, cert: cert) { steps.append($0) }
        XCTAssertEqual(steps, [.checkingCard, .readingStatus, .changing, .done])
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
        XCTAssertEqual(outcome.affectedAccounts, [account(cert)])
        XCTAssertEqual(token.changeCommands, [expectedPayload], "The exact 25-byte digest write, max echoed")
        XCTAssertEqual(token.changeAttempts, 1)
        XCTAssertEqual(token.mutations, 1)
        XCTAssertEqual(token.pinAttempts, 1, "One authentication, no extra secret attempt")
        XCTAssertEqual(token.probeReads, 1)
        XCTAssertEqual(token.userPINRemaining, 3, "The probe spends no attempt")
        XCTAssertTrue(token.disconnected)
        XCTAssertThrowsError(try change(card, token, cert: cert), "One operation per session")
        XCTAssertEqual(token.changeAttempts, 1)
    }

    func testTheCallerCanStopAtEveryStepBeforeThePINIsSentAndNeverAfter() throws {
        struct Stopped: Error {}
        for stop in [TokenPINChangeStep.checkingCard, .readingStatus, .changing, .done] {
            let (token, card, cert) = try fixture()
            token.expectedChangePayload = expectedPayload
            let run = { try self.change(card, token, cert: cert) { if $0 == stop { throw Stopped() } } }
            if stop == .done {
                XCTAssertEqual(try run().result.kind, .changed, "A confirmed change is reported whatever the caller does")
            } else {
                XCTAssertThrowsError(try run()) { XCTAssertTrue($0 is Stopped) }
                XCTAssertEqual(token.pinAttempts, 0)
                XCTAssertEqual(token.changeAttempts, 0)
            }
            XCTAssertTrue(token.disconnected)
        }
    }

    func testWrongCurrentRefusesAtAuthenticationBeforeAnyChange() throws {
        let (token, card, cert) = try fixture()
        let outcome = try change(card, token, cert: cert, current: "Wrong-99!")
        XCTAssertEqual(outcome.result.kind, .wrongCurrent)
        XCTAssertEqual(outcome.result.remaining, 2)
        XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
        XCTAssertEqual(outcome.affectedAccounts, [account(cert)])
        XCTAssertEqual(token.changeAttempts, 0, "The change command is never dispatched")
        XCTAssertEqual(token.mutations, 0)
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.userPINRemaining, 3, "The simulator's fixed refusal does not model spending here")
    }

    func testWrongCurrentWithoutACountIsStillAWrongPIN() throws {
        let (token, card, cert) = try fixture()
        token.wrongPINStatus = 0x6300
        let outcome = try change(card, token, cert: cert, current: "Wrong-99!")
        XCTAssertEqual(outcome.result.kind, .wrongCurrent)
        XCTAssertNil(outcome.result.remaining)
        XCTAssertEqual(outcome.affectedAccounts, [account(cert)])
        XCTAssertEqual(token.changeAttempts, 0)
        XCTAssertEqual(token.pinAttempts, 1)
    }

    func testBlockedAuthenticationStops() throws {
        let (token, card, cert) = try fixture()
        token.blockedPIN = true
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .blocked)
        XCTAssertEqual(outcome.result.remaining, 0)
        XCTAssertEqual(token.changeAttempts, 0)
    }

    func testLowBudgetStopsBeforeAnySecret() throws {
        for remaining in [0, 1] {
            let (token, card, cert) = try fixture()
            token.userPINRemaining = remaining
            XCTAssertThrowsError(try change(card, token, cert: cert)) { error in
                XCTAssertEqual(error as? TokenPINChangeStop, .retryBudgetUnsafe(remaining: remaining))
            }
            XCTAssertEqual(token.changeAttempts, 0)
            XCTAssertEqual(token.pinAttempts, 0)
        }
    }

    func testUnknownProbeStopsBeforeAnySecret() throws {
        let (token, card, cert) = try fixture()
        token.probeReplySW = 0x6985
        XCTAssertThrowsError(try change(card, token, cert: cert)) { error in
            XCTAssertEqual(error as? TokenPINChangeStop, .statusUnknown)
        }
        XCTAssertEqual(token.changeAttempts, 0)
        XCTAssertEqual(token.pinAttempts, 0)
    }

    func testLossBeforeAndAfterChangeIsUnknownWithoutASecondAttempt() throws {
        for after in [false, true] {
            let (token, card, cert) = try fixture()
            token.expectedChangePayload = expectedPayload
            if after { token.loseChangeAfterMutation = true } else { token.loseChangeBeforeMutation = true }
            let outcome = try change(card, token, cert: cert)
            XCTAssertEqual(outcome.result.kind, .changeOutcomeUnknown)
            XCTAssertTrue(outcome.result.mayHaveChanged)
            XCTAssertEqual(outcome.affectedAccounts, [account(cert)])
            XCTAssertEqual(token.changeAttempts, 1)
            XCTAssertEqual(token.mutations, after ? 1 : 0)
        }
    }

    func testUnclassifiedChangeRefusalIsUnknown() throws {
        let (token, card, cert) = try fixture()
        token.changeReplySW = 0x6985
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .changeOutcomeUnknown)
        XCTAssertEqual(token.changeAttempts, 1)
        XCTAssertEqual(token.mutations, 0)
    }

    func testAuthenticationLossIsUnknownNotChanged() throws {
        let (token, card, cert) = try fixture()
        token.losePINResponse = true
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .authenticationUnknown)
        XCTAssertFalse(outcome.result.mayHaveChanged)
        XCTAssertEqual(token.changeAttempts, 0)
    }

    func testFailedPostcheckQualifiesConfirmedChange() throws {
        let (token, card, cert) = try fixture()
        token.expectedChangePayload = expectedPayload
        token.losePostcheckRead = true
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .changedPostcheckUnavailable)
        XCTAssertTrue(outcome.result.mayHaveChanged)
        XCTAssertEqual(token.mutations, 1)
        XCTAssertEqual(token.changeAttempts, 1)
    }

    func testInputValidationStopsBeforeTheCardIsTouched() throws {
        let cases: [(current: String?, new: String?, confirmation: String?, issue: TokenPINInputIssue)] = [
            (nil, "1234567", nil, .newFormat),
            (nil, "1234567a", nil, .newFormat),
            (nil, "12345678901234567", nil, .newFormat),
            (nil, nil, "87654321", .confirmationMismatch),
            ("12345678", "12345678", "12345678", .sameAsCurrent),
            ("abc", nil, nil, .currentFormat)
        ]
        for row in cases {
            let (token, card, cert) = try fixture()
            XCTAssertThrowsError(try change(card, token, cert: cert, current: row.current,
                                            new: row.new, confirmation: row.confirmation)) { error in
                XCTAssertEqual(error as? TokenPINChangeStop, .input(row.issue))
            }
            XCTAssertEqual(token.changeAttempts, 0)
            XCTAssertEqual(token.probeReads, 0)
        }
    }

    func testConsentReaderAndCertificateFreshnessStopBeforeAnySecret() throws {
        let (token, card, cert) = try fixture()
        XCTAssertThrowsError(try change(card, token, cert: cert, consent: false)) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .consentRequired)
        }
        let (token2, card2, cert2) = try fixture()
        XCTAssertThrowsError(try change(card2, token2, cert: cert2, reader: "Another reader")) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged)
        }
        let (token3, card3, _) = try fixture()
        XCTAssertThrowsError(try change(card3, token3, cert: Data(repeating: 0xAB, count: 32))) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged)
        }
        XCTAssertEqual(token3.changeAttempts, 0)
    }

    func testProductionEvidenceGateStopsAndCapabilityStaysUnavailable() throws {
        let saved = TokenPINChangeAcceptance.ownerValidating
        TokenPINChangeAcceptance.ownerValidating = false
        defer { TokenPINChangeAcceptance.ownerValidating = saved }
        let (token, card, cert) = try fixture()
        XCTAssertThrowsError(try change(card, token, cert: cert,
                                        evidence: TokenPINChangeEvidenceRegistry.ePass2003User)) { error in
            guard case let TokenPINChangeStop.preparation(issues) = error else {
                return XCTFail("Expected the evidence gate, got \(error)")
            }
            XCTAssertTrue(issues.contains(.policyEvidenceMissing))
            XCTAssertTrue(issues.contains(.retryMetadataUnsafe))
        }
        XCTAssertEqual(token.probeReads, 0, "The unproven probe is never sent in production")
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.changeAttempts, 0)
        // With no evidence passed, each model uses its own record. Neither passes the gate.
        for cipher in [EPass2003Cipher.aes128, .tdea] {
            let (token, card, cert) = try fixture(cipher: cipher)
            XCTAssertThrowsError(try card.changeUserPIN(
                current: currentPIN, new: newPIN, confirmation: newPIN, reader: token.readerName,
                insertion: "fixture-insertion", expectedCertificate: cert, holderConsent: true)) {
                XCTAssertEqual($0 as? TokenPINChangeStop,
                               .preparation([.policyEvidenceMissing, .retryMetadataUnsafe, .retryBudgetUnsafe]))
            }
            XCTAssertEqual(token.probeReads + token.pinAttempts + token.changeAttempts, 0)
        }
        let capability = SigningService().ePassPINChangeCapability()
        XCTAssertFalse(capability.isAvailable)
        XCTAssertEqual(capability.reason, TokenPINChangeIssue.policyEvidenceMissing.rawValue)
    }

    func testTDEAProfileSendsTheSameSingleChange() throws {
        let (token, card, cert) = try fixture(cipher: .tdea)
        token.expectedChangePayload = expectedPayload
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(outcome.affectedAccounts, [account(cert)])
        XCTAssertEqual(token.changeCommands, [expectedPayload])
        XCTAssertEqual([token.probeReads, token.pinAttempts, token.changeAttempts, token.mutations], [1, 1, 1, 1])
        XCTAssertTrue(token.disconnected)
    }

    func testTDEAProfileStopsAndNeverRepeats() throws {
        let (wrong, wrongCard, cert) = try fixture(cipher: .tdea)
        wrong.wrongPINStatus = 0x6300
        XCTAssertEqual(try change(wrongCard, wrong, cert: cert, current: "Wrong-99!").result.kind, .wrongCurrent)
        XCTAssertEqual([wrong.pinAttempts, wrong.changeAttempts], [1, 0])
        let (lost, lostCard, _) = try fixture(cipher: .tdea)
        lost.loseChangeAfterMutation = true
        XCTAssertEqual(try change(lostCard, lost, cert: cert).result.kind, .changeOutcomeUnknown)
        XCTAssertEqual(lost.changeAttempts, 1)
        // A model that answers the status question differently, or has no limit file, never gets the PIN.
        let (refused, refusedCard, _) = try fixture(cipher: .tdea)
        refused.probeReplySW = 0x6985
        XCTAssertThrowsError(try change(refusedCard, refused, cert: cert)) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .statusUnknown)
        }
        let (missing, missingCard, _) = try fixture(cipher: .tdea) { $0.files[0x9F00] = nil }
        XCTAssertThrowsError(try change(missingCard, missing, cert: cert))
        XCTAssertEqual([refused.pinAttempts, refused.changeAttempts, missing.pinAttempts, missing.changeAttempts], [0, 0, 0, 0])
    }

    func testATokenSwappedForTheOtherModelStopsBeforeAnySecret() throws {
        let (token, card, cert) = try fixture(cipher: .tdea)
        XCTAssertThrowsError(try change(card, token, cert: cert) {
            if $0 == .readingStatus { token.atr = EPass2003Channel.atr }
        }) { XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged) }
        XCTAssertEqual([token.pinAttempts, token.changeAttempts], [0, 0])
        let (unknown, unknownCard, _) = try fixture()
        unknown.atr = Data([0x3B, 0])
        XCTAssertThrowsError(try change(unknownCard, unknown, cert: cert)) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .unsupportedProfile)
        }
    }

    func testMaximumIsReadFromTheCardAndEchoed() throws {
        let (token, card, cert) = try fixture(maximum: 10)
        // SHA1("12345678") with counter byte (10<<4)|10 = 0xAA.
        token.expectedChangePayload = Data(hex: "AA7C222FB2927D828AF22F592134E8932480637C0D00000008")
        let outcome = try change(card, token, cert: cert)
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(token.changeCommands.first?.first, 0xAA)
    }
}
#endif
