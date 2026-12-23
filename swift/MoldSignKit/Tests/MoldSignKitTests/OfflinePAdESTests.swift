#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// PAdES-T end to end without the internet: the simulated card signs with a test key and a loopback
/// responder answers RFC 3161 requests with the public MDQTSA fixture token.
final class OfflinePAdESTests: XCTestCase {
    private var card: SimulatedCardState!
    private var authority: LoopbackTimestampAuthority!
    private var tsa: LoopbackHTTPServer { authority.server }
    private var savedSink: ((MSLog.Level, String) -> Void)?

    override func setUpWithError() throws {
        savedSink = MSLog.sink
        MSLog.sink = nil
        card = SimulatedCardState(pin: "1234", tries: 3)
        let state = card!
        SigningService.shared.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        SigningService.shared.readersWithCards = { ["Simulated miniLector"] }
        authority = try LoopbackTimestampAuthority()
    }

    override func tearDown() {
        authority?.stop()
        MSLog.sink = savedSink
        SigningService.shared.transportFactory = { try CardTransports.connect(reader: $0) }
        SigningService.shared.readersWithCards = { CardTransports.readersWithCards() }
    }

    private func assertValidSignedPDF(_ signed: Data, original: Data, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(signed.prefix(original.count), original, "incremental update must keep the original bytes", file: file, line: line)
        let reports = Validator.validatePDF(signed)
        XCTAssertEqual(reports.count, 1, file: file, line: line)
        XCTAssertEqual(reports.first?.contentIntact, true, file: file, line: line)
        XCTAssertEqual(reports.first?.signatureValid, true, reports.first?.summary ?? "", file: file, line: line)
        XCTAssertEqual(reports.first?.signer, "TEST SEMNATAR", file: file, line: line)
        XCTAssertEqual(reports.first?.level, "PAdES-B-T", "the RFC 3161 token is embedded", file: file, line: line)
    }

    // MARK: - Timestamp client

    func testTimestampTokenRequestsTheSignatureDigest() throws {
        let signature = Data("signature value".utf8)
        let token = try PAdESSigner.fetchTimestampToken(data: signature)
        XCTAssertEqual(token, try Fixtures.data("tstoken.der"))
        let request = try XCTUnwrap(tsa.requests.last)
        XCTAssertEqual(LoopbackHTTPServer.body(of: request), TimestampRequest.build(messageBytes: signature.sha256()))
        XCTAssertTrue(String(decoding: request, as: UTF8.self).contains("Content-Type: application/timestamp-query\r\n"))
    }

    func testTimestampFailuresAreSigningErrors() throws {
        let unavailable = try LoopbackHTTPServer { _ in LoopbackHTTPServer.response(503, Data()) }
        defer { unavailable.stop() }
        PAdESSigner.tsaURL = unavailable.url
        XCTAssertThrowsError(try PAdESSigner.fetchTimestampToken(data: Data([1]))) { error in
            guard case CardError.signFailed(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.hasPrefix("TSA request failed (HTTP 503"), message)
        }
        let rejected = try LoopbackHTTPServer { _ in
            LoopbackHTTPServer.response(200, DER.seq(DER.seq(DER.tlv(0x02, Data([0x02])))))   // rejection, no token
        }
        defer { rejected.stop() }
        PAdESSigner.tsaURL = rejected.url
        XCTAssertThrowsError(try PAdESSigner.fetchTimestampToken(data: Data([1]))) { error in
            guard case CardError.signFailed("TSA response has no token") = error else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    // MARK: - Card and service

    func testServiceSignsAPDFWithTheCardAndTimestampInOrder() throws {
        let original = try Fixtures.data("unsigned.pdf")
        var steps: [SigningService.Step] = []
        let signed = try SigningService.shared.signPDF(
            original, pin: "1234", expectedCertificateSHA1: TestIdentity.shared.certDER.sha1().hexString) { steps.append($0) }
        assertValidSignedPDF(signed, original: original)
        XCTAssertEqual(Array(steps.drop { $0 != .readingCertificate }),
                       [.readingCertificate, .verifyingPIN, .signing, .timestamping, .done])
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(card.signedDigestInfos.count, 1)
        XCTAssertEqual(tsa.requests.count, 1)
    }

    /// An NFC batch keeps one connection for all its documents (IOS NFC batch fix): every document
    /// authenticates, verifies the PIN and signs again on the card that was never released in between.
    func testABatchSignsSeveralDocumentsOverOneConnection() throws {
        final class Held: CardTransport {
            let base: CardTransport
            var disconnects = 0
            init(_ base: CardTransport) { self.base = base }
            var readerName: String { base.readerName }
            func transmit(_ apdu: Data) throws -> Data { try base.transmit(apdu) }
            func disconnect() { disconnects += 1 }
        }
        let connection = Held(SimulatedCosmoXCard(state: card))
        let service = SigningService()
        service.transportFactory = { _ in connection }
        let original = try Fixtures.data("unsigned.pdf")
        for count in 1...3 {
            let signed = try service.signPDF(original, pin: "1234",
                                             expectedCertificateSHA1: TestIdentity.shared.certDER.sha1().hexString)
            assertValidSignedPDF(signed, original: original)
            XCTAssertEqual(card.verifyAttempts, count, "one VERIFY per document, never repeated")
            XCTAssertEqual(card.signedDigestInfos.count, count)
        }
        XCTAssertEqual(connection.disconnects, 3, "the core lets go after each document; the batch keeps the card")
    }

    /// The CLI's `sign`: the PIN is asked when it is needed, once, by a card that authenticated once.
    func testThePINIsAskedOnceAfterTheCardAnsweredAndTheCardAuthenticatesOnce() throws {
        let service = SigningService()
        let state = card!
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        let original = try Fixtures.data("unsigned.pdf")
        var asked = 0
        var steps: [SigningService.Step] = []
        let signed = try service.signPDF(original, askingPIN: {
            asked += 1
            XCTAssertEqual(state.authentications, 1, "the card has answered before a person is asked")
            XCTAssertEqual(state.verifyAttempts, 0)
            XCTAssertEqual(steps, [.connecting, .authenticating, .readingCertificate])
            return "1234"
        }, reason: .approved) { steps.append($0) }
        assertValidSignedPDF(signed, original: original)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(card.authentications, 1, "one mutual authentication for one document")
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(card.signedDigestInfos.count, 1)
        XCTAssertEqual(steps, [.connecting, .authenticating, .readingCertificate, .verifyingPIN, .signing, .timestamping, .done])
        let text = try XCTUnwrap(String(data: signed, encoding: .isoLatin1))
        XCTAssertTrue(text.contains("/Reason(Approved)"), "the reason asked for is the reason written")
    }

    func testNoPINMeansNoVerifyAndNoSignature() throws {
        struct Nothing: Error {}
        let service = SigningService()
        let state = card!
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        XCTAssertThrowsError(try service.signPDF(try Fixtures.data("unsigned.pdf"), askingPIN: { throw Nothing() })) {
            XCTAssertTrue($0 is Nothing, "\($0)")
        }
        XCTAssertEqual(card.authentications, 1)
        XCTAssertEqual(card.verifyAttempts, 0, "nothing was sent as a PIN")
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    /// A file that cannot be signed is refused before anyone is asked for a PIN.
    func testAFileThatCannotBeSignedNeverAsksForThePIN() throws {
        let service = SigningService()
        let state = card!
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        var asked = 0
        XCTAssertThrowsError(try service.signPDF(Data("not a PDF".utf8), askingPIN: { asked += 1; return "1234" }))
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(card.verifyAttempts, 0)
    }

    func testDirectCardPDFSigningUsesTheSameSequence() throws {
        let original = try Fixtures.data("unsigned.pdf")
        let cosmo = CosmoXCard(transport: SimulatedCosmoXCard(state: card))
        defer { cosmo.disconnect() }
        assertValidSignedPDF(try cosmo.signPDF(original, pin: "1234"), original: original)
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(cosmo.readerName, "Simulated miniLector")
    }

    /// The computer's side of the phone signer: the document is built here, the signature comes from elsewhere
    /// (a phone), and the timestamp is still fetched here.
    func testASignatureFromThePhoneMakesValidPAdESAndXAdESHere() throws {
        let certificate = TestIdentity.shared.certDER
        let phone: (Data) throws -> Data = { digestInfo in
            try SigningService.shared.signDigestInfo(digestInfo, pin: "1234", expectedCertificateDER: certificate)
        }
        let original = try Fixtures.data("unsigned.pdf")
        var steps: [SigningService.Step] = []
        let pdf = try SigningService().signPDF(original, certificateDER: certificate, progress: { steps.append($0) },
                                               remoteSignature: phone)
        assertValidSignedPDF(pdf, original: original)
        XCTAssertEqual(steps, [.signing, .timestamping, .done])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("phone-\(UUID()).xml")
        try Data("<document>phone</document>".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        steps = []
        let xml = try SigningService().signXAdES(files: [url], format: .t, type: .enveloping, certificateDER: certificate,
                                                 progress: { steps.append($0) }, remoteSignature: phone)
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid)
        XCTAssertEqual(steps, [.signing, .timestamping, .done])
        XCTAssertEqual(tsa.requests.count, 2)
        XCTAssertEqual(card.verifyAttempts, 2)

        // Only a complete DigestInfo is taken to the card.
        XCTAssertThrowsError(try SigningService.shared.signDigestInfo(Data([1, 2, 3]), pin: "1234",
                                                                      expectedCertificateDER: certificate)) {
            XCTAssertEqual(($0 as? PhoneSignerFailure)?.code, .invalidRequest)
        }
        XCTAssertEqual(card.verifyAttempts, 2)
    }

    func testTimestampOutageLeavesNoSignedOutput() throws {
        tsa.stop()
        XCTAssertThrowsError(try SigningService.shared.signPDF(try Fixtures.data("unsigned.pdf"), pin: "1234")) { error in
            guard case CardError.signFailed(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.hasPrefix("TSA request failed"), message)
        }
        XCTAssertEqual(card.signedDigestInfos.count, 1, "the card signed once; the missing timestamp aborts the output")
    }

    // MARK: - Bridge

    func testPortalPDFDataIsSignedAfterConsent() throws {
        let server = try makeServer()
        var requests: [BridgeRequest] = []
        server.authorize = { request in requests.append(request); return .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        let original = try Fixtures.data("unsigned.pdf")
        let body = try JSONSerialization.data(withJSONObject: ["data": original.base64EncodedString(), "contentType": "Pdf"])
        let created = try bridge(server, "POST", "/sign/data", body: body, headers: ["Origin: https://msign.gov.md"])
        XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"), created)
        let result = try bridge(server, "GET", try path(ofLocation: created), headers: ["Origin: https://msign.gov.md"])
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(result.components(separatedBy: "\r\n\r\n").last).utf8)) as? [String: String])
        assertValidSignedPDF(try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(json["base64File"]))), original: original)
        XCTAssertEqual(requests.map(\.format), ["PAdES-T"])
        XCTAssertEqual(requests.first?.documentName, "document.pdf")
    }

    func testDesktopPDFPathSigningWritesTheRequestedFile() throws {
        let server = try makeServer()
        server.authorize = { _ in .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("contract.pdf")
        let output = directory.appendingPathComponent("contract-signed.pdf")
        let original = try Fixtures.data("unsigned.pdf")
        try original.write(to: input)
        let body = Data("<signPdfModel><originalFile>\(input.path)</originalFile><signedFile>\(output.path)</signedFile></signPdfModel>".utf8)
        let created = try bridge(server, "POST", "/sign/pdf", body: body, contentType: "application/xml",
                                 headers: ["moldSign: DesktopSuiteClient"])
        let result = try bridge(server, "GET", try path(ofLocation: created), headers: ["moldSign: DesktopSuiteClient"])
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        XCTAssertTrue(result.hasSuffix(#"{"path":"\#(BridgeWireFormat.jsonEsc(output.path))"}"#), String(result.suffix(300)))
        let signed = try Data(contentsOf: output)
        assertValidSignedPDF(signed, original: original)

        // The bridge's own verification routes agree, and reject the unsigned original.
        for (file, expected) in [(output, true), (input, false)] {
            let verify = Data("<verifyPdfModel><signedFile>\(file.path)</signedFile></verifyPdfModel>".utf8)
            let started = try bridge(server, "POST", "/sign/pdf/verify", body: verify, contentType: "application/xml",
                                     headers: ["moldSign: DesktopSuiteClient"])
            let answer = try bridge(server, "GET", try path(ofLocation: started), headers: ["moldSign: DesktopSuiteClient"])
            XCTAssertTrue(answer.hasSuffix("<verifyPdfResponseModel><valid>\(expected)</valid></verifyPdfResponseModel>"), String(answer.suffix(300)))
        }
    }

    func testDetachedXAdESVerificationRouteChecksTheReferencedFile() throws {
        let server = try makeServer()
        try server.start()
        defer { server.stop() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = directory.appendingPathComponent("request.txt")
        try Data("Cerere semnata".utf8).write(to: document)
        let signature = directory.appendingPathComponent("request.xml")
        try SigningService.shared.signXAdES(files: [document], format: .bes, type: .detached, pin: "1234").write(to: signature)

        func verify() throws -> String {
            let body = Data("<verifySignedFileModel><signedFiles>\(document.path)</signedFiles><signature>\(signature.path)</signature></verifySignedFileModel>".utf8)
            let started = try bridge(server, "POST", "/sign/file/verify", body: body, contentType: "application/xml",
                                     headers: ["moldSign: DesktopSuiteClient"])
            return try bridge(server, "GET", try path(ofLocation: started), headers: ["moldSign: DesktopSuiteClient"])
        }
        XCTAssertTrue(try verify().hasSuffix("<verifySignedFileResponseModel><valid>true</valid></verifySignedFileResponseModel>"))
        try Data("Cerere modificata".utf8).write(to: document)
        XCTAssertTrue(try verify().hasSuffix("<valid>false</valid></verifySignedFileResponseModel>"))
        try FileManager.default.removeItem(at: signature)
        XCTAssertTrue(try verify().hasSuffix("<valid>false</valid></verifySignedFileResponseModel>"))
    }

    func testPreflightUnknownRoutesAndMalformedRequestLines() throws {
        let server = try makeServer()
        try server.start()
        defer { server.stop() }
        let preflight = try bridge(server, "OPTIONS", "/sign/data", headers: ["Origin: https://msign.gov.md"])
        XCTAssertTrue(preflight.hasPrefix("HTTP/1.1 200"), preflight)
        XCTAssertTrue(preflight.contains("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"))
        XCTAssertTrue(preflight.contains("Access-Control-Allow-Private-Network: true\r\n"))
        XCTAssertTrue(preflight.contains("Access-Control-Allow-Origin: https://msign.gov.md\r\n"))
        let unknown = try bridge(server, "GET", "/no/such/route", headers: ["Origin: https://msign.gov.md"])
        XCTAssertTrue(unknown.hasPrefix("HTTP/1.1 404") && unknown.hasSuffix(#"{"error":"not found"}"#), unknown)
        // "GET x /hello HTTP/1.1": the request target is not an absolute path.
        let malformed = try bridge(server, "GET x", "/hello", headers: ["Origin: https://msign.gov.md"])
        XCTAssertTrue(malformed.hasPrefix("HTTP/1.1 400"), malformed)
        let missing = try bridge(server, "POST", "/sign/pdf", body: Data("{}".utf8), headers: ["moldSign: DesktopSuiteClient"])
        XCTAssertTrue(missing.hasPrefix("HTTP/1.1 400") && missing.contains("missing originalFile"), missing)
    }

    // MARK: - Helpers

    private var bridgePort: UInt16 = 0

    private func makeServer() throws -> MoldSignServer {
        bridgePort = try LoopbackHTTPServer.freePort()
        return MoldSignServer(tlsP12: nil, httpPort: bridgePort, httpsPort: try LoopbackHTTPServer.freePort())
    }

    private func bridge(_ server: MoldSignServer, _ method: String, _ path: String, body: Data? = nil,
                        contentType: String = "application/json", headers: [String]) throws -> String {
        String(decoding: try PlainHTTP.sendReturningRaw(method: method, url: "http://127.0.0.1:\(bridgePort)\(path)",
            body: body, contentType: body == nil ? nil : contentType, extraHeaders: headers, timeout: 30), as: UTF8.self)
    }

    private func path(ofLocation response: String) throws -> String {
        let line = try XCTUnwrap(response.components(separatedBy: "\r\n").first { $0.hasPrefix("Location:") }, response)
        let url = try XCTUnwrap(URLComponents(string: line.dropFirst("Location:".count).trimmingCharacters(in: .whitespaces)))
        return url.path
    }
}

/// An RFC 3161 responder on 127.0.0.1 that answers with the public MDQTSA fixture token (`tstoken.der`), and
/// the PDF signer pointed at it until `stop()`.
///
/// A test that signs a PDF through the simulated card must hold one: without it the signer asks the public
/// timestamp server, and the test passes or fails with the network.
final class LoopbackTimestampAuthority {
    let server: LoopbackHTTPServer
    private let savedURL: String
    private var stopped = false

    init() throws {
        let token = try Fixtures.data("tstoken.der")
        server = try LoopbackHTTPServer { request in
            // TimeStampResp { PKIStatusInfo { granted }, timeStampToken }
            let response = DER.seq(DER.seq(DER.tlv(0x02, Data([0x00]))) + token)
            return String(decoding: request, as: UTF8.self).hasPrefix("POST /moldsign2/ ")
                ? LoopbackHTTPServer.response(200, response, contentType: "application/timestamp-reply")
                : LoopbackHTTPServer.response(404, Data())
        }
        savedURL = PAdESSigner.tsaURL
        PAdESSigner.tsaURL = "http://127.0.0.1:\(server.port)/moldsign2/"
    }

    /// The requests the signer sent, oldest first.
    var requests: [Data] { server.requests }

    /// Puts back the address the signer had before and closes the responder. A second call does nothing.
    func stop() {
        guard !stopped else { return }
        stopped = true
        PAdESSigner.tsaURL = savedURL
        server.stop()
    }
}
#endif
