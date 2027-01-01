import XCTest
@testable import MoldSignKit
#if canImport(Security)
import Security
import CryptoKit
#endif
#if os(macOS)
import HUBTestPeer
#endif

final class RomanianCEITests: XCTestCase {
    func testHUBLoginAndRedirectStayOnOfficialOrigins() throws {
        XCTAssertTrue(RomanianHUB.offersLogin(at: RomanianHUB.loginPage))
        XCTAssertTrue(RomanianHUB.offersLogin(at: URL(string: "https://hub.mai.gov.ro/site/about-cei")))
        for address in ["http://hub.mai.gov.ro/site/login", "https://hub.mai.gov.ro:444/site/login",
                        "https://hub.mai.gov.ro.example.org/site/login", "https://hub.mai.gov.ro@other.org/site/login",
                        "https://hub.mai.gov.ro/site/login?next=other"] {
            XCTAssertFalse(RomanianHUB.offersLogin(at: URL(string: address)))
        }
        func response(_ target: String) -> Data {
            Data("HTTP/1.1 302 Found\r\nLocation: \(target)\r\n\r\n".utf8)
        }
        let destination = "https://hub.mai.gov.ro/example"
        XCTAssertEqual(try RomanianHUB.redirect(response(destination)).absoluteString, destination)
        for target in ["https://cei-auth-hub.mai.gov.ro/index.php/site/about-cei",
                       "http://hub.mai.gov.ro/", "https://hub.mai.gov.ro@other.org/",
                       "https://hub.mai.gov.ro:8443/", "https://hub.mai.gov.ro/\r\nLocation: https://evil.test/"] {
            XCTAssertThrowsError(try RomanianHUB.redirect(response(target)))
        }
    }

    func testHUBRejectsSwappedCardAndSigningPINBeforeVerify() throws {
        let der = try Fixtures.data("ro-cei-test.der")
        let transport = ROContactFixture(certificate: der)
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.authenticateHUB(digest: Data(count: 48), expectedCertificate: der, pin: "246810"))
        XCTAssertThrowsError(try card.authenticateHUB(digest: Data(count: 48), expectedCertificate: Data(), pin: "2468"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 0)
        XCTAssertTrue(transport.commands.contains(Data(hex: "00A4020C02CE81")))
    }

    func testSelectedROCountryCannotEnterMDDriverAndDiscoveryIsExplicit() throws {
        let transport = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        let service = SigningService()
        service.selectedEIDCountry = .romania
        service.transportFactory = { _ in transport }
        XCTAssertThrowsError(try service.readCertificate(reader: transport.readerName))
        XCTAssertTrue(transport.commands.isEmpty, "A RO setting must not fall through to MD mutual authentication")
        XCTAssertTrue(transport.disconnected)
        let found = try service.readRomanianCertificate(reader: transport.readerName)
        XCTAssertEqual(found.country, .romania)
        XCTAssertEqual(found.der, transport.certificate)
        XCTAssertFalse(transport.commands.contains { [0x20, 0x82, 0x86].contains($0[1]) })
    }
    func testPINAndCANRequireExactASCIIAndSeparateRoles() {
        XCTAssertTrue(RomanianCEIProfile.PINRole.signing.accepts("246810"))
        XCTAssertTrue(RomanianCEIProfile.PINRole.authentication.accepts("2468"))
        for input in ["", "2468", "24681012", "１２３４５６", "١٢٣٤٥٦", "24681 ", "246810\n"] {
            XCTAssertFalse(RomanianCEIProfile.PINRole.signing.accepts(input))
            XCTAssertFalse(RomanianCEIProfile.acceptsCAN(input))
        }
        let certificate = Data([1, 2, 3])
        let account = RomanianCEIProfile.account(certificate: certificate, role: .signing)
        XCTAssertNotEqual(account, certificate.sha1().hexString.lowercased())
        XCTAssertNotEqual(account, RomanianCEIProfile.account(certificate: certificate, role: .authentication))
    }

    func testContactDiscoveryUsesROFileAndNeverAuthenticates() throws {
        let transport = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertEqual(try card.readSigningCertificate(), transport.certificate)
        XCTAssertTrue(transport.commands.contains(Data(hex: "00A4020C02CE8E")))
        XCTAssertTrue(transport.commands.allSatisfy { [0xA4, 0xB0].contains($0[1]) })
        XCTAssertFalse(transport.disconnected)
    }

    func testWrongCertificateStopsBeforePINAndConsumesOperation() throws {
        let transport = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: Data([0]), pin: "246810")) {
            XCTAssertEqual($0 as? RomanianCEIError, .identityMismatch)
        }
        XCTAssertFalse(transport.commands.contains { $0[1] == 0x20 })
        XCTAssertThrowsError(try card.readSigningCertificate())
    }

    func testWrongPINIsOneAttemptWithoutSigningFallback() throws {
        let certificate = try Fixtures.data("ro-cei-test.der")
        let transport = ROContactFixture(certificate: certificate)
        transport.pinStatus = 0x63C2
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: certificate, pin: "246810")) {
            guard case CardError.wrongPIN(remaining: 2) = $0 else { return XCTFail("Expected the real PIN counter") }
        }
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 1)
        XCTAssertEqual(transport.commands.last, Data(hex: "002000050C323436383130FFFFFFFFFFFF"))
        XCTAssertFalse(transport.commands.contains { [0x22, 0x2A, 0x88].contains($0[1]) })
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: certificate, pin: "246810"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 1)
    }

    func testBadInputsAndInaccessibleCertificateNeverReachPIN() throws {
        let certificate = try Fixtures.data("ro-cei-test.der")
        for pin in ["2468", "１２３４５６"] {
            let transport = ROContactFixture(certificate: certificate)
            let card = try RomanianCEICard.open(transport: transport, access: .contact)
            let count = transport.commands.count
            XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: certificate, pin: pin))
            XCTAssertEqual(transport.commands.count, count)
        }
        let transport = ROContactFixture(certificate: certificate)
        transport.refuseFile = true
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: certificate, pin: "246810"))
        XCTAssertFalse(transport.commands.contains { $0[1] == 0x20 })
        let nfc = ROContactFixture(certificate: certificate)
        XCTAssertThrowsError(try RomanianCEICard.open(transport: nfc, access: .nfc, can: "bad"))
        XCTAssertTrue(nfc.commands.isEmpty)
    }

    func testSignatureCodecPreservesHighBitsAndRejectsNoncanonicalDER() throws {
        let raw = Data([0x80]) + Data(repeating: 0x27, count: 47) + Data(repeating: 0, count: 47) + Data([1])
        XCTAssertEqual(try CEISignature.raw(fromDER: CEISignature.der(fromRaw: raw)), raw)
        for value in ["3006020100020101", "300702020001020101", "3006020180020101", "300602010102010100"] {
            XCTAssertThrowsError(try CEISignature.raw(fromDER: Data(hex: value)))
        }
        XCTAssertThrowsError(try CEISignature.der(fromRaw: Data(count: 96)))
        XCTAssertThrowsError(try CEISignature.der(fromRaw: Data(count: 95)))
    }

    func testROStampHasNoInferredLocationAndKeepsCustomReasons() {
        for language in PDFStampLanguage.allCases {
            let reason = PDFSignatureReason.standard.forCountry(.romania, language: language)
            let lines = language.lines(holder: "SYNTHETIC RO CEI", date: Date(timeIntervalSince1970: 0),
                                       reason: reason.text(language), country: .romania)
            XCTAssertEqual(lines.count, 4)
            XCTAssertFalse(lines.joined().lowercased().contains("moldova"))
            XCTAssertEqual(PDFSignatureReason.custom("Reviewed").forCountry(.romania, language: language), .custom("Reviewed"))
        }
    }

    #if canImport(Security) || os(Linux)
    #if os(macOS)
    func testHUBRenegotiationSignsOnceAfterGETAndRejectsUntrustedServer() throws {
        let identity = try ROSigningFixture()
        for trusted in [true, false] {
            var leaf = [UInt8](repeating: 0, count: 4096), ca = leaf
            var leafSize = leaf.count, caSize = ca.count
            let peer = try XCTUnwrap(identity.certificate.withUnsafeBytes { bytes in
                hub_peer_create(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &leaf, &leafSize, &ca, &caSize)
            })
            let issuer = Data(ca.prefix(caSize))
            let anchor = try XCTUnwrap(SecCertificateCreateWithData(nil, (trusted ? issuer : identity.certificate) as CFData))
            let transport = ROContactFixture(certificate: Data(leaf.prefix(leafSize)))
            transport.sign = identity.sign
            transport.authentication = true
            let card = try RomanianCEICard.open(transport: transport, access: .contact)
            var sockets = [Int32](repeating: -1, count: 2)
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { return XCTFail("socketpair") }
            for fd in sockets {
                var one: Int32 = 1
                XCTAssertEqual(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)), 0)
            }
            XCTAssertEqual(fcntl(sockets[0], F_SETFL, O_NONBLOCK), 0)
            let finished = expectation(description: "TLS peer finished")
            let server = sockets[1]
            DispatchQueue.global().async {
                XCTAssertEqual(hub_peer_serve(peer, server), trusted ? 1 : 0)
                finished.fulfill()
            }
            defer { wait(for: [finished], timeout: 12) }
            func login() throws -> URL {
                try RomanianHUB.exchange(card: card, certificate: transport.certificate, pin: "2468",
                                         issuer: issuer, socket: sockets[0], serverAnchor: anchor)
            }
            if trusted {
                XCTAssertEqual(try login().absoluteString, "https://hub.mai.gov.ro/fixture")
            } else {
                XCTAssertThrowsError(try login())
            }
            XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, trusted ? 1 : 0)
            XCTAssertEqual(transport.commands.filter { $0[1] == 0x88 }.count, trusted ? 1 : 0)
        }
    }
    #endif

    func testHUBUsesOnlyAuthenticationKeyAndConsumesOneAttempt() throws {
        let identity = try ROSigningFixture()
        let transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = identity.sign
        transport.authentication = true
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        let digest = Data(repeating: 0x5a, count: 48)
        let result = try card.authenticateHUB(digest: digest, expectedCertificate: identity.certificate, pin: "2468")
        XCTAssertTrue(CEISignature.verify(signatureDER: result, digest: digest, certificate: identity.certificate))
        XCTAssertThrowsError(try card.authenticateHUB(digest: digest, expectedCertificate: identity.certificate, pin: "2468"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }, [Data(hex: "002000030C32343638FFFFFFFFFFFFFFFF")])
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x88 }.count, 1)
        XCTAssertFalse(transport.commands.contains { $0[1] == 0x2A })
    }

    func testNFCSignatureUsesPACEAndBindsCertificateBeforeProtectedPIN() throws {
        let identity = try ROSigningFixture()
        let applet = ROContactFixture(certificate: identity.certificate)
        applet.contactless = true; applet.sign = identity.sign
        let peer = try PACETestPeer()
        peer.application = applet.transmit
        let card = try RomanianCEICard.open(transport: peer, access: .nfc, can: "246810")
        let certificate = try card.readSigningCertificate()
        let pdf = try PAdESSigner().signRomanianPDF(Fixtures.data("unsigned.pdf"), certificate: certificate) {
            try card.signSHA384($0, expectedCertificate: certificate, pin: "246810")
        }
        let report = try XCTUnwrap(Validator.validatePDF(pdf).first)
        XCTAssertTrue(report.contentIntact && report.signatureValid)
        XCTAssertFalse(report.chainTrusted)
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x20 }.count, 1)
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x88 }.count, 1)
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x2A })
        XCTAssertTrue(peer.commands.filter { $0[1] == 0x20 }.allSatisfy { $0[0] == 0x0C })
        XCTAssertTrue(peer.checkedCommandMAC)
    }

    func testNFCInaccessibleSigningCertificateStopsBeforeAnyPIN() throws {
        let applet = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        applet.contactless = true; applet.refuseFile = true
        let peer = try PACETestPeer(); peer.application = applet.transmit
        let card = try RomanianCEICard.open(transport: peer, access: .nfc, can: "246810")
        XCTAssertThrowsError(try card.readSigningCertificate())
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 })
    }

    func testContactSignatureAndPDFRoundTripWithoutMDServicesOrTrustClaim() throws {
        let identity = try ROSigningFixture()
        let transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = identity.sign
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        let original = try Fixtures.data("unsigned.pdf")
        let signed = try PAdESSigner().signRomanianPDF(original, certificate: identity.certificate) { digest in
            try card.signSHA384(digest, expectedCertificate: identity.certificate, pin: "246810")
        }
        XCTAssertEqual(signed.prefix(original.count), original)
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact)
        XCTAssertTrue(report.signatureValid)
        XCTAssertFalse(report.chainTrusted)
        XCTAssertFalse(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertFalse(String(decoding: signed.suffix(signed.count - original.count), as: UTF8.self).contains("/Location(Moldova)"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 1)
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x2A }.count, 1)
        XCTAssertFalse(transport.commands.contains { $0[1] == 0x88 })
        var tampered = signed
        tampered[15] ^= 1
        XCTAssertFalse(Validator.validatePDF(tampered).first?.contentIntact ?? true)
    }

    #if canImport(Security)
    func testMixedMDAndROSignaturesKeepTheirOwnDigestsAndOriginalBytes() throws {
        let original = try Fixtures.data("unsigned.pdf")
        let md = TestIdentity.shared
        let first = try PAdESSigner().signPDF(original, certDER: md.certDER, tsaUnsignedAttr: Data()) { md.sign(digestInfo: $0) }
        let ro = try ROSigningFixture()
        let second = try PAdESSigner().signRomanianPDF(first, certificate: ro.certificate) {
            try CEISignature.der(fromRaw: ro.sign($0))
        }
        XCTAssertEqual(second.prefix(first.count), first)
        let reports = Validator.validatePDF(second)
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports.allSatisfy { $0.contentIntact && $0.signatureValid })
        let extended = Validator.validatePDF(second + Data("\nunsigned extra bytes".utf8))
        XCTAssertTrue(extended.contains { !$0.contentIntact })
    }
    #endif
    #endif
}

private final class ROContactFixture: CardTransport {
    let readerName = "Synthetic RO contact reader"
    let isLocalReader = true
    let certificate: Data
    var commands: [Data] = []
    var disconnected = false
    var pinStatus: UInt16 = 0x9000
    var refuseFile = false
    var contactless = false
    var authentication = false
    var sign: ((Data) throws -> Data)?
    init(certificate: Data) { self.certificate = certificate }
    func disconnect() { disconnected = true }
    func transmit(_ command: Data) throws -> Data {
        commands.append(command)
        switch command[1] {
        case 0xA4:
            return Data(hex: refuseFile && command[2] == 2 ? "6982" : "9000")
        case 0xB0:
            let start = Int(command[2]) * 256 + Int(command[3]), count = Int(command[4])
            guard start + count <= certificate.count else { return Data(hex: "6B00") }
            return certificate.subdata(in: start..<(start + count)) + Data(hex: "9000")
        case 0x20: return Data([UInt8(pinStatus >> 8), UInt8(pinStatus & 255)])
        case 0x22:
            if authentication {
                XCTAssertEqual(command, Data(hex: "002241A406800104840181"))
                return Data(hex: "9000")
            }
            XCTAssertEqual(command, Data(hex: contactless ? "002241A4098004FF20080084018E" : "002241B60680010484018E"))
            return Data(hex: "9000")
        case 0x2A, 0x88:
            guard let sign else { return Data(hex: "6982") }
            return try sign(command.subdata(in: 5..<53)) + Data(hex: "9000")
        default: XCTFail("Unexpected RO command"); return Data(hex: "6D00")
        }
    }
}

#if canImport(Security) || os(Linux)
private struct ROSigningFixture {
    let certificate: Data
    #if canImport(Security)
    let key: SecKey
    #endif
    init() throws {
        certificate = try Fixtures.data("ro-cei-test.der")
        #if canImport(Security)
        // Public test scalar 1: matches the synthetic certificate. Never a user credential.
        let signing = try P384.Signing.PrivateKey(rawRepresentation: Data(repeating: 0, count: 47) + Data([1]))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
                          kSecAttrKeySizeInBits: 384] as CFDictionary
        key = try XCTUnwrap(SecKeyCreateWithData(signing.x963Representation as CFData, attributes, nil))
        #endif
    }
    func sign(_ digest: Data) throws -> Data {
        #if canImport(Security)
        let der = try XCTUnwrap(SecKeyCreateSignature(key, .ecdsaSignatureDigestX962SHA384, digest as CFData, nil)) as Data
        #else
        // OpenSSL signs with the same public fixture scalar. No application or card key is used.
        let key = DER.seq(Data(hex: "020101") + DER.tlv(4, Data(count: 47) + Data([1])) +
                          DER.tlv(0xA0, DER.tlv(6, Data(hex: "2B81040022"))))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try key.write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = ["pkeyutl", "-sign", "-keyform", "DER", "-inkey", file.path, "-pkeyopt", "digest:sha384"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: digest)
        try input.fileHandleForWriting.close()
        let der = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw RomanianCEIError.cryptographyFailed }
        #endif
        return try CEISignature.raw(fromDER: der)
    }
}
#endif
