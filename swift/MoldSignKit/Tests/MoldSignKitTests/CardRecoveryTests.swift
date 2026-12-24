import XCTest
@testable import MoldSignKit

/// X-06: a card that refuses mutual authentication is powered off and on by the reader and asked once more,
/// before any PIN is sent and never more than once.
final class CardRecoveryTests: XCTestCase {
    // The simulated card signs with Security.framework: without it (Linux) the rule and the real reader remain.
    #if canImport(Security)
    private var state: SimulatedCardState!
    private var service: SigningService!
    #endif
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        #if canImport(Security)
        state = SimulatedCardState()
        service = SigningService()
        let state = state!
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        #endif
        CardRecovery.forget()
        CardRecovery.now = { [unowned self] in self.clock }
    }

    override func tearDown() {
        CardRecovery.now = { Date() }
        CardRecovery.forget()
    }

    #if canImport(Security)
    func testARefusedCardIsPowerCycledAndReadWithoutThePersonDoingAnything() throws {
        state.refusal = 0x6985
        let summary = try service.readCertificate()
        XCTAssertEqual(summary.der, TestIdentity.shared.certDER)
        XCTAssertEqual(state.powerCycles, 1)
        XCTAssertEqual(state.authentications, 2)
    }

    func testSigningRecoversBeforeThePinIsSent() throws {
        // The timestamp comes from 127.0.0.1: without this the signer asks the public server.
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        state.refusal = 0x6988
        let original = try Fixtures.data("unsigned.pdf")
        let signed = try service.signPDF(original, pin: "1234")
        XCTAssertEqual(tsa.requests.count, 1, "one timestamp, asked of the loopback responder")
        XCTAssertEqual(try StampPDF.pageCount(signed), try StampPDF.pageCount(original))
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact, report.summary)
        XCTAssertTrue(report.signatureValid, report.summary)
        XCTAssertTrue(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertEqual(state.powerCycles, 1)
        XCTAssertEqual(state.verifyAttempts, 1, "the PIN reached the card once, after the recovery")
        XCTAssertEqual(state.signedDigestInfos.count, 1)
    }

    func testACardThatStaysRefusedIsAskedTwiceAndNoMore() {
        state.refusal = 0x6985
        state.refusalSurvivesPower = true
        XCTAssertThrowsError(try service.signPDF(Data("%PDF-1.4".utf8), pin: "1234")) { error in
            guard case CardError.apduError(0x6985) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(state.powerCycles, 1)
        XCTAssertEqual(state.authentications, 2)
        XCTAssertEqual(state.verifyAttempts, 0, "no PIN for a card that did not authenticate")
    }

    /// A power cycle makes a reader monitor read the card again. That read must not power-cycle it again.
    func testOneRecoveryPerReaderInTheInterval() {
        state.refusal = 0x6985
        state.refusalSurvivesPower = true
        XCTAssertThrowsError(try service.readCertificate())
        XCTAssertThrowsError(try service.readCertificate())
        clock += CardRecovery.interval - 1
        XCTAssertThrowsError(try service.readCertificate())
        XCTAssertEqual(state.powerCycles, 1)
        XCTAssertEqual(state.authentications, 4, "two for the first read, one for each later read")
        clock += 2
        XCTAssertThrowsError(try service.readCertificate())
        XCTAssertEqual(state.powerCycles, 2)
    }

    func testWithoutAPowerSwitchTheRefusalIsReportedAsBefore() {
        state.refusal = 0x6985
        state.powerCycleSupported = false
        XCTAssertThrowsError(try service.readCertificate()) { error in
            guard case CardError.apduError(0x6985) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(state.authentications, 1)
    }
    #endif

    func testAWrongCryptogramOrAMissingCardIsNeverRepeated() {
        XCTAssertFalse(CardRecovery.applies(to: CardError.apduError(0x6300)))
        XCTAssertFalse(CardRecovery.applies(to: CardError.apduError(0x63C2)))
        XCTAssertFalse(CardRecovery.applies(to: CardError.apduError(0x6983)))
        XCTAssertFalse(CardRecovery.applies(to: CardError.cardNotResponding))
        XCTAssertFalse(CardRecovery.applies(to: CardError.wrongPIN(remaining: 2)))
        XCTAssertFalse(CardRecovery.applies(to: CardError.cardChanged))
        XCTAssertTrue(CardRecovery.applies(to: CardError.apduError(0x6985)))
        XCTAssertTrue(CardRecovery.applies(to: CardError.apduError(0x6988)))
        XCTAssertTrue(CardRecovery.applies(to: CardError.macVerificationFailed))
        #if canImport(Security)
        state.refusal = 0x6300
        XCTAssertThrowsError(try service.readCertificate())
        XCTAssertEqual(state.powerCycles, 0)
        XCTAssertEqual(state.authentications, 1)
        #endif
    }

    /// The real reader and card, without a PIN: `MSIGN_CARD_RECOVERY=1 swift test --filter CardRecoveryTests`.
    /// Proves that this PC/SC stack powers the card off and on and that the card answers afterwards.
    func testTheReaderPowerCyclesTheRealCard() throws {
        #if os(macOS) || os(Linux)
        guard ProcessInfo.processInfo.environment["MSIGN_CARD_RECOVERY"] == "1" else {
            throw XCTSkip("needs the reader and the card: MSIGN_CARD_RECOVERY=1")
        }
        let transport = try PCSCTransport()
        defer { transport.disconnect() }
        XCTAssertTrue(transport.powerCycle(), "the reader did not power-cycle the card")
        let card = CosmoXCard(transport: transport)
        try card.authenticate()
        try card.selectMF()
        try card.selectGenericADF()
        XCTAssertGreaterThan(try card.readCertificate().count, 1000)
        #else
        throw XCTSkip("PC/SC only")
        #endif
    }
}
