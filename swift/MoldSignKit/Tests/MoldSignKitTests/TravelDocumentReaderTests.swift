import Foundation
import XCTest
@testable import MoldSignKit

/// ICAO Doc 9303 Part 11, Appendix D, worked BAC example. The subsequent EF.DG2 responses use
/// the example's session keys with a synthetic eight-byte file, encoded independently of this implementation.
final class TravelDocumentReaderTests: XCTestCase {
    private class Script: CardTransport {
        let readerName = "Simulated travel document"
        var atr: Data?
        var replies: [Data]
        var commands = [Data]()
        var disconnected = 0
        var cancelAtCommand: Int?
        init(_ hex: [String]) { replies = hex.map { Data(hex: $0) } }
        func transmit(_ command: Data) throws -> Data {
            commands.append(command)
            if commands.count == cancelAtCommand { withUnsafeCurrentTask { $0?.cancel() } }
            guard !replies.isEmpty else { throw CardError.cardNotResponding }
            return replies.removeFirst()
        }
        func disconnect() { disconnected += 1 }
    }

    private final class ResettableScript: Script, TravelDocumentResetting {
        var resets = [Int]()
        var failReset: Int?
        func reset() throws {
            resets.append(commands.count)
            if resets.count == failReset { throw CardError.cardNotResponding }
        }
    }

    private let terminal = Data(hex: "781723860C06C2260B795240CB7049B01C19B33E32804F0B")
    private let challenge = "4608F919887022129000"
    private let authenticated = "46B9342A41396CD7386BF5803104D7CEDC122B9132139BAF2EEDC94EE178534F2F2D235D074D74499000"
    private let selected = "990290008E08FA855A5D4C50A8ED9000"
    private let header = "8709017E6579287CE3E600990290008E088B1C69B6883C7E899000"
    private let tail = "870901B575408C86D02B78990290008E08EBF44273C8EF8AC99000"

    // Small synthetic DER sequence. The service compares the entire DER, without extracting a name.
    private let certificateReplies = ["9000", "9000", "9000", "30039000", "0201019000"]
    private let publicCommands = [
        "00A4040010A000000077030C60000000FE0000050000",
        "00A404040EE828BD080FD25047656E6572696300", "00A4020402000100", "00B0000002", "00B0000203"
    ]

    private static func read(_ service: SigningService, reader: String = "Simulated travel document",
                             expected: Data = Data(hex: "3003020101")) throws -> IdentityDocument {
        try service.readIdentityDocument(reader: reader, expectedCertificateDER: expected,
                                         documentNumber: "L898902C", birthDate: "690806", expiryDate: "940623")
    }

    func testServiceBindsOnOneConnectionAndNeverRetriesDeniedBAC() {
        let replies = certificateReplies + ["9000", challenge, "6982"]
        for script in [Script(replies), ResettableScript(replies)] {
            let service = SigningService()
            var opens = 0
            service.transportFactory = { reader in
                XCTAssertEqual(reader, script.readerName)
                opens += 1
                return script
            }
            XCTAssertThrowsError(try Self.read(service)) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, .authenticationFailed)
            }
            XCTAssertEqual(opens, 1)
            XCTAssertEqual(script.commands.prefix(7).map(\.hexString),
                           publicCommands + ["00A4040C07A0000002471001", "0084000008"])
            XCTAssertEqual(script.commands.dropFirst(7).map { $0[1] }, [0x82])
            if let pcsc = script as? ResettableScript { XCTAssertEqual(pcsc.resets, [0, 5]) }
            XCTAssertEqual(script.disconnected, 1)
        }
    }

    func testReservedIdentityConnectionCoversBothResetsAndStopsAtUnavailableDocument() {
        let service = SigningService()
        let script = ResettableScript(certificateReplies + ["6A82"])
        var reservations = 0
        service.transportFactory = { _ in XCTFail("Shared transport used for identity read"); throw CardError.noCard }
        service.identityTransportFactory = { reader in
            XCTAssertEqual(reader, script.readerName)
            reservations += 1
            return script
        }
        XCTAssertThrowsError(try Self.read(service)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .applicationUnavailable)
        }
        XCTAssertEqual(reservations, 1)
        XCTAssertEqual(script.resets, [0, 5])
        XCTAssertEqual(script.commands.map(\.hexString), publicCommands + ["00A4040C07A0000002471001"])
        XCTAssertEqual(script.disconnected, 1)
    }

    #if os(macOS) || os(Linux)
    func testBusyReaderNeverFallsBackToSharedOrRetries() {
        let service = SigningService()
        var attempts = 0
        service.transportFactory = { _ in XCTFail("Unexpected fallback"); throw CardError.noCard }
        service.identityTransportFactory = { _ in
            attempts += 1
            throw PCSCTransport.ConnectionError.readerBusy
        }
        XCTAssertThrowsError(try Self.read(service)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .readerBusy)
        }
        XCTAssertEqual(attempts, 1)
    }
    #endif

    func testServiceRejectsDifferentReaderOrReplacedCardBeforeBAC() {
        for swappedReader in [true, false] {
            let script = ResettableScript(certificateReplies)
            let service = SigningService()
            service.transportFactory = { _ in script }
            let reader = swappedReader ? "Other reader" : script.readerName
            XCTAssertThrowsError(try Self.read(service, reader: reader, expected: Data(hex: "3003020102"))) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
            }
            XCTAssertEqual(script.commands.map(\.hexString), swappedReader ? [] : publicCommands)
            XCTAssertEqual(script.resets, swappedReader ? [] : [0])
            XCTAssertEqual(script.disconnected, 1)
        }
    }

    func testServiceStopsOnFailedResetIASOrCertificate() {
        func failedRead(replies: [String], failReset: Int? = nil, commands: Int,
                        expected: TravelDocumentReader.Failure = .connectionLost) {
            let script = ResettableScript(replies)
            script.failReset = failReset
            let service = SigningService()
            service.transportFactory = { _ in script }
            XCTAssertThrowsError(try Self.read(service)) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, expected)
            }
            XCTAssertEqual(script.commands.map(\.hexString), Array(publicCommands.prefix(commands)))
            XCTAssertEqual(script.disconnected, 1)
        }
        failedRead(replies: ["6A82"], commands: 1, expected: .applicationUnavailable)
        failedRead(replies: certificateReplies, failReset: 1, commands: 0)
        failedRead(replies: certificateReplies, failReset: 2, commands: 5)
        failedRead(replies: ["9000"], commands: 2)
    }

    func testServiceClosesRecognizedTokenBeforeAnyAPDU() {
        let script = ResettableScript([])
        script.atr = TokenRecognizer.patterns.first?.pattern.atr
        let service = SigningService()
        service.experimentalTokens = true
        service.transportFactory = { _ in script }
        XCTAssertThrowsError(try Self.read(service)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
        }
        XCTAssertTrue(script.commands.isEmpty)
        XCTAssertTrue(script.resets.isEmpty)
        XCTAssertEqual(script.disconnected, 1)
    }

    func testServiceRejectsMissingSelectionBeforeConnecting() {
        let service = SigningService()
        service.transportFactory = { _ in XCTFail("Unexpected connection"); throw CardError.noCard }
        XCTAssertThrowsError(try Self.read(service, reader: ""))
        XCTAssertThrowsError(try Self.read(service, expected: Data()))
        XCTAssertThrowsError(try service.readIdentityDocument(reader: "A", expectedCertificateDER: Data([1]),
                                                              documentNumber: "", birthDate: "690806", expiryDate: "940623"))
    }

    func testServiceCancellationBeforeConnectDuringCertificateAndBeforeBAC() async {
        for command in [0, 3, 5, 7] {
            let script = ResettableScript(certificateReplies + ["9000", challenge, "6982"])
            script.cancelAtCommand = command
            let service = SigningService()
            service.transportFactory = { _ in script }
            let task = Task {
                if command == 0 { withUnsafeCurrentTask { $0?.cancel() } }
                _ = try Self.read(service)
            }
            do {
                try await task.value
                XCTFail("Cancellation ignored")
            } catch is CancellationError {
                XCTAssertEqual(script.commands.count, command)
                XCTAssertEqual(script.disconnected, command == 0 ? 0 : 1)
            } catch {
                XCTFail("Expected cancellation")
            }
        }
    }

    private func certificate(_ attributes: Data) -> SigningService.CertificateSummary {
        // The explicit initializer keeps malformed test inputs out of the display-only parsers.
        let tbs = Data(hex: "020101300030003000") + DER.seq(attributes) + Data(hex: "3006300003020001")
        return SigningService.CertificateSummary(der: DER.seq(DER.seq(tbs)), holder: "", subjectDN: "serialNumber=FORGED",
                                                  issuer: "", issuerName: "", serialDecimal: "1", sha1Hex: "", notAfter: nil)
    }

    private func attribute(_ id: UInt8, _ value: String, tag: UInt8 = 0x13) -> Data {
        let oid = DER.tlv(0x06, Data([0x55, 4, id]))
        return DER.tlv(0x31, DER.seq(oid + DER.tlv(tag, Data(value.utf8))))
    }

    func testHolderIDRequiresOneCompleteSubjectAttribute() {
        let cn = attribute(3, "EXAMPLE,serialNumber=FORGED")
        let identifier = attribute(5, "TEST123")
        XCTAssertEqual(certificate(cn + identifier).subjectSerialNumber, "TEST123")
        for bad in [cn, identifier + identifier, identifier + attribute(5, "OTHER"), attribute(5, ""), attribute(5, "ID", tag: 0x04),
                    identifier + Data(hex: "310301"), Data(hex: "3106300406205504")] {
            XCTAssertNil(certificate(bad).subjectSerialNumber)
        }
    }

    func testChecksMoldovanIssuingStateAndPersonalNumberWhenPresent() throws {
        let cert = certificate(attribute(5, "TEST123")).der
        try SigningService.checkIdentityHolder(issuingState: "MDA", personalNumber: "TEST123", certificate: cert)
        try SigningService.checkIdentityHolder(issuingState: "MDA", personalNumber: nil, certificate: cert)
        XCTAssertThrowsError(try SigningService.checkIdentityHolder(issuingState: "UTO", personalNumber: nil,
                                                                   certificate: cert)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .invalidDocument)
        }
        for different in [cert, certificate(Data()).der] {
            XCTAssertThrowsError(try SigningService.checkIdentityHolder(issuingState: "MDA", personalNumber: "OTHER",
                                                                       certificate: different)) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
            }
        }
    }

    private func open(_ script: Script) throws -> BACSession {
        let access = try XCTUnwrap(BACAccess("L898902C", "690806", "940623"))
        XCTAssertEqual(access.seed, Data(hex: "239AB9CB282DAF66231DC5A4DF6BFBAE"))
        return try BACSession.open(script, access: access, random: terminal)
    }

    func testPublishedBACAndProtectedRead() throws {
        let script = Script(["9000", challenge, authenticated, selected, header, tail])
        var session = try open(script)
        XCTAssertEqual(try session.file(.face), Data(hex: "75065F01AABBCC00"))
        XCTAssertEqual(script.commands.map(\.hexString), [
            "00A4040C07A0000002471001",
            "0084000008",
            "008200002872C29C2371CC9BDB65B779B8E8D37B29ECC154AA56A8799FAE2F498F76ED92F25F1448EEA8AD90A728",
            "0CA4020C15870901C8328FBC732CB68D8E088D8FDD86C456F83C00",
            "0CB000000D9701048E08ED6705417E96BA5500",
            "0CB000040D9701048E089ED029A181FA6B9100"
        ])
    }

    func testProtectedB1ReadBeyond32And64KiB() throws {
        // Doc 9303-10 §3.6.6 and 9303-11 §9.8.4. Independently encoded using the Appendix D
        // session keys. Odd INS encrypts the offset DO54 and the reply DO53 inside DO85.
        let script = Script(["9000", challenge, authenticated,
                             "8508F09874352B9F83E7990290008E0841808FD6841DE4459000",
                             "8508F09874352B9F83E7990290008E088A8BED1A857CC6279000"])
        var session = try open(script)
        for offset in [0x807F, 0x10203] {
            XCTAssertEqual(try session.readBinary(offset: offset, count: 5), Data(hex: "7F80AABB00"))
        }
        XCTAssertEqual(script.commands.suffix(2).map(\.hexString), [
            "0CB100001785082AFEABA37E3459609701078E08994B51ECF5216FB700",
            "0CB100001785083722FD33E83503FD9701078E089CF93C6B5308DE0200"
        ])
    }

    func testInvalidInputSendsNothing() {
        let card = Script([])
        for (number, birth, expiry) in [("", "690806", "940623"), ("ABCDEFGHIJ", "690806", "940623"),
                                         ("A<B", "690806", "940623"), ("А1", "690806", "940623"),
                                         ("ABC", "930229", "940623"), ("ABC", "940101", "201304"),
                                         ("ABC", "1", "910101"), ("ABC", "000000", "000000")] {
            XCTAssertThrowsError(try TravelDocumentReader.read(transport: card, documentNumber: number,
                                                                 birthDate: birth, expiryDate: expiry))
        }
        XCTAssertTrue(card.commands.isEmpty)
        XCTAssertEqual(BACAccess("L898902C<", "690806", "940623")?.seed, BACAccess("L898902C", "690806", "940623")?.seed)
        XCTAssertTrue(TravelDocumentReader.validInput(documentNumber: "ABCDEFG12", birthDate: "000229", expiryDate: "320229"))
    }

    func testStopsOnInvalidSelectionOrChallenge() {
        for replies in [["6A82"], ["9000", "9000"], ["9000", "6985"], ["9000", "010203040506079000"]] {
            let script = Script(replies)
            XCTAssertThrowsError(try open(script))
            XCTAssertEqual(script.commands.count, replies.count)
        }
    }

    func testAuthenticationFailureNeverRetriesOrReads() {
        for reply in ["6985", "63C2", "9000", "00" + String(authenticated.dropFirst(2)), "84"] {
            let script = Script(["9000", challenge, reply])
            XCTAssertThrowsError(try open(script))
            XCTAssertEqual(script.commands.map { $0[1] }, [0xA4, 0x84, 0x82])
        }
        // A valid MAC from another challenge must still fail the nonce binding.
        let wrongNonce = Script(["9000", "00000000000000009000", authenticated])
        XCTAssertThrowsError(try open(wrongNonce))
        XCTAssertEqual(wrongNonce.commands.count, 3)
    }

    func testOnlyAnAuthenticatedMissingDG11IsOptional() throws {
        let absent = "99026A828E083FA574738A419C699000"
        var session = try open(Script(["9000", challenge, authenticated, absent]))
        XCTAssertNil(try session.file(.personalDetails))
        var required = try open(Script(["9000", challenge, authenticated, absent]))
        XCTAssertThrowsError(try required.file(.face))
        for response in ["6A82", "9000", "99026A828E083FA574738A419C689000", String(selected.dropLast(4)) + "6988"] {
            var unauthenticated = try open(Script(["9000", challenge, authenticated, response]))
            XCTAssertThrowsError(try unauthenticated.file(.personalDetails))
        }
    }

    func testRejectsBadMACPaddingWrongFileAndShortRead() throws {
        for reply in ["8709017E6579287CE3E600990290008E088B1C69B6883C7E889000", // wrong MAC
                      "870901FFB4C9CB7970F8E0990290008E08868CFAB4998EDA7F9000", // invalid padding, correct MAC
                      "870901C73324C19520E12C990290008E088FDB0369045782E79000"] { // DG1 instead of DG2
            let script = Script(["9000", challenge, authenticated, selected, reply])
            var session = try open(script)
            XCTAssertThrowsError(try session.file(.face))
            XCTAssertEqual(script.commands.count, 5)
        }
        let short = "87090187ED6FE3E4DF8CDC990290008E08DF04153CA3A2D1499000"
        let script = Script(["9000", challenge, authenticated, selected, header, short])
        var session = try open(script)
        XCTAssertThrowsError(try session.file(.face))
        XCTAssertEqual(script.commands.count, 6)
    }

    func testOversizedDG2StopsAtItsLengthHeader() throws {
        // An authenticated length of 0xFFFFFF must be refused before any file content is requested.
        let first = "870901CFED3397A067A466990290008E08860B57781C00DE699000"
        let fifth = "870901B8D645C54EE6C5AB990290008E08E5EE1A3B43ADC93C9000"
        let script = Script(["9000", challenge, authenticated, selected, first, fifth])
        var session = try open(script)
        XCTAssertThrowsError(try session.file(.face)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .invalidDocument)
        }
        XCTAssertEqual(script.commands.count, 6)
    }

    func testEachExplicitReadGeneratesFreshRandomnessAndStopsOnDenial() throws {
        func attempt() throws -> Data {
            let script = Script(["9000", challenge, "6982"])
            XCTAssertThrowsError(try TravelDocumentReader.read(transport: script, documentNumber: "L898902C",
                                                                birthDate: "690806", expiryDate: "940623")) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, .authenticationFailed)
            }
            XCTAssertEqual(script.commands.map { $0[1] }, [0xA4, 0x84, 0x82])
            return try XCTUnwrap(script.commands.last)
        }
        XCTAssertNotEqual(try attempt(), try attempt())
    }

    func testContinuationNeverRepeatsAuthentication() throws {
        let script = Script(["9000", challenge, String(authenticated.prefix(32)) + "6118", String(authenticated.dropFirst(32))])
        _ = try open(script)
        XCTAssertEqual(script.commands.last, Data(hex: "00C0000018"))
        XCTAssertEqual(script.commands.count, 4)
    }
}
