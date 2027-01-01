import XCTest
@testable import MoldSignKit

#if canImport(Security)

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
        XCTAssertEqual(reports.first?.hasUnverifiedTimestamp, true, "the RFC 3161 token is embedded", file: file, line: line)
        XCTAssertEqual(reports.first?.level, "PAdES-B-B", file: file, line: line)
    }

    func testUnsignedTimestampCannotEstablishTheSignatureLevelOrTime() throws {
        let original = try Fixtures.data("unsigned.pdf")
        let signer = TestIdentity.shared
        let oid = DER.tlv(0x06, PAdESSigner.oidTimeStampToken)
        // The fixture is a real token for another signature. Neither it nor a malformed
        // token should affect the document signature or supply an authenticated time.
        let token = try Fixtures.data("tstoken.der")
        let unrelated = DER.seq(oid + DER.tlv(0x31, token))
        let malformed = DER.seq(oid + DER.tlv(0x31, Data()))
        for attributes in [Data(), unrelated, malformed] {
            let signed = try PAdESSigner().signPDF(original, certDER: signer.certDER, tsaUnsignedAttr: attributes) {
                signer.sign(digestInfo: $0)
            }
            let report = try XCTUnwrap(Validator.validatePDF(signed).first)
            XCTAssertTrue(report.contentIntact && report.signatureValid, report.summary)
            XCTAssertEqual(report.level, "PAdES-B-B")
            XCTAssertNil(report.timestampTime)
            XCTAssertNil(report.cmsTimestampTime)
            XCTAssertEqual(report.hasUnverifiedTimestamp, !attributes.isEmpty)
            XCTAssertEqual(report.summary.contains("timestamp unverified"), !attributes.isEmpty)
            XCTAssertFalse(report.summary.contains(", tst "))
        }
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
        var signedCertificates: [Data] = []
        server.onLocalCardSigned = { signedCertificates.append($0) }
        var requests: [BridgeRequest] = []
        server.authorize = { request in requests.append(request); return .allow(pin: "1234") }
        try startBridge(server)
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
        XCTAssertEqual(signedCertificates, [TestIdentity.shared.certDER])
    }

    func testForgetDuringImplicitCardSigningDoesNotRestoreThePINOrStamp() throws {
        let server = try makeServer()
        let state = card!
        SigningService.shared.transportFactory = { [weak server] _ in
            // The page omitted its certificate. Forget while a previously
            // approved operation is running and the signer is not yet known.
            server?.forgetCard(certificateSHA1: TestIdentity.shared.certDER.sha1().hexString)
            return SimulatedCosmoXCard(state: state)
        }
        var previews = 0, consents = 0
        server.previewPDF = { _, _ in previews += 1; return .proceed(nil) }
        server.authorize = { _ in
            consents += 1
            return consents == 1 ? .allow(pin: "1234") : .deny
        }
        server.onLocalCardSigned = { _ in XCTFail("completion must not re-register a forgotten card") }
        try startBridge(server)
        let original = try Fixtures.data("unsigned.pdf")
        let origin = ["Origin: https://msign.gov.md"]
        let body = try JSONSerialization.data(withJSONObject: ["data": original.base64EncodedString(), "contentType": "Pdf"])
        let first = try bridge(server, "POST", "/sign/data", body: body, headers: origin)
        let location = try path(ofLocation: first)
        let session = location.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0]
        let signed = try bridge(server, "GET", location + "?keep_pin_session=1", headers: origin)
        XCTAssertTrue(signed.hasPrefix("HTTP/1.1 200"))
        let second = try bridge(server, "POST", "/sign/data?use_pin_session=\(session)", body: body, headers: origin)
        let refused = try bridge(server, "GET", try path(ofLocation: second), headers: origin)
        XCTAssertTrue(refused.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(previews, 2)
        XCTAssertEqual(consents, 2)
        XCTAssertEqual(state.verifyAttempts, 1)
    }

    // MARK: - A place of its own on each page

    private static let topLeft = PDFStampRect(x: 0.05, y: 0.05, width: 0.3, height: 0.1)
    private static let bottomRight = PDFStampRect(x: 0.65, y: 0.85, width: 0.3, height: 0.1)
    /// The two places on a page of 600 × 800 points, as the file must name them.
    private static let topLeftRect = "30.00000 680.00000 210.00000 760.00000"
    private static let bottomRightRect = "390.00000 40.00000 570.00000 120.00000"

    /// `count` pages of 600 × 800 points; `mark` makes two documents of the same length different files.
    private func pagesPDF(_ count: Int, mark: String = "") -> Data {
        let kids = (0..<count).map { "\(10 + $0) 0 R" }.joined(separator: " ")
        return TestPDF.build([(1, "<< /Type /Pages /Kids [\(kids)] /Count \(count) /MediaBox [0 0 600 800] >>")]
            + (0..<count).map { (10 + $0, "<< /Type /Page /Parent 1 0 R >>") }
            + [(20, "<< /Type /Catalog /Pages 1 0 R /Mark (\(mark)) >>")], root: 20)
    }

    /// What a signed file shows on each page: the kind and the rectangle of every annotation, read back
    /// from the file itself.
    private func annotations(_ signed: Data) throws -> [[String]] {
        let document = try PDFStructure(signed)
        return try StampPDF.pages(document, catalog: document.catalog()).map { page in
            let items = try document.resolve(page.dict["/Annots"])?.arrayValue ?? []
            return try items.map { item in
                let annotation = try XCTUnwrap(try document.resolve(item)?.dictValue)
                let numbers = try XCTUnwrap(try document.resolve(annotation["/Rect"])?.arrayValue).compactMap { $0.doubleValue }
                return "\(annotation["/Subtype"]?.nameValue ?? "") \(numbers.map(StampPDF.num).joined(separator: " "))"
            }
        }
    }

    /// Pages 1 and 3 of one PDF, top left and bottom right, page 2 without a stamp: one signature over the
    /// whole file, made by the card.
    func testEachPageKeepsItsOwnPlaceInTheSignedFileUnderOneSignature() throws {
        let original = pagesPDF(3)
        let placement = PDFStampPlacement(language: .ro).selecting(pages: [0, 2], preferred: 0)
            .placing(Self.topLeft, on: 0).placing(Self.bottomRight, on: 2).bound(to: original)
        let signed = try SigningService.shared.signPDF(
            original, pin: "1234", expectedCertificateSHA1: TestIdentity.shared.certDER.sha1().hexString, appearance: placement)
        assertValidSignedPDF(signed, original: original)
        XCTAssertEqual(try annotations(signed), [["/Widget \(Self.topLeftRect)"], [],
                                                 ["/Stamp \(Self.bottomRightRect)", "/Link \(Self.bottomRightRect)"]])
        let update = TestPDF.update(signed, after: original)
        XCTAssertEqual(update.components(separatedBy: "/ByteRange").count - 1, 1, "one signature")
        XCTAssertEqual(update.components(separatedBy: "/FT /Sig").count - 1, 1, "one signature field")
        XCTAssertFalse(update.contains("\n11 0 obj"), "page 2 is not written again")
        XCTAssertTrue(update.contains("/Dest [10 0 R /FitR \(Self.topLeftRect)]"), "the copy leads to the signature's page")
        XCTAssertEqual(card.signedDigestInfos.count, 1)
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(tsa.requests.count, 1)

        // The same pages at one place, as before: both stamps where the shared place is.
        let together = try SigningService.shared.signPDF(
            original, pin: "1234", expectedCertificateSHA1: TestIdentity.shared.certDER.sha1().hexString,
            appearance: placement.sharingPlace(of: 2))
        XCTAssertEqual(try annotations(together), [["/Widget \(Self.bottomRightRect)"], [],
                                                   ["/Stamp \(Self.bottomRightRect)", "/Link \(Self.bottomRightRect)"]])
        // The document it was made on, and no other.
        XCTAssertThrowsError(try SigningService.shared.signPDF(
            pagesPDF(3, mark: "changed"), pin: "1234", expectedCertificateSHA1: TestIdentity.shared.certDER.sha1().hexString, appearance: placement))
    }

    /// A website batch: the editor is asked once and its places are used for every document that has the
    /// pages, with one consent. A document without one of the pages opens the editor again.
    func testAWebsiteBatchKeepsEachPagesPlaceAndAsksAgainForAShorterDocument() throws {
        let server = try makeServer()
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        let both = PDFStampPlacement(language: .ro).selecting(pages: [0, 2], preferred: 0)
            .placing(Self.topLeft, on: 0).placing(Self.bottomRight, on: 2)
        // What the person does in the editor: two places on a document with three pages; on a shorter one,
        // page 1 where it was and page 2 at the bottom right.
        let shorter = PDFStampPlacement(language: .ro).selecting(pages: [0, 1], preferred: 0)
            .placing(Self.topLeft, on: 0).placing(Self.bottomRight, on: 1)
        var shown: [Int] = []
        server.previewPDF = { _, data in
            let count = StampPDF.pageCount(data) ?? 0
            shown.append(count)
            return .proceed(count >= 3 ? both : shorter)
        }
        try startBridge(server)
        let origin = ["Origin: https://msign.gov.md"]
        var session: String?
        func sign(_ pdf: Data) throws -> Data {
            let body = try JSONSerialization.data(withJSONObject: ["data": pdf.base64EncodedString(), "contentType": "Pdf"])
            let created = try bridge(server, "POST", "/sign/data" + (session.map { "?use_pin_session=\($0)" } ?? ""), body: body, headers: origin)
            XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"), created)
            let location = try path(ofLocation: created)
            if session == nil { session = location.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0] }
            let result = try bridge(server, "GET", location + "?keep_pin_session=1", headers: origin)
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(result.components(separatedBy: "\r\n\r\n").last).utf8)) as? [String: String])
            let signed = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(json["base64File"])))
            assertValidSignedPDF(signed, original: pdf)
            return signed
        }
        let twoPlaces = [["/Widget \(Self.topLeftRect)"], [], ["/Stamp \(Self.bottomRightRect)", "/Link \(Self.bottomRightRect)"]]
        XCTAssertEqual(try annotations(try sign(pagesPDF(3, mark: "first"))), twoPlaces)
        XCTAssertEqual(shown, [3])
        // Another document with the pages: the same places, no editor.
        XCTAssertEqual(try annotations(try sign(pagesPDF(4, mark: "second"))), twoPlaces + [[]])
        XCTAssertEqual(shown, [3])
        // A document without page 3: the editor opens again, and its answer is what this document gets.
        XCTAssertEqual(try annotations(try sign(pagesPDF(2, mark: "third"))),
                       [["/Widget \(Self.topLeftRect)"], ["/Stamp \(Self.bottomRightRect)", "/Link \(Self.bottomRightRect)"]])
        XCTAssertEqual(shown, [3, 2])
        // That answer is the batch's now, and fits the next document.
        XCTAssertEqual(try annotations(try sign(pagesPDF(3, mark: "fourth"))),
                       [["/Widget \(Self.topLeftRect)"], ["/Stamp \(Self.bottomRightRect)", "/Link \(Self.bottomRightRect)"], []])
        XCTAssertEqual(shown, [3, 2])
        XCTAssertEqual(consents, 1, "one consent and one PIN for the batch")
        XCTAssertEqual(card.signedDigestInfos.count, 4, "one signature for each document")

        // Cancelling the editor cancels the request: nothing is signed without the stamp instead.
        server.previewPDF = { _, _ in .cancel }
        let body = try JSONSerialization.data(withJSONObject: ["data": pagesPDF(1, mark: "fifth").base64EncodedString(), "contentType": "Pdf"])
        let refused = try bridge(server, "POST", "/sign/data?use_pin_session=\(try XCTUnwrap(session))", body: body, headers: origin)
        if refused.hasPrefix("HTTP/1.1 201") {
            let answer = try bridge(server, "GET", try path(ofLocation: refused), headers: origin)
            XCTAssertFalse(answer.hasPrefix("HTTP/1.1 200"), answer)
        }
        XCTAssertEqual(card.signedDigestInfos.count, 4)
    }

    /// All pages of a five-page PDF, page 1 top left and page 5 bottom right; page 5 was worked on last, so it
    /// carries the signature. The site then sends two pages and six pages. A stamp on all pages fits any
    /// document: the editor is not opened again, the short document shows what its pages have, and the long
    /// one after it has both places again, because what the person chose is kept as it was.
    func testAWebsiteBatchOnAllPagesFitsEveryDocumentAndAsksOnce() throws {
        let server = try makeServer()
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        var everyPage = PDFStampPlacement(page: 4, allPages: true, language: .ro)
        everyPage.place = PDFStampRect(x: 0.35, y: 0.45, width: 0.3, height: 0.1)
        everyPage = everyPage.placing(Self.topLeft, on: 0).placing(Self.bottomRight, on: 4)
        let chosen = everyPage
        var shown: [Int] = []
        server.previewPDF = { _, data in
            shown.append(StampPDF.pageCount(data) ?? 0)
            // The first answer is the person's. An editor opened again would answer with a plain stamp.
            return .proceed(shown.count == 1 ? chosen.bound(to: data) : PDFStampPlacement(allPages: true))
        }
        try startBridge(server)
        let origin = ["Origin: https://msign.gov.md"]
        var session: String?
        func sign(_ pdf: Data) throws -> Data {
            let body = try JSONSerialization.data(withJSONObject: ["data": pdf.base64EncodedString(), "contentType": "Pdf"])
            let created = try bridge(server, "POST", "/sign/data" + (session.map { "?use_pin_session=\($0)" } ?? ""), body: body, headers: origin)
            XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"), created)
            let location = try path(ofLocation: created)
            if session == nil { session = location.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0] }
            let result = try bridge(server, "GET", location + "?keep_pin_session=1", headers: origin)
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(result.components(separatedBy: "\r\n\r\n").last).utf8)) as? [String: String])
            let signed = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(json["base64File"])))
            assertValidSignedPDF(signed, original: pdf)
            return signed
        }
        let middleRect = "210.00000 360.00000 390.00000 440.00000"
        let first = ["/Stamp \(Self.topLeftRect)", "/Link \(Self.topLeftRect)"]
        let middle = ["/Stamp \(middleRect)", "/Link \(middleRect)"]
        XCTAssertEqual(try annotations(try sign(pagesPDF(5, mark: "five"))),
                       [first, middle, middle, middle, ["/Widget \(Self.bottomRightRect)"]])
        // Two pages: page 1 where it was put, the signature on the last page at the shared place.
        XCTAssertEqual(try annotations(try sign(pagesPDF(2, mark: "two"))), [first, ["/Widget \(middleRect)"]])
        // Six pages: page 5 has its place and the signature again, and page 6 stands at the shared place.
        XCTAssertEqual(try annotations(try sign(pagesPDF(6, mark: "six"))),
                       [first, middle, middle, middle, ["/Widget \(Self.bottomRightRect)"], middle])
        XCTAssertEqual(shown, [5], "the editor was opened for the first document only")
        XCTAssertEqual(consents, 1, "one consent and one PIN for the batch")
        XCTAssertEqual(card.signedDigestInfos.count, 3, "one signature for each document")
    }

    /// What is reused for another document of a batch, and when the person is asked again.
    func testAKeptStampIsFittedToAllPagesAndAsksAgainForAMissingChosenPage() throws {
        let everyPage = PDFStampPlacement(page: 4, allPages: true)
            .placing(Self.topLeft, on: 0).placing(Self.bottomRight, on: 4).bound(to: pagesPDF(5))
        let short = try XCTUnwrap(StampPDF.reusable(everyPage, for: pagesPDF(2)))
        XCTAssertEqual(short.stampedPages(pageCount: 2), [1, 0], "the signature goes to the last page")
        XCTAssertEqual(short.pagePlaces, [0: Self.topLeft])
        XCTAssertTrue(StampPDF.canApply(short, to: pagesPDF(2)))
        let long = try XCTUnwrap(StampPDF.reusable(everyPage, for: pagesPDF(6)))
        XCTAssertEqual(long.page, 4, "the page the person worked on, when the document has it")
        XCTAssertEqual(long.pagePlaces, [0: Self.topLeft, 4: Self.bottomRight])
        XCTAssertEqual(everyPage.page, 4)
        XCTAssertEqual(everyPage.pagePlaces.count, 2, "what was kept is not changed")

        // Chosen pages: a document without one of them asks again; one that has them takes the stamp as it is.
        let chosen = PDFStampPlacement().selecting(pages: [0, 2], preferred: 2).placing(Self.topLeft, on: 0)
        XCTAssertNil(StampPDF.reusable(chosen, for: pagesPDF(2)))
        XCTAssertEqual(StampPDF.reusable(chosen, for: pagesPDF(3)), chosen)
        // One page that the document lacks, a file that is not a PDF, a page before the first: asked again.
        XCTAssertNil(StampPDF.reusable(PDFStampPlacement(page: 3), for: pagesPDF(2)))
        XCTAssertNil(StampPDF.reusable(everyPage, for: Data("not a PDF".utf8)))
        XCTAssertNil(StampPDF.reusable(PDFStampPlacement(page: -1, allPages: true), for: pagesPDF(2)))
    }

    func testDesktopPDFPathSigningWritesTheRequestedFile() throws {
        let server = try makeServer(legacy: true)
        var signedCertificates: [Data] = []
        server.onLocalCardSigned = { signedCertificates.append($0) }
        server.authorize = { _ in .allow(pin: "1234") }
        try startBridge(server)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("contract.pdf")
        let output = directory.appendingPathComponent("contract-signed.pdf")
        let original = try Fixtures.data("unsigned.pdf")
        try original.write(to: input)
        let body = Data("<signPdfModel><originalFile>\(input.path)</originalFile><signedFile>\(output.path)</signedFile></signPdfModel>".utf8)
        let created = try bridge(server, "POST", "/sign/pdf", body: body, contentType: "application/xml",
                                 headers: [])
        let result = try bridge(server, "GET", try path(ofLocation: created), headers: [])
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        XCTAssertTrue(result.hasSuffix(#"{"path":"\#(BridgeWireFormat.jsonEsc(output.path))"}"#), String(result.suffix(300)))
        let signed = try Data(contentsOf: output)
        assertValidSignedPDF(signed, original: original)
        XCTAssertEqual(signedCertificates, [TestIdentity.shared.certDER])

        // Native verification is not in the legacy client's opt-in scope.
        for route in ["/verify/pdf", "/sign/pdf/verify", "/sign/file/verify"] {
            let denied = try bridge(server, "POST", route, body: body, contentType: "application/xml",
                                    headers: ["moldSign: DesktopSuiteClient"])
            XCTAssertTrue(denied.hasPrefix("HTTP/1.1 403"), denied)
        }
        // Even after approval, check the destination before spending a card operation.
        for target in [output.path, directory.appendingPathComponent("missing/signed.pdf").path] {
            let badPath = try JSONSerialization.data(withJSONObject: ["originalFile": input.path, "signedFile": target])
            let failed = try bridge(server, "POST", "/sign/pdf", body: badPath, headers: [])
            let answer = try bridge(server, "GET", try path(ofLocation: failed), headers: [])
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 400"), answer)
        }
        XCTAssertEqual(try Data(contentsOf: output), signed)
        XCTAssertEqual(card.signedDigestInfos.count, 1)
        XCTAssertEqual(signedCertificates, [TestIdentity.shared.certDER])
    }

    func testNativePhoneApprovalPrecedesFileAccessAndShowsEveryDocument() throws {
        let server = try makeServer(legacy: true)
        let identity = TestIdentity.shared
        let cert = SigningService.CertificateSummary(der: identity.certDER)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pdf = directory.appendingPathComponent("contract.pdf")
        let second = directory.appendingPathComponent("other.txt")
        let xml = directory.appendingPathComponent("result.xml")
        let outPDF = directory.appendingPathComponent("signed.pdf")
        var approved = false
        var decisions = 0
        var phone: [PhoneSignerSignRequest] = []
        server.remoteCard = {
            MoldSignServer.RemoteCard(certificate: cert) { digestInfo, request, batch in
                XCTAssertTrue(approved)
                phone.append(MoldSignServer.RemoteCard.approval(for: request, batch: batch, certificate: cert.der, digestInfo: digestInfo))
                return identity.sign(digestInfo: digestInfo)
            }
        }
        server.authorize = { request in
            decisions += 1
            XCTAssertTrue(request.remoteCard)
            XCTAssertFalse(request.pinIncluded)
            XCTAssertNil(request.contentBytes)
            XCTAssertEqual(request.certificateSHA1, cert.sha1Hex)
            XCTAssertEqual(request.inputPaths, request.operation == .signPDF ? [pdf.path] : [pdf.path, second.path])
            XCTAssertEqual(request.outputPath, request.operation == .signPDF ? outPDF.path : xml.path)
            return approved ? .allow(pin: nil, certificateSHA1: cert.sha1Hex) : .deny
        }
        try startBridge(server)
        func submit(_ isPDF: Bool) throws -> String {
            let model: [String: Any] = isPDF
                ? ["originalFile": pdf.path, "signedFile": outPDF.path, "pin": "ignored"]
                : ["filesToSign": [pdf.path, second.path], "destinationFile": xml.path, "signFormat": "XAdES-BES"]
            let created = try bridge(server, "POST", isPDF ? "/sign/pdf" : "/sign/file",
                                     body: JSONSerialization.data(withJSONObject: model), headers: [])
            return try bridge(server, "GET", try path(ofLocation: created), headers: [])
        }
        // Files do not exist. The denial is identical for both routes and never consults the phone.
        for isPDF in [true, false] {
            let answer = try submit(isPDF)
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 400") && answer.contains("user denied"), answer)
        }
        XCTAssertEqual(decisions, 2)
        XCTAssertTrue(phone.isEmpty)
        let original = try Fixtures.data("unsigned.pdf")
        try original.write(to: pdf)
        try Data("Other document".utf8).write(to: second)
        approved = true
        for isPDF in [true, false] { XCTAssertTrue(try submit(isPDF).hasPrefix("HTTP/1.1 200")) }
        XCTAssertEqual(decisions, 4)
        XCTAssertEqual(phone.map(\.documents), [["contract.pdf"], ["contract.pdf", "other.txt"]])
        XCTAssertEqual(phone.map(\.origin), ["Local app → " + outPDF.path, "Local app → " + xml.path])
        XCTAssertNotEqual(phone.first?.batch, phone.last?.batch)
        assertValidSignedPDF(try Data(contentsOf: outPDF), original: original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: xml.path))
        XCTAssertEqual(card.verifyAttempts, 0)
    }

    func testPreflightUnknownRoutesAndMalformedRequestLines() throws {
        let server = try makeServer()
        try startBridge(server)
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
        XCTAssertTrue(missing.hasPrefix("HTTP/1.1 403"), missing)
    }

    // MARK: - Helpers

    private var bridgePort: UInt16 = 0

    private func makeServer(legacy: Bool = false) throws -> MoldSignServer {
        bridgePort = try LoopbackHTTPServer.freePort()
        return MoldSignServer(tlsP12: nil, httpPort: bridgePort, httpsPort: try LoopbackHTTPServer.freePort(), allowsLegacyDesktopClient: legacy)
    }

    // NWListener.start queues the bind. A signing POST must never be the readiness probe or be retried.
    private func startBridge(_ server: MoldSignServer) throws {
        try server.start()
        addTeardownBlock { server.stop() }
        let deadline = DispatchTime.now() + .seconds(3)
        while true {
            do {
                let hello = try bridge(server, "GET", "/hello", headers: ["Origin: https://msign.gov.md"], timeout: 0.5)
                guard hello.hasPrefix("HTTP/1.1 200 "), hello.hasSuffix("Hello world") else { throw POSIXError(.EPROTO) }
                return
            } catch TrustServices.NetworkError.transport where DispatchTime.now() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    private func bridge(_ server: MoldSignServer, _ method: String, _ path: String, body: Data? = nil,
                        contentType: String = "application/json", headers: [String], timeout: TimeInterval = 30) throws -> String {
        String(decoding: try PlainHTTP.sendReturningRaw(method: method, url: "http://127.0.0.1:\(bridgePort)\(path)",
            body: body, contentType: body == nil ? nil : contentType, extraHeaders: headers, timeout: timeout), as: UTF8.self)
    }

    private func path(ofLocation response: String) throws -> String {
        let line = try XCTUnwrap(response.components(separatedBy: "\r\n").first { $0.hasPrefix("Location:") }, response)
        let url = try XCTUnwrap(URLComponents(string: line.dropFirst("Location:".count).trimmingCharacters(in: .whitespaces)))
        return url.path
    }
}

#endif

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
