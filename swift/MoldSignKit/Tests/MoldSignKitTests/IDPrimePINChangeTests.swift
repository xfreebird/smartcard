#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Native md940 user-PIN change adapter (TOK-18). Synthetic card only: wrong PINs, loss
/// and interruption are never performed on hardware (spec/token-pin-change.md).
final class IDPrimePINChangeTests: XCTestCase {
    private let evidence = TokenPINChangeEvidence(
        policyID: "fixture-policy", methodID: "fixture-method", statusID: "fixture-status",
        nonConsumingStatus: true, maximumPreservation: .methodContract)
    private let current = "444444"
    private let new = "12345678"

    private func fixture(profile: IDPrimeProfile = .md940, signaturePIN: Bool = false,
                         holders: Int = 1) throws -> (token: SimulatedIDPrime, card: IDPrimeCard, certs: [Data]) {
        let identities = try (0..<holders).map { try TestIdentity(commonName: "HOLDER \($0)", signing: true) }
        let token = try SimulatedIDPrime(identities: identities, signaturePIN: signaturePIN, profile: profile)
        token.isLocalReader = true
        let card = try IDPrimeCard(transport: token, eligible: { _ in true }, signingEnabled: { true })
        return (token, card, identities.map(\.certDER))
    }

    private func change(_ card: IDPrimeCard, _ token: SimulatedIDPrime, cert: Data,
                        current: String? = nil, new: String? = nil, confirmation: String? = nil,
                        consent: Bool = true, reader: String? = nil,
                        evidence: TokenPINChangeEvidence? = nil,
                        mode: TokenPINLinkMode = .unlinked) throws -> TokenPINChangeOutcome {
        try card.changeUserPIN(current: current ?? self.current, new: new ?? self.new,
                               confirmation: confirmation ?? new ?? self.new,
                               reader: reader ?? token.readerName, insertion: "fixture-insertion",
                               expectedCertificate: cert, holderConsent: consent,
                               evidence: evidence ?? self.evidence, mode: mode)
    }

    private func padded(_ pin: String) -> Data {
        var data = Data(pin.utf8)
        data.append(Data(count: 16 - data.count))
        return data
    }

    private func account(_ cert: Data) -> String {
        "token-v1:idprime:user:" + cert.sha256().hexString.lowercased()
    }

    func testSuccessWireBytesCountersAndScope() throws {
        let (token, card, certs) = try fixture()
        var steps: [TokenPINChangeStep] = []
        let outcome = try card.changeUserPIN(current: current, new: new, confirmation: new,
                                             reader: token.readerName, insertion: "fixture-insertion",
                                             expectedCertificate: certs[0], holderConsent: true,
                                             evidence: evidence, mode: .unlinked, progress: { steps.append($0) })
        XCTAssertEqual(steps, [.checkingCard, .readingStatus, .changing, .done])
        XCTAssertEqual(token.statusCommands.first, Data(hex: "00CB00FF05A00383011100"))
        XCTAssertEqual(token.changeCommands, [Data([0, 0x24, 0, 0x11, 0x20]) + padded(current) + padded(new)])
        XCTAssertEqual(token.changeAttempts, 1)
        XCTAssertEqual(token.mutations, 1)
        XCTAssertEqual(token.pinAttempts, 0, "The current value authenticates inside the change; no VERIFY")
        XCTAssertEqual(token.userPINRemaining, 3, "A successful change spends no attempt")
        XCTAssertEqual(token.storedUserPIN, new)
        XCTAssertGreaterThanOrEqual(token.statusReads, 2, "Preparation and postcheck status reads")
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
        XCTAssertEqual(outcome.affectedAccounts, [account(certs[0])])
        XCTAssertTrue(token.disconnected)
        XCTAssertThrowsError(try change(card, token, cert: certs[0]), "One operation per session")
        XCTAssertEqual(token.changeAttempts, 1)
    }

    func testTheCallerCanStopAtEveryStepBeforeThePINIsSentAndNeverAfter() throws {
        struct Stopped: Error {}
        for stop in [TokenPINChangeStep.checkingCard, .readingStatus, .changing, .done] {
            let (token, card, certs) = try fixture()
            let run = { try card.changeUserPIN(current: self.current, new: self.new, confirmation: self.new,
                                               reader: token.readerName, insertion: "fixture-insertion",
                                               expectedCertificate: certs[0], holderConsent: true, evidence: self.evidence,
                                               mode: .unlinked, progress: { if $0 == stop { throw Stopped() } }) }
            if stop == .done {
                XCTAssertEqual(try run().result.kind, .changed, "A confirmed change is reported whatever the caller does")
            } else {
                XCTAssertThrowsError(try run()) { XCTAssertTrue($0 is Stopped) }
                XCTAssertEqual(token.changeAttempts, 0)
            }
            XCTAssertTrue(token.disconnected)
        }
    }

    func testT0OmitsStatusLeAndKeepsChangeFraming() throws {
        let (token, card, certs) = try fixture()
        token.usesPCSCT0 = true
        let outcome = try change(card, token, cert: certs[0])
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(token.statusCommands.first, Data(hex: "00CB00FF05A003830111"))
        XCTAssertEqual(token.changeCommands, [Data([0, 0x24, 0, 0x11, 0x20]) + padded(current) + padded(new)])
        XCTAssertEqual(token.mutations, 1)
    }

    func testWrongCurrentSpendsOneAttemptAndNeverRetries() throws {
        let (token, card, certs) = try fixture()
        let outcome = try change(card, token, cert: certs[0], current: "999999")
        XCTAssertEqual(outcome.result.kind, .wrongCurrent)
        XCTAssertEqual(outcome.result.remaining, 2)
        XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
        XCTAssertEqual(outcome.affectedAccounts, [account(certs[0])])
        XCTAssertEqual(token.mutations, 0)
        XCTAssertEqual(token.changeAttempts, 1)
        XCTAssertEqual(token.userPINRemaining, 2)
        XCTAssertEqual(token.storedUserPIN, current)
    }

    func testLowOrBlockedBudgetStopsBeforeAnySecret() throws {
        for remaining in [0, 1] {
            let (token, card, certs) = try fixture()
            token.userPINRemaining = remaining
            XCTAssertThrowsError(try change(card, token, cert: certs[0])) { error in
                XCTAssertEqual(error as? TokenPINChangeStop, .retryBudgetUnsafe(remaining: remaining))
            }
            XCTAssertEqual(token.changeAttempts, 0)
            XCTAssertEqual(token.pinAttempts, 0)
        }
    }

    func testUnknownStatusStopsBeforeAnySecret() throws {
        for reply in [Data([0x90, 0x00]), Data([0x69, 0x83]), Data([0xA0, 0x00, 0x90, 0x00])] {
            let (token, card, certs) = try fixture()
            token.pinInfoReply = reply
            XCTAssertThrowsError(try change(card, token, cert: certs[0])) { error in
                XCTAssertEqual(error as? TokenPINChangeStop, .statusUnknown)
            }
            XCTAssertEqual(token.changeAttempts, 0)
        }
    }

    func testStatusReadsAreNonConsuming() throws {
        let (token, card, _) = try fixture()
        for _ in 0..<3 {
            let retries = try card.userPINStatus()
            XCTAssertEqual(retries.meaning, .remaining)
            XCTAssertEqual(retries.value, 3)
            XCTAssertTrue(retries.hasExactRemaining)
        }
        XCTAssertEqual(token.statusReads, 3)
        XCTAssertEqual(token.userPINRemaining, 3)
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.changeAttempts, 0)
    }

    func testLossBeforeAndAfterMutationIsUnknownWithoutASecondAttempt() throws {
        for after in [false, true] {
            let (token, card, certs) = try fixture()
            if after { token.loseChangeAfterMutation = true } else { token.loseChangeBeforeMutation = true }
            let outcome = try change(card, token, cert: certs[0])
            XCTAssertEqual(outcome.result.kind, .changeOutcomeUnknown)
            XCTAssertTrue(outcome.result.mayHaveChanged)
            XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
            XCTAssertEqual(outcome.affectedAccounts, [account(certs[0])])
            XCTAssertEqual(token.changeAttempts, 1)
            XCTAssertEqual(token.mutations, after ? 1 : 0)
        }
    }

    func testUnclassifiedRefusalAndMalformedReplyAreUnknown() throws {
        for reply in [Data([0x69, 0x85]), Data([0x6A, 0x80]), Data([0x90, 0x00, 0x00])] {
            let (token, card, certs) = try fixture()
            token.changeReply = reply
            let outcome = try change(card, token, cert: certs[0])
            XCTAssertEqual(outcome.result.kind, .changeOutcomeUnknown)
            XCTAssertEqual(token.changeAttempts, 1)
            XCTAssertEqual(token.mutations, 0)
        }
    }

    func testBlockedChangeReplyIsTrustedAndStops() throws {
        let (token, card, certs) = try fixture()
        token.changeReply = Data([0x69, 0x83])
        let outcome = try change(card, token, cert: certs[0])
        XCTAssertEqual(outcome.result.kind, .blocked)
        XCTAssertEqual(outcome.result.remaining, 0)
        XCTAssertEqual(token.mutations, 0)
        XCTAssertEqual(token.changeAttempts, 1)
    }

    func testInputValidationStopsBeforeTheCardIsTouched() throws {
        let cases: [(current: String?, new: String?, confirmation: String?, issue: TokenPINInputIssue)] = [
            (nil, "1234567", nil, .newFormat),
            (nil, "1234567a", nil, .newFormat),
            (nil, "12345678901234567", nil, .newFormat),
            (nil, nil, "87654321", .confirmationMismatch),
            ("444444", "444444", "444444", .newFormat),
            ("abc", nil, nil, .currentFormat),
            ("12345678", "12345678", "12345678", .sameAsCurrent)
        ]
        for row in cases {
            let (token, card, certs) = try fixture()
            XCTAssertThrowsError(try change(card, token, cert: certs[0], current: row.current,
                                            new: row.new, confirmation: row.confirmation)) { error in
                XCTAssertEqual(error as? TokenPINChangeStop, .input(row.issue))
            }
            XCTAssertEqual(token.changeAttempts, 0)
            XCTAssertEqual(token.statusReads, 0)
        }
    }

    func testConsentReaderAndCertificateFreshnessStopBeforeAnySecret() throws {
        let (token, card, certs) = try fixture()
        XCTAssertThrowsError(try change(card, token, cert: certs[0], consent: false)) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .consentRequired)
        }
        XCTAssertEqual(token.changeAttempts, 0)
        let (token2, card2, certs2) = try fixture()
        XCTAssertThrowsError(try change(card2, token2, cert: certs2[0], reader: "Another reader")) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged)
        }
        let (token3, card3, _) = try fixture()
        XCTAssertThrowsError(try change(card3, token3, cert: Data(repeating: 0xAB, count: 32))) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged)
        }
        XCTAssertEqual(token3.changeAttempts, 0)
        let (token4, card4, certs4) = try fixture()
        token4.atr = Data(hex: "3B7F96000080318065B0846160FB120FFD829000")
        XCTAssertThrowsError(try change(card4, token4, cert: certs4[0]))
        XCTAssertEqual(token4.changeAttempts, 0)
    }

    func testProductionEvidenceGateStopsAndCapabilityStaysUnavailable() throws {
        let saved = TokenPINChangeAcceptance.ownerValidating
        TokenPINChangeAcceptance.ownerValidating = false
        defer { TokenPINChangeAcceptance.ownerValidating = saved }
        let (token, card, certs) = try fixture()
        XCTAssertThrowsError(try change(card, token, cert: certs[0], evidence: TokenPINChangeEvidenceRegistry.md940User,
                                        mode: TokenPINChangeEvidenceRegistry.md940UserMode)) { error in
            guard case let TokenPINChangeStop.preparation(issues) = error else {
                return XCTFail("Expected the evidence gate, got \(error)")
            }
            XCTAssertTrue(issues.contains(.policyEvidenceMissing))
        }
        XCTAssertEqual(token.changeAttempts, 0)
        XCTAssertEqual(token.statusReads, 1, "Only the public non-consuming status read ran")
        let capability = SigningService().safeNetPINChangeCapability()
        XCTAssertFalse(capability.isAvailable)
        XCTAssertEqual(capability.reason, TokenPINChangeIssue.policyEvidenceMissing.rawValue)
        XCTAssertFalse(TokenPINChangeCapability().isAvailable)
    }

    func testSignatureRoleAndUnsupportedProfilesAreRefused() throws {
        let (token, card, certs) = try fixture(signaturePIN: true)
        XCTAssertThrowsError(try change(card, token, cert: certs[0])) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .cardChanged)
        }
        XCTAssertEqual(token.changeAttempts, 0)
        let (token2, card2, certs2) = try fixture(profile: .md930)
        XCTAssertThrowsError(try change(card2, token2, cert: certs2[0])) {
            XCTAssertEqual($0 as? TokenPINChangeStop, .unsupportedProfile)
        }
        XCTAssertEqual(token2.changeAttempts, 0)
    }

    func testFailedPostcheckQualifiesConfirmedChangeWithoutReopeningIt() throws {
        let (token, card, certs) = try fixture()
        token.pinInfoFailAfterChange = true
        let outcome = try change(card, token, cert: certs[0])
        XCTAssertEqual(outcome.result.kind, .changedPostcheckUnavailable)
        XCTAssertTrue(outcome.result.mayHaveChanged)
        XCTAssertEqual(outcome.result.vaultImpact, .invalidateAffected)
        XCTAssertEqual(token.mutations, 1)
        XCTAssertEqual(token.changeAttempts, 1)
    }

    func testEveryUserCertificateOnTheTokenIsInTheAffectedScope() throws {
        let (token, card, certs) = try fixture(holders: 2)
        let outcome = try change(card, token, cert: certs[0])
        XCTAssertEqual(outcome.result.kind, .changed)
        XCTAssertEqual(outcome.affectedAccounts, Set(certs.map { account($0) }))
        XCTAssertEqual(token.mutations, 1)
    }

    func testPolicyRefusalAfterOldCheckIsUnknownNotUnchanged() throws {
        let (token, card, certs) = try fixture()
        token.changePolicyRefusal = 0x6985
        let outcome = try change(card, token, cert: certs[0])
        XCTAssertEqual(outcome.result.kind, .changeOutcomeUnknown)
        XCTAssertEqual(token.mutations, 0)
        XCTAssertEqual(token.changeAttempts, 1)
    }
}
#endif
