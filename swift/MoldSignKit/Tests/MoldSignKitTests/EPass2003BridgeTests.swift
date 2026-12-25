#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Exercise the portal's POST and long-poll requests with an isolated token and no shared reader.
final class EPass2003BridgeTests: XCTestCase {
    private final class Portal {
        let server: MoldSignServer
        let port: UInt16
        let certificate = TestIdentity.shared.certDER
        let pin: String
        private(set) var connections: [SimulatedEPass2003] = []
        var attempts: Int { connections.reduce(0) { $0 + $1.pinAttempts } }
        var signatures: Int { connections.reduce(0) { $0 + $1.signatures } }

        init(port: UInt16) throws {
            struct Fixture: Decodable { let syntheticPIN: String }
            let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/epass2003.json")
            pin = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).syntheticPIN
            self.port = port
            server = MoldSignServer(tlsP12: nil, httpPort: port, allowsFileSystemRoutes: false)
            let service = SigningService(ePass2003Issuer: certificate)
            service.experimentalTokens = true
            service.readersWithCards = { ["Simulated ePass2003"] }
            service.transportFactory = { [weak self] _ in
                let token = try SimulatedEPass2003()
                self?.connections.append(token)
                return token
            }
            server.bridgeSigningService = service
            server.onLocalCardSigned = { _ in XCTFail("The host must not save an ePass2003 identity or PIN") }
        }

        private func request(_ path: String, body: Data? = nil) throws -> String {
            let response = try PlainHTTP.sendReturningRaw(
                method: body == nil ? "GET" : "POST", url: "http://127.0.0.1:\(port)\(path)", body: body,
                contentType: body == nil ? nil : "application/json", extraHeaders: ["Origin: https://msign.gov.md"], timeout: 30)
            return String(decoding: response, as: UTF8.self)
        }

        func discover() throws {
            let listing = try request("/certificates")
            XCTAssertTrue(listing.hasPrefix("HTTP/1.1 200"))
            XCTAssertTrue(listing.contains(certificate.base64EncodedString()))
            XCTAssertEqual(attempts, 0)
        }

        func sign(certificate der: Data?, websitePIN: String, reusing id: String? = nil) throws -> (session: String, response: String) {
            var fields: [String: Any] = [
                "data": Data("<challenge/>".utf8).base64EncodedString(), "contentType": "Xml",
                "signFormat": "XAdES-BES", "signatureType": "Embedded", "algorithm": "SHA-1", "pin": websitePIN,
            ]
            if let der { fields["certificate"] = ["certificateBase64": der.base64EncodedString()] }
            let path = "/sign/data" + (id.map { "?use_pin_session=" + $0 } ?? "")
            let created = try request(path, body: JSONSerialization.data(withJSONObject: fields))
            XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"))
            let location = try XCTUnwrap(BridgeWireFormat.headerValue(created, "Location"))
            let target = try XCTUnwrap(URL(string: location))
            let session = try XCTUnwrap(BridgeWireFormat.headerValue(created, "sessionId"))
            return (session, try request(target.path + "?keep_pin_session=1"))
        }
    }

    func testNativeConsentOverridesTheWebsiteAndCannotBeReused() throws {
        let portal = try Portal(port: 28870)
        let certificate = portal.certificate, pin = portal.pin
        var prompts = 0
        portal.server.authorize = { request in
            XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
            XCTAssertEqual(request.certificateSHA1, certificate.sha1().hexString.lowercased())
            prompts += 1
            switch prompts {
            case 1: return .allow(pin: pin, certificateSHA1: request.certificateSHA1)
            case 2: return .allow(pin: "wrong", certificateSHA1: request.certificateSHA1)
            default: return .deny
            }
        }
        try portal.server.start()
        defer { portal.server.stop() }
        try portal.discover()
        let first = try portal.sign(certificate: certificate, websitePIN: "wrong")
        XCTAssertTrue(first.response.hasPrefix("HTTP/1.1 200"))
        let body = try XCTUnwrap(first.response.components(separatedBy: "\r\n\r\n").last)
        let result = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(body.utf8))["base64File"] as? String)
        let xml = try XCTUnwrap(Data(base64Encoded: result))
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains("xmldsig#rsa-sha1"))
        XCTAssertEqual(portal.attempts, 1)

        // A kept session and a correct website PIN cannot override a wrong native entry.
        let second = try portal.sign(certificate: certificate, websitePIN: pin, reusing: first.session)
        XCTAssertTrue(second.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 2)
        XCTAssertEqual(portal.attempts, 2)
        let third = try portal.sign(certificate: certificate, websitePIN: pin, reusing: second.session)
        XCTAssertTrue(third.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 3)
        XCTAssertEqual(portal.attempts, 2, "A native denial must stop before the next PIN attempt")
        XCTAssertEqual(portal.signatures, 1)
        XCTAssertTrue(portal.connections.allSatisfy { $0.pinAttempts <= 1 && $0.powerCycles == 0 && $0.disconnected })
    }

    func testExplicitCertificateAndNativePINAreBothRequired() throws {
        let portal = try Portal(port: 28872)
        let certificate = portal.certificate, pin = portal.pin
        portal.server.authorize = { request in
            if request.certificateSHA1 != nil {
                XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
                return .allow(pin: nil, certificateSHA1: request.certificateSHA1)
            }
            return .allow(pin: pin, certificateSHA1: certificate.sha1().hexString.lowercased())
        }
        try portal.server.start()
        defer { portal.server.stop() }
        try portal.discover()
        let missingNativePIN = try portal.sign(certificate: certificate, websitePIN: pin)
        XCTAssertTrue(missingNativePIN.response.hasPrefix("HTTP/1.1 400"))
        let missingDER = try portal.sign(certificate: nil, websitePIN: pin)
        XCTAssertTrue(missingDER.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(portal.attempts, 0)
        XCTAssertEqual(portal.signatures, 0)
    }

    func testWebsiteCannotIntroduceATokenIdentityBeforeLocalDiscovery() throws {
        let portal = try Portal(port: 28874)
        let certificate = portal.certificate, pin = portal.pin
        portal.server.authorize = { request in
            XCTAssertFalse(request.isEPass2003)
            return .allow(pin: pin, certificateSHA1: certificate.sha1().hexString.lowercased())
        }
        try portal.server.start()
        defer { portal.server.stop() }
        let result = try portal.sign(certificate: certificate, websitePIN: pin)
        XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(portal.attempts, 0)
        XCTAssertEqual(portal.signatures, 0)
    }
}
#endif
