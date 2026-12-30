import XCTest
@testable import MoldSignKit

/// Golden vectors for the phone-signer link (PS-11): handshakes with fixed keys, the connection code,
/// channel records and messages. `spec/vectors/phone-signer.json` gates the Kotlin and C# ports and both
/// Swift crypto backends (CryptoKit, and OpenSSL in MOLDSIGN_PORTABLE builds).
///
/// Regenerate after a deliberate change of the contract: `MSIGN_WRITE_VECTORS=1 swift test --filter PhoneSignerVectorTests`.
final class PhoneSignerVectorTests: XCTestCase {
    private static let file = VectorTests.repoRoot.appendingPathComponent("spec/vectors/phone-signer.json")

    private struct Fixed {
        let computerIdentity = try! PhoneSignerIdentityKey(rawRepresentation: Data(hex: String(repeating: "11", count: 32)))
        let phoneIdentity = try! PhoneSignerIdentityKey(rawRepresentation: Data(hex: String(repeating: "22", count: 32)))
        let computerEphemeral = try! PhoneSignerECKey(rawRepresentation: Data(hex: String(repeating: "33", count: 32)))
        let phoneEphemeral = try! PhoneSignerECKey(rawRepresentation: Data(hex: String(repeating: "44", count: 32)))
        let secret = Data(hex: "000102030405060708090a0b0c0d0e0f")
        let nonce = Data(hex: "f0e1d2c3b4a5968778695a4b3c2d1e0f")
        let computerName = "Birou – Ștefan"
        let phoneName = "iPhone 13 Pro"
        let certificate = Data(hex: "3003020105")
        let digestInfo = XAdESSigner.digestInfoForSHA256(Data("document".utf8).sha256())
    }

    private func hex(_ data: Data) -> String { data.hexString.lowercased() }

    /// What crosses a link, in order. `plaintexts` replaces this platform's JSON encoding with the stored
    /// one, so the comparison does not depend on how an encoder spells a string.
    private func records(_ script: [(fromComputer: Bool, message: PhoneSignerMessage)], toPhone: Data, toComputer: Data,
                         associatedData: Data, computer: PhoneSignerChannel, phone: PhoneSignerChannel,
                         plaintexts: [String]?) throws -> [[String: Any]] {
        var counters: [Bool: UInt64] = [true: 0, false: 0]
        var list: [[String: Any]] = []
        for (index, step) in script.enumerated() {
            let plaintext: Data
            if let stored = plaintexts {
                let text = try XCTUnwrap(stored.indices.contains(index) ? stored[index] : nil, "record \(index) is missing")
                plaintext = Data(text.utf8)
                XCTAssertEqual(try PhoneSignerMessage(encoded: plaintext), step.message, "record \(index)")
            } else {
                plaintext = try step.message.encoded()
            }
            let (sender, receiver) = step.fromComputer ? (computer, phone) : (phone, computer)
            let record = try sender.seal(plaintext)
            XCTAssertEqual(try receiver.openBytes(record), plaintext)
            // The same bytes straight from the primitives: key of that direction, counter nonce, transcript.
            let counter = counters[step.fromComputer]!
            counters[step.fromComputer] = counter + 1
            var nonce = Data(count: 4)
            withUnsafeBytes(of: counter.bigEndian) { nonce.append(contentsOf: $0) }
            let sealed = try PhoneSignerPrimitives.seal(plaintext, key: step.fromComputer ? toPhone : toComputer, nonce: nonce,
                                                        authenticating: associatedData)
            XCTAssertEqual(record, Data([0x20]) + sealed)
            list.append(["from": step.fromComputer ? "computer" : "phone", "plaintext": String(decoding: plaintext, as: UTF8.self),
                         "record": hex(record)])
        }
        return list
    }

    private func build(stored: [String: Any]?) throws -> [String: Any] {
        let fixed = Fixed()
        func key(_ key: PhoneSignerECKey) -> [String: Any] { ["private": hex(key.rawRepresentation), "public": hex(key.publicPoint)] }
        func plaintexts(_ section: String) -> [String]? {
            guard let stored else { return nil }
            return ((stored[section] as? [String: Any])?["records"] as? [[String: Any]])?.compactMap { $0["plaintext"] as? String } ?? []
        }
        let prologue = PhoneSignerKDF.prologue

        // Session between paired devices (§3.2).
        let handshake = try PhoneSignerComputerHandshake(identity: fixed.computerIdentity, phoneKey: fixed.phoneIdentity.publicKey,
                                                         ephemeral: fixed.computerEphemeral)
        let answered = try PhoneSignerPhoneHandshake.answer(offer: handshake.offer, identity: fixed.phoneIdentity,
                                                            computers: [fixed.computerIdentity.publicKey],
                                                            ephemeral: fixed.phoneEphemeral)
        let computerChannel = try handshake.finish(answer: answered.answer)
        let es = try fixed.computerEphemeral.agree(with: fixed.phoneIdentity.publicKey)
        let ss = try fixed.computerIdentity.key.agree(with: fixed.phoneIdentity.publicKey)
        let ee = try fixed.computerEphemeral.agree(with: fixed.phoneEphemeral.publicPoint)
        let se = try fixed.computerIdentity.key.agree(with: fixed.phoneEphemeral.publicPoint)
        let k1Salt = PhoneSignerPrimitives.sha256(prologue + Data([0x01]) + fixed.computerEphemeral.publicPoint)
        let k1 = PhoneSignerPrimitives.hkdf(es, salt: k1Salt, info: Data("m1".utf8), count: 32)
        let th = PhoneSignerPrimitives.sha256(prologue + handshake.offer + Data([0x02]) + fixed.phoneEphemeral.publicPoint)
        let okm = PhoneSignerPrimitives.hkdf(es + ss + ee + se, salt: th, info: Data("session".utf8), count: 96)
        XCTAssertEqual(handshake.offer, Data([0x01]) + fixed.computerEphemeral.publicPoint
                       + (try PhoneSignerPrimitives.seal(PhoneSignerPrimitives.sha256(fixed.computerIdentity.publicKey), key: k1,
                                                         nonce: Data(count: 12), authenticating: fixed.computerEphemeral.publicPoint)))
        XCTAssertEqual(answered.answer, Data([0x02]) + fixed.phoneEphemeral.publicPoint
                       + (try PhoneSignerPrimitives.seal(Data(), key: Data(okm.prefix(32)), nonce: Data(count: 12), authenticating: th)))
        let request = PhoneSignerSignRequest(id: "7F0E", batch: "B-0", index: 1, documents: ["contract.pdf", "anexă 2.pdf"],
                                             origin: "https://msign.gov.md",
                                             certificateSHA256: fixed.certificate.sha256().hexString, digestInfo: fixed.digestInfo)
        let sessionRecords = try records([
            (true, .hello(name: fixed.computerName, version: 1)),
            (false, .identity(certificate: fixed.certificate, name: fixed.phoneName)),
            (true, .sign(request)),
            (false, .progress(id: "7F0E", stage: .waitingForApproval)),
            (false, .progress(id: "7F0E", stage: .waitingForCard)),
            (false, .signature(id: "7F0E", signature: Data(hex: "0102030405060708"), certificate: fixed.certificate)),
            (true, .cancel(id: "7F0F")),
            (false, .failure(id: "7F0F", failure: PhoneSignerFailure(.wrongPIN, attemptsLeft: 2))),
            (false, .identity(certificate: nil, name: fixed.phoneName)),
            (false, .identity(certificate: fixed.certificate, name: fixed.phoneName, token: .ePass2003)),
            (false, .identity(certificate: fixed.certificate, name: fixed.phoneName, token: .idPrime)),
        ], toPhone: Data(okm.dropFirst(32).prefix(32)), toComputer: Data(okm.suffix(32)), associatedData: th,
           computer: computerChannel, phone: answered.channel, plaintexts: plaintexts("session"))

        // Pairing (§3.1).
        let pairing = PhoneSignerComputerPairing(identity: fixed.computerIdentity, computerName: fixed.computerName,
                                                 ephemeral: fixed.computerEphemeral, secret: fixed.secret, nonce: fixed.nonce)
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: pairing.pairing.url))
        XCTAssertEqual(scanned, pairing.pairing)
        let paired = try PhoneSignerPhoneHandshake.answerPairing(offer: pairing.offer, identity: fixed.phoneIdentity,
                                                                 pairing: scanned, phoneName: fixed.phoneName,
                                                                 ephemeral: fixed.phoneEphemeral)
        let known = try pairing.finish(answer: paired.answer)
        XCTAssertEqual(known.phoneKey, fixed.phoneIdentity.publicKey)
        XCTAssertEqual(known.phoneName, fixed.phoneName)
        XCTAssertTrue(paired.check.accepts(code: known.code, nonce: fixed.nonce))
        let commitment = PhoneSignerPrimitives.sha256(prologue + Data("pair-commit".utf8) + fixed.computerEphemeral.publicPoint + fixed.nonce)
        XCTAssertEqual(pairing.offer, Data([0x11]) + fixed.computerEphemeral.publicPoint + commitment)
        let th1 = PhoneSignerPrimitives.sha256(prologue + pairing.offer + Data([0x12]) + fixed.phoneEphemeral.publicPoint)
        let shared = fixed.secret + ee + se
        let k = PhoneSignerPrimitives.hkdf(shared, salt: th1, info: Data("pair-m2".utf8), count: 32)
        let sealed = try PhoneSignerPrimitives.seal(fixed.phoneIdentity.publicKey + Data(fixed.phoneName.utf8), key: k,
                                                    nonce: Data(count: 12), authenticating: th1)
        XCTAssertEqual(paired.answer, Data([0x12]) + fixed.phoneEphemeral.publicPoint + sealed)
        let th2 = PhoneSignerPrimitives.sha256(th1 + sealed)
        let keys = PhoneSignerPrimitives.hkdf(shared + es, salt: th2, info: Data("pair-session".utf8), count: 64)
        let codeKey = PhoneSignerPrimitives.hkdf(shared + es, salt: th2, info: Data("pair-code".utf8), count: 32)
        XCTAssertEqual(PhoneSignerKDF.pairingCode(key: codeKey, nonce: fixed.nonce), known.code)
        let wrong = known.code == "000000" ? "000001" : "000000"
        let pairingRecords = try records([
            (true, .pair(name: fixed.computerName)),
            (false, .pairingCode(wrong)),
            (true, .failure(id: "pair", failure: PhoneSignerFailure(.wrongCode, attemptsLeft: 2))),
            (false, .pairingCode(known.code)),
            (true, .paired(nonce: fixed.nonce)),
            (false, .paired(nonce: nil)),
            (true, .hello(name: fixed.computerName, version: 1)),
            (false, .identity(certificate: nil, name: fixed.phoneName)),
        ], toPhone: Data(keys.prefix(32)), toComputer: Data(keys.suffix(32)), associatedData: th2,
           computer: known.channel, phone: paired.channel, plaintexts: plaintexts("pairing"))

        let long = String(repeating: "ă", count: 70) + ".pdf"
        return [
            "about": "eSemnBun phone signer, contract version 1 (spec/phone-signer.md). Hex is lowercase; "
                + "plaintext is the exact UTF-8 JSON that was sealed. Regenerate: MSIGN_WRITE_VECTORS=1 swift test "
                + "--filter PhoneSignerVectorTests (swift/MoldSignKit).",
            "prologue": String(decoding: prologue, as: UTF8.self),
            "keys": ["computerIdentity": key(fixed.computerIdentity.key), "phoneIdentity": key(fixed.phoneIdentity.key),
                     "computerEphemeral": key(fixed.computerEphemeral), "phoneEphemeral": key(fixed.phoneEphemeral)],
            "ecdh": ["es": hex(es), "ss": hex(ss), "ee": hex(ee), "se": hex(se)],
            "session": ["k1": hex(k1), "offer": hex(handshake.offer), "answer": hex(answered.answer), "transcript": hex(th),
                        "toPhone": hex(Data(okm.dropFirst(32).prefix(32))), "toComputer": hex(Data(okm.suffix(32))),
                        "records": sessionRecords],
            "pairing": ["secret": hex(fixed.secret), "nonce": hex(fixed.nonce), "computerName": fixed.computerName,
                        "phoneName": fixed.phoneName, "url": pairing.pairing.url.absoluteString,
                        "offer": hex(pairing.offer), "answer": hex(paired.answer), "transcript": hex(th2),
                        "toPhone": hex(Data(keys.prefix(32))), "toComputer": hex(Data(keys.suffix(32))),
                        "codeKey": hex(codeKey), "code": known.code, "records": pairingRecords],
            "reject": "0f",
            "frames": [["record": "20aabb", "framed": hex(try PhoneSignerRecordStream.frame(Data(hex: "20aabb")))],
                       ["record": hex(handshake.offer), "framed": hex(try PhoneSignerRecordStream.frame(handshake.offer))]],
            "digestInfo": [
                "sha256": hex(fixed.digestInfo),
                "sha1": hex(XAdESSigner.DigestAlgorithm.sha1.digestInfo(of: Data("document".utf8))),
                "refused": [hex(Data("document".utf8).sha256()), hex(fixed.digestInfo.dropLast()), hex(fixed.digestInfo + Data([0])),
                            hex(Data(count: 512)), ""],
            ],
            "names": [
                ["input": "contract.pdf", "document": PhoneSigner.documentName("contract.pdf"), "display": PhoneSigner.displayName("contract.pdf")],
                ["input": long, "document": PhoneSigner.documentName(long), "display": PhoneSigner.displayName(long)],
                ["input": "a\u{0007}b\n.pdf", "document": PhoneSigner.documentName("a\u{0007}b\n.pdf"),
                 "display": PhoneSigner.displayName("a\u{0007}b\n.pdf")],
                ["input": "", "document": PhoneSigner.documentName(""), "display": PhoneSigner.displayName("")],
            ],
            "refusedMessages": [
                "", "{}", #"{"type":"sign"}"#, #"{"type":"launch"}"#, #"{"type":"hello","name":"x"}"#,
                #"{"type":"signature","id":"1","signature":"!!","certificate":"AA=="}"#, #"{"type":"pairCode"}"#,
                #"{"type":"pairCode","code":"12345"}"#, #"{"type":"pairCode","code":"12345a"}"#,
                #"{"type":"pairCode","code":"1234567"}"#, #"{"type":"paired","nonce":"AQID"}"#,
                #"{"type":"progress","id":"1","stage":"thinking"}"#,
            ],
        ]
    }

    func testGoldenVectorsAreReproducedExactly() throws {
        if ProcessInfo.processInfo.environment["MSIGN_WRITE_VECTORS"] == "1" {
            let fresh = try JSONSerialization.data(withJSONObject: try build(stored: nil),
                                                   options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try (fresh + Data("\n".utf8)).write(to: Self.file)
        }
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as? [String: Any])
        let built = try build(stored: stored)
        XCTAssertEqual(NSDictionary(dictionary: built), NSDictionary(dictionary: stored))
        for text in try XCTUnwrap(stored["refusedMessages"] as? [String]) {
            XCTAssertThrowsError(try PhoneSignerMessage(encoded: Data(text.utf8)), text)
        }
        let digests = try XCTUnwrap(stored["digestInfo"] as? [String: Any])
        XCTAssertEqual(PhoneSignerDigestPolicy.algorithm(of: Data(hex: digests["sha256"] as? String ?? "")), .sha256)
        XCTAssertEqual(PhoneSignerDigestPolicy.algorithm(of: Data(hex: digests["sha1"] as? String ?? "")), .sha1)
        for refused in try XCTUnwrap(digests["refused"] as? [String]) {
            XCTAssertNil(PhoneSignerDigestPolicy.algorithm(of: Data(hex: refused)), refused)
        }
    }

    /// A phone that reads the stored handshakes with only its own keys ends up with the stored channel keys.
    func testStoredHandshakesOpenWithTheStoredKeys() throws {
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as? [String: Any])
        let fixed = Fixed()
        let session = try XCTUnwrap(stored["session"] as? [String: Any])
        let answered = try PhoneSignerPhoneHandshake.answer(offer: Data(hex: session["offer"] as? String ?? ""),
                                                            identity: fixed.phoneIdentity,
                                                            computers: [fixed.computerIdentity.publicKey],
                                                            ephemeral: fixed.phoneEphemeral)
        XCTAssertEqual(hex(answered.answer), session["answer"] as? String)
        let first = try XCTUnwrap((session["records"] as? [[String: Any]])?.first)
        XCTAssertEqual(try answered.channel.open(Data(hex: first["record"] as? String ?? "")),
                       .hello(name: fixed.computerName, version: 1))
        // A computer with another identity key is refused by the same phone.
        let stranger = try PhoneSignerComputerHandshake(identity: PhoneSignerIdentityKey(), phoneKey: fixed.phoneIdentity.publicKey)
        XCTAssertThrowsError(try PhoneSignerPhoneHandshake.answer(offer: stranger.offer, identity: fixed.phoneIdentity,
                                                                  computers: [fixed.computerIdentity.publicKey])) {
            XCTAssertEqual($0 as? PhoneSignerHandshakeFailure, .unknownPeer)
        }
    }
}
