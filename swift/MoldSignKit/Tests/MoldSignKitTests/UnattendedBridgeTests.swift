import XCTest
@testable import MoldSignKit

/// Loopback only. The only successful signatures in this suite use the simulated card and offline XAdES-BES.
final class UnattendedBridgeTests: XCTestCase {
    private let first = String(repeating: "ab", count: 32)
    private let second = String(repeating: "cd", count: 32)
    private let simulatedPIN = String(repeating: "7", count: 8)
    private let document: [String: Any] = ["data": Data("<doc>sample</doc>".utf8).base64EncodedString(),
        "contentType": "Xml", "signFormat": "XAdES-BES", "signatureType": "Embedded", "algorithm": "SHA-256"]
    private var port: UInt16 = 0

    override func setUp() {
        let service = SigningService.shared
        let readers = service.readersWithCards
        let transport = service.transportFactory
        let sink = MSLog.sink
        addTeardownBlock {
            service.readersWithCards = readers
            service.transportFactory = transport
            MSLog.sink = sink
        }
        MSLog.sink = nil
        service.readersWithCards = { [] }
        service.transportFactory = { _ in XCTFail("unexpected card access"); throw CardError.noCard }
    }

    private func digest(_ token: String) -> String {
        Data(token.utf8).sha256().hexString.lowercased()
    }

    private func start(certificate: Data) throws {
        port = try LoopbackHTTPServer.freePort()
        let server = MoldSignServer(tlsP12: nil, httpPort: port, httpsPort: try LoopbackHTTPServer.freePort(),
                                    allowsFileSystemRoutes: false)
        let clients = Data("\(digest(first))\n\(digest(second))\n".utf8)
        try server.configureUnattended(clients: clients, pin: Data(simulatedPIN.utf8), certificate: certificate)
        try server.start()
        addTeardownBlock { server.stop() }

        // NWListener binds asynchronously. Only retry an unauthenticated readiness check.
        let deadline = DispatchTime.now() + .seconds(3)
        while true {
            do {
                let reply = try request("/certificates")
                XCTAssertTrue(reply.hasPrefix("HTTP/1.1 403 "))
                return
            } catch TrustServices.NetworkError.transport where DispatchTime.now() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    private func request(_ path: String, token: String? = nil, headers: [String] = [],
                         body: [String: Any]? = nil) throws -> String {
        var fields = headers
        if let token { fields.append("Authorization: Bearer \(token)") }
        let raw = try PlainHTTP.sendReturningRaw(method: body == nil ? "GET" : "POST",
            url: "http://127.0.0.1:\(port)\(path)", body: try body.map { try JSONSerialization.data(withJSONObject: $0) },
            contentType: body == nil ? nil : "application/json", extraHeaders: fields, timeout: 15)
        let response = String(decoding: raw, as: UTF8.self)
        XCTAssertFalse(response.contains("Access-Control-Allow-Origin:"))
        return response
    }

    func testClientDigestFileRequiresOneTo128DistinctLowercaseDigests() throws {
        func configure(_ lines: String, certificate: Data = Fixtures.dummySignerCert) throws {
            let server = MoldSignServer(tlsP12: nil, allowsFileSystemRoutes: false)
            try server.configureUnattended(clients: Data(lines.utf8), pin: Data(simulatedPIN.utf8), certificate: certificate)
        }
        let hash = digest(first)
        let full = (0..<128).map { digest(String($0)) }.joined(separator: "\n")
        try configure(hash)
        try configure(full + "\n")
        for malformed in ["", "\n", hash.uppercased(), String(hash.dropLast()), hash + "0", hash + " ",
                          hash + "\r\n", hash + "\n\n", hash + "\n" + hash, full + "\n" + hash,
                          String(repeating: "z", count: 64)] {
            XCTAssertThrowsError(try configure(malformed))
        }
        XCTAssertThrowsError(try configure(hash, certificate: Data("invalid".utf8)))
    }

    func testConfigurationRequiresDedicatedServerAndValidCredentials() throws {
        let clients = Data(digest(first).utf8)
        let pin = Data(simulatedPIN.utf8)
        let der = Fixtures.dummySignerCert
        let desktop = MoldSignServer(tlsP12: nil, allowsFileSystemRoutes: true)
        XCTAssertThrowsError(try desktop.configureUnattended(clients: clients, pin: pin, certificate: der))
        let server = MoldSignServer(tlsP12: nil, allowsFileSystemRoutes: false)
        for invalid in [Data(), Data([0]), pin + Data([10, 10]), pin + Data([0x31])] {
            XCTAssertThrowsError(try server.configureUnattended(clients: clients, pin: invalid, certificate: der))
        }
        XCTAssertThrowsError(try server.configureUnattended(clients: clients, pin: pin, certificate: der + Data([0])))
        try server.configureUnattended(clients: clients, pin: pin + Data([10]), certificate: der)
        XCTAssertThrowsError(try server.configureUnattended(clients: clients, pin: pin, certificate: der))
    }

    func testRejectsMissingOrInvalidCredentialsAndBrowserRequestsBeforeCardAccess() throws {
        try start(certificate: Fixtures.dummySignerCert)
        for fields: [String] in [[], ["moldSign: DesktopSuiteClient"], ["Authorization: Bearer \(first.uppercased())"],
                       ["Authorization: Bearer \(digest(first))"], ["Authorization: Bearer \(first.dropLast())"],
                       ["Authorization: Basic \(first)"], ["Authorization: Bearer \(first)", "Authorization: Bearer \(second)"]] {
            XCTAssertTrue(try request("/certificates", headers: fields).hasPrefix("HTTP/1.1 403 "))
            XCTAssertTrue(try request("/sign/data", headers: fields, body: document).hasPrefix("HTTP/1.1 403 "))
        }
        for field in ["Origin: https://msign.gov.md", "Origin: null", "Sec-Fetch-Site: same-origin",
                      "Sec-Fetch-Mode: cors", "Sec-Fetch-Dest: empty"] {
            XCTAssertTrue(try request("/certificates", token: first, headers: [field]).hasPrefix("HTTP/1.1 403 "))
            XCTAssertTrue(try request("/sign/data", token: first, headers: [field], body: document).hasPrefix("HTTP/1.1 403 "))
        }
        XCTAssertTrue(try request("/certificates", token: second).hasPrefix("HTTP/1.1 200 "))
    }

    func testRejectsPathsCallerPINsBatchParametersAndOtherCertificates() throws {
        try start(certificate: Fixtures.dummySignerCert)
        for path in ["/sign/pdf", "/sign/file", "/sign/file/verify", "/sign/pdf/verify",
                     "/sign/data?use_pin_session=other", "/sign/data?keep_pin_session=1"] {
            XCTAssertTrue(try request(path, token: first, body: document).hasPrefix("HTTP/1.1 403 "), path)
        }
        for field in ["originalFile", "destinationFile", "use_pin_session", "keep_pin_session"] {
            var body = document
            body[field] = "unsupported"
            XCTAssertTrue(try request("/sign/data", token: first, body: body).hasPrefix("HTTP/1.1 403 "), field)
        }
        for pin in ["", simulatedPIN, NSNull()] as [Any] {
            var body = document
            body["pin"] = pin
            XCTAssertTrue(try request("/sign/data", token: first, body: body).hasPrefix("HTTP/1.1 403 "))
        }
        var body = document
        for der in ["invalid", ChainCerts.mdTrustCA.base64EncodedString()] {
            body["certificate"] = ["certificateBase64": der]
            XCTAssertTrue(try request("/sign/data", token: first, body: body).hasPrefix("HTTP/1.1 403 "))
        }
    }

    private func pollPath(_ created: String) throws -> String {
        XCTAssertTrue(created.hasPrefix("HTTP/1.1 201 "))
        let location = try XCTUnwrap(created.components(separatedBy: "\r\n").first { $0.hasPrefix("Location: ") })
        let base = "Location: http://127.0.0.1:\(port)"
        XCTAssertTrue(location.hasPrefix(base + "/sign/data/PKCS11/"))
        XCTAssertTrue(location.hasSuffix("/Any"))
        return String(location.dropFirst(base.count))
    }

    func testMissingReaderResultIsPrivateToTheSubmittingClient() throws {
        try start(certificate: Fixtures.dummySignerCert)
        let target = try pollPath(request("/sign/data", token: first, body: document))
        XCTAssertTrue(try request(target).hasPrefix("HTTP/1.1 403 "))
        let denied = try request(target, token: second)
        XCTAssertTrue(denied.hasPrefix("HTTP/1.1 404 "))
        XCTAssertTrue(denied.contains("unknown session"))
        XCTAssertTrue(try request(target, token: first).hasPrefix("HTTP/1.1 400 "))
        XCTAssertTrue(try request(target, token: first).hasPrefix("HTTP/1.1 404 "))
    }

    #if canImport(Security)
    private func insert(_ identity: TestIdentity, pin: String) -> SimulatedCardState {
        let state = SimulatedCardState(pin: pin, tries: 3)
        SigningService.shared.readersWithCards = { ["Unattended test reader"] }
        SigningService.shared.transportFactory = { _ in SimulatedCosmoXCard(state: state, identity: identity) }
        return state
    }

    func testOnlySubmittingClientCanCollectSignatureAndEachRequestVerifiesTheConfiguredPIN() throws {
        let identity = TestIdentity.shared
        let card = insert(identity, pin: simulatedPIN)
        try start(certificate: identity.certDER)
        let listing = try request("/certificates", token: first)
        XCTAssertTrue(listing.hasPrefix("HTTP/1.1 200 "))
        XCTAssertTrue(listing.contains(identity.certDER.base64EncodedString()))
        XCTAssertEqual(card.verifyAttempts, 0)

        var body = document
        for (owner, other) in [(first, second), (second, first)] {
            let target = try pollPath(request("/sign/data", token: owner, body: body))
            XCTAssertTrue(try request(target).hasPrefix("HTTP/1.1 403 "))
            XCTAssertTrue(try request(target, token: owner, headers: ["Origin: https://msign.gov.md"]).hasPrefix("HTTP/1.1 403 "))
            XCTAssertTrue(try request(target, token: owner, headers: ["Sec-Fetch-Mode: cors"]).hasPrefix("HTTP/1.1 403 "))
            XCTAssertTrue(try request(target + "?keep_pin_session=1", token: owner).hasPrefix("HTTP/1.1 403 "))
            let foreign = try request(target, token: other)
            XCTAssertTrue(foreign.hasPrefix("HTTP/1.1 404 "))
            XCTAssertTrue(foreign.contains("unknown session"))
            let result = try request(target, token: owner)
            XCTAssertTrue(result.hasPrefix("HTTP/1.1 200 "))
            let json = try XCTUnwrap(result.components(separatedBy: "\r\n\r\n").last)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String])
            let xml = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(payload["base64File"])))
            let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
            XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
            XCTAssertTrue(try request(target, token: owner).hasPrefix("HTTP/1.1 404 "))
            // Exercise both omitted and explicitly matching certificates.
            body["certificate"] = ["certificateBase64": identity.certDER.base64EncodedString()]
        }
        XCTAssertEqual(card.verifyAttempts, 2)
        XCTAssertEqual(card.signedDigestInfos.count, 2)
    }

    func testSwappedCardWithSameHolderCannotReceiveConfiguredPIN() throws {
        let original = TestIdentity.shared
        let card = insert(original, pin: simulatedPIN)
        try start(certificate: original.certDER)
        XCTAssertTrue(try request("/certificates", token: first).contains(original.certDER.base64EncodedString()))
        let replacement = try TestIdentity()
        let other = insert(replacement, pin: simulatedPIN)
        let target = try pollPath(request("/sign/data", token: first, body: document))
        XCTAssertTrue(try request(target, token: first).hasPrefix("HTTP/1.1 400 "))
        XCTAssertEqual(card.verifyAttempts, 0)
        XCTAssertEqual(other.verifyAttempts, 0)
        XCTAssertTrue(other.signedDigestInfos.isEmpty)
        let listing = try request("/certificates", token: first)
        XCTAssertTrue(listing.hasPrefix("HTTP/1.1 200 "))
        XCTAssertFalse(listing.contains(replacement.certDER.base64EncodedString()))
    }

    func testWrongPINLocksOutAllClientsBeforeAnotherVerify() throws {
        let card = insert(.shared, pin: String(repeating: "8", count: 8))
        try start(certificate: TestIdentity.shared.certDER)
        let target = try pollPath(request("/sign/data", token: first, body: document))
        XCTAssertTrue(try request(target, token: first).hasPrefix("HTTP/1.1 400 "))
        XCTAssertEqual(card.verifyAttempts, 1)
        for client in [second, first] {
            let response = try request("/sign/data", token: client, body: document)
            if response.hasPrefix("HTTP/1.1 201 ") {
                XCTAssertTrue(try request(pollPath(response), token: client).hasPrefix("HTTP/1.1 400 "))
            } else {
                XCTAssertTrue(response.hasPrefix("HTTP/1.1 403 "))
            }
        }
        XCTAssertEqual(card.verifyAttempts, 1)
        XCTAssertEqual(card.triesLeft, 2)
        XCTAssertTrue(card.signedDigestInfos.isEmpty)
    }
    #endif
}
