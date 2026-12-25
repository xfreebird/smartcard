import XCTest
@testable import MoldSignKit

/// Phase TOK: ATR recognition of USB tokens against spec/tokens/token-families.json, and the experimental gate.
final class TokenRecognitionTests: XCTestCase {
    private func spec() throws -> [String: Any] {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/tokens/token-families.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testTableMatchesSpec() throws {
        let families = try XCTUnwrap(try spec()["families"] as? [[String: Any]])
        var fromSpec: [String] = []
        for family in families {
            let id = try XCTUnwrap(family["id"] as? String)
            XCTAssertEqual(TokenFamily(rawValue: id)?.displayName, family["name"] as? String, id)
            for pattern in try XCTUnwrap(family["patterns"] as? [[String: Any]]) {
                fromSpec.append("\(id) \(try XCTUnwrap(pattern["atr"] as? String)) \(try XCTUnwrap(pattern["mask"] as? String))")
            }
        }
        let table = TokenRecognizer.patterns.map { "\($0.family.rawValue) \($0.pattern.atr.hexString) \($0.pattern.mask.hexString)" }
        XCTAssertEqual(table, fromSpec, "regenerate TokenRecognizer.patterns from spec/tokens/token-families.json")
        XCTAssertEqual(Set(TokenFamily.allCases.map(\.rawValue)), Set(families.compactMap { $0["id"] as? String }))
    }

    func testVectors() throws {
        let vectors = try XCTUnwrap(try spec()["vectors"] as? [[String: Any]])
        XCTAssertFalse(vectors.isEmpty)
        for vector in vectors {
            let atr = try XCTUnwrap(vector["atr"] as? String)
            let expected = vector["family"] as? String
            XCTAssertEqual(TokenRecognizer.family(atr: Data(hex: atr))?.rawValue, expected, vector["comment"] as? String ?? atr)
            XCTAssertEqual(TokenRecognizer.idPrimeProfile(atr: Data(hex: atr))?.rawValue,
                           vector["profile"] as? String, vector["comment"] as? String ?? atr)
        }
        XCTAssertNil(TokenRecognizer.family(atr: nil))
    }

    func testIDPrimeDiagnosticsAndGate() throws {
        let vectors = try XCTUnwrap(try spec()["vectors"] as? [[String: Any]])
        for vector in vectors where vector["family"] as? String == "idprime" {
            let atr = Data(hex: try XCTUnwrap(vector["atr"] as? String))
            let eligible = vector["profile"] is String
            let probe = RecordingTransport(atr: atr)
            let report = DeviceProbe.run(transport: probe)
            XCTAssertTrue(report.contains("token-signing " + (eligible ? "experimental" : "unsupported")))
            XCTAssertFalse(report.contains("A1B2C3"))
            XCTAssertTrue(probe.sent.allSatisfy(DeviceProbe.allows))
            XCTAssertEqual(ExperimentalTokens.cardState(atr: atr, enabled: true).contains("--safenet"), eligible)
            if !eligible { continue }
            let disabled = RecordingTransport(atr: atr)
            let service = SigningService()
            service.transportFactory = { _ in disabled }
            XCTAssertThrowsError(try service.readCertificate(reader: "disabled"))
            XCTAssertTrue(disabled.sent.isEmpty)
            XCTAssertThrowsError(try ExperimentalTokens.refuseRecognizedToken(on: disabled, enabled: false))
        }
    }

    func testSafeNetPINIsIndependentOfFeitian() {
        XCTAssertTrue(ExperimentalTokens.acceptsSafeNetPIN("0123"))
        XCTAssertTrue(ExperimentalTokens.acceptsSafeNetPIN(String(repeating: "0", count: 16)))
        for bad in ["", "012", "012X", "０１２３", "1234 ", String(repeating: "0", count: 17)] {
            XCTAssertFalse(ExperimentalTokens.acceptsSafeNetPIN(bad))
        }
        XCTAssertTrue(ExperimentalTokens.acceptsPIN("012X"))
    }

    func testCryptoMateV2ProbeReadsOnlyTheATRAndMasksVariableBytes() {
        let atr = Data(hex: "3BBE96000041052000A1B2C3D4E5F600009000")
        let masked = "3BBE0000004105200000000000000000009000"
        XCTAssertEqual(TokenRecognizer.family(atr: atr), .cryptoMate64)
        XCTAssertNil(TokenRecognizer.idPrimeProfile(atr: atr))
        XCTAssertEqual(TokenRecognizer.diagnosticATR(atr: atr).hexString, masked)
        let line = DiagnosticLog.line(event: "card.session", fields: [("atr", .hex(atr))])
        XCTAssertEqual(line, "\"e\":\"card.session\",\"atr\":\"\(masked)\"")
        var otherVersion = atr
        otherVersion[7] = 0x10
        XCTAssertNil(TokenRecognizer.family(atr: otherVersion))
        let token = RecordingTransport(atr: atr)
        let report = DeviceProbe.run(transport: token)
        XCTAssertTrue(report.contains("atr " + masked))
        XCTAssertTrue(report.contains("family cryptomate64"))
        XCTAssertTrue(report.contains("atr-match masked\ntoken-signing unsupported\napplications -"))
        XCTAssertTrue(report.contains("commands 0\npower-cycle no"))
        XCTAssertFalse(report.contains("A1B2C3"))
        XCTAssertThrowsError(try CosmoXCard(transport: token).authenticate()) {
            XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .cryptoMate64)
        }
        XCTAssertEqual(token.cycles, 0)
        XCTAssertTrue(token.sent.isEmpty)
        for enabled in [false, true] {
            let transport = RecordingTransport(atr: atr)
            XCTAssertThrowsError(try ExperimentalTokens.refuseRecognizedToken(on: transport, enabled: enabled)) {
                XCTAssertEqual(($0 as? UnsupportedTokenError)?.family, .cryptoMate64)
            }
            XCTAssertTrue(transport.disconnected && transport.sent.isEmpty)
        }
        XCTAssertEqual(ExperimentalTokens.cardState(atr: atr, enabled: false), "card present")
        #if os(macOS) || os(Linux)
        XCTAssertTrue(ExperimentalTokens.cardState(atr: atr, enabled: true).contains("cert --cryptomate-client"))
        #else
        XCTAssertTrue(ExperimentalTokens.cardState(atr: atr, enabled: true).contains("not supported yet"))
        #endif
    }

    func testDiagnosticMaskPreservesEPassAndUnrecognizedATRs() {
        let serial = "3BFF1800008131804380318065B0A1B2C3D412021082900055"
        let masked = "3BFF0000008131004380318065B00000000012021082900000"
        let exact = "3BFF9600008131FE4380318065B00000000012917882900069"
        let ePass = "3B9F958131FE9F006646530501001171DF00000000005A"
        let other = "3B00"
        for (input, expected) in [(serial, masked), (exact, exact), (ePass, ePass), (other, other)] {
            let line = DiagnosticLog.line(event: "card.session", fields: [("atr", .hex(Data(hex: input)))])
            XCTAssertEqual(line, "\"e\":\"card.session\",\"atr\":\"\(expected)\"")
        }
    }

    func testRecognizedTokenGetsNoAPDUWhenEnabled() throws {
        let token = RecordingTransport(atr: Data(hex: "3B9F958131FE9F006646530500000071DF000000000000"))
        let service = SigningService()
        service.transportFactory = { _ in token }
        service.experimentalTokens = true
        XCTAssertThrowsError(try service.readCertificate(reader: "token")) { error in
            XCTAssertEqual(error as? UnsupportedTokenError, UnsupportedTokenError(family: .ePass2003))
            XCTAssertEqual(DiagnosticLog.code(for: error), "card.unsupported-token")
        }
        XCTAssertEqual(token.sent, [], "a recognized token must not receive IAS/ECC commands")
        XCTAssertTrue(token.disconnected)
    }

    func testProbeDistinguishesTheExactProfileFromFamilyRecognitionWithoutLogin() {
        for (atr, status) in [(EPass2003Channel.atr, "experimental"),
                              (TokenRecognizer.patterns[0].pattern.atr, "unsupported")] {
            let token = RecordingTransport(atr: atr)
            let report = DeviceProbe.run(transport: token)
            XCTAssertTrue(report.contains("atr-match masked"))
            XCTAssertTrue(report.contains("token-signing " + status))
            XCTAssertFalse(token.sent.isEmpty)
            XCTAssertTrue(token.sent.allSatisfy(DeviceProbe.allows))
        }
    }

    func testDisabledKeepsTheEIDPath() {
        let token = RecordingTransport(atr: Data(hex: "3B9F958131FE9F006646530500000071DF000000000000"))
        let service = SigningService()
        service.transportFactory = { _ in token }
        XCTAssertFalse(service.experimentalTokens, "off by default")
        XCTAssertThrowsError(try service.readCertificate(reader: "token")) { error in
            XCTAssertNil(error as? UnsupportedTokenError)
        }
        XCTAssertFalse(token.sent.isEmpty, "off: the card is treated as an eID, as before")
    }

    func testErrorNamesTheToken() {
        XCTAssertEqual(UnsupportedTokenError(family: .idPrime).errorDescription,
                       "SafeNet IDPrime recognized. This operation is unavailable for this token.")
    }

    func testCLIFlagAndEnvironment() {
        var arguments = ["esemnbun", "--experimental-tokens", "readers"]
        XCTAssertTrue(ExperimentalTokens.enabled(arguments: &arguments, environment: [:]))
        XCTAssertEqual(arguments, ["esemnbun", "readers"], "the flag is consumed")
        XCTAssertTrue(ExperimentalTokens.enabled(arguments: &arguments, environment: ["MSIGN_EXPERIMENTAL_TOKENS": "1"]))
        XCTAssertFalse(ExperimentalTokens.enabled(arguments: &arguments, environment: ["MSIGN_EXPERIMENTAL_TOKENS": "0"]))
        XCTAssertFalse(ExperimentalTokens.enabled(arguments: &arguments, environment: [:]))
    }

    func testReadersStateNamesATokenOnlyWhenEnabled() {
        let token = Data(hex: "3BD5180081313A7D8073C8211030")
        #if os(macOS) || os(Linux)
        XCTAssertEqual(ExperimentalTokens.cardState(atr: token, enabled: true), "card present — USB token SafeNet eToken, try cert --safenet-client")
        #else
        XCTAssertEqual(ExperimentalTokens.cardState(atr: token, enabled: true), "card present — USB token SafeNet eToken, not supported yet")
        #endif
        XCTAssertEqual(ExperimentalTokens.cardState(atr: token, enabled: false), "card present")
        XCTAssertEqual(ExperimentalTokens.cardState(atr: nil, enabled: true), "card present")
    }

    #if os(macOS) || os(Linux)
    func testPCSCAnswerToResetOfAnUnknownReaderIsNil() {
        XCTAssertNil(PCSCTransport.atr(reader: "eSemnBun test reader that does not exist"))
    }
    #endif

    #if canImport(Security)
    func testTheEIDStillReadsWithTheSwitchOn() throws {
        let service = SigningService()
        service.transportFactory = { _ in SimulatedCosmoXCard(state: SimulatedCardState()) }
        service.experimentalTokens = true
        XCTAssertEqual(try service.readCertificate(reader: "eid").der, TestIdentity.shared.certDER)
    }
    #endif

    func testEIDIsNotATokenWhenEnabled() {
        let eid = RecordingTransport(atr: Data(hex: "3BDF96008131FE4580738421E0574D44415F415350810F78"))
        let service = SigningService()
        service.transportFactory = { _ in eid }
        service.experimentalTokens = true
        XCTAssertThrowsError(try service.readCertificate(reader: "eid")) { error in
            XCTAssertNil(error as? UnsupportedTokenError)
        }
        XCTAssertFalse(eid.sent.isEmpty)
    }
}

/// Answers every APDU with 6A82 (file not found), like a token asked for the IAS/ECC application.
private final class RecordingTransport: CardTransport {
    let readerName = "Recording reader"
    let atr: Data?
    private(set) var sent: [Data] = []
    private(set) var cycles = 0
    private(set) var disconnected = false

    init(atr: Data?) { self.atr = atr }

    func transmit(_ apdu: Data) throws -> Data {
        sent.append(apdu)
        return Data([0x6A, 0x82])
    }

    func disconnect() { disconnected = true }
    func powerCycle() -> Bool { cycles += 1; return true }
}
