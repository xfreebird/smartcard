#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// Exercise the portal's POST and long-poll requests with an isolated token and no shared reader.
final class EPass2003BridgeTests: XCTestCase {
    private final class Portal {
        let server: MoldSignServer
        let port: UInt16
        private let desktop: Bool
        var origin = "https://msign.gov.md"
        let certificate: Data
        let pin: String
        var attachedIdentities: [TestIdentity]
        private(set) var connections: [SimulatedEPass2003] = []
        var attempts: Int { connections.reduce(0) { $0 + $1.pinAttempts } }
        var signatures: Int { connections.reduce(0) { $0 + $1.signatures } }

        init(identities: [TestIdentity] = [.shared], desktop: Bool = false,
             mpassProvider: IDPrimeMPassProvider? = nil) throws {
            struct Fixture: Decodable { let syntheticPIN: String }
            let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/epass2003.json")
            pin = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).syntheticPIN
            port = try LoopbackHTTPServer.freePort()
            self.desktop = desktop
            certificate = identities[0].certDER
            attachedIdentities = identities
            server = MoldSignServer(tlsP12: nil, httpPort: port, allowsFileSystemRoutes: desktop,
                                    allowsLegacyDesktopClient: desktop)
            let service = SigningService(tokenIssuers: identities.map(\.certDER), mpassProvider: mpassProvider)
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
            server.onLocalCardSigned = { _ in XCTFail("The host must not save a USB token identity or PIN") }
        }

        private func request(_ path: String, body: Data? = nil, contentType: String = "application/json") throws -> String {
            let response = try PlainHTTP.sendReturningRaw(
                method: body == nil ? "GET" : "POST", url: "http://127.0.0.1:\(port)\(path)", body: body,
                contentType: body == nil ? nil : contentType,
                extraHeaders: [desktop ? "moldSign: DesktopSuiteClient" : "Origin: \(origin)"], timeout: 30)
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

        func names() throws -> [String] {
            let json = try XCTUnwrap(request("/certificates").components(separatedBy: "\r\n\r\n").last)
            let models = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(json.utf8))["certificateModel"] as? [[String: Any]])
            return models.compactMap { $0["certificateName"] as? String }
        }

        func sign(certificate der: Data?, websitePIN: String, reusing id: String? = nil) throws -> (session: String?, response: String) {
            try sign(selection: der.map { ["certificateBase64": $0.base64EncodedString()] },
                     websitePIN: websitePIN, reusing: id)
        }

        func sign(selection: [String: String]?, websitePIN: String?, file: URL? = nil,
                  additionalFile: URL? = nil, algorithm: String = "SHA-1",
                  content: String = "Xml", format: String = "XAdES-BES", type: String = "Embedded",
                  reusing id: String? = nil) throws -> (session: String?, response: String) {
            let suffix = id.map { "?use_pin_session=" + $0 } ?? ""
            let created: String
            if let file {
                let fields = (selection ?? [:]).map { "<\($0.key)>\(BridgeWireFormat.xmlEsc($0.value))</\($0.key)>" }.joined()
                let files = [file, additionalFile].compactMap { $0 }.map { "<filesToSign>\(BridgeWireFormat.xmlEsc($0.path))</filesToSign>" }.joined()
                let xml = """
                <SignFileInputModel>\(files)
                <signFormat>XAdES-BES</signFormat><type>Embedded</type><signAlgorithm>\(algorithm)</signAlgorithm>
                <certificate>\(fields)</certificate><pin>\(BridgeWireFormat.xmlEsc(websitePIN ?? ""))</pin></SignFileInputModel>
                """
                created = try request("/sign/file" + suffix, body: Data(xml.utf8), contentType: "application/xml")
            } else {
                var fields: [String: Any] = [
                    "data": Data("<challenge/>".utf8).base64EncodedString(), "contentType": content,
                    "signFormat": format, "signatureType": type, "algorithm": algorithm,
                ]
                fields["pin"] = websitePIN
                fields["certificate"] = selection
                created = try request("/sign/data" + suffix, body: JSONSerialization.data(withJSONObject: fields))
            }
            if created.hasPrefix("HTTP/1.1 400") { return (nil, created) }
            XCTAssertTrue(created.hasPrefix("HTTP/1.1 201"))
            XCTAssertTrue(created.hasSuffix("\r\n\r\n"))
            XCTAssertEqual(BridgeWireFormat.headerValue(created, "Content-Length"), "0")
            let location = try XCTUnwrap(BridgeWireFormat.headerValue(created, "Location"))
            let target = try XCTUnwrap(URL(string: location))
            XCTAssertNotNil(target.scheme)
            XCTAssertNotNil(target.host)
            let session = try XCTUnwrap(BridgeWireFormat.headerValue(created, "sessionId"))
            return (session, try request(target.path + "?keep_pin_session=1"))
        }
    }

    private func start(_ portal: Portal) throws {
        try portal.server.start()
        addTeardownBlock { portal.server.stop() }
        // NWListener binds asynchronously. The sandboxed bridge has no /hello route.
        // A CORS preflight works in both modes without discovering a certificate or signing.
        let deadline = DispatchTime.now() + .seconds(3)
        while true {
            do {
                let response = try PlainHTTP.sendReturningRaw(
                    method: "OPTIONS", url: "http://127.0.0.1:\(portal.port)/certificates",
                    body: nil, contentType: nil, extraHeaders: ["Origin: https://msign.gov.md"], timeout: 0.5)
                let headers = String(decoding: response, as: UTF8.self)
                guard headers.hasPrefix("HTTP/1.1 200 "), headers.contains("Access-Control-Allow-Methods:") else {
                    throw POSIXError(.EPROTO)
                }
                return
            } catch TrustServices.NetworkError.transport where DispatchTime.now() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    private func verifiedSigner(_ response: String, digest: XAdESSigner.DigestAlgorithm = .sha1) throws -> String {
        XCTAssertTrue(response.hasPrefix("HTTP/1.1 200"))
        let body = try XCTUnwrap(response.components(separatedBy: "\r\n\r\n").last)
        let result = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(body.utf8))["base64File"] as? String)
        return try verifiedSigner(xml: XCTUnwrap(Data(base64Encoded: result)), digest: digest)
    }

    private func verifiedSigner(xml: Data, digest: XAdESSigner.DigestAlgorithm = .sha1) throws -> String {
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid && report.contentIntact)
        XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains(digest.signatureURI))
        return report.signer
    }

    #if os(macOS)
    func testListingNamesTheCompanyLikeTheVendorServer() throws {
        let issued = "\"EXEMPLU\" S.R.L. 1234567890123"
        let company = try TestIdentity(commonName: "TEST COMPANIE", organization: issued)
        let summary = SigningService.CertificateSummary(der: company.certDER)
        XCTAssertEqual(summary.organization, issued)
        XCTAssertEqual(summary.organizationName, "\"EXEMPLU\" S.R.L.")
        XCTAssertNil(SigningService.CertificateSummary(der: TestIdentity.shared.certDER).organization)

        let portal = try Portal(identities: [company, .shared])
        try start(portal)
        let names = try portal.names()
        XCTAssertEqual(names.count, 2)
        XCTAssertTrue(names.contains { $0.hasPrefix("TEST COMPANIE") && $0.contains(" (\(issued)) (") })
        XCTAssertTrue(names.contains { $0.hasPrefix("TEST SEMNATAR") && $0.contains(" (null) (") })
        XCTAssertEqual(portal.attempts, 0)
    }

    func testCryptoMateBridgeRequiresFreshNativeConsentForEachSHA256Signature() throws {
        final class Client: SafeNetClientProvider {
            let identity: TestIdentity
            let password = String(repeating: "Ab!", count: 4)
            var tokenBinding: Int? = 1
            var submissions = 0
            init(_ identity: TestIdentity) { self.identity = identity }
            func certificates(reader: String) throws -> [Data] { [identity.certDER] }
            func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data {
                XCTAssertEqual(reader, "Simulated IDPrime")
                XCTAssertEqual(certificate, identity.certDER)
                XCTAssertTrue(pin == password)
                submissions += 1
                return identity.sign(digestInfo: digestInfo)
            }
        }
        let identity = try TestIdentity(signing: true)
        let portal = try Portal(identities: [identity])
        let client = Client(identity)
        let selection = ["certificateBase64": identity.certDER.base64EncodedString()]
        let transport = SimulatedIDPrime(certificates: [])
        transport.atr = Data(hex: "3BBE96000041052000A1B2C3D4E5F600009000")
        let service = SigningService(tokenIssuers: [identity.certDER], clientFamily: .cryptoMate64,
                                     provider: client, currentATR: { _ in transport.atr })
        service.experimentalTokens = true
        service.cryptoMateClientEnabled = true
        service.safeNetClientEnabled = true
        service.readersWithCards = { [transport.readerName] }
        service.transportFactory = { _ in transport }
        portal.server.bridgeSigningService = service
        var prompts = 0
        portal.server.authorize = { request in
            prompts += 1
            XCTAssertTrue(request.isUSBToken && request.isCryptoMateClient && request.requiresNativePIN)
            XCTAssertFalse(request.isSafeNetClient || request.isEPass2003 || request.isIDPrime || request.usesSignaturePIN)
            XCTAssertEqual(request.tokenReader, transport.readerName)
            XCTAssertEqual(request.tokenCertificateDER, identity.certDER)
            if prompts == 3 { client.tokenBinding = 2 }
            return .allow(pin: prompts == 2 ? "bad" : client.password, certificateSHA1: request.certificateSHA1)
        }
        try start(portal)
        try portal.discover()
        let unsupported = try portal.sign(selection: selection, websitePIN: client.password, algorithm: "SHA-1")
        XCTAssertTrue(unsupported.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 0)
        let first = try portal.sign(selection: selection, websitePIN: "wrong", algorithm: "SHA-256")
        XCTAssertEqual(try verifiedSigner(first.response, digest: .sha256), "TEST SEMNATAR")
        let again = try portal.sign(selection: selection, websitePIN: client.password, algorithm: "SHA-256",
                                    reusing: XCTUnwrap(first.session))
        XCTAssertTrue(again.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 2)
        // Only the provider's token serial changes during consent. The reader, family, ATR and DER stay put.
        let replaced = try portal.sign(selection: selection, websitePIN: "", algorithm: "SHA-256")
        XCTAssertTrue(replaced.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 3)
        XCTAssertEqual(client.submissions, 1)
        client.tokenBinding = 1
        transport.atr = Data(hex: "3BD5180081313A7D8073C8211030")
        let swapped = try portal.sign(selection: selection, websitePIN: "", algorithm: "SHA-256")
        XCTAssertTrue(swapped.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(client.submissions, 1)
        XCTAssertEqual(transport.calls, 0)
    }
    #endif

    private final class MPassFixture: IDPrimeMPassProvider {
        let identity: TestIdentity
        var bindingValue = Data([1])
        var calls = 0
        var bindingChecks = 0
        var damaged = false
        var isReleased: () -> Bool = { false }
        var afterSigning: () -> Void = {}

        init(_ identity: TestIdentity) { self.identity = identity }

        func binding(reader: String, certificate: Data) throws -> Data {
            bindingChecks += 1
            XCTAssertTrue(isReleased())
            XCTAssertEqual(reader, "Simulated IDPrime")
            XCTAssertEqual(certificate, identity.certDER)
            return bindingValue
        }

        func sign(digestInfo: Data, certificate: Data, pin: String, reader: String, binding: Data,
                  stillAuthorized: () -> Bool) throws -> Data {
            XCTAssertTrue(isReleased())
            XCTAssertEqual(reader, "Simulated IDPrime")
            XCTAssertEqual(certificate, identity.certDER)
            XCTAssertEqual(binding, bindingValue)
            XCTAssertTrue(stillAuthorized())
            XCTAssertEqual(PhoneSignerDigestPolicy.algorithm(of: digestInfo), .sha1)
            XCTAssertTrue(pin == SimulatedIDPrime.pin)
            calls += 1
            var signature = identity.sign(digestInfo: digestInfo)
            if damaged { signature[0] ^= 1 }
            afterSigning()
            return signature
        }
    }

    /// The loopback TSA returns a fixed test token. Verify the outbound imprint separately.
    private func checkMPassResponse(_ response: String, tsa: LoopbackTimestampAuthority) throws {
        XCTAssertEqual(try verifiedSigner(response, digest: .sha1), "TEST SEMNATAR")
        let body = try XCTUnwrap(response.components(separatedBy: "\r\n\r\n").last)
        let encoded = try XCTUnwrap(BridgeWireFormat.parseJSON(Data(body.utf8))["base64File"] as? String)
        let xml = String(decoding: try XCTUnwrap(Data(base64Encoded: encoded)), as: UTF8.self)
        let challenge = Data("<challenge/>".utf8).base64EncodedString()
        XCTAssertTrue(xml.contains(">\(challenge)</ds:Object>"))
        XCTAssertTrue(xml.contains("<xades:EncapsulatedTimeStamp "))
        let start = try XCTUnwrap(xml.range(of: "<ds:SignatureValue "))
        let end = try XCTUnwrap(xml.range(of: "</ds:SignatureValue>", range: start.upperBound..<xml.endIndex))
        let canonical = "<ds:SignatureValue xmlns:ds=\"http://www.w3.org/2000/09/xmldsig#\" " +
            xml[start.upperBound..<end.upperBound]
        let request = TimestampRequest.build(messageBytes: Data(canonical.utf8).sha256())
        XCTAssertEqual(tsa.requests.count, 1)
        let received = try XCTUnwrap(tsa.requests.first)
        XCTAssertEqual(Data(received.suffix(request.count)), request)
    }

    func testMPassEPass2003SignsThePortalChallengeWithoutAnInstalledClient() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let portal = try Portal(identities: [identity], mpassProvider: provider)
        portal.origin = "https://mpass.gov.md"
        let service = portal.server.bridgeSigningService
        service.experimentalTokens = false
        service.safeNetMPassEnabled = true
        let pin = portal.pin
        var approvals = 0
        var approved: UUID?
        let completed = expectation(description: "The host can commit the exact authorized credential")
        portal.server.onSignResult = { request, error in
            XCTAssertNil(error)
            XCTAssertEqual(request.approvalID, approved)
            XCTAssertEqual(request.signedCertificateDER, identity.certDER)
            completed.fulfill()
        }
        portal.server.authorize = { request in
            XCTAssertNil(request.signedCertificateDER)
            approved = request.approvalID
            XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
            XCTAssertFalse(request.usesIDPrimeMPassProvider || request.pinIncluded || request.isIDPrime)
            XCTAssertEqual(request.tokenCertificateDER, identity.certDER)
            XCTAssertEqual(request.origin, "https://mpass.gov.md")
            XCTAssertNil(request.batchSession)
            approvals += 1
            return .allow(pin: pin, certificateSHA1: request.certificateSHA1)
        }
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        try start(portal)
        try portal.discover()
        let result = try portal.sign(selection: ["certificateBase64": identity.certDER.base64EncodedString()],
                                     websitePIN: nil, content: "Text", format: "XAdES-T")
        try checkMPassResponse(result.response, tsa: tsa)
        wait(for: [completed], timeout: 3)
        XCTAssertEqual(approvals, 1)
        XCTAssertEqual(portal.attempts, 1)
        XCTAssertEqual(portal.signatures, 1)
        XCTAssertEqual(provider.bindingChecks, 0)
        XCTAssertEqual(provider.calls, 0)
    }

    #if os(macOS) || os(Linux)
    func testMPassNativeIDPrimeSignsThePortalChallengeWithoutAnInstalledClient() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let portal = try Portal(identities: [identity], mpassProvider: provider)
        portal.origin = "https://mpass.gov.md"
        let service = portal.server.bridgeSigningService
        service.experimentalTokens = false
        service.safeNetMPassEnabled = true
        var tokens = [SimulatedIDPrime]()
        service.readersWithCards = { ["Simulated IDPrime"] }
        service.transportFactory = { _ in
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: false, profile: .md940)
            token.isLocalReader = true
            tokens.append(token)
            return token
        }
        let pin = SimulatedIDPrime.pin
        var approvals = 0
        let completed = expectation(description: "The native md940 SHA-1 MPass login completes")
        portal.server.onSignResult = { request, error in
            XCTAssertNil(error)
            XCTAssertEqual(request.signedCertificateDER, identity.certDER)
            XCTAssertTrue(request.usesNativeIDPrimeMPass)
            XCTAssertFalse(request.usesIDPrimeMPassProvider)
            completed.fulfill()
        }
        portal.server.authorize = { request in
            XCTAssertTrue(request.isIDPrime && request.requiresNativePIN)
            XCTAssertTrue(request.usesNativeIDPrimeMPass)
            XCTAssertFalse(request.usesIDPrimeMPassProvider || request.usesSignaturePIN || request.pinIncluded)
            XCTAssertEqual(request.tokenCertificateDER, identity.certDER)
            XCTAssertEqual(request.origin, "https://mpass.gov.md")
            XCTAssertNil(request.batchSession)
            approvals += 1
            return .allow(pin: pin, certificateSHA1: request.certificateSHA1)
        }
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        try start(portal)
        try portal.discover()
        let result = try portal.sign(selection: ["certificateBase64": identity.certDER.base64EncodedString()],
                                     websitePIN: nil, content: "Text", format: "XAdES-T")
        try checkMPassResponse(result.response, tsa: tsa)
        wait(for: [completed], timeout: 3)
        XCTAssertEqual(approvals, 1)
        XCTAssertEqual(provider.bindingChecks, 0)
        XCTAssertEqual(provider.calls, 0)
        XCTAssertTrue(tokens.contains { $0.signatures == 1 && $0.pinAttempts == 1 })
        // The captured native SHA-1 wire contract: MSE algorithm reference 0x02.
        XCTAssertTrue(tokens.contains { $0.signingCommands.contains(Data(hex: "002241B606800102840155")) })
    }

    func testMPassNativeIDPrimeRefusedBeforeConsentWhenGateOff() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let portal = try Portal(identities: [identity], mpassProvider: provider)
        portal.origin = "https://mpass.gov.md"
        let service = portal.server.bridgeSigningService
        service.experimentalTokens = false
        service.safeNetMPassEnabled = false
        var tokens = [SimulatedIDPrime]()
        service.readersWithCards = { ["Simulated IDPrime"] }
        service.transportFactory = { _ in
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: false, profile: .md940)
            token.isLocalReader = true
            tokens.append(token)
            return token
        }
        portal.server.authorize = { _ in XCTFail("Gate-off MPass reached consent"); return .deny }
        try start(portal)
        try portal.discover()
        let result = try portal.sign(selection: ["certificateBase64": identity.certDER.base64EncodedString()],
                                     websitePIN: nil, content: "Text", format: "XAdES-T")
        XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(provider.calls, 0)
        XCTAssertTrue(tokens.allSatisfy { $0.pinAttempts == 0 && $0.signatures == 0 })
    }
    #endif

    #if os(iOS)
    func testMPassOnMobileRefusesSafeNetWithoutEnteringTheDesktopOrPINFlow() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let portal = try Portal(identities: [identity], mpassProvider: provider)
        portal.origin = "https://mpass.gov.md"
        let service = portal.server.bridgeSigningService
        service.safeNetMPassEnabled = true
        var tokens = [SimulatedIDPrime]()
        service.readersWithCards = { ["Simulated IDPrime"] }
        service.transportFactory = { _ in
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: false, profile: .md940)
            token.isLocalReader = true
            tokens.append(token)
            return token
        }
        portal.server.authorize = { _ in XCTFail("Unsupported mobile operation reached consent"); return .deny }
        try start(portal)
        try portal.discover()
        let result = try portal.sign(selection: ["certificateBase64": identity.certDER.base64EncodedString()],
                                     websitePIN: nil, content: "Text", format: "XAdES-T")
        XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertTrue(result.response.contains("No PIN was sent"))
        XCTAssertFalse(result.response.contains("Authentication Client"))
        XCTAssertEqual(provider.bindingChecks, 0)
        XCTAssertEqual(provider.calls, 0)
        XCTAssertTrue(tokens.allSatisfy { $0.pinAttempts == 0 && $0.signatures == 0 })
    }
    #else
    func testMPassApprovalIsSingleUseEvenWhenRevokedOrRejected() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let service = SigningService(tokenIssuers: [identity.certDER], mpassProvider: provider)
        var tokens = [SimulatedIDPrime]()
        service.transportFactory = { _ in
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: false, profile: .md940)
            token.isLocalReader = true
            tokens.append(token)
            return token
        }
        service.safeNetMPassEnabled = true
        provider.isReleased = { tokens.last?.disconnected == true }
        let info = XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("synthetic".utf8))
        var approved = true
        func prepare() throws -> IDPrimeMPassSelection {
            try service.prepareIDPrimeMPass(reader: "Simulated IDPrime", certificate: identity.certDER)
        }
        func use(_ selection: IDPrimeMPassSelection, _ digest: Data) throws -> Data {
            try service.signIDPrimeMPass(digest, selection: selection, pin: SimulatedIDPrime.pin) { approved }
        }
        let malformed = try prepare()
        XCTAssertThrowsError(try use(malformed, Data(info.dropLast())))
        XCTAssertThrowsError(try use(malformed, info))
        XCTAssertEqual(provider.calls, 0)
        let revoked = try prepare()
        provider.afterSigning = { approved = false }
        XCTAssertThrowsError(try use(revoked, info)) { XCTAssertTrue($0 is CancellationError) }
        approved = true
        XCTAssertThrowsError(try use(revoked, info))
        XCTAssertEqual(provider.calls, 1)
        provider.afterSigning = {}
        let valid = try prepare()
        XCTAssertFalse(try use(valid, info).isEmpty)
        XCTAssertThrowsError(try use(valid, info))
        XCTAssertEqual(provider.calls, 2)
        XCTAssertTrue(tokens.allSatisfy { $0.pinAttempts == 0 && $0.signatures == 0 && $0.disconnected })
    }

    func testMPassUsesApprovedInstalledClientOnlyForExactLogin() throws {
        let identity = try TestIdentity(signing: true)
        let provider = MPassFixture(identity)
        let portal = try Portal(identities: [identity], mpassProvider: provider)
        let service = portal.server.bridgeSigningService
        var tokens: [SimulatedIDPrime] = []
        var signatureRole = false
        var profile = IDPrimeProfile.md940
        var local = true
        service.experimentalTokens = false
        service.prefersInstalledIDPrimeMPass = true
        service.readersWithCards = { ["Simulated IDPrime"] }
        service.transportFactory = { _ in
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: signatureRole, profile: profile)
            token.isLocalReader = local
            tokens.append(token)
            return token
        }
        provider.isReleased = { tokens.last?.disconnected == true }
        var approvals = 0
        var duringConsent: () -> Void = {}
        var deny = false
        portal.server.authorize = { request in
            XCTAssertTrue(request.usesIDPrimeMPassProvider && request.isIDPrime && request.requiresNativePIN)
            XCTAssertFalse(request.usesSignaturePIN || request.isSafeNetClient || request.remoteCard)
            XCTAssertNil(request.batchSession)
            XCTAssertEqual(request.origin, "https://mpass.gov.md")
            XCTAssertEqual(request.tokenCertificateDER, identity.certDER)
            XCTAssertTrue(provider.isReleased())
            approvals += 1
            duringConsent()
            if deny { return .deny }
            return .allow(pin: SimulatedIDPrime.pin, certificateSHA1: request.certificateSHA1)
        }
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        try start(portal)
        try portal.discover()
        let chosen = ["certificateBase64": identity.certDER.base64EncodedString()]
        func login(pin: String? = nil, content: String = "Text", format: String = "XAdES-T",
                   type: String = "Embedded", algorithm: String = "SHA-1", batch: String? = nil) throws -> String {
            try portal.sign(selection: chosen, websitePIN: pin, algorithm: algorithm, content: content,
                            format: format, type: type, reusing: batch).response
        }
        func rejected(_ response: String, line: UInt = #line) {
            XCTAssertTrue(response.hasPrefix("HTTP/1.1 400"), line: line)
        }
        service.safeNetMPassEnabled = false
        XCTAssertFalse(service.safeNetMPassEnabled)
        portal.origin = "https://mpass.gov.md"
        rejected(try login())
        service.safeNetMPassEnabled = true
        portal.origin = "https://msign.gov.md"
        rejected(try login())
        portal.origin = "https://mpass.gov.md"
        rejected(try login(pin: "from-page"))
        rejected(try login(pin: ""))
        rejected(try login(content: "Xml"))
        rejected(try login(format: "XAdES-BES"))
        rejected(try login(format: "unknown"))
        rejected(try login(type: "Detached"))
        rejected(try login(algorithm: "MD5"))
        rejected(try login(batch: "prior"))
        XCTAssertEqual(provider.bindingChecks, 0)
        local = false
        rejected(try login())
        local = true
        profile = .md930
        rejected(try login())
        profile = .md940
        signatureRole = true
        rejected(try login())
        signatureRole = false
        provider.bindingValue = Data()
        rejected(try login())
        XCTAssertEqual(approvals, 0)
        provider.bindingValue = Data([1])
        deny = true
        rejected(try login())
        deny = false
        duringConsent = { provider.bindingValue = Data([2]) }
        rejected(try login())
        duringConsent = { signatureRole = true }
        rejected(try login())
        signatureRole = false
        duringConsent = { service.safeNetMPassEnabled = false; service.safeNetMPassEnabled = true }
        rejected(try login())
        duringConsent = { service.nativeTokensEnabled = false; service.nativeTokensEnabled = true }
        rejected(try login())
        duringConsent = { [weak portal] in portal?.server.forgetCard(certificateSHA1: identity.certDER.sha1().hexString.lowercased()) }
        rejected(try login())
        XCTAssertEqual(provider.calls, 0)
        duringConsent = {}
        provider.damaged = true
        let damaged = try login()
        rejected(damaged)
        XCTAssertTrue(damaged.contains("Sign-in stopped"))
        XCTAssertTrue(tsa.requests.isEmpty)
        XCTAssertEqual(provider.calls, 1)
        provider.damaged = false
        let result = try login()
        try checkMPassResponse(result, tsa: tsa)
        XCTAssertEqual(provider.calls, 2)
        XCTAssertEqual(approvals, 8)
        XCTAssertTrue(tokens.allSatisfy { $0.pinAttempts == 0 && $0.signatures == 0 && $0.disconnected })
    }
    #endif

    func testSafeNetBindsNativeConsentToTheFamilyAndPINRole() throws {
        let identity = try TestIdentity(signing: true)
        let portal = try Portal(identities: [identity])
        let service = portal.server.bridgeSigningService
        let certificate = portal.certificate
        let selection = ["certificateBase64": certificate.base64EncodedString()]
        let reader = "Simulated IDPrime"
        var connections: [SimulatedIDPrime] = []
        var signaturePIN = true
        var discoveredRole = true
        var replacement: SimulatedEPass2003?
        service.readersWithCards = { [reader] }
        service.transportFactory = { name in
            XCTAssertEqual(name, reader)
            if let replacement { return replacement }
            let token = try SimulatedIDPrime(identities: [identity], signaturePIN: signaturePIN)
            connections.append(token)
            return token
        }
        var prompts = 0
        portal.server.authorize = { request in
            prompts += 1
            XCTAssertTrue(request.requiresNativePIN && request.isUSBToken && request.isIDPrime)
            XCTAssertFalse(request.isEPass2003)
            XCTAssertEqual(request.usesSignaturePIN, discoveredRole)
            XCTAssertEqual(request.tokenCertificateDER, certificate)
            XCTAssertEqual(request.tokenReader, reader)
            return .allow(pin: prompts == 2 ? "invalid" : SimulatedIDPrime.pin, certificateSHA1: request.certificateSHA1)
        }
        try start(portal)
        try portal.discover()
        for algorithm in ["SHA-1", "MD5"] {
            let invalid = try portal.sign(selection: selection, websitePIN: SimulatedIDPrime.pin, algorithm: algorithm)
            XCTAssertTrue(invalid.response.hasPrefix("HTTP/1.1 400"))
            XCTAssertEqual(prompts, 0)
        }
        let first = try portal.sign(selection: selection, websitePIN: "wrong", algorithm: "SHA-256")
        XCTAssertEqual(try verifiedSigner(first.response, digest: .sha256), "TEST SEMNATAR")
        XCTAssertEqual(connections.last?.pinReference, 0x83)
        let again = try portal.sign(selection: selection, websitePIN: SimulatedIDPrime.pin, algorithm: "SHA-256",
                                    reusing: XCTUnwrap(first.session))
        XCTAssertTrue(again.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 2)

        // Neither a role change nor a new family with identical certificate bytes may inherit the PIN.
        signaturePIN = false
        let changed = try portal.sign(selection: selection, websitePIN: "", algorithm: "SHA-256")
        XCTAssertTrue(changed.response.hasPrefix("HTTP/1.1 400"))
        replacement = try SimulatedEPass2003(identities: [identity])
        let swapped = try portal.sign(selection: selection, websitePIN: "", algorithm: "SHA-256")
        XCTAssertTrue(swapped.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(prompts, 4)
        XCTAssertEqual(replacement?.calls, 0)
        XCTAssertTrue(replacement?.disconnected == true)
        XCTAssertEqual(connections.reduce(0) { $0 + $1.pinAttempts }, 1)
        XCTAssertEqual(connections.reduce(0) { $0 + $1.signatures }, 1)

        replacement = nil
        discoveredRole = false
        try portal.discover()
        let user = try portal.sign(selection: selection, websitePIN: "wrong", algorithm: "SHA-256",
                                   reusing: XCTUnwrap(first.session))
        XCTAssertEqual(try verifiedSigner(user.response, digest: .sha256), "TEST SEMNATAR")
        XCTAssertEqual(prompts, 5)
        XCTAssertEqual(connections.last?.pinReference, 0x11)
        XCTAssertTrue(connections.allSatisfy { $0.powerCycles == 0 && $0.disconnected })
    }

    func testSafeNetSignaturePINRejectsMultipleFilesBeforeConsent() throws {
        let identity = try TestIdentity(signing: true)
        let portal = try Portal(identities: [identity], desktop: true)
        let service = portal.server.bridgeSigningService
        service.readersWithCards = { ["Simulated IDPrime"] }
        service.transportFactory = { _ in try SimulatedIDPrime(identities: [identity], signaturePIN: true) }
        portal.server.authorize = { _ in XCTFail("A multi-file request reached consent"); return .deny }
        try start(portal)
        try portal.discover()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("one.xml"), second = directory.appendingPathComponent("two.xml")
        for file in [first, second] { try Data("<challenge/>".utf8).write(to: file) }
        let selection = ["certificateBase64": portal.certificate.base64EncodedString()]
        let result = try portal.sign(selection: selection, websitePIN: SimulatedIDPrime.pin,
                                     file: first, additionalFile: second, algorithm: "SHA-256")
        XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path + ".xades"))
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
        try checkSelections(file: nil)
    }

    func testRejectsMalformedXMLSelectionBeforeConsentOrSessionReuse() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("challenge.xml")
        try Data("<challenge/>".utf8).write(to: file)
        try checkSelections(file: file)
    }

    private func checkSelections(file: URL?) throws {
        let second = try TestIdentity(commonName: "SECOND HOLDER")
        let portal = try Portal(identities: [.shared, second], desktop: file != nil)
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
        try start(portal)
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
        let portal = try Portal(identities: [.shared, second])
        let secondDER = second.certDER, pin = portal.pin
        let firstID = portal.certificate.sha1().hexString.lowercased()
        var approvedID = secondDER.sha1().hexString.lowercased()
        portal.server.authorize = { request in
            XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
            XCTAssertEqual(request.tokenCertificateDER, secondDER)
            XCTAssertEqual(request.tokenReader, "Simulated ePass2003")
            return .allow(pin: pin, certificateSHA1: approvedID)
        }
        try start(portal)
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
        let portal = try Portal()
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
        try start(portal)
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
        let portal = try Portal()
        let certificate = portal.certificate, pin = portal.pin
        portal.server.authorize = { request in
            if request.certificateSHA1 != nil {
                XCTAssertTrue(request.isEPass2003 && request.requiresNativePIN)
                return .allow(pin: nil, certificateSHA1: request.certificateSHA1)
            }
            return .allow(pin: pin, certificateSHA1: certificate.sha1().hexString.lowercased())
        }
        try start(portal)
        try portal.discover()
        let missingNativePIN = try portal.sign(certificate: certificate, websitePIN: pin)
        XCTAssertTrue(missingNativePIN.response.hasPrefix("HTTP/1.1 400"))
        let missingDER = try portal.sign(certificate: nil, websitePIN: pin)
        XCTAssertTrue(missingDER.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(portal.attempts, 0)
        XCTAssertEqual(portal.signatures, 0)
    }

    func testWebsiteCannotIntroduceATokenIdentityBeforeLocalDiscovery() throws {
        let portal = try Portal()
        let certificate = portal.certificate, pin = portal.pin
        portal.server.authorize = { request in
            XCTAssertFalse(request.isEPass2003)
            return .allow(pin: pin, certificateSHA1: certificate.sha1().hexString.lowercased())
        }
        try start(portal)
        let result = try portal.sign(certificate: certificate, websitePIN: pin)
        XCTAssertTrue(result.response.hasPrefix("HTTP/1.1 400"))
        XCTAssertEqual(portal.attempts, 0)
        XCTAssertEqual(portal.signatures, 0)
    }
}
#endif
