import XCTest
@testable import MoldSignKit

final class EPass2003Tests: XCTestCase {
    private struct Vectors: Decodable {
        struct Pair: Decodable { let command, reply: String }
        let host, initializeResponse, authenticate, syntheticPIN, digestInfo: String
        let select, challenge, external, mse, pso: Pair
    }

    private func vectors() throws -> Vectors {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/epass2003.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testIndependentWireVectorsAndResponseAuthentication() throws {
        let v = try vectors()
        let host = Data(hex: v.host)
        let response = Data(hex: v.initializeResponse)
        var invalid = response
        invalid[21] ^= 1
        XCTAssertThrowsError(try EPass2003Channel.handshake(host: host, response: invalid))
        let setup = try EPass2003Channel.handshake(host: host, response: response)
        XCTAssertEqual(setup.command, Data(hex: v.authenticate))
        var counter = Data(setup.command.suffix(8)) + Data(count: 8)

        func check(_ pair: Vectors.Pair, _ header: String, _ input: Data, _ le: UInt16?, _ output: Data) throws {
            counter[15] += 1
            let command = try EPass2003Channel.wrap(header: Data(hex: header), data: input,
                                                   le: le, key: setup.key, counter: counter)
            XCTAssertEqual(command, Data(hex: pair.command))
            let reply = Data(hex: pair.reply)
            func unwrap(_ data: Data) throws -> Data {
                try EPass2003Channel.unwrap(data, key: setup.key, counter: counter)
            }
            XCTAssertEqual(try unwrap((Data([0]) + reply).dropFirst()), output)
            for offset in [0, reply.count - 3, reply.count - 1] {
                var tampered = reply
                tampered[offset] ^= 1
                XCTAssertThrowsError(try unwrap(tampered))
            }
            XCTAssertThrowsError(try unwrap(Data(reply.suffix(2))))
        }
        try check(v.select, "0CA40000", Data(hex: "2003"), 0,
                  Data(hex: "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"))
        let challenge = Data(hex: "0011223344556677")
        try check(v.challenge, "0C840000", Data(), 8, challenge)
        let answer = try EPass2003Crypto.answer(challenge: challenge, pin: v.syntheticPIN)
        try check(v.external, "0C820181", answer, nil, Data())
        try check(v.mse, "0C2241B8", Data(hex: "8001848102A020"), nil, Data())
        let block = try EPass2003Card.signatureBlock(Data(hex: v.digestInfo))
        try check(v.pso, "0C2A8086", block, 0, Data(UInt8.min...UInt8.max))
    }

    func testRejectsUnsupportedLoginAndRawBlocks() throws {
        for pin in ["", "abc", String(repeating: "x", count: 17), "12\n34", "testé"] {
            XCTAssertThrowsError(try EPass2003Crypto.answer(challenge: Data(count: 8), pin: pin))
        }
        XCTAssertThrowsError(try EPass2003Crypto.answer(challenge: Data(count: 7), pin: "test"))
        for input in [Data(count: 256), Data(count: 51), XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data())] {
            XCTAssertThrowsError(try EPass2003Card.signatureBlock(input))
        }
    }

    #if os(macOS) || os(Linux)
    func testNoImplicitHardwareAccess() {
        let service = SigningService()
        XCTAssertThrowsError(try service.ePass2003Certificate(reader: "test")) { error in
            XCTAssertEqual((error as? UnsupportedTokenError)?.family, .ePass2003)
        }
    }
    #endif

    #if canImport(Security)
    private var expected: String { TestIdentity.shared.certDER.sha256().hexString }

    func testReadsCertificateWithoutLoginAndSignsOnePDF() throws {
        let token = try SimulatedEPass2003()
        let card = try EPass2003Card(transport: token)
        XCTAssertEqual(card.certificate, TestIdentity.shared.certDER)
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.readOffsets, [0, 0, 0x738, 0, 0])
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try card.signPDF(pdf, expectedSHA256: expected) { try self.vectors().syntheticPIN }
        XCTAssertEqual(signed.prefix(pdf.count), pdf)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertEqual(report.level, "PAdES-B-T")
        XCTAssertFalse(report.chainTrusted, "The simulated signing identity is self-signed")
        XCTAssertEqual(tsa.requests.count, 1)
        var tampered = signed
        tampered[15] ^= 1
        XCTAssertFalse(try XCTUnwrap(Validator.validatePDF(tampered).first).contentIntact)
        XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) { XCTFail(); return "" })
        XCTAssertEqual(token.pinAttempts, 1)
        XCTAssertEqual(token.signatures, 1)
        XCTAssertTrue(token.disconnected)
        XCTAssertEqual(token.powerCycles, 0)
    }

    func testOtherCOSAndInvalidSecureMessageStopBeforeLogin() throws {
        let token = try SimulatedEPass2003()
        token.atr = Data(hex: "3B9F958131FE9F006646530501001171DF00000000005A")
        XCTAssertThrowsError(try EPass2003Card(transport: token))
        XCTAssertEqual(token.calls, 0)
        token.atr = EPass2003Channel.atr
        token.tamperMAC = true
        XCTAssertThrowsError(try EPass2003Card(transport: token)) { error in
            guard case CardError.macVerificationFailed = error else { return XCTFail() }
        }
        XCTAssertEqual(token.calls, 4)
        XCTAssertEqual(token.pinAttempts, 0)
        XCTAssertEqual(token.powerCycles, 0)
    }

    func testCertificatePDFAndCancellationBeforeLogin() throws {
        let token = try SimulatedEPass2003()
        let card = try EPass2003Card(transport: token)
        let pdf = try Fixtures.data("unsigned.pdf")
        let count = token.calls
        XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: String(repeating: "0", count: 64)) {
            XCTFail(); return ""
        }) { error in
            guard case CardError.cardChanged = error else { return XCTFail() }
        }
        XCTAssertThrowsError(try card.signPDF(Data(), expectedSHA256: expected) { XCTFail(); return "" })
        XCTAssertEqual(token.calls, count)
        let other = try SimulatedEPass2003()
        let cancelled = try EPass2003Card(transport: other)
        XCTAssertThrowsError(try cancelled.signPDF(pdf, expectedSHA256: expected) { throw CancellationError() })
        XCTAssertEqual(other.calls, count)
    }

    func testNoRetryOrTimestampAfterLoginFailureOrBadSignature() throws {
        let pdf = try Fixtures.data("unsigned.pdf")
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let pin = try vectors().syntheticPIN
        for scenario in ["wrong", "lost", "signature"] {
            let token = try SimulatedEPass2003()
            token.losePINResponse = scenario == "lost"
            token.incorrectSignature = scenario == "signature"
            let card = try EPass2003Card(transport: token)
            XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) {
                scenario == "wrong" ? "not-the-test-pin" : pin
            }) { error in
                switch (scenario, error) {
                case ("wrong", CardError.wrongPIN(2)): break
                case ("lost", CardError.signFailed(let reason)): XCTAssertTrue(reason.contains("unknown"))
                case ("signature", CardError.signFailed(let reason)): XCTAssertTrue(reason.contains("did not verify"))
                default: XCTFail("Unexpected failure for " + scenario)
                }
            }
            XCTAssertThrowsError(try card.signPDF(pdf, expectedSHA256: expected) { XCTFail(); return pin })
            XCTAssertEqual(token.pinAttempts, 1)
            XCTAssertEqual(token.signatures, scenario == "signature" ? 1 : 0)
            XCTAssertTrue(token.disconnected)
            XCTAssertEqual(token.powerCycles, 0)
        }
        XCTAssertTrue(tsa.requests.isEmpty)
    }
    #endif
}
