import XCTest
@testable import MoldSignKit
#if canImport(Security)
import Security
import CryptoKit
#endif
#if os(macOS) || os(Linux)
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

    func testHUBHandoffRequiresOriginalActiveTabAndDiscardsCookies() throws {
        let start = ContinuousClock.now
        let login = RomanianHUB.loginPage
        let request = try XCTUnwrap(RomanianHUB.Attempt(page: login, now: start))
        XCTAssertTrue(request.matches(request, page: login, now: start))
        XCTAssertFalse(request.matches(nil, page: login))
        XCTAssertFalse(request.matches(.init(page: login), page: login))
        XCTAssertFalse(request.matches(request, page: URL(string: "https://hub.mai.gov.ro/site/about-cei")))
        XCTAssertFalse(request.matches(request, page: login, now: start.advanced(by: .seconds(300))))
        XCTAssertNil(RomanianHUB.Attempt(page: URL(string: "https://example.com/site/login")))
        let headers = Data("HTTP/1.1 303 See Other\r\nSet-Cookie: fixture=abc; Secure; HttpOnly\r\nLocation: https://hub.mai.gov.ro/fixture\r\n\r\n".utf8)
        XCTAssertEqual(try RomanianHUB.redirect(headers).absoluteString, "https://hub.mai.gov.ro/fixture")
    }

    func testHUBRejectsSwappedCardAndSigningPINBeforeVerify() throws {
        let der = try Fixtures.data("ro-cei-test.der")
        let transport = ROContactFixture(certificate: der)
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        // The card PIN is digits only: a signing PIN with a letter never reaches the card.
        XCTAssertThrowsError(try card.authenticateHUB(digest: Data(count: 48), expectedCertificate: der, pin: "2468ab"))
        XCTAssertThrowsError(try card.authenticateHUB(digest: Data(count: 48), expectedCertificate: Data(), pin: "2468"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 0)
        XCTAssertTrue(transport.commands.contains(Data(hex: "00A4020C02CE81")))
    }

    func testCardInAReaderIsRecognizedWithoutASettingOrAPIN() throws {
        let transport = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        let service = SigningService()
        service.transportFactory = { _ in transport }
        let found = try service.readCertificate(reader: transport.readerName)
        XCTAssertEqual(found.country, .romania)
        XCTAssertEqual(found.der, transport.certificate)
        XCTAssertEqual(found.savedPINCredentialID, found.sha1Hex)
        XCTAssertEqual(SigningService.CertificateSummary(eid: found.der).country, .romania)
        XCTAssertFalse(transport.commands.contains { [0x20, 0x22, 0x82, 0x86, 0x88].contains($0[1]) },
                       "Recognition reads files. It never verifies or authenticates")
        XCTAssertTrue(transport.disconnected)
    }

    func testARomanianCardNeverReachesTheMoldovanAuthentication() throws {
        let transport = ROContactFixture(certificate: try Fixtures.data("ro-cei-test.der"))
        let service = SigningService()
        service.transportFactory = { _ in transport }
        // A Moldovan identity was approved; the card in the reader is another country's.
        let moldovan = SigningService.CertificateSummary(der: TestIdentity.shared.certDER)
        XCTAssertThrowsError(try service.signPDF(Fixtures.data("unsigned.pdf"), pin: "1234", reader: transport.readerName,
                                                 expectedCertificateSHA1: moldovan.sha1Hex, expectedCertificate: moldovan)) {
            guard case CardError.cardChanged = $0 else { return XCTFail("Expected a changed card, got \($0)") }
        }
        XCTAssertThrowsError(try service.withCard(reader: transport.readerName) { _ in })
        XCTAssertFalse(transport.commands.contains { [0x20, 0x22, 0x82, 0x84, 0x86, 0x88].contains($0[1]) })
    }

    func testACardThatSaysItIsRomanianNeverGetsTheMoldovanSession() throws {
        let contact = Data(hex: "3BDF96008131FE4580738421E0556978000080830790" + "0024")
        let contactless = Data(hex: "3B8F800180738421E0556978000080830790" + "0068")
        XCTAssertTrue(RomanianCEIProfile.isRomanian(atr: contact) && RomanianCEIProfile.isRomanian(atr: contactless))
        XCTAssertFalse(RomanianCEIProfile.isMoldovan(atr: contact))
        let moldovan = Data(hex: "3BDF96008131FE4580738421E0574D44415F415350810F78")
        XCTAssertTrue(RomanianCEIProfile.isMoldovan(atr: moldovan))
        XCTAssertFalse(RomanianCEIProfile.isRomanian(atr: moldovan))
        // Same family, another country: neither.
        let other = Data(hex: "3BDF96008131FE4580738421E0506572750000000000" + "0000")
        XCTAssertFalse(RomanianCEIProfile.isRomanian(atr: other) || RomanianCEIProfile.isMoldovan(atr: other))
        // Its signing certificate cannot be read: stop. The Moldovan mutual authentication is not tried on it.
        var sent: [Data] = []
        let service = SigningService()
        service.transportFactory = { _ in
            ProfileRecordingTransport(SimulatedCosmoXCard(state: SimulatedCardState()), atr: contact) { sent.append($0) }
        }
        XCTAssertThrowsError(try service.readCertificate(reader: "Simulated miniLector")) {
            XCTAssertEqual($0 as? RomanianCEIError, .unavailable)
        }
        XCTAssertFalse(sent.contains { [0x20, 0x22, 0x82, 0x84, 0x86, 0x88].contains($0[1]) })
    }

    func testAMoldovanCardIsNotAskedWhetherItIsRomanian() throws {
        let state = SimulatedCardState()
        let service = SigningService()
        // The real card: its answer to reset names it, and the session starts as it always did.
        var sent: [Data] = []
        service.transportFactory = { _ in
            ProfileRecordingTransport(SimulatedCosmoXCard(state: state), atr: Data(hex: "3BDF96008131FE4580738421E0574D44415F415350810F78")) { sent.append($0) }
        }
        let known = try service.readCertificate(reader: "Simulated miniLector")
        XCTAssertEqual(known.country, .moldova)
        XCTAssertFalse(sent.contains { $0.suffix(2) == Data([0xCE, 0x8E]) })
        XCTAssertEqual(sent.first?.prefix(4), Data(hex: "00A40400"), "The Moldovan session begins with its own first command")
        // A card that does not name itself is asked once, read-only, and then served as before.
        sent = []
        service.transportFactory = { _ in ProfileRecordingTransport(SimulatedCosmoXCard(state: state), atr: nil) { sent.append($0) } }
        let unknown = try service.readCertificate(reader: "Simulated miniLector")
        XCTAssertEqual(unknown.der, known.der)
        XCTAssertEqual(unknown.country, .moldova)
        XCTAssertTrue(sent.contains { $0.suffix(2) == Data([0xCE, 0x8E]) })
    }

    func testPINAndCANRequireExactASCIIAndSeparateRoles() {
        // The signing PIN: six to twelve printable ASCII characters. The card PIN: four to twelve digits.
        for pin in ["246810", "24681012", "Ab3$ef", "a b c d e f ", "246810246810"] {
            XCTAssertTrue(RomanianCEIProfile.PINRole.signing.accepts(pin), pin)
        }
        for pin in ["", "2468", "24681", "2468102468101", "１２３４５６", "١٢٣٤٥٦", "246810\n", "parolă"] {
            XCTAssertFalse(RomanianCEIProfile.PINRole.signing.accepts(pin), pin)
        }
        for pin in ["2468", "246810", "246810246810"] { XCTAssertTrue(RomanianCEIProfile.PINRole.authentication.accepts(pin), pin) }
        for pin in ["", "246", "2468a", "2468102468101", "２４６８"] { XCTAssertFalse(RomanianCEIProfile.PINRole.authentication.accepts(pin), pin) }
        // The number printed on the card is exactly six digits, whatever the PINs may be.
        XCTAssertTrue(RomanianCEIProfile.acceptsCAN("246810"))
        for input in ["", "2468", "24681012", "Ab3$ef", "１２３４５６", "١٢٣٤٥٦", "24681 ", "246810\n"] {
            XCTAssertFalse(RomanianCEIProfile.acceptsCAN(input), input)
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
        for pin in ["2468", "１２３４５６", "2468102468101"] {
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

    func testRomanianStampUsesItsOwnArtwork() throws {
        var placement = PDFStampPlacement(emblem: .none, showsAppName: true)
        placement.country = .romania
        var next = 5
        let appearance = try StampPDF.artwork(placement: placement, reason: "eSemnBun", holder: "ANA POPESCU",
                                               date: Date()) { next += 1; return next }
        XCTAssertTrue(appearance.content.contains("0 0 3 96 re f"))
        XCTAssertFalse(appearance.content.contains("0.65 G 0.5 w"))
        XCTAssertFalse(appearance.content.contains("/E Do"))
    }

    #if canImport(Security) || os(Linux)
    #if os(macOS) || os(Linux)
    func testHUBRenegotiationSignsOnceAfterGETAndRejectsUntrustedServer() throws {
        let identity = try ROSigningFixture()
        for (trusted, nfc) in [(true, false), (false, false), (true, true), (false, true)] {
            var leaf = [UInt8](repeating: 0, count: 4096), ca = leaf
            var leafSize = leaf.count, caSize = ca.count
            let peer = try XCTUnwrap(identity.certificate.withUnsafeBytes { bytes in
                hub_peer_create(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &leaf, &leafSize, &ca, &caSize)
            })
            let issuer = Data(ca.prefix(caSize))
            #if os(Linux)
            let anchor = trusted ? issuer : identity.certificate
            let client = Data(leaf.prefix(leafSize))
            XCTAssertNoThrow(try RomanianHUB.validateClient(client, issuer: issuer, root: issuer))
            XCTAssertThrowsError(try RomanianHUB.validateClient(client, issuer: issuer, root: identity.certificate))
            XCTAssertThrowsError(try RomanianHUB.validateClient(client))
            #else
            let anchor = try XCTUnwrap(SecCertificateCreateWithData(nil, (trusted ? issuer : identity.certificate) as CFData))
            #endif
            let transport = ROContactFixture(certificate: Data(leaf.prefix(leafSize)))
            transport.sign = identity.sign
            transport.authentication = true
            let card: RomanianCEICard
            if nfc {
                let channel = try PACETestPeer()
                channel.application = transport.transmit
                card = try RomanianCEICard.open(transport: channel, access: .nfc, can: "246810")
            } else {
                card = try RomanianCEICard.open(transport: transport, access: .contact)
            }
            defer { card.endContactlessAccess() }
            var sockets = [Int32](repeating: -1, count: 2)
            #if os(Linux)
            _ = POSIXSocket.ignoreSIGPIPE
            guard socketpair(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0, &sockets) == 0 else { return XCTFail("socketpair") }
            #else
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { return XCTFail("socketpair") }
            for fd in sockets {
                var one: Int32 = 1
                XCTAssertEqual(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)), 0)
            }
            #endif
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

    func testHUBNFCRefusesSwappedIdentityBeforePIN() throws {
        let applet = try ROContactFixture(certificate: Fixtures.data("ro-cei-test.der"))
        applet.authentication = true
        let peer = try PACETestPeer()
        peer.application = applet.transmit
        let card = try RomanianCEICard.open(transport: peer, access: .nfc, can: "246810")
        defer { card.endContactlessAccess() }
        XCTAssertThrowsError(try card.authenticateHUB(digest: Data(count: 48), expectedCertificate: Data(), pin: "2468")) {
            XCTAssertEqual($0 as? RomanianCEIError, .identityMismatch)
        }
        XCTAssertFalse(applet.commands.contains { [0x20, 0x22, 0x88, 0x2A].contains($0[1]) })
    }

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

    func testAWrongPINOverNFCNamesTheAttemptsLeftHoweverTheCardFramesIt() throws {
        let certificate = try Fixtures.data("ro-cei-test.der")
        for repeats in [false, true] {
            let applet = ROContactFixture(certificate: certificate)
            applet.contactless = true; applet.pinStatus = 0x63C2
            let peer = try PACETestPeer(); peer.application = applet.transmit; peer.repeatsStatus = repeats
            let card = try RomanianCEICard.open(transport: peer, access: .nfc, can: "246810")
            XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: certificate, pin: "246810")) {
                guard case CardError.wrongPIN(remaining: 2) = $0 else { return XCTFail("Expected the card's counter, got \($0)") }
            }
            XCTAssertEqual(applet.commands.filter { $0[1] == 0x20 }.count, 1)
            XCTAssertFalse(applet.commands.contains { [0x2A, 0x88].contains($0[1]) })
        }
        // A status outside that is neither success nor the protected one is not believed.
        let applet = ROContactFixture(certificate: certificate)
        applet.contactless = true
        let peer = try PACETestPeer(); peer.application = applet.transmit
        let card = try RomanianCEICard.open(transport: peer, access: .nfc, can: "246810")
        peer.lyingStatus = Data(hex: "6300")
        XCTAssertThrowsError(try card.readSigningCertificate()) {
            guard case RomanianCEIError.invalidResponse = $0 else { return XCTFail("Expected a refused answer, got \($0)") }
        }
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 })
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
        // A reader and NFC get the same commands: the first form is the one a real card is known to take.
        XCTAssertEqual(transport.commands.filter { [0x20, 0x22, 0x2A, 0x88].contains($0[1]) }.map { $0.prefix(4).hexString }.suffix(3),
                       ["00200005", "002241A4", "00880000"])
        XCTAssertTrue(transport.commands.contains(Data(hex: "002241A4098004FF20080084018E")))
        var tampered = signed
        tampered[15] ^= 1
        XCTAssertFalse(Validator.validatePDF(tampered).first?.contentIntact ?? true)
    }

    func testPairedCEISignsReaderPDFAndContactlessXML() async throws {
        let key = try ROSigningFixture()
        let desktop = SigningService()
        let phone = SigningService()
        let reader = ROContactFixture(certificate: key.certificate)
        reader.sign = key.sign
        phone.transportFactory = { _ in reader }
        let der = key.certificate
        let phoneKey = PhoneSignerIdentityKey(), computerKey = PhoneSignerIdentityKey()
        let host = PhoneSignerPhoneHost(phoneName: "Phone", certificate: { der }, sign: { request, _, _ in
            try phone.signDigestInfo(request.digestInfo, pin: "246810", expectedCertificateDER: der)
        })
        guard case .identity(nil, _, _, _, _) = await host.identity(der) else {
            return XCTFail("CEI advertised to a computer without the extension")
        }
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey,
                computers: [PhoneSignerPeer(key: computerKey.publicKey, name: "Computer")], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: computerKey,
            phone: PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone"), computerName: "Computer")
        defer { session.close(); serving.cancel() }
        XCTAssertEqual(session.certificate, der)
        let batch = PhoneSignerBatch(documents: ["contract.pdf", "test.txt"])
        var sent = Data()
        func remote(_ info: Data) throws -> Data {
            sent = info
            XCTAssertEqual(info.count, 67)
            XCTAssertNotNil(PhoneSignerDigestPolicy.ceiDigest(info))
            XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: info))
            return try session.signature(for: info, certificateDER: der, batch: batch) { _ in }
        }
        let pdf = try desktop.signPDF(Fixtures.data("unsigned.pdf"), certificateDER: key.certificate, remoteSignature: remote)
        let report = try XCTUnwrap(Validator.validatePDF(pdf).first)
        XCTAssertTrue(report.contentIntact && report.signatureValid && report.level == "PAdES-B-B")
        XCTAssertEqual(reader.commands.filter { $0[1] == 0x20 }.count, 1)
        let request = PhoneSignerSignRequest(id: "one", batch: "b", index: 0, documents: ["a.pdf"], origin: nil,
            certificateSHA256: key.certificate.sha256().hexString, digestInfo: sent)
        XCTAssertTrue(request.isWellFormed && request.matchesProfile(key.certificate))
        XCTAssertFalse(request.matchesProfile(Data()))
        XCTAssertFalse(PhoneSignerSignRequest(id: "web", batch: "b", index: 0, documents: ["a.pdf"], origin: "https://example.org",
            certificateSHA256: key.certificate.sha256().hexString, digestInfo: sent).isWellFormed)
        XCTAssertThrowsError(try phone.signDigestInfo(XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data()),
            pin: "246810", expectedCertificateDER: key.certificate))
        XCTAssertEqual(reader.commands.filter { $0[1] == 0x20 }.count, 1)

        let applet = ROContactFixture(certificate: key.certificate)
        applet.contactless = true
        applet.sign = key.sign
        let peer = try PACETestPeer()
        peer.application = applet.transmit
        let card = try ContactlessEID.identify(using: peer, can: "246810", expecting: .romania)
        defer { card.session?.end() }
        phone.transportFactory = { _ in card.transport }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let bytes = Data("Phone test".utf8)
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let xml = try desktop.signXAdES(files: [file], format: .bes, certificateDER: key.certificate, remoteSignature: remote)
        let verified = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [file.lastPathComponent: bytes]).first)
        XCTAssertTrue(verified.contentIntact && verified.signatureValid)
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x20 }.count, 1)
        XCTAssertThrowsError(try desktop.signXAdES(files: [file], format: .t, certificateDER: key.certificate) { _ in
            XCTFail("A timestamped CEI request reached the phone")
            return Data()
        })
    }

    func testTheStandardSigningPathSignsABatchOnAReaderAndAsksNoTimestampService() throws {
        let identity = try ROSigningFixture()
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        var sessions: [ROContactFixture] = []
        let service = SigningService()
        service.transportFactory = { _ in
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.sign = identity.sign
            sessions.append(transport)
            return transport
        }
        let card = try service.readCertificate(reader: "Synthetic RO contact reader")
        let original = try Fixtures.data("unsigned.pdf")
        var steps: [SigningService.Step] = []
        // Two documents, one PIN entry: each document is its own reader session and its own VERIFY.
        let first = try service.signPDF(original, pin: "246810", reader: card.reader(sessions), expectedCertificateSHA1: card.sha1Hex,
                                        expectedCertificate: card) { steps.append($0) }
        let second = try service.signPDF(first, pin: "246810", reader: card.reader(sessions), expectedCertificateSHA1: card.sha1Hex,
                                         expectedCertificate: card)
        XCTAssertEqual(steps, [.connecting, .authenticating, .readingCertificate, .verifyingPIN, .signing, .done])
        let reports = Validator.validatePDF(second)
        XCTAssertEqual(reports.count, 2)
        XCTAssertTrue(reports.allSatisfy { $0.signatureValid && !$0.hasUnverifiedTimestamp && $0.level == "PAdES-B-B" })
        XCTAssertTrue(reports[1].contentIntact)
        XCTAssertFalse(reports[1].chainTrusted, "A synthetic issuer is not the CEI authority")
        XCTAssertTrue(tsa.requests.isEmpty, "A Romanian card's signature is not sent to the Moldovan timestamp service")
        XCTAssertFalse(String(decoding: second.suffix(second.count - original.count), as: UTF8.self).contains("/Location(Moldova)"))
        XCTAssertEqual(sessions.count, 3)
        for session in sessions.dropFirst() {
            XCTAssertEqual(session.commands.filter { $0[1] == 0x20 }.count, 1)
            XCTAssertEqual(session.commands.filter { $0[1] == 0x88 }.count, 1)
            XCTAssertTrue(session.disconnected)
        }
        // A wrong PIN is one attempt. The counter reaches the caller and nothing is signed.
        service.transportFactory = { _ in
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.pinStatus = 0x63C1
            sessions.append(transport)
            return transport
        }
        XCTAssertThrowsError(try service.signPDF(original, pin: "111111", reader: card.reader(sessions), expectedCertificate: card)) {
            guard case CardError.wrongPIN(remaining: 1) = $0 else { return XCTFail("Expected the card's counter, got \($0)") }
        }
        XCTAssertEqual(sessions.last?.commands.filter { [0x22, 0x2A, 0x88].contains($0[1]) }.count, 0)
    }

    func testTheSigningPINMayBeLongerThanSixAndHoldLetters() throws {
        let identity = try ROSigningFixture()
        for (pin, block) in [("Ab3$efgh90", "41623324656667683930FFFF"), ("246810246810", "323436383130323436383130")] {
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.sign = identity.sign
            let card = try RomanianCEICard.open(transport: transport, access: .contact)
            let digest = Data(repeating: 0x31, count: 48)
            let signature = try card.signSHA384(digest, expectedCertificate: identity.certificate, pin: pin)
            XCTAssertTrue(CEISignature.verify(signatureDER: signature, digest: digest, certificate: identity.certificate))
            XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }, [Data(hex: "002000050C" + block)])
        }
    }

    func testACardThatRefusesAFormIsAskedTheNextWithThePINItJustAccepted() throws {
        let identity = try ROSigningFixture()
        let forms = CEISigningCommand.signing
        // Each later form alone: the earlier ones are refused, then the key is chosen, the PIN the card has
        // accepted goes once more, and the card signs.
        for (index, form) in forms.enumerated().dropFirst() {
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.sign = identity.sign; transport.accepted = [form.selection]
            let card = try RomanianCEICard.open(transport: transport, access: .contact)
            let digest = Data(repeating: UInt8(index), count: 48)
            let signature = try card.signSHA384(digest, expectedCertificate: identity.certificate, pin: "246810")
            XCTAssertTrue(CEISignature.verify(signatureDER: signature, digest: digest, certificate: identity.certificate))
            let sent = transport.commands.filter { [0x20, 0x22, 0x2A, 0x88].contains($0[1]) }
            XCTAssertEqual(Array(sent.dropFirst().prefix(index + 1)), forms.prefix(index + 1).map(\.selection))
            XCTAssertEqual(sent.suffix(2).map { $0.prefix(4).hexString }, ["00200005", "002A9E9A"])
            XCTAssertEqual(sent.filter { $0[1] == 0x20 }.count, 2)
            XCTAssertEqual(Set(sent.filter { $0[1] == 0x20 }).count, 1, "The same PIN both times")
            XCTAssertFalse(sent.contains { $0[1] == 0x88 })
        }
        // A card that takes none of them: the PIN went once, nothing was signed.
        let transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = identity.sign; transport.accepted = []
        let card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: identity.certificate, pin: "246810")) {
            guard case CardError.apduError(0x6A80) = $0 else { return XCTFail("Expected the card's refusal, got \($0)") }
        }
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x22 }, forms.map(\.selection))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 1)
        XCTAssertFalse(transport.commands.contains { [0x2A, 0x88].contains($0[1]) })
    }

    func testMalformedSuccessDoesNotRepeatSigningOrPIN() throws {
        let identity = try ROSigningFixture()
        for size in [0, 95, 97] {
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.accepted = Set(CEISigningCommand.signing.map(\.selection))
            transport.sign = { _ in Data(count: size) }
            let card = try RomanianCEICard.open(transport: transport, access: .contact)
            XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: identity.certificate, pin: "246810")) {
                XCTAssertEqual($0 as? RomanianCEIError, .invalidResponse)
            }
            XCTAssertEqual(transport.commands.map { $0[1] }.filter { [0x20, 0x22, 0x88, 0x2A].contains($0) }, [0x20, 0x22, 0x88])
        }
    }

    func testAPINRefusedOnTheSecondAskOrAForeignSignatureStopsAtOnce() throws {
        let identity = try ROSigningFixture()
        // The key is chosen and the card then refuses the PIN it accepted a moment ago: nothing more is sent.
        var transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = identity.sign; transport.accepted = [CEISigningCommand.signing[1].selection]
        transport.laterPINStatus = 0x63C2
        var card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: identity.certificate, pin: "246810")) {
            guard case CardError.wrongPIN(remaining: 2) = $0 else { return XCTFail("Expected the card's counter, got \($0)") }
        }
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 2)
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x22 }.count, 2)
        XCTAssertFalse(transport.commands.contains { [0x2A, 0x88].contains($0[1]) })
        // Ninety-six bytes that are not this certificate's signature are not a reason to try another form.
        transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = { _ in Data(repeating: 7, count: 96) }
        card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: identity.certificate, pin: "246810")) {
            XCTAssertEqual($0 as? RomanianCEIError, .invalidResponse)
        }
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x22 }.count, 1)
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x20 }.count, 1)
        // A lost connection while the card signs ends the operation too.
        transport = ROContactFixture(certificate: identity.certificate)
        transport.sign = { _ in throw CardError.noCard }
        card = try RomanianCEICard.open(transport: transport, access: .contact)
        XCTAssertThrowsError(try card.signSHA384(Data(count: 48), expectedCertificate: identity.certificate, pin: "246810"))
        XCTAssertEqual(transport.commands.filter { $0[1] == 0x22 }.count, 1)
    }

    func testAnotherProgramsTimestampOnARomanianSignatureIsStillRead() throws {
        // This app adds none, and a document signed elsewhere may carry one: the validator reports it.
        let identity = try ROSigningFixture()
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try PAdESSigner().signRomanianPDF(Fixtures.data("unsigned.pdf"), certificate: identity.certificate,
                                                       timestamp: { try PAdESSigner.fetchTimestampToken(data: $0) }) {
            try CEISignature.der(fromRaw: identity.sign($0))
        }
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact && report.signatureValid && report.hasUnverifiedTimestamp)
        XCTAssertEqual(tsa.requests.count, 1)
    }

    func testXAdESUsesTheCardsOwnAlgorithmAndTheStandardPath() throws {
        let identity = try ROSigningFixture()
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let service = SigningService()
        service.transportFactory = { _ in
            let transport = ROContactFixture(certificate: identity.certificate)
            transport.sign = identity.sign
            return transport
        }
        let card = SigningService.CertificateSummary(eid: identity.certificate)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("contract.txt")
        try Data("Synthetic document".utf8).write(to: file)
        for (format, type) in [(XAdESSigner.Format.bes, XAdESSigner.SigType.detached), (.bes, .enveloping)] {
            let xml = try service.signXAdES(files: [file], format: format, type: type, pin: "246810",
                                            reader: "Synthetic RO contact reader", expectedCertificate: card)
            let text = String(decoding: xml, as: UTF8.self)
            XCTAssertTrue(text.contains("xmldsig-more#ecdsa-sha384"))
            XCTAssertFalse(text.contains("rsa-sha"))
            let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: ["contract.txt": Data("Synthetic document".utf8)]).first)
            XCTAssertTrue(report.contentIntact && report.signatureValid, "\(format) \(type)")
            XCTAssertFalse(report.chainTrusted)
            XCTAssertFalse(report.usesLegacySHA1)
            XCTAssertFalse(report.hasUnverifiedTimestamp)
            let changed = Validator.validateXAdES(xml, referencedFiles: ["contract.txt": Data("Another document".utf8)]).first
            if type == .detached { XCTAssertFalse(changed?.contentIntact ?? true) }
            // One flipped bit in the signature value is not a signature.
            let value = try XCTUnwrap(text.range(of: "<ds:SignatureValue"))
            var bytes = Array(text.utf8)
            let index = text.utf8.distance(from: text.startIndex, to: value.upperBound) + 60
            bytes[index] = bytes[index] == UInt8(ascii: "A") ? UInt8(ascii: "B") : UInt8(ascii: "A")
            XCTAssertFalse(Validator.validateXAdES(Data(bytes), referencedFiles: ["contract.txt": Data("Synthetic document".utf8)]).first?.signatureValid ?? true)
        }
        // The forms with a timestamp belong to the Moldovan services: refused before the card is asked anything.
        for format in [XAdESSigner.Format.t, .c] {
            XCTAssertThrowsError(try service.signXAdES(files: [file], format: format, pin: "246810",
                                                       reader: "Synthetic RO contact reader", expectedCertificate: card)) {
                XCTAssertEqual($0 as? RomanianCEIError, .unavailable)
            }
        }
        XCTAssertTrue(tsa.requests.isEmpty)
    }

    func testOneNFCPresentationSignsSeveralDocumentsOverOneChannel() throws {
        let identity = try ROSigningFixture()
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let applet = ROContactFixture(certificate: identity.certificate)
        applet.contactless = true; applet.sign = identity.sign
        let peer = try PACETestPeer()
        peer.application = applet.transmit
        let session = try RomanianCEISession(transport: peer, can: "246810")
        XCTAssertEqual(session.certificate, identity.certificate)
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 }, "The certificate is read inside the channel before any PIN")
        let handshakes = peer.commands.filter { $0[1] == 0x86 }.count
        let service = SigningService()
        service.transportFactory = { _ in session }
        let card = SigningService.CertificateSummary(eid: session.certificate)
        let original = try Fixtures.data("unsigned.pdf")
        let first = try service.signPDF(original, pin: "246810", reader: "Core NFC", expectedCertificate: card)
        let second = try service.signPDF(first, pin: "246810", reader: "Core NFC", expectedCertificate: card)
        XCTAssertEqual(Validator.validatePDF(second).filter { $0.signatureValid }.count, 2)
        XCTAssertEqual(peer.commands.filter { $0[1] == 0x86 }.count, handshakes, "One PACE run serves the batch")
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x20 }.count, 2)
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x88 }.count, 2)
        XCTAssertTrue(peer.commands.filter { $0[1] == 0x20 }.allSatisfy { $0[0] == 0x0C })
        XCTAssertTrue(tsa.requests.isEmpty)
        // Another card's identity on this channel stops before the PIN.
        let other = SigningService.CertificateSummary(der: TestIdentity.shared.certDER)
        XCTAssertThrowsError(try service.signPDF(original, pin: "246810", reader: "Core NFC", expectedCertificate: other))
        XCTAssertEqual(applet.commands.filter { $0[1] == 0x20 }.count, 2)
        session.end()
        XCTAssertThrowsError(try service.signPDF(original, pin: "246810", reader: "Core NFC", expectedCertificate: card))
    }

    func testAnNFCCardIsIdentifiedWithoutAnyoneChoosingACountry() throws {
        let identity = try ROSigningFixture()
        func romanian() throws -> (PACETestPeer, ROContactFixture) {
            let applet = ROContactFixture(certificate: identity.certificate)
            applet.contactless = true; applet.sign = identity.sign
            let peer = try PACETestPeer(); peer.application = applet.transmit
            return (peer, applet)
        }
        // Unknown card, no access number: the app learns that it is a CEI, and the card was asked for nothing secret.
        var (peer, applet) = try romanian()
        XCTAssertThrowsError(try ContactlessEID.identify(using: peer)) {
            XCTAssertEqual($0 as? ContactlessEID.Failure, .accessNumberRequired)
        }
        XCTAssertFalse(peer.commands.contains { [0x20, 0x22, 0x82, 0x86, 0x88].contains($0[1]) })
        // With the number: one channel, the signing certificate, still no PIN.
        (peer, applet) = try romanian()
        let card = try ContactlessEID.identify(using: peer, can: "246810")
        XCTAssertEqual(card.certificate.country, .romania)
        XCTAssertEqual(card.certificate.der, identity.certificate)
        XCTAssertNotNil(card.session)
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 })
        // A wrong number is said to be wrong. It is not a PIN and spends none.
        (peer, applet) = try romanian()
        XCTAssertThrowsError(try ContactlessEID.identify(using: peer, can: "111111", expecting: .romania)) {
            XCTAssertEqual($0 as? ContactlessEID.Failure, .accessNumberRejected)
        }
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 })
        // The CAN opened the channel. A later certificate refusal does not invalidate it.
        (peer, applet) = try romanian()
        applet.refuseFile = true
        XCTAssertThrowsError(try ContactlessEID.identify(using: peer, can: "246810", expecting: .romania)) {
            guard case CardError.apduError(0x6982) = $0 else { return XCTFail("Expected certificate refusal, got \($0)") }
        }
        XCTAssertFalse(applet.commands.contains { $0[1] == 0x20 })
        // The Moldovan card answers its own question and is never asked for an access number.
        let moldovan = ContactlessSimulator(state: SimulatedCardState(), identity: .shared)
        let found = try ContactlessEID.identify(using: moldovan, can: nil)
        XCTAssertEqual(found.certificate.country, .moldova)
        XCTAssertEqual(found.certificate.der, TestIdentity.shared.certDER)
        XCTAssertNil(found.session)
        XCTAssertFalse(moldovan.commands.contains { $0[1] == 0x86 || $0.suffix(2) == Data([0x01, 0x1C]) })
    }

    func testOnlyTheCEIAuthoritiesMakeARomanianSignerTrusted() throws {
        let root = try XCTUnwrap(RomanianTrust.root), subordinate = try XCTUnwrap(RomanianTrust.subordinate)
        XCTAssertTrue(RomanianTrust.verifies(subordinate, issuedBy: root))
        XCTAssertTrue(RomanianTrust.verifies(root, issuedBy: root))
        XCTAssertFalse(RomanianTrust.verifies(root, issuedBy: subordinate))
        XCTAssertTrue(RomanianTrust.isTrusted(subordinate) == false, "The authority is not its own leaf")
        let synthetic = try Fixtures.data("ro-cei-test.der")
        XCTAssertFalse(RomanianTrust.isTrusted(synthetic))
        XCTAssertTrue(RomanianTrust.issuers(of: synthetic).isEmpty)
        var changed = subordinate
        changed[changed.count - 20] ^= 1
        XCTAssertFalse(RomanianTrust.verifies(changed, issuedBy: root))
        XCTAssertFalse(RomanianTrust.isTrusted(TestIdentity.shared.certDER))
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

private extension SigningService.CertificateSummary {
    /// The fixture readers share one name.
    func reader(_ sessions: [ROContactFixture]) -> String { sessions.first?.readerName ?? "" }
}

/// Passes commands through and reports them, with the answer to reset a test chooses.
final class ProfileRecordingTransport: CardTransport {
    private let base: CardTransport
    private let record: (Data) -> Void
    let atr: Data?
    init(_ base: CardTransport, atr: Data?, record: @escaping (Data) -> Void) {
        self.base = base; self.atr = atr; self.record = record
    }
    var readerName: String { base.readerName }
    var isLocalReader: Bool { base.isLocalReader }
    func transmit(_ apdu: Data) throws -> Data { record(apdu); return try base.transmit(apdu) }
    func disconnect() { base.disconnect() }
}

/// The card's signing applet as far as the apps use it. It keeps the state a real card keeps: a verified
/// PIN, the key that was chosen and how, and it forgets the PIN when a signature key is chosen, so a program
/// that does not send it again after that gets no signature. Which forms of choosing a key it takes is the
/// test's choice; by default the first one of each list, the one a real card is known to take.
final class ROContactFixture: CardTransport {
    let readerName = "Synthetic RO contact reader"
    let isLocalReader = true
    let certificate: Data
    var commands: [Data] = []
    var disconnected = false
    var pinStatus: UInt16 = 0x9000
    /// The answer to a PIN sent after the first one; nil: the same answer.
    var laterPINStatus: UInt16?
    var refuseFile = false
    var contactless = false
    var authentication = false
    var accepted: Set<Data> = [CEISigningCommand.signing[0].selection, CEISigningCommand.authentication[0].selection]
    var sign: ((Data) throws -> Data)?
    private var verified = false, chosen: UInt8?, pins = 0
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
        case 0x20:
            XCTAssertEqual(command.count, 17, "Twelve bytes, filled with FF")
            XCTAssertEqual(command[3], authentication ? 3 : 5)
            pins += 1
            let status = pins > 1 ? laterPINStatus ?? pinStatus : pinStatus
            verified = status == 0x9000
            return Data([UInt8(status >> 8), UInt8(status & 255)])
        case 0x22:
            XCTAssertEqual(command.last, authentication ? 0x81 : 0x8E, "Each PIN opens its own key only")
            guard accepted.contains(command) else { chosen = nil; return Data(hex: "6A80") }
            chosen = command[3]
            if chosen == 0xB6, !authentication { verified = false }
            return Data(hex: "9000")
        case 0x2A, 0x88:
            guard chosen == (command[1] == 0x88 ? 0xA4 : 0xB6) else { return Data(hex: "6985") }
            guard verified, let sign else { return Data(hex: "6982") }
            verified = authentication
            return try sign(command.subdata(in: 5..<53)) + Data(hex: "9000")
        default: XCTFail("Unexpected RO command"); return Data(hex: "6D00")
        }
    }
}

#if canImport(Security) || os(Linux)
struct ROSigningFixture {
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
