import XCTest
@testable import MoldSignKit

/// Phone signer (spec/phone-signer.md): message rules, link encryption, and a document signed on the
/// "computer" with a simulated card on the "phone". No Bluetooth, no physical card, no PKI call.
final class PhoneSignerTests: XCTestCase {
    private let sha256Info = XAdESSigner.digestInfoForSHA256(Data("document".utf8).sha256())

    // MARK: Digest policy and messages

    func testOnlyCompleteDigestInfosAreAccepted() {
        XCTAssertEqual(PhoneSignerDigestPolicy.algorithm(of: sha256Info), .sha256)
        XCTAssertEqual(PhoneSignerDigestPolicy.algorithm(of: XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("x".utf8))), .sha1)
        XCTAssertEqual(PhoneSignerDigestPolicy.digest(of: sha256Info), Data("document".utf8).sha256())
        // A bare hash, a truncated or padded DigestInfo and a raw RSA block are all refused.
        XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: Data("document".utf8).sha256()))
        XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: sha256Info.dropLast()))
        XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: sha256Info + Data([0])))
        XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: Data(count: 512)))
        XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: Data()))
    }

    func testMessagesRoundTrip() throws {
        let request = PhoneSignerSignRequest(id: "r1", batch: "b1", index: 1, documents: ["a.pdf", "b.pdf"],
                                             origin: "https://msign.gov.md",
                                             certificateSHA256: String(repeating: "AB", count: 32), digestInfo: sha256Info)
        XCTAssertTrue(request.isWellFormed)
        XCTAssertEqual(request.certificateSHA256, String(repeating: "ab", count: 32))
        let messages: [PhoneSignerMessage] = [
            .hello(name: "MacBook", version: 1), .identity(certificate: Data([1, 2, 3]), name: "iPhone"),
            .identity(certificate: nil, name: "iPhone"),
            .identity(certificate: Data([1, 2, 3]), name: "iPhone", token: .ePass2003),
            .identity(certificate: Data([1, 2, 3]), name: "iPhone", token: .idPrime), .pair(name: "MacBook"), .pairingCode("048213"),
            .paired(nonce: Data(repeating: 7, count: 16)), .paired(nonce: nil),
            .failure(id: "pair", failure: PhoneSignerFailure(.wrongCode, attemptsLeft: 2)), .sign(request),
            .progress(id: "r1", stage: .waitingForCard), .signature(id: "r1", signature: Data([9]), certificate: Data([8])),
            .failure(id: "r1", failure: PhoneSignerFailure(.wrongPIN, attemptsLeft: 2)), .cancel(id: "r1"),
        ]
        for message in messages {
            XCTAssertEqual(try PhoneSignerMessage(encoded: message.encoded()), message)
        }
    }

    func testMalformedMessagesAreRefused() {
        for text in ["", "{}", #"{"type":"sign"}"#, #"{"type":"launch"}"#, #"{"type":"hello","name":"x"}"#,
                     #"{"type":"signature","id":"1","signature":"!!","certificate":"AA=="}"#,
                     #"{"type":"pairCode"}"#, #"{"type":"pairCode","code":"12345"}"#, #"{"type":"pairCode","code":"12345a"}"#,
                     #"{"type":"pairCode","code":"1234567"}"#, #"{"type":"paired","nonce":"AQID"}"#] {
            XCTAssertThrowsError(try PhoneSignerMessage(encoded: Data(text.utf8)), text)
        }
        XCTAssertThrowsError(try PhoneSignerMessage(encoded: Data(count: PhoneSigner.maxMessageBytes + 1)))
        // More documents than the approval sheet may list.
        let names = (0...PhoneSigner.maxDocuments).map { "\($0).pdf" }
        let json = try! JSONSerialization.data(withJSONObject: [
            "type": "sign", "id": "1", "batch": "b", "index": 0, "documents": names,
            "certificateSHA256": String(repeating: "a", count: 64), "digestInfo": sha256Info.base64EncodedString()])
        XCTAssertThrowsError(try PhoneSignerMessage(encoded: json))
    }

    func testRequestBoundsAreChecked() {
        func request(index: Int = 0, documents: [String] = ["a.pdf"], hash: String = String(repeating: "a", count: 64),
                     digestInfo: Data? = nil) -> PhoneSignerSignRequest {
            PhoneSignerSignRequest(batch: "b", index: index, documents: documents, certificateSHA256: hash,
                                   digestInfo: digestInfo ?? sha256Info)
        }
        XCTAssertTrue(request().isWellFormed)
        XCTAssertFalse(request(index: 1).isWellFormed)
        XCTAssertFalse(request(documents: []).isWellFormed)
        XCTAssertFalse(request(hash: "abc").isWellFormed)
        XCTAssertFalse(request(digestInfo: Data(count: 256)).isWellFormed)
    }

    func testLongNamesAreShortenedAndAFullBatchStillFits() throws {
        let long = String(repeating: "Документ ", count: 20) + "final.pdf"
        let short = PhoneSigner.documentName(long)
        XCTAssertEqual(short.unicodeScalars.count, PhoneSigner.maxDocumentNameLength)
        XCTAssertTrue(short.hasPrefix("Документ "))
        XCTAssertTrue(short.hasSuffix("final.pdf"))
        XCTAssertEqual(PhoneSigner.documentName("a\u{0}b\n.pdf"), "ab.pdf")
        XCTAssertEqual(PhoneSigner.documentName(""), "-")
        // Fifty of the longest names in four-byte characters: the largest request there can be.
        let widest = String(repeating: "\u{1F4C4}", count: 200)
        let request = PhoneSignerSignRequest(batch: "b", index: 49, documents: Array(repeating: widest, count: 80),
                                             origin: String(repeating: "о", count: 400),
                                             certificateSHA256: String(repeating: "a", count: 64), digestInfo: sha256Info)
        XCTAssertEqual(request.documents.count, PhoneSigner.maxDocuments)
        XCTAssertTrue(request.isWellFormed)
        let encoded = try PhoneSignerMessage.sign(request).encoded()
        XCTAssertLessThanOrEqual(encoded.count, PhoneSigner.maxMessageBytes)
        XCTAssertEqual(try PhoneSignerMessage(encoded: encoded), .sign(request))
        // With the record header and the authentication tag it still fits one record.
        XCTAssertLessThanOrEqual(1 + encoded.count + 16, PhoneSignerRecordStream.maxRecordBytes)
    }

    func testPairingLinkRoundTripAndStrictParsing() throws {
        let key = PhoneSignerIdentityKey()
        let offer = PhoneSignerPairingOffer(computerKey: key.publicKey, secret: Data(repeating: 7, count: 16),
                                            computerName: "MacBook Pro lui Ion")
        XCTAssertEqual(offer.url.scheme, "esemnbun")
        XCTAssertEqual(PhoneSignerPairingOffer(url: offer.url), offer)
        var components = try XCTUnwrap(URLComponents(url: offer.url, resolvingAgainstBaseURL: false))
        components.queryItems?.removeAll { $0.name == "s" }
        XCTAssertNil(PhoneSignerPairingOffer(url: try XCTUnwrap(components.url)))
        XCTAssertNil(PhoneSignerPairingOffer(url: try XCTUnwrap(URL(string: "esemnbun://browser?url=https://example.md"))))
        XCTAssertNil(PhoneSignerPairingOffer(url: try XCTUnwrap(URL(string: "esemnbun://pair?v=2&k=AA&s=AA&n=x"))))
    }

    func testRecordStreamReassemblesAnyChunking() throws {
        let records = [Data([1]), Data(repeating: 2, count: 700), Data(repeating: 3, count: 20)]
        for size in [1, 2, 3, 20, 185, 512] {
            var stream = PhoneSignerRecordStream()
            var received: [Data] = []
            for record in records {
                for chunk in try PhoneSignerRecordStream.chunks(of: record, size: size) {
                    XCTAssertLessThanOrEqual(chunk.count, size)
                    received += try stream.append(chunk)
                }
            }
            XCTAssertEqual(received, records, "chunk size \(size)")
        }
        var stream = PhoneSignerRecordStream()
        XCTAssertThrowsError(try stream.append(Data([0xFF, 0xFF, 1])))
        XCTAssertThrowsError(try PhoneSignerRecordStream.frame(Data()))
        XCTAssertThrowsError(try PhoneSignerRecordStream.frame(Data(count: PhoneSignerRecordStream.maxRecordBytes + 1)))
    }

    // MARK: Link encryption

    private func sessionChannels(computer: PhoneSignerIdentityKey = PhoneSignerIdentityKey(),
                                 phone: PhoneSignerIdentityKey = PhoneSignerIdentityKey()) throws
        -> (computer: PhoneSignerChannel, phone: PhoneSignerChannel) {
        let handshake = try PhoneSignerComputerHandshake(identity: computer, phoneKey: phone.publicKey)
        let reply = try PhoneSignerPhoneHandshake.answer(offer: handshake.offer, identity: phone,
                                                         computers: [Data(repeating: 2, count: 33), computer.publicKey])
        XCTAssertEqual(reply.computer, computer.publicKey)
        return (try handshake.finish(answer: reply.answer), reply.channel)
    }

    func testSessionChannelsCarryMessagesBothWays() throws {
        let channels = try sessionChannels()
        for index in 0..<3 {
            let toPhone = PhoneSignerMessage.cancel(id: "to-phone-\(index)")
            XCTAssertEqual(try channels.phone.open(channels.computer.seal(toPhone)), toPhone)
            let toComputer = PhoneSignerMessage.progress(id: "to-computer-\(index)", stage: .signing)
            XCTAssertEqual(try channels.computer.open(channels.phone.seal(toComputer)), toComputer)
        }
    }

    func testReplayedAlteredAndReflectedRecordsFail() throws {
        let channels = try sessionChannels()
        let first = try channels.computer.seal(.cancel(id: "1"))
        XCTAssertNoThrow(try channels.phone.open(first))
        XCTAssertThrowsError(try channels.phone.open(first), "replay")
        var altered = try channels.computer.seal(.cancel(id: "2"))
        altered[altered.count - 1] ^= 1
        XCTAssertThrowsError(try channels.phone.open(altered), "altered")
        // A record cannot be bounced back to its sender.
        XCTAssertThrowsError(try channels.computer.open(try channels.computer.seal(.cancel(id: "3"))), "reflected")
    }

    func testPhoneRefusesComputersItIsNotPairedWith() throws {
        let phone = PhoneSignerIdentityKey()
        let stranger = try PhoneSignerComputerHandshake(identity: PhoneSignerIdentityKey(), phoneKey: phone.publicKey)
        XCTAssertThrowsError(try PhoneSignerPhoneHandshake.answer(offer: stranger.offer, identity: phone,
                                                                  computers: [PhoneSignerIdentityKey().publicKey])) {
            XCTAssertEqual($0 as? PhoneSignerHandshakeFailure, .unknownPeer)
        }
        // An offer addressed to another phone cannot even be read.
        let other = try PhoneSignerComputerHandshake(identity: PhoneSignerIdentityKey(),
                                                     phoneKey: PhoneSignerIdentityKey().publicKey)
        XCTAssertThrowsError(try PhoneSignerPhoneHandshake.answer(offer: other.offer, identity: phone, computers: [])) {
            XCTAssertEqual($0 as? PhoneSignerHandshakeFailure, .authenticationFailed)
        }
    }

    func testComputerRejectsAPhoneWithoutThePairedKey() throws {
        let computer = PhoneSignerIdentityKey(), phone = PhoneSignerIdentityKey(), impostor = PhoneSignerIdentityKey()
        let handshake = try PhoneSignerComputerHandshake(identity: computer, phoneKey: phone.publicKey)
        // The impostor cannot read the offer; even an answer built for its own key fails confirmation.
        let own = try PhoneSignerComputerHandshake(identity: computer, phoneKey: impostor.publicKey)
        let reply = try PhoneSignerPhoneHandshake.answer(offer: own.offer, identity: impostor, computers: [computer.publicKey])
        XCTAssertThrowsError(try handshake.finish(answer: reply.answer))
        XCTAssertThrowsError(try handshake.finish(answer: Data([0x0F]))) {
            XCTAssertEqual($0 as? PhoneSignerHandshakeFailure, .unknownPeer)
        }
    }

    func testPairingNeedsTheScannedSecretAndYieldsUsableKeys() throws {
        let computer = PhoneSignerIdentityKey(), phone = PhoneSignerIdentityKey()
        let pairing = PhoneSignerComputerPairing(identity: computer, computerName: "MacBook")
        XCTAssertEqual(pairing.pairing.secret.count, PhoneSignerPairingOffer.secretBytes)
        XCTAssertNotEqual(pairing.pairing.secret, PhoneSignerComputerPairing(identity: computer, computerName: "MacBook").pairing.secret)
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: pairing.pairing.url))
        let reply = try PhoneSignerPhoneHandshake.answerPairing(offer: pairing.offer, identity: phone, pairing: scanned,
                                                                phoneName: "iPhone lui Ion")
        let result = try pairing.finish(answer: reply.answer)
        XCTAssertEqual(result.phoneKey, phone.publicKey)
        XCTAssertEqual(result.phoneName, "iPhone lui Ion")
        XCTAssertEqual(try reply.channel.open(result.channel.seal(.pair(name: "MacBook"))), .pair(name: "MacBook"))
        XCTAssertEqual(try result.channel.open(reply.channel.seal(.paired(nonce: nil))), .paired(nonce: nil))

        // The connection code: six digits that the phone can check only with the computer's nonce.
        XCTAssertEqual(result.code.utf8.count, PhoneSigner.pairingCodeLength)
        XCTAssertTrue(result.code.utf8.allSatisfy { (0x30...0x39).contains($0) })
        XCTAssertTrue(reply.check.accepts(code: result.code, nonce: result.nonce))
        XCTAssertFalse(reply.check.accepts(code: result.code == "000000" ? "000001" : "000000", nonce: result.nonce))
        // A computer that picks its nonce after seeing the phone's answer is caught by the commitment.
        XCTAssertFalse(reply.check.accepts(code: result.code, nonce: Data(count: 16)))
        // An offer without the commitment is not a pairing offer.
        XCTAssertThrowsError(try PhoneSignerPhoneHandshake.answerPairing(
            offer: Data(pairing.offer.prefix(34)), identity: phone, pairing: scanned, phoneName: "iPhone"))

        // A phone that guessed the secret, or scanned another computer's code, is refused.
        let guessed = PhoneSignerPairingOffer(computerKey: computer.publicKey, secret: Data(count: 16), computerName: "MacBook")
        let wrong = try PhoneSignerPhoneHandshake.answerPairing(offer: pairing.offer, identity: phone, pairing: guessed,
                                                                phoneName: "Intruder")
        XCTAssertThrowsError(try pairing.finish(answer: wrong.answer)) {
            XCTAssertEqual($0 as? PhoneSignerHandshakeFailure, .authenticationFailed)
        }
        // The keys stored by pairing open a later session.
        XCTAssertNoThrow(try sessionChannels(computer: computer, phone: phone))
    }

    // MARK: Whole flow over an in-memory link

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }

    func testHUBUsesPairedNameAndReturnsOnlyAnOfficialRedirectWithoutASigningCard() async throws {
        let phoneKey = PhoneSignerIdentityKey()
        let computerKey = PhoneSignerIdentityKey()
        let phonePeer = PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone")
        let computerPeer = PhoneSignerPeer(key: computerKey.publicKey, name: "Test Mac")
        let logins = Counter()
        var host = PhoneSignerPhoneHost(phoneName: "Phone", certificate: { nil }, sign: { _, _, _ in
            XCTFail("HUB must never request a document signature")
            throw PhoneSignerFailure(.unsupported)
        })
        host.hubLogin = { computer in
            XCTAssertEqual(computer.name, computerPeer.name)
            logins.increment()
            if logins.value == 1 { return URL(string: "https://invalid.example/")! }
            return URL(string: "https://hub.mai.gov.ro/return")!
        }
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey,
                                                    computers: [computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: computerKey,
                                                                phone: phonePeer, computerName: "Other")
        defer { session.close(); serving.cancel() }
        XCTAssertTrue(session.supportsHUB)
        XCTAssertNil(session.certificate)
        do {
            _ = try await session.requestHUBLogin()
            XCTFail("Accepted a foreign URL")
        } catch let error as PhoneSignerFailure {
            XCTAssertEqual(error.code, .invalidRequest)
        }
        let url = try await session.requestHUBLogin()
        XCTAssertEqual(url.absoluteString, "https://hub.mai.gov.ro/return")
    }

    // The phone's side signs with the simulated card, which exists only where Security makes its test key.
    #if canImport(Security)
    private struct Devices {
        let computerKey = PhoneSignerIdentityKey()
        let phoneKey = PhoneSignerIdentityKey()
        let card = SimulatedCardState()
        let identity = TestIdentity.shared
        var computerPeer: PhoneSignerPeer { PhoneSignerPeer(key: computerKey.publicKey, name: "Test Mac") }
        var phonePeer: PhoneSignerPeer { PhoneSignerPeer(key: phoneKey.publicKey, name: "Test phone") }

        /// A phone whose owner always approves and enters `pin`.
        func host(pin: String = "1234", approvals: Counter = Counter()) -> PhoneSignerPhoneHost {
            let card = card, identity = identity
            return PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { identity.certDER }, sign: { request, _, progress in
                approvals.increment()
                progress(.waitingForCard)
                let service = SigningService()
                service.transportFactory = { _ in SimulatedCosmoXCard(state: card, identity: identity) }
                progress(.signing)
                return try service.signDigestInfo(request.digestInfo, pin: pin, expectedCertificateDER: identity.certDER)
            })
        }
    }

    private func request(_ devices: Devices, digestInfo: Data, certificate: Data? = nil) -> PhoneSignerSignRequest {
        PhoneSignerSignRequest(batch: "batch", index: 0, documents: ["contract.xml"],
                               certificateSHA256: (certificate ?? devices.identity.certDER).sha256().hexString,
                               digestInfo: digestInfo)
    }

    func testComputerSignsADocumentWithTheCardOnThePhone() async throws {
        let devices = Devices()
        let approvals = Counter()
        var host = devices.host(approvals: approvals)
        host.sharePreview = { _, _ in
            XCTFail("Signing must never request a saved preview")
            throw PhoneSignerFailure(.declined)
        }
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        XCTAssertEqual(session.certificate, devices.identity.certDER)
        XCTAssertEqual(session.phoneName, "Test phone")
        XCTAssertTrue(session.supportsPreview)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("phone-signer-\(UUID()).xml")
        try Data("<document>Phone signer test</document>".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let certificate = devices.identity.certDER
        let stages = StageLog()
        let signed = try await Task.detached {
            try SigningService().signXAdES(files: [url], format: .bes, type: .enveloping, certificateDER: certificate) { digestInfo in
                try session.signAndWait(PhoneSignerSignRequest(batch: "batch", index: 0, documents: [url.lastPathComponent],
                                                               certificateSHA256: certificate.sha256().hexString,
                                                               digestInfo: digestInfo),
                                        certificateDER: certificate) { stages.add($0) }
            }
        }.outcome
        let report = try XCTUnwrap(Validator.validateXAdES(signed, referencedFiles: [:]).first)
        XCTAssertTrue(report.signatureValid)
        XCTAssertTrue(report.contentIntact)
        XCTAssertEqual(devices.card.verifyAttempts, 1)
        XCTAssertEqual(devices.card.signedDigestInfos.count, 1)
        XCTAssertEqual(approvals.value, 1)
        XCTAssertEqual(stages.values, [.waitingForApproval, .waitingForCard, .signing])
        // Nothing but handshake and encrypted records crossed the link: no PIN, no certificate in the clear.
        let wire = computerLink.sent + phoneLink.sent
        XCTAssertFalse(wire.contains { $0.range(of: Data("1234".utf8)) != nil })
        XCTAssertFalse(wire.contains { $0.range(of: certificate.prefix(64)) != nil })

        session.close()
        try await serving.outcome
    }

    /// PS-08: a page asks the computer's bridge, and the card that answers is at the phone. The phone hears
    /// which site asks; one approval there serves the page's batch; the computer asks nothing.
    func testAPageSignsThroughTheBridgeWithTheCardOnThePhone() async throws {
        let devices = Devices()
        let seen = TestLog<PhoneSignerSignRequest>()
        let card = devices.card, identity = devices.identity
        let host = PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { identity.certDER }, sign: { request, _, progress in
            seen.add(request)
            progress(.waitingForCard)
            let service = SigningService()
            service.transportFactory = { _ in SimulatedCosmoXCard(state: card, identity: identity) }
            return try service.signDigestInfo(request.digestInfo, pin: "1234", expectedCertificateDER: identity.certDER)
        })
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        let stages = TestLog<PhoneSignerStage?>()
        let server = MoldSignServer(tlsP12: nil, httpPort: 28766, httpsPort: 28767, allowsFileSystemRoutes: false)
        server.authorize = { _ in XCTFail("nothing is asked on the computer"); return .deny }
        server.remoteCard = {
            MoldSignServer.RemoteCard(phone: session, certificate: SigningService.CertificateSummary(der: identity.certDER)) {
                stages.add($0)
            }
        }
        try server.start()
        defer { server.stop() }

        let results = try await Task.detached { () -> [String] in
            func send(_ method: String, _ path: String, _ body: Data?) throws -> String {
                String(decoding: try PlainHTTP.sendReturningRaw(method: method, url: "http://127.0.0.1:28766\(path)", body: body,
                                                                contentType: body == nil ? nil : "application/json",
                                                                extraHeaders: ["Origin: https://msign.gov.md"], timeout: 30), as: UTF8.self)
            }
            func session(_ created: String) -> String {
                created.components(separatedBy: "/PKCS11/").last?.components(separatedBy: "/").first ?? ""
            }
            // A page lists the identities before it signs. The listener may accept connections only after
            // `start()` returned: ask until the bridge answers.
            var asked = 0
            while (try? send("GET", "/certificates", nil))?.hasPrefix("HTTP/1.1 200") != true, asked < 100 {
                asked += 1
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let body = Data(#"{"data":"PGRvYz4xPC9kb2M+","contentType":"Xml","signFormat":"XAdES-BES","signatureType":"Embedded","algorithm":"SHA-1"}"#.utf8)
            let first = session(try send("POST", "/sign/data", body))
            let one = try send("GET", "/sign/data/PKCS11/\(first)/Any?keep_pin_session=1", nil)
            let second = session(try send("POST", "/sign/data?use_pin_session=\(first)", body))
            return [first, one, try send("GET", "/sign/data/PKCS11/\(second)/Any", nil)]
        }.outcome
        for answer in results.dropFirst() {
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 200"), answer)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(answer.components(separatedBy: "\r\n\r\n").last).utf8)) as? [String: Any])
            let xml = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(json["base64File"] as? String)))
            let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: [:]).first)
            XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains("xmldsig#rsa-sha1"))
            XCTAssertTrue(report.signatureValid && report.contentIntact, report.summary)
            XCTAssertTrue(report.usesLegacySHA1)
            XCTAssertFalse(report.trustConfirmed)
        }
        // The phone heard the site, a name for the unnamed content, and one batch for both documents.
        XCTAssertEqual(seen.values.map(\.origin), ["https://msign.gov.md", "https://msign.gov.md"])
        XCTAssertEqual(seen.values.map(\.documents), [["XAdES-BES"], ["XAdES-BES"]])
        XCTAssertEqual(seen.values.map(\.batch), [results[0], results[0]])
        XCTAssertEqual(devices.card.signedDigestInfos.count, 2)
        // The computer mirrored the phone's stages and cleared them after each answer.
        XCTAssertEqual(stages.values.filter { $0 == nil }.count, 2)
        XCTAssertTrue(stages.values.contains(.waitingForCard))

        session.close()
        try await serving.outcome
    }

    func testWrongPINReachesTheCardOnceAndIsReportedWithAttemptsLeft() async throws {
        let devices = Devices()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: devices.host(pin: "9999"))
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        do {
            _ = try await session.sign(request(devices, digestInfo: sha256Info), certificateDER: devices.identity.certDER)
            XCTFail("A wrong PIN must not produce a signature")
        } catch CardError.wrongPIN(let remaining) {
            XCTAssertEqual(remaining, 2)
        }
        guard case CardError.wrongPIN(nil) = PhoneSignerFailure(.wrongPIN).cardError else {
            return XCTFail("A phone that names no count must not become zero attempts left")
        }
        XCTAssertEqual(devices.card.verifyAttempts, 1)
        XCTAssertTrue(devices.card.signedDigestInfos.isEmpty)
        session.close()
        try await serving.outcome
    }

    func testPhoneNeverAsksTheOwnerForAnotherCardOrAMalformedDigest() async throws {
        let devices = Devices()
        let approvals = Counter()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: devices.host(approvals: approvals))
        }
        // Drive the computer side by hand so requests the real client would never send reach the phone.
        let handshake = try PhoneSignerComputerHandshake(identity: devices.computerKey, phoneKey: devices.phoneKey.publicKey)
        try await computerLink.send(handshake.offer)
        let channel = try handshake.finish(answer: try await computerLink.receive())
        try await computerLink.send(channel.seal(.hello(name: "Test Mac", version: PhoneSigner.protocolVersion)))
        guard case .identity(let announced, _, _, _, _) = try channel.open(try await computerLink.receive()) else {
            return XCTFail("Expected the phone's identity")
        }
        XCTAssertEqual(announced, devices.identity.certDER)

        let other = try TestIdentity(commonName: "OTHER SYNTHETIC CARD")
        try await computerLink.send(channel.seal(.sign(request(devices, digestInfo: sha256Info, certificate: other.certDER))))
        guard case .failure(_, let wrongCard) = try channel.open(try await computerLink.receive()) else {
            return XCTFail("Expected a refusal")
        }
        XCTAssertEqual(wrongCard.code, .cardChanged)

        try await computerLink.send(channel.seal(.sign(request(devices, digestInfo: Data(count: 512)))))
        guard case .failure(_, let malformed) = try channel.open(try await computerLink.receive()) else {
            return XCTFail("Expected a refusal")
        }
        XCTAssertEqual(malformed.code, .invalidRequest)

        XCTAssertEqual(approvals.value, 0)
        XCTAssertEqual(devices.card.verifyAttempts, 0)
        computerLink.close()
        try await serving.outcome
    }

    func testAStrangerIsToldToLeaveAndNothingIsShown() async throws {
        let devices = Devices()
        let approvals = Counter()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: devices.host(approvals: approvals))
        }
        do {
            _ = try await PhoneSignerComputerSession.open(link: computerLink, identity: PhoneSignerIdentityKey(),
                                                          phone: devices.phonePeer, computerName: "Stranger")
            XCTFail("An unpaired computer must not get a session")
        } catch {
            XCTAssertEqual(error as? PhoneSignerHandshakeFailure, .unknownPeer)
        }
        do { try await serving.value; XCTFail("The phone must refuse the link") } catch {}
        XCTAssertEqual(approvals.value, 0)
    }

    /// One pairing attempt over an in-memory link. `typing` is the owner at the phone.
    private func pairOnce(_ devices: Devices, stored: TestBox<PhoneSignerPeer>, shown: TestBox<String>,
                          typing: @escaping @Sendable (_ shown: String, _ attemptsLeft: Int?) async -> String?
    ) async throws -> (session: Result<PhoneSignerComputerSession, Error>, phone: Result<Void, Error>) {
        var host = devices.host()
        host.paired = { stored.set($0) }
        host.pairingCode = { _, left in await typing(shown.value ?? "", left) }
        let pairing = PhoneSignerComputerPairing(identity: devices.computerKey, computerName: "Test Mac")
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: pairing.pairing.url))
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey, computers: [],
                                                    pairing: scanned, host: host)
        }
        let session: Result<PhoneSignerComputerSession, Error>
        do {
            session = .success(try await PhoneSignerComputerSession.pair(
                link: computerLink, pairing: pairing, computerName: "Test Mac") { name, code, _ in
                    XCTAssertEqual(name, "Test phone")
                    shown.set(code)
                })
        } catch {
            session = .failure(error)
        }
        if case .success(let live) = session {
            XCTAssertEqual(live.phoneKey, devices.phoneKey.publicKey)
            XCTAssertEqual(live.certificate, devices.identity.certDER)
            live.close()
        }
        do {
            try await serving.outcome
            return (session, .success(()))
        } catch {
            return (session, .failure(error))
        }
    }

    private func wrong(_ code: String) -> String { code == "111111" ? "222222" : "111111" }

    func testPairingCompletesOnlyWithTheCodeTypedOnThePhone() async throws {
        let devices = Devices()

        // Three wrong codes: the tries are used up and nothing is stored.
        var stored = TestBox<PhoneSignerPeer>(), shown = TestBox<String>()
        let asked = TestBox<[Int?]>([])
        var outcome = try await pairOnce(devices, stored: stored, shown: shown) { code, left in
            asked.set((asked.value ?? []) + [left])
            return left == 0 ? nil : self.wrong(code)
        }
        if case .failure(let error) = outcome.session {
            XCTAssertEqual((error as? PhoneSignerFailure)?.code, .wrongCode)
        } else { XCTFail("Wrong codes must not pair") }
        XCTAssertNil(stored.value)
        XCTAssertEqual(asked.value ?? [], [nil, 2, 1, 0])

        // The owner gives up on the phone: the computer is told and nothing is stored.
        stored = TestBox(); shown = TestBox()
        outcome = try await pairOnce(devices, stored: stored, shown: shown) { _, _ in nil }
        if case .failure(let error) = outcome.session {
            XCTAssertEqual((error as? PhoneSignerFailure)?.code, .cancelled)
        } else { XCTFail("A withdrawn pairing must not pair") }
        XCTAssertNil(stored.value)

        // A typo, then the right code: both sides hold the other's key and the link goes on as a session.
        stored = TestBox(); shown = TestBox()
        let tries = Counter()
        outcome = try await pairOnce(devices, stored: stored, shown: shown) { code, left in
            tries.increment()
            return left == nil ? self.wrong(code) : code
        }
        if case .failure(let error) = outcome.session { XCTFail("Pairing failed: \(error)") }
        if case .failure(let error) = outcome.phone { XCTFail("The phone ended with \(error)") }
        XCTAssertEqual(tries.value, 2)
        XCTAssertEqual(stored.value?.key, devices.computerKey.publicKey)
        XCTAssertEqual(stored.value?.name, "Test Mac")
        XCTAssertEqual(shown.value?.utf8.count, PhoneSigner.pairingCodeLength)
    }

    func testPhoneStopsAskingForTheCodeWhenTheComputerGoesAway() async throws {
        let devices = Devices()
        let stored = TestBox<PhoneSignerPeer>(), asking = TestBox<Bool>()
        var host = devices.host()
        host.paired = { stored.set($0) }
        host.pairingCode = { _, _ in
            asking.set(true)
            // The owner never types; only cancellation ends this.
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            return nil
        }
        let pairing = PhoneSignerComputerPairing(identity: devices.computerKey, computerName: "Test Mac")
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: pairing.pairing.url))
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey, computers: [],
                                                    pairing: scanned, host: host)
        }
        let pairingTask = Task {
            try await PhoneSignerComputerSession.pair(link: computerLink, pairing: pairing, computerName: "Test Mac") { _, _, _ in }
        }
        let started = Date()
        while asking.value != true, Date().timeIntervalSince(started) < 5 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(asking.value, true)
        computerLink.close()   // the owner cancelled on the computer
        do { _ = try await pairingTask.value; XCTFail("A closed link must not pair") } catch {}
        try await serving.outcome
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        XCTAssertNil(stored.value)
    }

    func testPhoneRefusesAComputerThatAcceptsAnyCode() async throws {
        let devices = Devices()
        let stored = TestBox<PhoneSignerPeer>(), typed = TestBox<String>()
        var host = devices.host()
        host.paired = { stored.set($0) }
        host.pairingCode = { _, _ in typed.value }
        let pairing = PhoneSignerComputerPairing(identity: devices.computerKey, computerName: "Test Mac")
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: pairing.pairing.url))
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey, computers: [],
                                                    pairing: scanned, host: host)
        }
        try await computerLink.send(pairing.offer)
        let answer = try pairing.finish(answer: try await computerLink.receive())
        // The owner types digits that are not on this computer's screen (they cannot see it)...
        typed.set(wrong(answer.code))
        try await computerLink.send(answer.channel.seal(.pair(name: "Somebody's Mac")))
        guard case .pairingCode = try answer.channel.open(try await computerLink.receive()) else {
            return XCTFail("The phone must send what the owner typed")
        }
        // ...and the computer claims they were right.
        try await computerLink.send(answer.channel.seal(.paired(nonce: answer.nonce)))
        do { try await serving.value; XCTFail("The phone must refuse") } catch {
            XCTAssertEqual(error as? PhoneSignerHandshakeFailure, .authenticationFailed)
        }
        XCTAssertNil(stored.value)
    }

    func testPhoneAnnouncesAnotherCardOverTheSameLink() async throws {
        let devices = Devices()
        let current = TestBox<Data>(devices.identity.certDER)
        let (changes, announce) = AsyncStream<Void>.makeStream()
        var host = PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { current.value },
                                        sign: { _, _, _ in throw PhoneSignerFailure(.declined) })
        host.identityChanges = { changes }
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        XCTAssertEqual(session.certificate, devices.identity.certDER)
        current.clear()
        announce.yield()
        let started = Date()
        while session.certificate != nil, Date().timeIntervalSince(started) < 5 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(session.certificate)
        XCTAssertTrue(session.isOpen)
        session.close()
        try await serving.outcome
    }

    func testLosingTheLinkFailsTheWaitingRequest() async throws {
        let devices = Devices()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let host = PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { devices.identity.certDER }, sign: { _, _, _ in
            // The owner never answers.
            try await Task.sleep(nanoseconds: 60_000_000_000)
            throw PhoneSignerFailure(.declined)
        })
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        let waiting = Task {
            try await session.sign(self.request(devices, digestInfo: self.sha256Info), certificateDER: devices.identity.certDER)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        phoneLink.close()
        do { _ = try await waiting.value; XCTFail("The request must fail") } catch {
            XCTAssertEqual((error as? PhoneSignerFailure)?.code, .connectionLost)
        }
        XCTAssertFalse(session.isOpen)
        try await serving.outcome
        XCTAssertEqual(devices.card.verifyAttempts, 0)
    }

    func testOneRequestAtATimeAndCancellingWithdrawsItOnThePhone() async throws {
        let devices = Devices()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let asked = Counter(), stopped = Counter()
        let host = PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { devices.identity.certDER }, sign: { _, _, _ in
            asked.increment()
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch {
                stopped.increment()
                throw error
            }
            throw PhoneSignerFailure(.declined)
        })
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        let certificate = devices.identity.certDER
        func code(_ error: Error) -> PhoneSignerFailureCode? { (error as? PhoneSignerFailure)?.code }
        func until(_ reached: @escaping () -> Bool) async throws {
            for _ in 0..<300 where !reached() { try await Task.sleep(nanoseconds: 10_000_000) }
        }

        // A request for another card is refused here, before anything is sent.
        do {
            _ = try await session.sign(request(devices, digestInfo: sha256Info), certificateDER: Data(certificate.reversed()))
            XCTFail("A request for another certificate must not be sent")
        } catch { XCTAssertEqual(code(error), .invalidRequest) }

        // Withdrawn before it was sent: the phone never hears of it.
        let early = Task { () async throws -> Data in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await session.sign(self.request(devices, digestInfo: self.sha256Info), certificateDER: certificate)
        }
        do { _ = try await early.value; XCTFail("Cancelled before it started") } catch { XCTAssertTrue(error is CancellationError) }

        let first = Task { try await session.sign(self.request(devices, digestInfo: self.sha256Info), certificateDER: certificate) }
        try await until { asked.value == 1 }
        XCTAssertEqual(asked.value, 1)
        do {
            _ = try await session.sign(request(devices, digestInfo: sha256Info), certificateDER: certificate)
            XCTFail("Only one request is in flight")
        } catch { XCTAssertEqual(code(error), .busy) }

        session.cancelPending()
        do { _ = try await first.value; XCTFail("Withdrawn") } catch { XCTAssertTrue(error is CancellationError) }
        try await until { stopped.value == 1 }
        XCTAssertEqual(stopped.value, 1, "The phone stops asking its owner")

        // Cancelling the caller's task withdraws the request the same way.
        let second = Task { try await session.sign(self.request(devices, digestInfo: self.sha256Info), certificateDER: certificate) }
        try await until { asked.value == 2 }
        second.cancel()
        do { _ = try await second.value; XCTFail("Withdrawn") } catch { XCTAssertTrue(error is CancellationError) }
        try await until { stopped.value == 2 }
        XCTAssertEqual(stopped.value, 2)
        XCTAssertEqual(devices.card.verifyAttempts, 0)

        session.close()
        do {
            _ = try await session.sign(request(devices, digestInfo: sha256Info), certificateDER: certificate)
            XCTFail("The link is closed")
        } catch { XCTAssertEqual(code(error), .connectionLost) }
        try await serving.outcome
    }

    func testThePhoneNeverHandsOverASignatureThatDoesNotVerify() async throws {
        let devices = Devices()
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let host = PhoneSignerPhoneHost(phoneName: "Test phone", certificate: { devices.identity.certDER }, sign: { _, _, _ in
            Data(repeating: 0x5A, count: 512)
        })
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: devices.phoneKey,
                                                    computers: [devices.computerPeer], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: devices.computerKey,
                                                                phone: devices.phonePeer, computerName: "Test Mac")
        do {
            _ = try await session.sign(request(devices, digestInfo: sha256Info), certificateDER: devices.identity.certDER)
            XCTFail("Bytes that are not the card's signature must not arrive")
        } catch {
            XCTAssertEqual((error as? PhoneSignerFailure)?.code, .cardError)
        }
        let records = phoneLink.sent.count
        XCTAssertTrue(session.isOpen, "The link stays usable for the next request")
        session.close()
        try await serving.outcome
        XCTAssertGreaterThan(records, 2)
    }
    #endif

    func testARecordQueueHasOneReaderAndHonoursCancellation() async throws {
        let queue = PhoneSignerRecordQueue()
        let reader = Task { try await queue.next() }
        for _ in 0..<20 { try await Task.sleep(nanoseconds: 5_000_000) }
        do { _ = try await queue.next(); XCTFail("A second reader is refused") } catch {
            XCTAssertEqual(error as? PhoneSignerLinkFailure, .busy)
        }
        queue.push(Data([1]))
        let first = try await reader.outcome
        XCTAssertEqual(first, Data([1]))

        let cancelled = Task { () async throws -> Data in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await queue.next()
        }
        do { _ = try await cancelled.value; XCTFail("Cancelled before it waited") } catch { XCTAssertTrue(error is CancellationError) }
        queue.push(Data([2]))
        let second = try await queue.next()
        XCTAssertEqual(second, Data([2]), "A cancelled reader takes nothing from the queue")
    }
}

// MARK: - Support

extension Task where Failure == Error {
    /// The task's result, for a test that hands its error on. XCTest reports the error of the last `throw`
    /// statement it saw, and an error taken from a finished task arrives without one: the report would name
    /// an earlier, unrelated error (the `CancellationError` of a deadline that was no longer needed).
    var outcome: Success {
        get async throws {
            do { return try await value } catch { throw error }
        }
    }
}

/// Two ends of an in-memory link; everything sent is recorded for inspection.
final class LoopbackLink: PhoneSignerLink, @unchecked Sendable {
    private let incoming = PhoneSignerRecordQueue()
    private let lock = NSLock()
    private var peer: LoopbackLink?
    private var records: [Data] = []
    private var closed = false

    var sent: [Data] { lock.withLock { records } }

    static func pair() -> (LoopbackLink, LoopbackLink) {
        let a = LoopbackLink(), b = LoopbackLink()
        a.peer = b
        b.peer = a
        return (a, b)
    }

    func send(_ record: Data) async throws {
        let target: LoopbackLink? = lock.withLock {
            guard !closed else { return nil }
            records.append(record)
            return peer
        }
        guard let target else { throw PhoneSignerLinkFailure.closed }
        target.incoming.push(record)
    }

    func receive() async throws -> Data { try await incoming.next() }

    func close() {
        let other: LoopbackLink? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            return peer
        }
        incoming.finish()
        other?.close()
    }
}

final class StageLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stages: [PhoneSignerStage] = []
    var values: [PhoneSignerStage] { lock.withLock { stages } }
    func add(_ stage: PhoneSignerStage) { lock.withLock { stages.append(stage) } }
}

final class TestLog<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []
    var values: [Value] { lock.withLock { stored } }
    func add(_ value: Value) { lock.withLock { stored.append(value) } }
}

final class TestBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?
    init(_ value: Value? = nil) { stored = value }
    var value: Value? { lock.withLock { stored } }
    func set(_ value: Value) { lock.withLock { stored = value } }
    func clear() { lock.withLock { stored = nil } }
}
