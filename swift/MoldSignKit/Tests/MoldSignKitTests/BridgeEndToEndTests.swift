#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Card-free end-to-end tests: the simulated CosmoX card runs the real protocol and signs with a test key,
/// so the Validator checks genuine signatures (MAC-19 batches, R-11 SHA-1, wrong-PIN handling).
final class BridgeEndToEndTests: XCTestCase {
    private var card: SimulatedCardState!

    private var savedSink: ((MSLog.Level, String) -> Void)?

    override func setUp() {
        savedSink = MSLog.sink
        MSLog.sink = nil   // simulated SM traces are noise here
        card = SimulatedCardState(pin: "1234", tries: 3)
        let state = card!
        SigningService.shared.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        SigningService.shared.readersWithCards = { ["Simulated miniLector"] }   // never the host's real readers
    }

    override func tearDown() {
        MSLog.sink = savedSink
        SigningService.shared.transportFactory = { try CardTransports.connect(reader: $0) }
        SigningService.shared.readersWithCards = { CardTransports.readersWithCards() }
    }

    // MARK: - SigningService

    func testSigningServicePDFRejectsDifferentSHA256BeforePIN() throws {
        let otherIdentity = try TestIdentity(commonName: "OTHER TEST SIGNER")
        XCTAssertThrowsError(try SigningService.shared.signPDF(
            Fixtures.data("unsigned.pdf"), pin: "9999",
            expectedCertificateSHA256: otherIdentity.certDER.sha256().hexString
        )) {
            guard case CardError.cardChanged = $0 else {
                return XCTFail("expected cardChanged, got \($0)")
            }
        }
        XCTAssertEqual(card.verifyAttempts, 0, "a mismatched identity must never receive the PIN")
        XCTAssertEqual(card.triesLeft, 3, "certificate rejection must not consume a PIN retry")
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testSigningServicePDFAcceptsMatchingSHA256BeforePIN() throws {
        // An intentionally wrong simulated PIN stops before the live timestamp request while
        // proving that the matching certificate passes the guard and reaches VERIFY exactly once.
        XCTAssertThrowsError(try SigningService.shared.signPDF(
            Fixtures.data("unsigned.pdf"), pin: "9999",
            expectedCertificateSHA256: TestIdentity.shared.certDER.sha256().hexString.uppercased()
        )) {
            guard case CardError.wrongPIN(remaining: 2) = $0 else {
                return XCTFail("expected wrongPIN after accepting the certificate, got \($0)")
            }
        }
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(card.triesLeft, 2)
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testSigningServiceHonoursLegacySHA1AndReportsUnconfirmedTrust() throws {
        let doc = FileManager.default.temporaryDirectory.appendingPathComponent("msa-e2e-\(UUID().uuidString).xml")
        try Data("<doc>de semnat</doc>".utf8).write(to: doc)
        defer { try? FileManager.default.removeItem(at: doc) }
        for digest in [XAdESSigner.DigestAlgorithm.sha256, .sha1] {
            let xml = try SigningService.shared.signXAdES(files: [doc], format: .bes, type: .enveloping, digest: digest, pin: "1234")
            let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
            XCTAssertEqual(String(decoding: xml, as: UTF8.self).contains("xmldsig#rsa-sha1"), digest == .sha1)
            XCTAssertEqual(report.usesLegacySHA1, digest == .sha1)
            if digest == .sha1 {
                XCTAssertFalse(report.trustConfirmed)
                XCTAssertTrue(report.summary.contains("Legacy SHA-1"))
            }
            XCTAssertTrue(report.signatureValid, report.summary)
            XCTAssertTrue(report.contentIntact, report.summary)

            // tampering with the embedded content must be caught (FileObject reference)
            let original = Data("<doc>de semnat</doc>".utf8).base64EncodedString()
            let forged = Data("<doc>alt text</doc>".utf8).base64EncodedString()
            let tampered = Data(String(decoding: xml, as: UTF8.self).replacingOccurrences(of: original, with: forged).utf8)
            XCTAssertFalse(try XCTUnwrap(Validator.validateXAdES(tampered, referencedFiles: [:]).first).contentIntact)

            // SignedInfo still verifies, but removing the properties it references must invalidate integrity.
            let missingProperties = Data(String(decoding: xml, as: UTF8.self)
                .replacingOccurrences(of: "<xades:SignedProperties", with: "<xades:RemovedProperties")
                .replacingOccurrences(of: "</xades:SignedProperties>", with: "</xades:RemovedProperties>").utf8)
            let missingReport = try XCTUnwrap(Validator.validateXAdES(missingProperties, referencedFiles: [:]).first)
            XCTAssertTrue(missingReport.signatureValid)
            XCTAssertFalse(missingReport.contentIntact)
        }
        XCTAssertEqual(card.verifyAttempts, 2)
    }

    func testDetachedMissingOriginalIsIncompleteAndSelectedBytesResolveIt() throws {
        let doc = FileManager.default.temporaryDirectory.appendingPathComponent("detached-\(UUID().uuidString).txt")
        let content = Data("original content".utf8)
        try content.write(to: doc)
        defer { try? FileManager.default.removeItem(at: doc) }
        let xml = try SigningService.shared.signXAdES(files: [doc], format: .bes, pin: "1234")
        // Optional synthetic fixture handoff for native picker tests. Never exports a real card.
        if let directory = ProcessInfo.processInfo.environment["MSIGN_TEST_EXPORT_DIRECTORY"] {
            let output = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try xml.write(to: output.appendingPathComponent("detached-signature.xml"))
            try content.write(to: output.appendingPathComponent(doc.lastPathComponent))
        }
        let missing = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertTrue(missing.signatureValid)
        XCTAssertFalse(missing.contentIntact)
        XCTAssertEqual(missing.missingDetachedReferences, [doc.lastPathComponent])
        XCTAssertTrue(missing.summary.contains("INCOMPLETE"))
        XCTAssertFalse(missing.summary.contains("modified"))
        let resolved = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [doc.lastPathComponent: content]).first)
        XCTAssertTrue(resolved.signatureValid)
        XCTAssertTrue(resolved.contentIntact)
        XCTAssertTrue(resolved.missingDetachedReferences.isEmpty)
        let wrong = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [doc.lastPathComponent: Data("changed".utf8)]).first)
        XCTAssertFalse(wrong.contentIntact)
        XCTAssertTrue(wrong.missingDetachedReferences.isEmpty)
        XCTAssertTrue(wrong.summary.contains("modified"))
    }

    // MARK: - Bridge

    func testPortalBatchNeedsOneConsentAndHonoursSHA1() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28494, httpsPort: 28495)
        var signedCertificates: [Data] = []
        server.onLocalCardSigned = { signedCertificates.append($0) }
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }

        // document 1 of 2: the portal's first poll keeps the PIN session
        let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","algorithm":"SHA-1"}"#.utf8)
        let first = try post("/sign/data", body, port: 28494)
        let firstLocation = try location(first)
        let firstSession = firstLocation.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0]
        // A leaked session identifier is not authority for a different allowed origin.
        let foreignPoll = try get(firstLocation, port: 28494, origin: "https://mpass.gov.md")
        XCTAssertTrue(foreignPoll.hasPrefix("HTTP/1.1 404"), foreignPoll)
        let result1 = try get(firstLocation + "?keep_pin_session=1", port: 28494)
        XCTAssertTrue(result1.hasPrefix("HTTP/1.1 200"), result1)
        let xml1 = try signedXML(result1)
        let report = try XCTUnwrap(Validator.validateXAdES(xml1, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        XCTAssertTrue(report.usesLegacySHA1)
        XCTAssertFalse(report.trustConfirmed)
        XCTAssertTrue(String(decoding: xml1, as: UTF8.self).contains("xmldsig#rsa-sha1"), "R-11: SHA-1 as requested")
        XCTAssertEqual(card.signedDigestInfos.last?.prefix(15), Data(hex: "3021300906052B0E03021A05000414"))

        // document 2: use_pin_session → no second consent / PIN prompt
        let second = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28494)
        let result2 = try get(try location(second), port: 28494)
        XCTAssertTrue(result2.hasPrefix("HTTP/1.1 200"), result2)
        XCTAssertEqual(consents, 1, "one consent for the whole batch")
        XCTAssertEqual(card.verifyAttempts, 2, "the card still verifies the (reused) PIN per document")
        XCTAssertEqual(signedCertificates, [TestIdentity.shared.certDER, TestIdentity.shared.certDER],
                       "the caller did not supply a certificate, including on PIN reuse")

        // A normal long-poll ends the new PIN session, including when it started before signing finished.
        let secondLocation = try location(second)
        let secondSession = secondLocation.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0]
        let afterEnd = try post("/sign/data?use_pin_session=\(secondSession)", body, port: 28494)
        _ = try get(try location(afterEnd), port: 28494)
        XCTAssertEqual(consents, 2, "a completed non-retained session needs fresh consent")

        // another origin can't ride on the batch's PIN session
        let foreign = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28494, origin: "https://mpass.gov.md")
        _ = try get(try location(foreign), port: 28494, origin: "https://mpass.gov.md")
        XCTAssertEqual(consents, 3)
    }

    private func submitBatchDocument(port: Int, reusing session: String? = nil,
                                     pin: String? = nil) throws -> (location: String, id: String) {
        var fields = ["data": "PGRvYy8+", "contentType": "Xml", "signFormat": "XAdES-BES"]
        fields["pin"] = pin
        let body = try JSONSerialization.data(withJSONObject: fields)
        let query = session.map { "?use_pin_session=\($0)" } ?? ""
        let target = try location(post("/sign/data" + query, body, port: port))
        let id = try XCTUnwrap(URL(string: target)?.deletingLastPathComponent().lastPathComponent)
        return (target, id)
    }

    func testKeptPortalBatchSupportsMoreThanTenDocumentsAndRetainedChildIDs() throws {
        let port = 28776
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28777)
        var consents = 0
        server.authorize = { request in
            XCTAssertNil(request.batchSession)
            consents += 1
            return consents == 1 ? .allow(pin: "1234") : .deny
        }
        var reused: [String] = []
        server.onSignResult = { request, error in
            if error == nil, let batch = request.batchSession { reused.append(batch) }
        }
        try server.start()
        defer { server.stop() }

        let first = try submitBatchDocument(port: port)
        // Work runs serially. The first signature has finished by the second authorization.
        let early = try submitBatchDocument(port: port, reusing: first.id)
        XCTAssertTrue(try get(early.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertTrue(try get(first.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let child = try submitBatchDocument(port: port, reusing: first.id)
        let earlyChild = try submitBatchDocument(port: port, reusing: child.id)
        XCTAssertTrue(try get(earlyChild.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertTrue(try get(child.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let chained = try submitBatchDocument(port: port, reusing: child.id)
        XCTAssertTrue(try get(chained.location, port: port).hasPrefix("HTTP/1.1 200"))
        for _ in 4...12 {
            let next = try submitBatchDocument(port: port, reusing: first.id)
            XCTAssertTrue(try get(next.location, port: port).hasPrefix("HTTP/1.1 200"))
        }
        XCTAssertEqual(consents, 3, "only the original approval and the two premature requests prompt")
        XCTAssertEqual(reused, Array(repeating: first.id, count: 11))
        XCTAssertEqual(card.verifyAttempts, 12)
    }

    func testPortalBatchExpiresFiveMinutesAfterApprovalEvenWhenUsedJustBeforeExpiry() throws {
        let port = 28778
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28779)
        var now = ContinuousClock.now
        server.batchNow = { now }
        var consents = 0
        server.authorize = { _ in
            consents += 1
            return consents == 1 ? .allow(pin: "1234") : .deny
        }
        // Advance the test clock on the serial card worker before each poll can return.
        var signed = 0
        server.onLocalCardSigned = { _ in
            signed += 1
            now += .seconds(signed == 1 ? 299 : 1)
        }
        try server.start()
        defer { server.stop() }

        let first = try submitBatchDocument(port: port)
        XCTAssertTrue(try get(first.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let last = try submitBatchDocument(port: port, reusing: first.id)
        XCTAssertTrue(try get(last.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        for id in [last.id, first.id] {
            let expired = try submitBatchDocument(port: port, reusing: id)
            XCTAssertTrue(try get(expired.location, port: port).hasPrefix("HTTP/1.1 400"))
        }
        XCTAssertEqual(consents, 3)
        XCTAssertEqual(card.verifyAttempts, 2)
    }

    func testRetainedPhonePortalIDsUseOriginalBatchAndCannotExtendItsDeadline() throws {
        let port = 28784
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28785)
        let phone = try RemotePhone()
        server.remoteCard = phone.card
        var now = ContinuousClock.now
        server.batchNow = { now }
        server.onSignResult = { _, _ in
            if phone.asked.count == 1 { now += .seconds(299) }
            if phone.asked.count == 3 { now += .seconds(1) }
        }
        try server.start()
        defer { server.stop() }

        func sign(reusing prior: String? = nil) throws -> String {
            let item = try submitBatchDocument(port: port, reusing: prior)
            XCTAssertTrue(try get(item.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
            return item.id
        }
        let first = try sign()
        let child = try sign(reusing: first)
        let chained = try sign(reusing: child)
        let expired = try sign(reusing: chained)
        XCTAssertEqual(phone.asked.map { $0.batch }, [first, first, first, expired])
        XCTAssertEqual(card.verifyAttempts, 0)
    }

    func testVendorHTTPPortalCanUsePagePINAndRetainItsBatchWithoutConfiguration() throws {
        let origin = "http://siaas.gov.md"
        let port = 28786
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28787,
                                    allowsFileSystemRoutes: false)
        var decisions = 0
        server.authorize = { request in
            XCTAssertFalse(request.requiresNativePIN)
            XCTAssertTrue(request.pinIncluded)
            XCTAssertEqual(request.origin, origin)
            decisions += 1
            // The page PIN takes priority over a configured fallback.
            return .browserCLI(for: request, configuredPIN: "9999", silent: true) {
                XCTFail("The CLI must not prompt")
                return nil
            }
        }
        try server.start()
        defer { server.stop() }
        var fields = ["data": "PGRvYy8+", "contentType": "Xml", "pin": "1234", "signFormat": "XAdES-BES"]
        let data = try JSONSerialization.data(withJSONObject: fields)
        let first = try location(post("/sign/data", data, port: port, origin: origin))
        XCTAssertTrue(try get(first + "?keep_pin_session=1", port: port, origin: origin).hasPrefix("HTTP/1.1 200"))
        let id = try XCTUnwrap(URLComponents(string: first)?.path.split(separator: "/").dropLast().last)
        fields["pin"] = nil
        let second = try JSONSerialization.data(withJSONObject: fields)
        let next = try location(post("/sign/data?use_pin_session=\(id)", second, port: port, origin: origin))
        XCTAssertTrue(try get(next, port: port, origin: origin).hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(decisions, 1)
        XCTAssertEqual(card.verifyAttempts, 2)
    }

    func testBrowserCLIUsesConfiguredPINAndDeniesMissingSilentCredential() throws {
        let port = 28788
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28789,
                                    allowsFileSystemRoutes: false)
        var calls = 0
        server.authorize = { request in
            calls += 1
            return .browserCLI(for: request, configuredPIN: calls == 1 ? "1234" : nil, silent: true) {
                XCTFail("Silent mode must not prompt")
                return nil
            }
        }
        try server.start()
        defer { server.stop() }
        let first = try submitBatchDocument(port: port)
        XCTAssertTrue(try get(first.location, port: port).hasPrefix("HTTP/1.1 200"))
        let next = try submitBatchDocument(port: port)
        XCTAssertTrue(try get(next.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(card.verifyAttempts, 1)
    }

    func testBatchCannotExtendWebsiteTrustOrUseExpiredApproval() throws {
        let port = 28790
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28791)
        var now = ContinuousClock.now
        let limit = now + .seconds(30)
        var calls = 0
        server.batchNow = { now }
        server.authorize = { _ in
            calls += 1
            return .allow(pin: "1234", trustDeadline: limit)
        }
        server.onLocalCardSigned = { _ in now = limit }
        try server.start()
        defer { server.stop() }
        let first = try submitBatchDocument(port: port)
        XCTAssertTrue(try get(first.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let next = try submitBatchDocument(port: port, reusing: first.id)
        XCTAssertTrue(try get(next.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(card.verifyAttempts, 1)
    }

    func testFreshHostPINIgnoresWebsitePINAndRequiresEachApproval() throws {
        let port = 28780
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28781)
        server.requiresFreshHostPIN = true
        var consents = 0
        server.authorize = { request in
            XCTAssertTrue(request.requiresNativePIN)
            XCTAssertTrue(request.pinIncluded)
            consents += 1
            return .allow(pin: consents == 1 ? "1234" : nil)
        }
        try server.start()
        defer { server.stop() }

        let first = try submitBatchDocument(port: port, pin: "9999")
        XCTAssertTrue(try get(first.location + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let second = try submitBatchDocument(port: port, reusing: first.id, pin: "1234")
        XCTAssertTrue(try get(second.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(consents, 2)
        XCTAssertEqual(card.verifyAttempts, 1)
    }

    func testWebsitePINWithoutHostAuthorizerCannotSign() throws {
        let port = 28782
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28783)
        try server.start()
        defer { server.stop() }
        let request = try submitBatchDocument(port: port, pin: "1234")
        XCTAssertTrue(try get(request.location, port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(card.verifyAttempts, 0)
    }

    func testForgetCardEndsOnlyItsPINBatchAndPreservesUncollectedResults() throws {
        let port = 28772
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28773)
        let first = TestIdentity.shared, second = try TestIdentity(commonName: "SECOND SIGNER")
        let firstState = card!, secondState = SimulatedCardState()
        SigningService.shared.readersWithCards = { ["First", "Second"] }
        SigningService.shared.transportFactory = { reader in
            reader == "Second" ? SimulatedCosmoXCard(state: secondState, identity: second)
                               : SimulatedCosmoXCard(state: firstState, identity: first)
        }
        var consents = 0
        server.authorize = { _ in
            consents += 1
            return consents <= 2 ? .allow(pin: "1234") : .deny
        }
        let firstSigned = expectation(description: "first card signed before its result was collected")
        server.onLocalCardSigned = { if $0 == first.certDER { firstSigned.fulfill() } }
        try server.start()
        defer { server.stop() }

        func start(_ identity: TestIdentity, reusing prior: String? = nil) throws -> String {
            let body = try JSONSerialization.data(withJSONObject: [
                "data": "PGRvYy8+", "contentType": "Xml", "signFormat": "XAdES-BES",
                "certificate": ["certificateBase64": identity.certDER.base64EncodedString()]
            ])
            let session = prior.map { $0.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0] }
            return try location(post("/sign/data" + (session.map { "?use_pin_session=\($0)" } ?? ""), body, port: port))
        }
        let other = try start(second)
        XCTAssertTrue(try get(other + "?keep_pin_session=1", port: port).hasPrefix("HTTP/1.1 200"))
        let pending = try start(first)
        wait(for: [firstSigned], timeout: 10)
        let authentications = [firstState.authentications, secondState.authentications]
        server.forgetCard(certificateSHA1: first.certDER.sha1().hexString.uppercased())
        XCTAssertEqual([firstState.authentications, secondState.authentications], authentications)
        let signed = try signedXML(get(pending + "?keep_pin_session=1", port: port))
        XCTAssertTrue(try XCTUnwrap(Validator.validateXAdES(signed, referencedFiles: [:]).first).signatureValid)
        XCTAssertTrue(try get(start(second, reusing: other), port: port).hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(consents, 2, "the other card retained its batch")
        XCTAssertTrue(try get(start(first, reusing: pending), port: port).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(consents, 3, "the forgotten card requires a new decision")
        XCTAssertEqual(firstState.verifyAttempts, 1)
        XCTAssertEqual(secondState.verifyAttempts, 2)
    }

    func testWebsitePINWithoutCertificateUsesOnlyTheCardApprovedByTheHost() throws {
        let port = 28774
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28775)
        let first = card!, second = SimulatedCardState()
        let other = try TestIdentity(commonName: "SECOND SIGNER")
        let approved = other.certDER.sha1().hexString.lowercased()
        SigningService.shared.readersWithCards = { ["First", "Second"] }
        SigningService.shared.transportFactory = { reader in
            reader == "Second" ? SimulatedCosmoXCard(state: second, identity: other)
                               : SimulatedCosmoXCard(state: first)
        }
        server.authorize = { request in
            XCTAssertNil(request.certificateSHA1)
            XCTAssertTrue(request.pinIncluded)
            return .allow(pin: nil, certificateSHA1: approved)
        }
        let reported = expectation(description: "approved card identified on failure")
        server.onSignResult = { request, error in
            XCTAssertEqual(request.certificateSHA1, approved)
            guard case CardError.wrongPIN? = error else { return XCTFail("Expected a simulated rejection") }
            reported.fulfill()
        }
        try server.start()
        defer { server.stop() }
        let body = Data(#"{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","pin":"9999"}"#.utf8)
        let result = try get(try location(try post("/sign/data", body, port: port)), port: port)
        wait(for: [reported], timeout: 10)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(first.verifyAttempts, 0)
        XCTAssertEqual(second.verifyAttempts, 1)
    }

    func testWrongPINFromTheBrowserIsTriedOnceAndReported() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28496, httpsPort: 28497)
        server.onLocalCardSigned = { _ in XCTFail("a rejected PIN must not register the card") }
        server.authorize = { _ in .allow(pin: "9999") }
        let reported = expectation(description: "result")
        var outcome: Error?
        server.onSignResult = { _, error in outcome = error; reported.fulfill() }
        try server.start()
        defer { server.stop() }

        let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES"}"#.utf8)
        let result = try get(try location(try post("/sign/data", body, port: 28496)), port: 28496)
        wait(for: [reported], timeout: 10)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 400") && result.contains("error: Signing failed: Wrong PIN, 2 attempts remaining"), result)
        guard case CardError.wrongPIN(let remaining)? = outcome else { return XCTFail("expected wrongPIN, got \(String(describing: outcome))") }
        XCTAssertEqual(remaining, 2)
        XCTAssertEqual(card.verifyAttempts, 1, "never retry a PIN automatically")
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testSandboxBridgeRejectsPathsButSignsDataWithConsent() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28642, httpsPort: 28643,
                                    allowsFileSystemRoutes: false)
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        for route in ["/sign/pdf", "/sign/file", "/sign/file/verify", "/verify/pdf", "/sign/pdf/verify"] {
            let denied = try post(route, Data(#"{"path":"/etc/hosts"}"#.utf8), port: 28642)
            XCTAssertTrue(denied.hasPrefix("HTTP/1.1 403"), denied)
            XCTAssertTrue(denied.contains("filesystem routes disabled"))
        }
        XCTAssertEqual(consents, 0)
        XCTAssertEqual(card.verifyAttempts, 0)
        let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded"}"#.utf8)
        let deniedOrigin = try post("/sign/data", body, port: 28642, origin: "https://evil.example")
        XCTAssertTrue(deniedOrigin.hasPrefix("HTTP/1.1 403"))
        XCTAssertFalse(deniedOrigin.contains("Access-Control-Allow-Origin"))
        XCTAssertEqual(consents, 0)
        let created = try post("/sign/data", body, port: 28642)
        let result = try get(location(created), port: 28642)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        let report = try XCTUnwrap(Validator.validateXAdES(try signedXML(result), referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertEqual(consents, 1)
        XCTAssertEqual(card.verifyAttempts, 1)
    }

    func testLegacyDesktopIsOptInAndNeverBypassesBrowserPolicyOrConsent() throws {
        let port = 28650
        func request(_ path: String, method: String = "GET", headers: [String] = [], body: Data? = nil) throws -> String {
            String(decoding: try PlainHTTP.sendReturningRaw(method: method, url: "http://127.0.0.1:\(port)\(path)",
                body: body, contentType: body == nil ? nil : "application/json", extraHeaders: headers, timeout: 10), as: UTF8.self)
        }
        let disabled = MoldSignServer(tlsP12: nil, httpPort: 28658, httpsPort: 28659)
        disabled.authorize = { _ in .deny }
        try disabled.start()
        let desktop = "moldSign: DesktopSuiteClient"
        let chooser = "/certificates?private_only=true"
        for path in ["/hello", "/certificates", chooser] {
            for headers in [[], [desktop]] {
                let result = String(decoding: try PlainHTTP.sendReturningRaw(method: "GET",
                    url: "http://127.0.0.1:28658\(path)", body: nil, contentType: nil,
                    extraHeaders: headers, timeout: 10), as: UTF8.self)
                XCTAssertTrue(result.hasPrefix("HTTP/1.1 403"))
                XCTAssertFalse(result.contains("Access-Control-Allow-Origin"))
            }
        }
        disabled.stop()

        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28651,
                                    allowsLegacyDesktopClient: true)
        var consents = 0
        server.authorize = { _ in consents += 1; return .deny }
        try server.start()
        defer { server.stop() }
        XCTAssertTrue(try request("/hello").hasSuffix("Hello world"))
        let portal = "Origin: https://msign.gov.md"
        for headers in [["Origin: https://evil.example"], ["Origin: null"], ["Origin:"], ["Sec-Fetch-Site: cross-site"],
                        ["Sec-Fetch-Mode: cors", desktop], ["Origin: http://unlisted.example", desktop],
                        [portal, "origin: https://mpass.gov.md"], [portal, "Host: other.example:\(port)"]] {
            let response = try request("/hello", headers: headers)
            XCTAssertTrue(response.hasPrefix("HTTP/1.1 403"), response)
            XCTAssertFalse(response.contains("Access-Control-Allow-Origin"))
        }
        let listing = try request(chooser, headers: [desktop])
        XCTAssertTrue(listing.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(listing.contains("certificateBase64"))
        XCTAssertFalse(listing.contains("Access-Control-Allow-Origin"))
        let webListing = try request(chooser, headers: [portal])
        XCTAssertTrue(webListing.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(webListing.contains("Access-Control-Allow-Origin: https://msign.gov.md\r\n"))
        XCTAssertEqual(consents, 0, "the desktop setting permits the chooser only")
        XCTAssertEqual(card.verifyAttempts, 0)
        for path in ["/certificates", "/certificates/", "/certificates?private_only=false",
                     "/certificates/?private_only=true", chooser + "&private_only=false"] {
            XCTAssertTrue(try request(path, headers: [desktop]).hasPrefix("HTTP/1.1 403"), path)
        }
        for headers in [[], ["moldSign: desktopsuiteclient"], [desktop, desktop],
                        [desktop, "Origin: null"], [desktop, "Origin: https://other.example"],
                        [desktop, "Sec-Fetch-Site: same-origin"], [desktop, "Sec-Fetch-Mode: cors"]] {
            let denied = try request(chooser, headers: headers)
            XCTAssertTrue(denied.hasPrefix("HTTP/1.1 403"))
            XCTAssertFalse(denied.contains("Access-Control-Allow-Origin"))
        }
        XCTAssertTrue(try request(chooser, method: "POST", headers: [desktop]).hasPrefix("HTTP/1.1 403"))
        XCTAssertTrue(try request("/verify/pdf", method: "POST", headers: [desktop]).hasPrefix("HTTP/1.1 403"))
        XCTAssertTrue(try request("/sign/data", method: "POST", headers: [desktop]).hasPrefix("HTTP/1.1 403"))
        XCTAssertTrue(try request("/sign/data", method: "POST", body: Data("{}".utf8)).hasPrefix("HTTP/1.1 403"))
        let body = Data(#"{"originalFile":"/does/not/exist.pdf","signedFile":"/must/not/write.pdf","pin":"1234"}"#.utf8)
        for route in ["/sign/pdf", "/sign/file", "/sign/file/verify", "/sign/pdf/verify", "/verify/pdf"] {
            for headers in [["Origin: https://msign.gov.md", "moldSign: DesktopSuiteClient"],
                            ["moldSign: DesktopSuiteClient", "Sec-Fetch-Site: same-origin"]] {
                let denied = try request(route, method: "POST", headers: headers, body: body)
                XCTAssertTrue(denied.hasPrefix("HTTP/1.1 403"), denied)
            }
        }
        XCTAssertEqual(consents, 0, "browser filesystem requests must fail before consent")
        let created = try request("/sign/pdf", method: "POST", body: body)
        let resultURL = try location(created)
        XCTAssertTrue(resultURL.hasPrefix("http://localhost.cts.md:\(port)/"), resultURL)
        let result = try request(URLComponents(string: resultURL)!.path)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 400"), result)
        XCTAssertTrue(result.contains("user denied"))
        XCTAssertEqual(consents, 1, "supplied PIN must not bypass host consent")
        XCTAssertEqual(card.verifyAttempts, 0)
    }

    func testLegacyDesktopJSONXAdESRequiresFreshConsentForEveryDestination() throws {
        let port = 28652
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28653,
                                    allowsLegacyDesktopClient: true)
        var signedCertificates: [Data] = []
        server.onLocalCardSigned = { signedCertificates.append($0) }
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("contract.txt")
        try Data("Signing from MoldSign desktop".utf8).write(to: input)
        var session: String?
        for index in 0..<2 {
            let output = directory.appendingPathComponent("signed-\(index).xml")
            let body = try JSONSerialization.data(withJSONObject: ["filesToSign": [input.path],
                "destinationFile": output.path, "signFormat": "XAdES-BES", "type": "Detached", "signAlgorithm": "SHA-256"])
            let suffix = session.map { "?use_pin_session=\($0)" } ?? ""
            let created = String(decoding: try PlainHTTP.sendReturningRaw(method: "POST",
                url: "http://127.0.0.1:\(port)/sign/file\(suffix)", body: body, contentType: "application/json",
                extraHeaders: [], timeout: 10), as: UTF8.self)
            let target = try XCTUnwrap(URLComponents(string: location(created)))
            session = target.path.split(separator: "/").last.map(String.init)
            let result = String(decoding: try PlainHTTP.sendReturningRaw(method: "GET",
                url: "http://127.0.0.1:\(port)\(target.path)?keep_pin_session=1", body: nil,
                contentType: nil, extraHeaders: [], timeout: 30), as: UTF8.self)
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
            XCTAssertTrue(result.contains("Content-Type: application/json"), result)
            let resultJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.components(separatedBy: "\r\n\r\n").last!.utf8)) as? [String: Any])
            XCTAssertEqual(resultJSON["fileLocation"] as? String, output.path)
            let reports = Validator.validateXAdES(try Data(contentsOf: output), referencedFiles: [input.lastPathComponent: try Data(contentsOf: input)])
            let report = try XCTUnwrap(reports.first)
            XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        }
        // The approved credential cannot be moved to another requested certificate.
        let changed = try JSONSerialization.data(withJSONObject: ["filesToSign": [input.path],
            "destinationFile": directory.appendingPathComponent("must-not-exist.xml").path,
            "signFormat": "XAdES-BES", "certificate": ["certificateBase64": ChainCerts.mdQSign.base64EncodedString()]])
        let created = String(decoding: try PlainHTTP.sendReturningRaw(method: "POST",
            url: "http://127.0.0.1:\(port)/sign/file?use_pin_session=\(session!)", body: changed,
            contentType: "application/json", extraHeaders: [], timeout: 10), as: UTF8.self)
        let target = try XCTUnwrap(URLComponents(string: location(created)))
        let refused = String(decoding: try PlainHTTP.sendReturningRaw(method: "GET",
            url: "http://127.0.0.1:\(port)\(target.path)", body: nil, contentType: nil, extraHeaders: [], timeout: 10), as: UTF8.self)
        XCTAssertTrue(refused.hasPrefix("HTTP/1.1 400"), refused)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("must-not-exist.xml").path))
        XCTAssertEqual(consents, 3)
        XCTAssertEqual(card.verifyAttempts, 2, "never send a PIN to a different certificate")
        XCTAssertEqual(signedCertificates, [TestIdentity.shared.certDER, TestIdentity.shared.certDER])
    }

    /// Optional integration probe uses the installed, unmodified vendor Java clients rather
    /// than a handwritten wire client. It never opens a physical reader or submits a real PIN.
    // The vendor's Java client is a macOS installation launched as a separate process.
    #if os(macOS)
    func testInstalledVendorJavaClientListsAndSignsWithSimulatedCard() throws {
        let vendorLib = "/Applications/STISC/MoldSign/lib"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: vendorLib + "/MoldSignClientCardManagement-2.0.jar"),
                          "vendor Java client is not installed")
        let port = 28660
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: 28661,
                                    allowsLegacyDesktopClient: true)
        var consents = 0
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("VendorProbe.java")
        let input = directory.appendingPathComponent("contract.txt")
        let output = directory.appendingPathComponent("contract-signed.xml")
        try Data("A document for the installed vendor Java client".utf8).write(to: input)
        try #"""
        import jakarta.ws.rs.client.*;
        import java.lang.reflect.*;
        import java.util.*;
        import md.cts.moldsign.msccm.rest.clients.*;
        import md.cts.moldsign.transferobjects.models.*;
        public class VendorProbe {
            static void pointToTestServer(Object object, String base) throws Exception {
                Field clientField = object.getClass().getDeclaredField("client");
                clientField.setAccessible(true);
                Client client = (Client) clientField.get(object);
                client.property("jersey.config.client.connectTimeout", 5000);
                client.property("jersey.config.client.readTimeout", 15000);
                Field target = object.getClass().getDeclaredField("baseTarget");
                target.setAccessible(true);
                target.set(object, client.target(base));
            }
            public static void main(String[] args) throws Exception {
                String base = "http://127.0.0.1:" + args[0];
                CertificatesClient certificates = new CertificatesClient();
                pointToTestServer(certificates, base);
                CertificateListModel listed = certificates.getListOfCertificatesPrivateOnly();
                if (listed.getCertificateModel().size() != 1) throw new AssertionError("certificate list");
                if (!certificates.refreshCertificates()) throw new AssertionError("refresh");
                SignFileClient signing = new SignFileClient();
                pointToTestServer(signing, base);
                SignFileInputModel request = new SignFileInputModel();
                request.setCertificate(listed.getCertificateModel().get(0));
                request.setFilesToSign(Arrays.asList(args[1]));
                request.setDestinationFile(args[2]);
                request.setSignFormat("XAdES-BES");
                request.setSignAlgorithm("SHA-256");
                request.setType("Detached");
                SignFileClient.Inter created = signing.signFilePost(request, null);
                if (created == null) throw new AssertionError("POST did not create session");
                if (!"http".equals(created.location().getScheme())) throw new AssertionError("HTTP result URL");
                var result = signing.signFileGet(created.location(), false);
                if (result == null || !args[2].equals(result.getFileLocation())) throw new AssertionError("result model");
                System.out.println("Vendor Java certificate, refresh, JSON signing and poll passed");
                System.exit(0);
            }
        }
        """#.write(to: source, atomically: true, encoding: .utf8)
        let log = directory.appendingPathComponent("probe.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/java")
        process.arguments = ["-cp", vendorLib + "/*", source.path, String(port), input.path, output.path]
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: timeout)
        process.waitUntilExit()
        timeout.cancel()
        let diagnostics = try String(contentsOf: log, encoding: .utf8)
        XCTAssertEqual(process.terminationStatus, 0, diagnostics)
        let report = try XCTUnwrap(Validator.validateXAdES(try Data(contentsOf: output), referencedFiles: [input.lastPathComponent: try Data(contentsOf: input)]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        XCTAssertEqual(consents, 1)
        XCTAssertEqual(card.verifyAttempts, 1)
    }
    #endif

    func testLegacyDesktopRequiresFullFilesystemHostAndConsentCallback() throws {
        for (port, filesystem, callback) in [(28654, false, true), (28656, true, false)] {
            let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: UInt16(port + 1),
                                        allowsFileSystemRoutes: filesystem, allowsLegacyDesktopClient: true)
            if callback { server.authorize = { _ in .deny } }
            try server.start()
            defer { server.stop() }
            let response = String(decoding: try PlainHTTP.sendReturningRaw(method: "GET",
                url: "http://127.0.0.1:\(port)/hello", body: nil, contentType: nil, extraHeaders: [], timeout: 10), as: UTF8.self)
            XCTAssertTrue(response.hasPrefix("HTTP/1.1 403"), response)
            let chooser = String(decoding: try PlainHTTP.sendReturningRaw(method: "GET",
                url: "http://127.0.0.1:\(port)/certificates?private_only=true", body: nil, contentType: nil,
                extraHeaders: ["moldSign: DesktopSuiteClient"], timeout: 10), as: UTF8.self)
            XCTAssertTrue(chooser.hasPrefix("HTTP/1.1 403"))
        }
    }

    // MARK: - A card on a paired phone (PS-08)

    /// What a host hands the bridge while the owner signs with the card at a paired phone.
    private final class RemotePhone {
        /// Another card than the one in the simulated reader.
        let identity: TestIdentity
        var asked: [(digestInfo: Data, origin: String?, document: String?, batch: String)] = []
        var signer: TestIdentity
        /// The phone is chosen but cannot be asked, or it answers with a failure.
        var unreachable: Error?
        var answer: Error?

        init() throws {
            identity = try TestIdentity(commonName: "TELEFON SEMNATAR")
            signer = identity
        }

        func card() throws -> MoldSignServer.RemoteCard? {
            if let unreachable { throw unreachable }
            return MoldSignServer.RemoteCard(certificate: SigningService.CertificateSummary(der: identity.certDER)) { digestInfo, request, batch in
                self.asked.append((digestInfo, request.origin, request.documentName, batch))
                if let answer = self.answer { throw answer }
                return self.signer.sign(digestInfo: digestInfo)
            }
        }
    }

    func testPhoneCardIsListedAndSignsForThePortalWithoutPINOrConsentHere() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28760, httpsPort: 28761, allowsFileSystemRoutes: false)
        server.onLocalCardSigned = { _ in XCTFail("a paired phone's card is not a local card") }
        let phone = try RemotePhone()
        var consents = 0
        var results: [(remote: Bool, failed: Bool)] = []
        server.authorize = { _ in consents += 1; return .allow(pin: "1234") }
        server.onSignResult = { request, error in results.append((request.remoteCard, error != nil)) }
        server.remoteCard = phone.card
        try server.start()
        defer { server.stop() }

        // The portal lists the phone's card, and only it: the card in the reader is not offered beside it.
        let listed = try get("/certificates", port: 28760)
        XCTAssertTrue(listed.contains(phone.identity.certDER.base64EncodedString()), listed)
        XCTAssertFalse(listed.contains(TestIdentity.shared.certDER.base64EncodedString()), listed)
        XCTAssertEqual(listed.components(separatedBy: "certificateId").count - 1, 1)

        let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","algorithm":"SHA-1"}"#.utf8)
        let first = try post("/sign/data", body, port: 28760)
        let firstLocation = try location(first)
        let firstSession = firstLocation.components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0]
        let result = try get(firstLocation + "?keep_pin_session=1", port: 28760)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        let report = try XCTUnwrap(Validator.validateXAdES(try signedXML(result), referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        XCTAssertTrue(report.usesLegacySHA1)
        XCTAssertFalse(report.trustConfirmed)
        // The phone was told who asks; the digest is the exact SHA-1 form the portal's XAdES needs (R-11).
        XCTAssertEqual(phone.asked.count, 1)
        XCTAssertEqual(phone.asked[0].origin, "https://msign.gov.md")
        XCTAssertEqual(phone.asked[0].digestInfo.prefix(15), Data(hex: "3021300906052B0E03021A05000414"))
        XCTAssertEqual(phone.asked[0].batch, firstSession)

        // The next document of the portal's batch: the phone hears the same batch and asks nothing again.
        let second = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28760)
        XCTAssertTrue(try get(try location(second), port: 28760).hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(phone.asked.last?.batch, firstSession)
        // That poll did not keep the batch: the document after it starts a new one.
        let secondSession = try location(second).components(separatedBy: "/PKCS11/")[1].components(separatedBy: "/")[0]
        let third = try post("/sign/data?use_pin_session=\(secondSession)", body, port: 28760)
        _ = try get(try location(third), port: 28760)
        XCTAssertNotEqual(phone.asked.last?.batch, firstSession)
        XCTAssertNotEqual(phone.asked.last?.batch, secondSession)
        // Another origin cannot ride on the batch with a session id it learned.
        let foreign = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28760, origin: "https://mpass.gov.md")
        _ = try get(try location(foreign), port: 28760, origin: "https://mpass.gov.md")
        XCTAssertNotEqual(phone.asked.last?.batch, firstSession)
        XCTAssertEqual(phone.asked.last?.origin, "https://mpass.gov.md")

        // Nothing was asked on this computer and its reader was never used; the host hears whose card signed.
        XCTAssertEqual(consents, 0)
        XCTAssertEqual(results.count, 4)
        XCTAssertTrue(results.allSatisfy { $0.remote && !$0.failed })
        server.forgetCard(certificateSHA1: TestIdentity.shared.certDER.sha1().hexString)
        let kept = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28760)
        XCTAssertTrue(try get(try location(kept), port: 28760).hasPrefix("HTTP/1.1 200"))
        XCTAssertEqual(phone.asked.last?.batch, firstSession, "another card's removal preserves this phone batch")
        server.forgetCard(certificateSHA1: phone.identity.certDER.sha1().hexString)
        let fresh = try post("/sign/data?use_pin_session=\(firstSession)", body, port: 28760)
        XCTAssertTrue(try get(try location(fresh), port: 28760).hasPrefix("HTTP/1.1 200"))
        XCTAssertNotEqual(phone.asked.last?.batch, firstSession, "the phone needs a new approval")
        XCTAssertEqual(card.verifyAttempts, 0)
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testPhoneCardSignsAPortalPDFThatValidates() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28764, httpsPort: 28765, allowsFileSystemRoutes: false)
        let phone = try RemotePhone()
        server.authorize = { _ in XCTFail("nothing is asked on the computer"); return .deny }
        server.remoteCard = phone.card
        try server.start()
        defer { server.stop() }
        let pdf = try Fixtures.data("unsigned.pdf")
        // The timestamp is still fetched by the computer: a loopback responder stands in for MDQTSA.
        let token = try Fixtures.data("tstoken.der")
        let tsa = try LoopbackHTTPServer { _ in
            LoopbackHTTPServer.response(200, DER.seq(DER.seq(DER.tlv(0x02, Data([0x00]))) + token),
                                        contentType: "application/timestamp-reply")
        }
        let savedTSA = PAdESSigner.tsaURL
        PAdESSigner.tsaURL = "http://127.0.0.1:\(tsa.port)/moldsign2/"
        defer { PAdESSigner.tsaURL = savedTSA; tsa.stop() }
        let body = try JSONSerialization.data(withJSONObject: ["data": pdf.base64EncodedString(), "contentType": "Pdf"])
        let result = try get(try location(try post("/sign/data", body, port: 28764)), port: 28764)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
        let signed = try signedXML(result)
        XCTAssertEqual(signed.prefix(pdf.count), pdf)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
        XCTAssertEqual(report.signer, "TELEFON SEMNATAR")
        XCTAssertTrue(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        // PAdES stays SHA-256, and the phone is shown a name for the document.
        XCTAssertEqual(phone.asked.count, 1)
        XCTAssertEqual(phone.asked[0].digestInfo.prefix(19), Data(hex: "3031300D060960864801650304020105000420"))
        XCTAssertEqual(phone.asked[0].document, "document.pdf")
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testPhoneThatCannotBeAskedOrAnswersForAnotherCardSignsNothing() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28762, httpsPort: 28763, allowsFileSystemRoutes: false)
        let phone = try RemotePhone()
        var results: [(remote: Bool, error: Error?)] = []
        server.authorize = { _ in XCTFail("nothing is asked on the computer"); return .deny }
        server.onSignResult = { request, error in results.append((request.remoteCard, error)) }
        server.remoteCard = phone.card
        try server.start()
        defer { server.stop() }
        let body = Data(#"{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded"}"#.utf8)
        func outcome(_ body: Data) throws -> String { try get(try location(try post("/sign/data", body, port: 28762)), port: 28762) }

        // The phone is chosen but away: no card is listed, the reader's neither, and a request says why.
        phone.unreachable = PhoneSignerFailure(.connectionLost)
        XCTAssertTrue(try get("/certificates", port: 28762).contains("\"certificateModel\":[]"))
        let away = try outcome(body)
        XCTAssertTrue(away.hasPrefix("HTTP/1.1 400"), away)
        XCTAssertTrue(away.contains("The phone that holds the card is not connected"), away)
        phone.unreachable = nil

        // Refused on the phone: the page hears a refusal, as when the owner refuses on the computer.
        phone.answer = CancellationError()
        XCTAssertTrue(try outcome(body).contains("user denied the signing request"))
        // A PIN mistyped on the phone: the host is told it was the phone's card, so it keeps its own saved PIN.
        phone.answer = CardError.wrongPIN(remaining: 2)
        XCTAssertTrue(try outcome(body).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(results.last?.remote, true)
        guard case CardError.wrongPIN(remaining: 2)? = results.last?.error else { return XCTFail("\(String(describing: results.last))") }
        phone.answer = nil

        // A signature that is not the announced card's never becomes a document.
        phone.signer = TestIdentity.shared
        let forged = try outcome(body)
        XCTAssertTrue(forged.hasPrefix("HTTP/1.1 400"), forged)
        XCTAssertFalse(forged.contains("base64File"))
        phone.signer = phone.identity

        // The page names the card in the reader, seen before the owner chose the phone: neither card is asked.
        let asked = phone.asked.count
        let other = TestIdentity.shared.certDER.base64EncodedString()
        let readerCard = Data(#"{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","certificate":{"certificateBase64":"\#(other)"}}"#.utf8)
        let refused = try outcome(readerCard)
        XCTAssertTrue(refused.hasPrefix("HTTP/1.1 400"), refused)
        XCTAssertEqual(phone.asked.count, asked)

        XCTAssertEqual(card.verifyAttempts, 0)
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testNFCOnlyModeDoesNotListOrUseConnectedReaders() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28728, httpsPort: 28729, allowsFileSystemRoutes: false)
        server.readerCertificatesEnabled = { false }
        server.contactlessCertificates = { [] }
        server.authorize = { _ in .allow(pin: "1234") }
        try server.start()
        defer { server.stop() }
        XCTAssertTrue(try get("/certificates", port: 28728).contains("\"certificateModel\":[]"))
        let body = Data(#"{"data":"PGRvYy8+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded"}"#.utf8)
        let created = try post("/sign/data", body, port: 28728)
        XCTAssertTrue(try get(try location(created), port: 28728).hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(card.verifyAttempts, 0)
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }

    func testContactlessIdentityListsWithoutRFAndSignsOnDemand() throws {
        try exerciseContactlessBridge(mode: "success", port: 28720)
    }

    func testContactlessCardSwapStopsBeforePIN() throws {
        try exerciseContactlessBridge(mode: "swapped", port: 28722)
    }

    func testContactlessWrongPINIsAttemptedOnce() throws {
        try exerciseContactlessBridge(mode: "wrongPIN", port: 28724)
    }

    func testContactlessCancellationDoesNotFallBackToReader() throws {
        try exerciseContactlessBridge(mode: "cancel", port: 28726)
    }

    func testContactlessTechnicalErrorsUseHostPresentation() throws {
        try exerciseContactlessBridge(mode: "privateError", port: 28730)
    }

    private func exerciseContactlessBridge(mode: String, port: Int) throws {
        SigningService.shared.readersWithCards = { [] }
        SigningService.shared.transportFactory = { _ in
            XCTFail("NFC must never fall back to a physical reader")
            throw CardError.noCard
        }
        let selected = SigningService.CertificateSummary(der: TestIdentity.shared.certDER)
        let scanned = mode == "swapped" ? try TestIdentity(commonName: "OTHER NFC CARD") : TestIdentity.shared
        let state = card!
        let server = MoldSignServer(tlsP12: nil, httpPort: UInt16(port), httpsPort: UInt16(port + 1), allowsFileSystemRoutes: false)
        var opened = 0
        var authorized = false
        server.contactlessCertificates = { [selected] }
        var signedCertificates: [Data] = []
        server.onLocalCardSigned = { signedCertificates.append($0) }
        if mode == "privateError" { server.errorMessage = { _ in "Authentication could not be completed." } }
        server.authorize = { request in
            XCTAssertTrue(request.requiresNativePIN)
            authorized = true
            return .allow(pin: mode == "wrongPIN" ? "9999" : "1234", certificateSHA1: selected.sha1Hex)
        }
        server.openContactlessCard = { expected in
            XCTAssertTrue(authorized, "PIN/consent must precede the RF session")
            XCTAssertEqual(expected, selected.der)
            opened += 1
            if mode == "cancel" { throw CancellationError() }
            if mode == "privateError" { throw NSError(domain: "TechnicalFailure", code: 1, userInfo: [NSLocalizedDescriptionKey: "APDU internal failure"]) }
            return ContactlessSimulator(state: state, identity: scanned)
        }
        try server.start()
        defer { server.stop() }
        let listing = try get("/certificates", port: port)
        XCTAssertTrue(listing.contains(selected.der.base64EncodedString()))
        XCTAssertEqual(opened, 0, "portal polling must not open NFC")
        let body = try JSONSerialization.data(withJSONObject: ["data": Data("<challenge/>".utf8).base64EncodedString(),
            "contentType": "Xml", "signFormat": "XAdES-BES", "signatureType": "Embedded", "algorithm": "SHA-1",
            "certificate": ["certificateBase64": selected.der.base64EncodedString()], "pin": "9999"])
        let created = try post("/sign/data", body, port: port)
        let result = try get(try location(created), port: port)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(signedCertificates, mode == "success" ? [scanned.certDER] : [])
        if mode == "privateError" {
            XCTAssertTrue(result.contains("Authentication could not be completed."))
            XCTAssertFalse(result.contains("APDU"))
            XCTAssertFalse(result.contains("TechnicalFailure"))
        }
        if mode == "success" {
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)
            let report = try XCTUnwrap(Validator.validateXAdES(try signedXML(result), referencedFiles: [:]).first)
            XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
            XCTAssertTrue(report.usesLegacySHA1)
            XCTAssertFalse(report.trustConfirmed)
            XCTAssertEqual(state.verifyAttempts, 1)
        } else {
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 400"), result)
            XCTAssertEqual(state.verifyAttempts, mode == "wrongPIN" ? 1 : 0)
            XCTAssertTrue(state.signedDigestInfos.isEmpty)
        }
    }

    // MARK: - HTTP helpers (core plain-HTTP client: no proxy, no HSTS)

    private func post(_ path: String, _ body: Data, port: Int, origin: String = "https://msign.gov.md") throws -> String {
        String(decoding: try PlainHTTP.sendReturningRaw(method: "POST", url: "http://127.0.0.1:\(port)\(path)", body: body,
                                                        contentType: "application/json", extraHeaders: ["Origin: \(origin)"],
                                                        timeout: 30), as: UTF8.self)
    }

    private func get(_ pathOrURL: String, port: Int, origin: String = "https://msign.gov.md") throws -> String {
        let path = pathOrURL.hasPrefix("http") ? "/" + pathOrURL.components(separatedBy: "/").dropFirst(3).joined(separator: "/") : pathOrURL
        return String(decoding: try PlainHTTP.sendReturningRaw(method: "GET", url: "http://127.0.0.1:\(port)\(path)", body: nil,
                                                               contentType: nil, extraHeaders: ["Origin: \(origin)"], timeout: 30), as: UTF8.self)
    }

    private func location(_ response: String) throws -> String {
        let line = try XCTUnwrap(response.components(separatedBy: "\r\n").first { $0.hasPrefix("Location:") }, response)
        return line.dropFirst("Location:".count).trimmingCharacters(in: .whitespaces)
    }

    private func signedXML(_ response: String) throws -> Data {
        let json = try XCTUnwrap(response.components(separatedBy: "\r\n\r\n").last)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(object["base64File"] as? String)))
    }
}
/// Two eID cards connected at once (two readers): the portal sees both, signs with the one it picked,
/// and a card swapped behind a cached reader never receives a PIN.
final class MultiCardTests: XCTestCase {
    private let identityA = TestIdentity.shared
    private let identityB = try! TestIdentity(commonName: "Ștefan Mîndru")
    private var stateA: SimulatedCardState!
    private var stateB: SimulatedCardState!
    /// reader name → card currently in it
    private var slots: [String: SimulatedCosmoXCardFactory] = [:]
    private var savedSink: ((MSLog.Level, String) -> Void)?

    override func setUp() {
        savedSink = MSLog.sink
        MSLog.sink = nil
        stateA = SimulatedCardState(pin: "1111")
        stateB = SimulatedCardState(pin: "2222")
        slots = ["miniLector EVO": .init(state: stateA, identity: identityA),
                 "miniLector EVO 01": .init(state: stateB, identity: identityB)]
        SigningService.shared.transportFactory = { [unowned self] reader in
            guard let slot = self.slots[reader ?? "miniLector EVO"] else { throw CardError.noCard }
            return slot.make()
        }
        SigningService.shared.readersWithCards = { [unowned self] in self.slots.keys.sorted() }
    }

    override func tearDown() {
        MSLog.sink = savedSink
        SigningService.shared.transportFactory = { try CardTransports.connect(reader: $0) }
        SigningService.shared.readersWithCards = { CardTransports.readersWithCards() }
    }

    func testListCardsAndCertificatesEndpointShowBoth() throws {
        let cards = SigningService.shared.listCards()
        XCTAssertEqual(Set(cards.map(\.certificate.holder)), ["Ștefan Mîndru", "TEST SEMNATAR"])

        let server = MoldSignServer(tlsP12: nil, httpPort: 28498, httpsPort: 28499)
        try server.start()
        defer { server.stop() }
        let raw = try PlainHTTP.sendReturningRaw(method: "GET", url: "http://127.0.0.1:28498/certificates?private_only=true",
                                                 body: nil, contentType: nil, extraHeaders: ["Origin: https://msign.gov.md"], timeout: 30)
        let json = try XCTUnwrap(String(decoding: raw, as: UTF8.self).components(separatedBy: "\r\n\r\n").last)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let models = try XCTUnwrap(object["certificateModel"] as? [[String: Any]])
        XCTAssertEqual(models.count, 2, "the portal must be offered every connected card")
        // the portal parses subjectDN by splitting on "," and "=" to get CN/O: decoded, not \C3\AE escapes
        XCTAssertTrue(models.contains { ($0["subjectDN"] as? String)?.contains("CN=Ștefan Mîndru") == true }, "\(models)")
    }

    func testPortalChoiceSelectsTheCardThatSigns() throws {
        let server = MoldSignServer(tlsP12: nil, httpPort: 28500, httpsPort: 28501)
        var asked: BridgeRequest?
        server.authorize = { request in
            asked = request
            return .allow(pin: "2222", certificateSHA1: request.certificateSHA1)
        }
        try server.start()
        defer { server.stop() }

        let chosen = identityB.certDER.base64EncodedString()
        let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","certificate":{"certificateBase64":"\#(chosen)"}}"#.utf8)
        let created = try request("POST", "/sign/data", body, port: 28500)
        let location = try XCTUnwrap(created.components(separatedBy: "\r\n").first { $0.hasPrefix("Location:") })
        let result = try request("GET", "/" + location.components(separatedBy: "/").dropFirst(3).joined(separator: "/"), nil, port: 28500)
        XCTAssertTrue(result.hasPrefix("HTTP/1.1 200"), result)

        XCTAssertEqual(asked?.certificateHolder, "Ștefan Mîndru", "consent shows the chosen card's holder")
        XCTAssertEqual(stateA.verifyAttempts, 0, "the other card is never touched")
        XCTAssertEqual(stateB.verifyAttempts, 1)
        let json = try XCTUnwrap(result.components(separatedBy: "\r\n\r\n").last)
        let xml = try XCTUnwrap(Data(base64Encoded: (try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]))["base64File"] as! String))
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertEqual(report.signer, "Ștefan Mîndru")
        XCTAssertTrue(report.signatureValid, report.summary)
    }

    func testSwappedCardIsRefusedBeforeThePIN() throws {
        let doc = FileManager.default.temporaryDirectory.appendingPathComponent("msa-swap-\(UUID().uuidString).xml")
        try Data("<doc/>".utf8).write(to: doc)
        defer { try? FileManager.default.removeItem(at: doc) }
        let expectedA = identityA.certDER.sha1().hexString.lowercased()
        XCTAssertEqual(SigningService.shared.reader(forCertificateSHA1: expectedA), "miniLector EVO")   // cached

        // card A pulled, card B pushed into the same reader: the app still thinks "A is in miniLector EVO"
        slots["miniLector EVO"] = slots["miniLector EVO 01"]
        XCTAssertThrowsError(try SigningService.shared.signXAdES(files: [doc], format: .bes, pin: "1111",
                                                                  reader: "miniLector EVO", expectedCertificateSHA1: expectedA)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("expected cardChanged, got \($0)") }
        }
        XCTAssertEqual(stateB.verifyAttempts, 0, "card A's PIN must never reach card B")
        XCTAssertEqual(stateB.triesLeft, 3)
    }

    private func request(_ method: String, _ path: String, _ body: Data?, port: Int) throws -> String {
        String(decoding: try PlainHTTP.sendReturningRaw(method: method, url: "http://127.0.0.1:\(port)\(path)", body: body,
                                                        contentType: body == nil ? nil : "application/json",
                                                        extraHeaders: ["Origin: https://msign.gov.md"], timeout: 30), as: UTF8.self)
    }
}

/// A card that can be "moved" between simulated readers.
struct SimulatedCosmoXCardFactory {
    let state: SimulatedCardState
    let identity: TestIdentity
    func make() -> SimulatedCosmoXCard { SimulatedCosmoXCard(state: state, identity: identity) }
}
#endif
