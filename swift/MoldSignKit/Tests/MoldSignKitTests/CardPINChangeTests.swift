#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// PIN change against the simulated card, which checks every MAC and executes the commands like the chip.
/// Nothing here opens PC/SC.
final class CardPINChangeTests: XCTestCase {
    private let current = "12345678", new = "87651234"
    /// spec/vectors/card-crypto.json, shared with the Kotlin and C# ports.
    private static let vectors: [String: Any] = {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let data = try! Data(contentsOf: root.appendingPathComponent("spec/vectors/card-crypto.json"))
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }()
    /// What a whole change sends after the certificate was read and compared, in the vendor's order.
    private var wholeChange: [String] { (Self.vectors["pin_change"] as! [String: Any])["sequence"] as! [String] }

    private func makeCard(_ state: SimulatedCardState, identity: TestIdentity = .shared) throws -> (CosmoXCard, SimulatedCosmoXCard) {
        let simulated = SimulatedCosmoXCard(state: state, identity: identity)
        let card = CosmoXCard(transport: simulated)
        try card.authenticate()
        return (card, simulated)
    }

    /// Commands after the certificate read, which is the same for every test.
    private func afterCertificate(_ simulated: SimulatedCosmoXCard) -> [String] {
        guard let last = simulated.executed.lastIndex(where: { $0.hasPrefix("B0") }) else { return simulated.executed }
        return Array(simulated.executed[(last + 1)...])
    }

    // MARK: Status

    func testStatusReadsTriesWithoutSpendingOne() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x03, triesLeft: 7)
        let (card, simulated) = try makeCard(state)
        XCTAssertEqual(try card.readPINStatus(), CardPINStatus(triesLeft: 7, maxTries: 10, pukTriesLeft: 5, pukMaxTries: 5))
        XCTAssertEqual(simulated.executed, ["A4 00 0C 2", "CB 3F FF 10", "CB 3F FF 10"])
        XCTAssertEqual(state.verifyAttempts, 0)
        XCTAssertEqual(state.triesLeft, 7)
    }

    // MARK: The whole change

    func testChangesAllThreePINsInTheVendorsOrder() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let (card, simulated) = try makeCard(state)
        var steps: [PINChangeStep] = []
        let status = try card.changePIN(current: current, new: new, expectedCertificateDER: TestIdentity.shared.certDER) { steps.append($0) }
        XCTAssertEqual(afterCertificate(simulated), wholeChange)
        for reference: UInt8 in [0x03, 0x0A, 0x0B] { XCTAssertEqual(state.value(of: reference), new) }
        XCTAssertEqual(status, CardPINStatus(triesLeft: 10, maxTries: 10, pukTriesLeft: 5, pukMaxTries: 5))
        XCTAssertEqual(steps, [.checkingCard, .checkingCurrentPIN, .changing(.signature), .changing(.encryption), .changing(.main), .done])
    }

    func testTheNewPINSignsAfterwardsAndTheOldOneDoesNot() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let service = SigningService()
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        XCTAssertEqual(try service.changePIN(current: current, new: new, expectedCertificateDER: TestIdentity.shared.certDER)?.triesLeft, 10)
        XCTAssertThrowsError(try service.withCard { try $0.prepareForSigning(pin: self.current, expectedCertificateSHA1: nil) }) {
            guard case CardError.wrongPIN(remaining: 9) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertNoThrow(try service.withCard { try $0.prepareForSigning(pin: self.new, expectedCertificateSHA1: nil) })
    }

    // MARK: Refusals before anything is sent

    func testRefusesPINsItCannotSendUnambiguously() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let (card, simulated) = try makeCard(state)
        let cases: [(String, String, PINChangeError)] = [
            (current, "1234567", .newPINFormat), (current, "123456789", .newPINFormat), (current, "1234567a", .newPINFormat),
            (current, "１２３４５６７８", .newPINFormat), ("123456", new, .currentPINLength), ("", new, .currentPINLength),
            (current, current, .newPINSameAsCurrent),
        ]
        for (old, fresh, expected) in cases {
            XCTAssertThrowsError(try card.changePIN(current: old, new: fresh, expectedCertificateDER: nil)) {
                XCTAssertEqual($0 as? PINChangeError, expected)
            }
        }
        XCTAssertEqual(simulated.executed, [])
    }

    func testAnotherCardNeverReceivesAPIN() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let other = try TestIdentity(commonName: "ALT TITULAR")
        let (card, simulated) = try makeCard(state, identity: other)
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: TestIdentity.shared.certDER)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(afterCertificate(simulated), [])
        XCTAssertEqual(state.verifyAttempts + state.changeAttempts, 0)
    }

    func testABlockedMainPINStopsBeforeAnyPINCommand() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x03, triesLeft: 0)
        let (card, _) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .blocked(at: .main, changed: []))
        }
        XCTAssertEqual(state.verifyAttempts + state.changeAttempts, 0)
    }

    // MARK: Wrong current PIN

    func testAWrongCurrentPINCostsOneTryOnTheMainPINAndChangesNothing() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let (card, simulated) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: "11112222", new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .wrongPIN(remaining: 9))
        }
        XCTAssertEqual(afterCertificate(simulated).last, "20 00 03 8")
        XCTAssertEqual(state.changeAttempts, 0)
        XCTAssertEqual([0x03, 0x0A, 0x0B].map(state.triesLeft(of:)), [9, 10, 10])
        for reference: UInt8 in [0x03, 0x0A, 0x0B] { XCTAssertEqual(state.value(of: reference), current) }
    }

    func testTheLastTryOnTheMainPINReportsBlocked() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x03, triesLeft: 1)
        let (card, _) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: "11112222", new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .blocked(at: .main, changed: []))
        }
        XCTAssertEqual(state.changeAttempts, 0)
    }

    // MARK: PIN objects out of step

    func testADifferentSignaturePINStopsAfterTwoTriesWithNothingChanged() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x0A, value: "55556666")
        let (card, simulated) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .differentPIN(at: .signature, remaining: 8, changed: []))
        }
        XCTAssertEqual(Array(afterCertificate(simulated).suffix(3)), ["A4 04 04 15", "24 00 8A 16", "20 00 8A 8"])
        XCTAssertEqual(state.value(of: 0x03), current)
        XCTAssertEqual(state.value(of: 0x0B), current)
    }

    func testANearlyBlockedDifferentPINIsNotAskedASecondTime() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x0A, value: "55556666", triesLeft: 2)
        let (card, simulated) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .differentPIN(at: .signature, remaining: 1, changed: []))
        }
        XCTAssertEqual(afterCertificate(simulated).last, "24 00 8A 16")
        XCTAssertEqual(state.triesLeft(of: 0x0A), 1)
    }

    func testABlockedEncryptionPINStopsWithTheSignaturePINAlreadyChanged() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        state.set(0x0B, triesLeft: 0)
        let (card, _) = try makeCard(state)
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            let error = $0 as? PINChangeError
            XCTAssertEqual(error, .blocked(at: .encryption, changed: [.signature]))
            XCTAssertEqual(error?.mainPINMayHaveChanged, false)
        }
        XCTAssertEqual(state.value(of: 0x0A), new)
        XCTAssertEqual(state.value(of: 0x03), current)
    }

    // MARK: Interruptions

    func testALostAnswerToAChangeIsReportedAsUnknownAndNothingElseIsSent() throws {
        for (p2, reference, changedBefore): (UInt8, CardPINReference, [CardPINReference]) in
            [(0x8A, .signature, []), (0x8B, .encryption, [.signature]), (0x83, .main, [.signature, .encryption])] {
            let state = SimulatedCardState(pin: current, tries: 10)
            let (card, simulated) = try makeCard(state)
            simulated.fault = { $0 == 0x24 && $1 == p2 ? .lostAfter : nil }
            XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
                let error = $0 as? PINChangeError
                XCTAssertEqual(error, .outcomeUnknown(at: reference, changed: changedBefore))
                XCTAssertEqual(error?.mainPINMayHaveChanged, reference == .main)
            }
            XCTAssertEqual(simulated.executed.last, String(format: "24 00 %02X 16", p2))
            XCTAssertEqual(state.changeAttempts, changedBefore.count + 1)
        }
    }

    func testRunningItAgainFinishesAChangeThatStoppedHalfWay() throws {
        for p2: UInt8 in [0x8A, 0x8B] {
            for fault: SimulatedCosmoXCard.Fault in [.lostBefore, .lostAfter] {
                let state = SimulatedCardState(pin: current, tries: 10)
                let (first, simulated) = try makeCard(state)
                simulated.fault = { $0 == 0x24 && $1 == p2 ? fault : nil }
                XCTAssertThrowsError(try first.changePIN(current: current, new: new, expectedCertificateDER: nil))
                XCTAssertEqual(state.value(of: 0x03), current, "the main PIN goes last")

                let (second, _) = try makeCard(state)
                XCTAssertNoThrow(try second.changePIN(current: current, new: new, expectedCertificateDER: nil))
                for reference: UInt8 in [0x03, 0x0A, 0x0B] {
                    XCTAssertEqual(state.value(of: reference), new)
                    XCTAssertEqual(state.triesLeft(of: reference), 10)
                }
            }
        }
    }

    func testALostCardBeforeAChangeNamesThePINThatWasNotReached() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let (card, simulated) = try makeCard(state)
        var signatureChanged = false
        simulated.fault = { instruction, p2 in
            if instruction == 0x24 && p2 == 0x8A { signatureChanged = true }
            return signatureChanged && instruction == 0xA4 ? .lostBefore : nil   // the Generic application for the encryption PIN
        }
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            XCTAssertEqual($0 as? PINChangeError, .stopped(before: .encryption, changed: [.signature]))
        }
        XCTAssertEqual(state.changeAttempts, 1)
    }

    func testAMissingCheckAfterTheLastChangeStillCountsAsChanged() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let (card, simulated) = try makeCard(state)
        var mainChanged = false
        simulated.fault = { instruction, p2 in
            if instruction == 0x24 && p2 == 0x83 { mainChanged = true; return nil }
            return mainChanged ? .lostBefore : nil
        }
        XCTAssertNil(try card.changePIN(current: current, new: new, expectedCertificateDER: nil))
        for reference: UInt8 in [0x03, 0x0A, 0x0B] { XCTAssertEqual(state.value(of: reference), new) }
    }

    func testAStatusOutsideSecureMessagingStopsWithoutRepeating() throws {
        for status: UInt16 in [0x6985, 0x6988] {
            let state = SimulatedCardState(pin: current, tries: 10)
            let (card, simulated) = try makeCard(state)
            simulated.fault = { $0 == 0x24 && $1 == 0x8B ? .bare(status) : nil }
            XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
                XCTAssertEqual($0 as? PINChangeError, .refused(at: .encryption, status: status, changed: [.signature]))
            }
            XCTAssertEqual(state.changeAttempts, 1)
            XCTAssertEqual(state.value(of: 0x0B), current)
        }
    }

    // MARK: Service

    /// A transport can present the same reader name and certificate without being a local reader.
    private final class NonReader: CardTransport {
        let base: SimulatedCosmoXCard
        var readerName: String { base.readerName }
        private(set) var transmissions = 0
        private(set) var closed = false

        init(_ state: SimulatedCardState) { base = SimulatedCosmoXCard(state: state) }
        func transmit(_ apdu: Data) throws -> Data {
            transmissions += 1
            return try base.transmit(apdu)
        }
        func disconnect() { closed = true; base.disconnect() }
    }

    func testPINManagementRequiresLocalReaderBeforeAuthentication() {
        let state = SimulatedCardState(pin: current, tries: 10)
        let service = SigningService()
        var sessions: [NonReader] = []
        service.transportFactory = { _ in
            let session = NonReader(state)
            sessions.append(session)
            return session
        }
        let reader = SimulatedCosmoXCard(state: state).readerName
        XCTAssertThrowsError(try service.pinStatus(reader: reader)) {
            guard case CardError.noReader = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try service.changePIN(current: current, new: new, reader: reader,
                                                   expectedCertificateDER: TestIdentity.shared.certDER)) {
            guard case CardError.noReader = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(sessions.count, 2)
        XCTAssertTrue(sessions.allSatisfy { $0.closed && $0.transmissions == 0 })
    }

    func testAuthenticatedNonReaderCanStillSignButCannotChangePIN() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let transport = NonReader(state)
        let card = CosmoXCard(transport: transport)
        defer { card.disconnect() }
        try card.authenticate()
        let count = transport.transmissions
        XCTAssertThrowsError(try card.readPINStatus()) {
            guard case CardError.noReader = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try card.changePIN(current: current, new: new, expectedCertificateDER: nil)) {
            guard case CardError.noReader = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(transport.transmissions, count)
        XCTAssertEqual(state.verifyAttempts + state.changeAttempts, 0)
        XCTAssertNoThrow(try card.prepareForSigning(pin: current, expectedCertificateSHA1: nil))
    }

    func testPINChangeRequiresTheRequestedReaderEvenWithTheSameCertificate() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let service = SigningService()
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        let certificate = TestIdentity.shared.certDER
        XCTAssertThrowsError(try service.changePIN(current: current, new: new, reader: "Other reader",
                                                   expectedCertificateDER: certificate)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(state.verifyAttempts + state.changeAttempts, 0)
        let reader = SimulatedCosmoXCard(state: state).readerName
        _ = try service.changePIN(current: current, new: new, reader: reader, expectedCertificateDER: certificate)
        XCTAssertEqual(state.changeAttempts, 3)
    }

    func testTheServiceReadsStatusAndRefusesAnotherCard() throws {
        let state = SimulatedCardState(pin: current, tries: 10)
        let service = SigningService()
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        XCTAssertEqual(try service.pinStatus(expectedCertificateDER: TestIdentity.shared.certDER).triesLeft, 10)
        var different = TestIdentity.shared.certDER
        different[different.index(before: different.endIndex)] ^= 1
        XCTAssertThrowsError(try service.pinStatus(expectedCertificateDER: different)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try service.changePIN(current: current, new: new, expectedCertificateDER: different)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(state.verifyAttempts + state.changeAttempts, 0)
    }

    // MARK: Object descriptions

    func testStatusVectorsParseAndDamagedAnswersGiveNoNumber() throws {
        let vector = try XCTUnwrap(Self.vectors["pin_status"] as? [String: Any])
        let counters = CosmoXCard.pinCounters(inControlParameters: Data(hex: vector["response"] as! String), reference: 0x03)
        XCTAssertEqual(counters?.left, vector["tries_left"] as? Int)
        XCTAssertEqual(counters?.max, vector["max_tries"] as? Int)
        for damaged in vector["malformed"] as! [String] {
            XCTAssertNil(CosmoXCard.pinCounters(inControlParameters: Data(hex: damaged), reference: 0x03), damaged)
        }
    }


    func testBERLookupReadsThreeByteTagsAndRejectsDamage() {
        let parameters = Data([0x80, 0x02, 0x00, 0x08, 0x9A, 0x01, 0x0A, 0x9B, 0x01, 0x07])
        let answer = Data([0x70, 0x10, 0xBF, 0x81, 0x03, 0x0C, 0xA0, 0x0A]) + parameters
        let object = BERTLV.first(0x70, in: answer).flatMap { BERTLV.first(0xBF8103, in: $0) }
        XCTAssertEqual(object.flatMap { BERTLV.first(0xA0, in: $0) }.flatMap { BERTLV.first(0x9B, in: $0) }, Data([0x07]))
        XCTAssertNil(BERTLV.first(0x9B, in: Data([0x9A, 0x01])))
        XCTAssertNil(BERTLV.first(0x9B, in: Data([0x9B, 0x05, 0x01])))
        XCTAssertNil(BERTLV.first(0xBF8103, in: Data([0xBF, 0x81])))
        XCTAssertNil(BERTLV.first(0x9B, in: Data([0x9A, 0x84, 0, 0, 0, 1, 0])))
    }

    // MARK: - What the holder is told

    func testEveryStopSaysWhatToDoAndWhichPINSigns() {
        let two: [CardPINReference] = [.signature, .encryption]
        XCTAssertEqual(PINChangeError.newPINFormat.messages, [.newPINFormat])
        XCTAssertEqual(PINChangeError.wrongPIN(remaining: 9).messages, [.wrongPIN(remaining: 9)])
        XCTAssertEqual(PINChangeError.blocked(at: .main, changed: []).messages, [.blocked])
        XCTAssertEqual(PINChangeError.blocked(at: .encryption, changed: [.signature]).messages,
                       [.anotherPINBlocked, .signingUsesCurrentPIN])
        XCTAssertEqual(PINChangeError.differentPIN(at: .signature, remaining: 8, changed: []).messages,
                       [.differentPIN(remaining: 8), .signingUsesCurrentPIN])
        XCTAssertEqual(PINChangeError.outcomeUnknown(at: .encryption, changed: [.signature]).messages,
                       [.interrupted, .runAgain, .signingUsesCurrentPIN])
        XCTAssertEqual(PINChangeError.outcomeUnknown(at: .main, changed: two).messages,
                       [.interrupted, .runAgain, .signingMayUseNewPIN])
        XCTAssertEqual(PINChangeError.refused(at: .encryption, status: 0x6985, changed: [.signature]).messages,
                       [.refused(status: 0x6985), .runAgain, .signingUsesCurrentPIN])
        XCTAssertEqual(PINChangeError.stopped(before: .main, changed: two).messages,
                       [.interrupted, .runAgain, .signingUsesCurrentPIN])
    }

    func testASavedPINFollowsThePINThatSigns() {
        let two: [CardPINReference] = [.signature, .encryption]
        XCTAssertEqual(PINChangeError.wrongPIN(remaining: 9).savedPINAction, .keep)
        XCTAssertEqual(PINChangeError.stopped(before: .main, changed: two).savedPINAction, .keep)
        XCTAssertEqual(PINChangeError.outcomeUnknown(at: .encryption, changed: [.signature]).savedPINAction, .keep)
        XCTAssertEqual(PINChangeError.outcomeUnknown(at: .main, changed: two).savedPINAction, .delete)
        XCTAssertEqual(PINChangeError.refused(at: .main, status: 0x6985, changed: two + [.main]).savedPINAction, .replace)
    }
}
#endif
