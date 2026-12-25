#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Exercise the portal's POST and long-poll requests with an isolated token and no shared reader.
final class EPass2003BridgeTests: XCTestCase {
    private final class Portal {
        let server: MoldSignServer
        let port: UInt16
        private let desktop: Bool
        let certificate = TestIdentity.shared.certDER
        let pin: String
        var attachedIdentities: [TestIdentity]
        private(set) var connections: [SimulatedEPass2003] = []
        var attempts: Int { connections.reduce(0) { $0 + $1.pinAttempts } }
        var signatures: Int { connections.reduce(0) { $0 + $1.signatures } }

        init(port: UInt16, identities: [TestIdentity] = [.shared], desktop: Bool = false) throws {
            struct Fixture: Decodable { let syntheticPIN: String }
            let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/epass2003.json")
            pin = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).syntheticPIN
            self.port = port
            self.desktop = desktop
            attachedIdentities = identities
            server = MoldSignServer(tlsP12: nil, httpPort: port, allowsFileSystemRoutes: desktop,
                                    allowsLegacyDesktopClient: desktop)
            let service = SigningService(ePass2003Issuers: identities.map(\.certDER))
            service.experimentalTokens = true
            service.readersWithCards = { ["Simulated ePass2003"] }
            service.transportFactory = { [weak self] _ in
                guard let self else { throw CardError.noCard }
                let token = try SimulatedEPass2003(identities: self.attachedIdentities, includeMap: true) {
                    $0.reverseDirectory = !self.connections.isEmpty
                }
                self.connections.append(token)
                return token
            }
            server.bridgeSigningService = service
            server.onLocalCardSigned = { _ in XCTFail("The host must not save an ePass2003 identity or PIN") }
        }

        private func request(_ path: String, body: Data? = nil, contentType: String = "application/json") throws -> String {
            let response = try PlainHTTP.sendReturningRaw(
                method: body == nil ? "GET" : "POST", url: "http://127.0.0.1:\(port)\(path)", body: body,
                contentType: body == nil ? nil : contentType,
                extraHeaders: [desktop ? "moldSign: DesktopSuiteClient" : "Origin: https://msign.gov.md"], timeout: 30)
            return String(decoding: response, as: UTF8.self)
        }

        func discover() throws {
            let listing = try request(desktop ? "/certificates?private_only=true" : "/certificates")
            XCTAssertTrue(listing.hasPrefix("HTTP/1.1 200"))
            let json = try XCTUnwrap(listing.components(separatedBy: "\r\n\r\n").last)
            let models = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(json.utf8))["certificateModel"] as? [[String: Any]])
            XCTAssertEqual(models.count, attachedIdentities.count)
            for model in models {
                let encoded = try XCTUnwrap(model["certificateBase64"] as? String)
                let der = try XCTUnwrap(Data(base64Encoded: encoded))
                let prefix = "SHA-256 \(der.sha256().hexString.prefix(16))"
                for field in ["certificateName", "label"] {
                    XCTAssertTrue(try XCTUnwrap(model[field] as? String).contains(prefix))
                }
            }
            XCTAssertEqual(Set(models.compactMap { $0["certificateBase64"] as? String }),
                           Set(attachedIdentities.map { $0.certDER.base64EncodedString() }))
            XCTAssertEqual(attempts, 0)
        }

        func sign(certificate der: Data?, websitePIN: String, reusing id: String? = nil) throws -> (session: String?, response: String) {
            try sign(selection: der.map { ["certificateBase64": $0.base64EncodedString()] },
                     websitePIN: websitePIN, reusing: id)
        }

        func sign(selection: [String: String]?, websitePIN: String, file: URL? = nil,
                  reusing id: String? = nil) throws -> (session: String?, response: String) {
            let suffix = id.map { "?use_pin_session=" + $0 } ?? ""
            let created: String
            if let file {
                let fields = (selection ?? [:]).map { "<\($0.key)>\(BridgeWireFormat.xmlEsc($0.value))</\($0.key)>" }.joined()
                let xml = """
                <SignFileInputModel><filesToSign>\(BridgeWireFormat.xmlEsc(file.path))</filesToSign>
                <signFormat>XAdES-BES</signFormat><type>Embedded</type><signAlgorithm>SHA-1</signAlgorithm>
                <certificate>\(fields)</certificate><pin>\(BridgeWireFormat.xmlEsc(websitePIN))</pin></SignFileInputModel>
                """
                created = try request("/sign/file" + suffix, body: Data(xml.utf8), contentType: "application/xml")
            } else {
                var fields: [String: Any] = [
                    "data": Data("<challenge/>".utf8).base64EncodedString(), "contentType": "Xml",
                    "signFormat": "XAdES-BES", "signatureType": "Embedded", "algorithm": "SHA-1", "pin": websitePIN,
                ]
                fields["certificate"] = selection
                created = try request("/sign/data" + suffix, body: JSONSerialization.data(withJSONObject: fields))
            }
            if created.hasPrefix("HTTP/1.1 400") { return (nil, created) }
            XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"))
            let location = try XCTUnwrap(BridgeWireFormat.headerValue(created, "Location"))
            let target = try XCTUnwrap(URL(string: location))
            let session = try XCTUnwrap(BridgeWireFormat.headerValue(created, "sessionId"))
            return (session, try request(target.path + "?keep_pin_session=1"))
        }
    }

    private func verifiedSigner(_ response: String) throws -> String {
        XCTAssertTrue(response.hasPrefix("HTTP/1.1 200"))
        let body = try XCTUnwrap(response.components(separatedBy: "\r\n\r\n").last)
        let result = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(body.utf8))["base64File"] as? String)
        return try verifiedSigner(xml: XCTUnwrap(Data(base64Encoded: result)))
    }

    private func verifiedSigner(xml: Data) throws -> String {
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains("xmldsig#rsa-sha1"))
        return report.signer
    }

    func testDesktopSelectorsMustAgreeWithThePortalCertificate() throws {
        let der = TestIdentity.shared.certDER
        let id = der.sha1().hexString
        let model = ["certificateBase64": der.base64EncodedString(), "certificateId": id.lowercased()]
        XCTAssertNil(try BridgeWireFormat.signingCertificate(json: ["certificate": ["certificateBase64": ""]]))
        XCTAssertThrowsError(try BridgeWireFormat.signingCertificate(json: ["certificateBase64": ""]))
        XCTAssertEqual(try BridgeWireFormat.signingCertificate(json: model), der)
        XCTAssertEqual(try BridgeWireFormat.signingCertificate(json: [
            "certificate": model, "certificateId": id.uppercased()
        ]), der)
        for other: [String: Any] in [
            ["certificateId": ""], ["certificateId": false], ["certificateId": NSNull()],
            ["certificateBase64": "%%%"], ["certificateBase64": ChainCerts.mdQSign.base64EncodedString()]
        ] {
            var request = other
            request["certificate"] = model
            XCTAssertThrowsError(try BridgeWireFormat.signingCertificate(json: request))
        }
        for field in ["<certificateId>missing end", "<certificateId>1</certificateId><certificateId>2</certificateId>",
                      "<certificateBase64><value/></certificateBase64>"] {
            XCTAssertThrowsError(try BridgeWireFormat.signingCertificate(json: [:], xml: Data(field.utf8)))
        }
    }

    func testRejectsMalformedJSONSelectionBeforeConsentOrSessionReuse() throws {
        try checkSelections(port: 28878, file: nil)
    }

    func testRejectsMalformedXMLSelectionBeforeConsentOrSessionReuse() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("challenge.xml")
        try Data("<challenge/>".utf8).write(to: file)
        try checkSelections(port: 28880, file: file)
    }

    private func checkSelections(port: UInt16, file: URL?) throws {
        let second = try TestIdentity(commonName: "SECOND HOLDER")
        let portal = try Portal(port: port, identities: [.shared, second], desktop: file != nil)
        let pin = portal.pin, der = second.certDER
        let id = der.sha1().hexString.lowercased()
        let firstID = portal.certificate.sha1().hexString.lowercased()
        let valid = ["certificateId": id, "certificateBase64": der.base64EncodedString()]
        let invalid: [(String, [String: String])] = [
            ("invalid base64", ["certificateBase64": "%%%"]),
            ("truncated certificate", ["certificateBase64": Data(der.dropLast()).base64EncodedString()]),
            ("ID only", ["certificateId": id]),
            ("conflicting ID", ["certificateId": firstID, "certificateBase64": der.base64EncodedString()]),
        ]
        var prompts = 0
        portal.server.authorize = { request in
            prompts += 1
            XCTAssertTrue(request.requiresNativePIN && request.isEPass2003)
            XCTAssertEqual(request.tokenCertificateDER, der)
            return .allow(pin: pin, certificateSHA1: id)
        }
        try portal.server.start()
        defer { portal.server.stop() }
        try portal.discover()

        func rejectInvalidSelections(reusing session: String?) throws {
            let connections = portal.connections.count
            let expected = session == nil ? 0 : 1
            for (reason, selection) in invalid {
                let result = try portal.sign(selection: selection, websitePIN: pin, file: file, reusing: session)
                XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"), reason)
                XCTAssertEqual(prompts, expected, reason)
                XCTAssertEqual(portal.connections.count, connections, reason)
                XCTAssertEqual(portal.attempts, expected, reason)
                XCTAssertEqual(portal.signatures, expected, reason)
                if let file { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + ".xades"), reason) }
            }
        }

        try rejectInvalidSelections(reusing: nil)
        let signed = try portal.sign(selection: valid, websitePIN: "wrong", file: file)
        XCTAssertTrue(signed.response.hasPrefix("HTTP/1.1 200"))
        if let file {
            let output = file.appendingPathExtension("xades")
            XCTAssertEqual(try verifiedSigner(xml: Data(contentsOf: output)), "SECOND HOLDER")
            try FileManager.default.removeItem(at: output)
        } else {
            XCTAssertEqual(try verifiedSigner(signed.response), "SECOND HOLDER")
        }
        XCTAssertEqual(portal.connections.last?.selectedHandle, 0xA040)
        try rejectInvalidSelections(reusing: XCTUnwrap(signed.session))
    }

    func testPortalUsesTheSelectedSecondKeyAndNeverSubstitutesTheFirst() throws {
        let second = try TestIdentity(commonName: "SECOND HOLDER")
        let portal = try Portal(port: 28876, identities: [.shared, second])
        let secondDER = second.certDER, pin = portal.pin
        let firstID = portal.certificate.sha1().hexString.lowercased()
        var approvedID = secondDER.sha1().hexString.lowercased()
        portal.server.authorize = { request in
            XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
            XCTAssertEqual(request.tokenCertificateDER, secondDER)
            XCTAssertEqual(request.tokenReader, "Simulated ePass2003")
            return .allow(pin: pin, certificateSHA1: approvedID)
        }
        try portal.server.start()
        defer { portal.server.stop() }
        try portal.discover()
        let signed = try portal.sign(certificate: secondDER, websitePIN: "wrong")
        XCTAssertEqual(try verifiedSigner(signed.response), "SECOND HOLDER")
        XCTAssertEqual(portal.connections.last?.selectedHandle, 0xA040)
        XCTAssertEqual(portal.attempts, 1)

        approvedID = firstID
        let mismatched = try portal.sign(certificate: secondDER, websitePIN: pin)
        XCTAssertTrue(mismatched.response.hasPrefix("HTTP/1.1 400"))
        approvedID = secondDER.sha1().hexString.lowercased()
        portal.attachedIdentities = [.shared]
        let removed = try portal.sign(certificate: secondDER, websitePIN: pin)
        XCTAssertTrue(removed.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(portal.attempts, 1)
        XCTAssertEqual(portal.signatures, 1)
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
        XCTAssertEqual(try verifiedSigner(first.response), "TEST SEMNATAR")
        XCTAssertEqual(portal.attempts, 1)

        // A kept session and a correct website PIN cannot override a wrong native entry.
        let second = try portal.sign(certificate: certificate, websitePIN: pin, reusing: XCTUnwrap(first.session))
        XCTAssertTrue(second.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 2)
        XCTAssertEqual(portal.attempts, 2)
        let third = try portal.sign(certificate: certificate, websitePIN: pin, reusing: XCTUnwrap(second.session))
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
