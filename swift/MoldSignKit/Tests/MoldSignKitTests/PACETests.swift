import XCTest
@testable import MoldSignKit

final class PACETests: XCTestCase {
    func testPrimitiveKnownAnswers() throws {
        let key = Data(hex: "2B7E151628AED2A6ABF7158809CF4F3C")
        XCTAssertEqual(try CEIPrimitives.cmac(Data(), key: key), Data(hex: "BB1D6929E95937287FA37D129B756746"))
        let plain = Data(hex: "6BC1BEE22E409F96E93D7E117393172A")
        let iv = Data(hex: "000102030405060708090A0B0C0D0E0F")
        let cipher = Data(hex: "7649ABAC8119B246CEE98E9B12E9197D")
        XCTAssertEqual(try CEIPrimitives.aes(plain, key: key, iv: iv, encrypt: true), cipher)
        XCTAssertEqual(try CEIPrimitives.aes(cipher, key: key, iv: iv, encrypt: false), plain)
        XCTAssertEqual(try CEIPrimitives.hash(Data("abc".utf8), bits: 384).hexString.lowercased(),
                       "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7")
    }

    func testParametersAreMechanismSpecificAndRejectUnsupportedOrMalformedFiles() throws {
        let supported = paceFile(suite: 4, curve: 13)
        let parameters = try PACEParameters(cardAccess: supported)
        XCTAssertEqual(parameters.keyLength, 32)
        XCTAssertEqual(parameters.parameterID, 13)
        for bad in [Data(), Data(supported.dropLast()), paceFile(suite: 1, curve: 13),
                    paceFile(suite: 4, curve: 17), DER.tlv(0x31, DER.seq(DER.tlv(6, PACEParameters.prefix + Data([4]))))] {
            XCTAssertThrowsError(try PACEParameters(cardAccess: bad))
        }
        let alternatives = DER.tlv(0x31, DER.seq(DER.tlv(6, PACEParameters.prefix + Data([2])) + Data(hex: "02010202010C")) +
                                        DER.seq(DER.tlv(6, PACEParameters.prefix + Data([4])) + Data(hex: "020102020110")))
        XCTAssertEqual(try PACEParameters(cardAccess: alternatives).keyLength, 32)
        XCTAssertEqual(try PACEParameters(cardAccess: alternatives).parameterID, 16)
    }

    func testMappedAgreementMatchesOnBothSidesForEachSupportedCurve() throws {
        for id: UInt8 in [12, 13, 15, 16] {
            let a = try PACEAgreement(parameterID: id), b = try PACEAgreement(parameterID: id)
            let ap = try a.publicPoint(), bp = try b.publicPoint()
            let nonce = Data(hex: "F123456789ABCDEF0011223344556677")
            try a.map(nonce: nonce, peer: bp); try b.map(nonce: nonce, peer: ap)
            let ae = try a.publicPoint(), be = try b.publicPoint()
            XCTAssertEqual(try a.sharedSecret(peer: be), try b.sharedSecret(peer: ae))
            XCTAssertThrowsError(try a.sharedSecret(peer: be), "A consumed ephemeral key cannot be reused")
        }
        let agreement = try PACEAgreement(parameterID: 13)
        XCTAssertThrowsError(try agreement.map(nonce: Data(repeating: 1, count: 16), peer: agreement.publicPoint()))
        XCTAssertThrowsError(try PACEAgreement(parameterID: 17))
    }

    func testPACEAndProtectedResponseOverAnOriginalSimulatedPeer() throws {
        let card = try PACETestPeer()
        let channel = try PACE.establish(on: card, parameters: card.parameters, can: "246810")
        XCTAssertEqual(card.commands.filter { $0[1] == 0x86 }.count, 4)
        XCTAssertEqual(card.commands.last?.first, 0)
        XCTAssertEqual(try channel.transmit(Data(hex: "00B0000002")), Data(hex: "524F9000"))
        XCTAssertTrue(card.checkedCommandMAC)
        XCTAssertFalse(card.commands.contains { $0[1] == 0x20 })
    }

    func testBadTokenStopsBeforeSecureCommandsAndWrongCANIsOneAttempt() throws {
        for input in ["246810", "135790"] {
            let card = try PACETestPeer()
            card.badToken = true
            XCTAssertThrowsError(try PACE.establish(on: card, parameters: card.parameters, can: input))
            XCTAssertLessThanOrEqual(card.commands.filter { $0[1] == 0x86 }.count, 4)
            XCTAssertFalse(card.commands.contains { $0[0] == 0x0C || $0[1] == 0x20 })
        }
        let card = try PACETestPeer()
        XCTAssertThrowsError(try PACE.establish(on: card, parameters: card.parameters, can: "1234"))
        XCTAssertTrue(card.commands.isEmpty)
    }

    func testUnauthenticatedResponsePermanentlyEndsChannel() throws {
        for reply in [Data(hex: "9000"), Data(hex: "990290008E0800000000000000009000")] {
            let transport = ReplyTransport(reply)
            let channel = PACESecureTransport(base: transport, encryptionKey: Data(repeating: 1, count: 32), macKey: Data(repeating: 2, count: 32))
            XCTAssertThrowsError(try channel.transmit(Data(hex: "00B0000001")))
            XCTAssertThrowsError(try channel.transmit(Data(hex: "00B0000001")))
            XCTAssertEqual(transport.count, 1)
        }
    }
}

private func paceFile(suite: UInt8, curve: UInt8) -> Data {
    DER.tlv(0x31, DER.seq(DER.tlv(6, PACEParameters.prefix + Data([suite])) + Data([2, 1, 2, 2, 1, curve])))
}

/// Implements the card side of the four exchanges using the primitive backend, not the terminal state machine.
final class PACETestPeer: CardTransport {
    let readerName = "Synthetic RO PACE card"
    let parameters: PACEParameters
    private var agreement: PACEAgreement
    var isLocalReader = false
    let nonce = Data(hex: "F123456789ABCDEF0011223344556677")
    var commands: [Data] = []
    var badToken = false
    /// The card repeats the protected status outside the envelope, as cards do for a refused command.
    var repeatsStatus = false
    /// The card says something else outside than inside.
    var lyingStatus: Data?
    var checkedCommandMAC = false
    var application: ((Data) throws -> Data)?
    var contactApplet: ((Data) throws -> Data)?
    /// A card that answers some commands outside the channel with a status of its own (nil: as usual).
    var refusal: ((Data) -> Data?)?
    /// A card on a T=0 reader: a protected answer waits in the card and is fetched with GET RESPONSE.
    var handsAnswersOverInParts = false
    private var waiting = Data()
    private var selectedContactApplet = false
    private var secureCounter = 0
    private var stage = 0
    private var terminalPoint = Data(), cardPoint = Data(), enc = Data(), mac = Data()
    init() throws {
        parameters = try PACEParameters(cardAccess: paceFile(suite: 4, curve: 13))
        agreement = try PACEAgreement(parameterID: 13)
    }
    func disconnect() {}
    func transmit(_ command: Data) throws -> Data {
        commands.append(command)
        if let status = refusal?(command) { return status }
        if command[1] == 0xC0, !waiting.isEmpty {
            // The body comes in parts of at most the asked length; the status travels with the last part.
            let body = Data(waiting.dropLast(2)), status = Data(waiting.suffix(2))
            let asked = Int(command[4]) == 0 ? 256 : Int(command[4])
            let part = Data(body.prefix(asked)), rest = Data(body.dropFirst(part.count))
            if rest.isEmpty { waiting = Data(); return part + status }
            waiting = rest + status
            return part + Data([0x61, UInt8(min(rest.count, 255))])
        }
        if selectedContactApplet, let contactApplet { return try contactApplet(command) }
        if stage == 5, command[0] == 0, command[1] == 0xA4, command[2] == 4,
           command.suffix(RomanianCEIProfile.nationalAID.count) == RomanianCEIProfile.nationalAID {
            if let contactApplet {
                selectedContactApplet = true
                return try contactApplet(command)
            }
            stage = 0
            secureCounter = 0
            agreement = try PACEAgreement(parameterID: parameters.parameterID)
        }
        if stage == 5 {
            secureCounter += 1
            let header = Data(command.prefix(4)), objects = Data(command[5..<(command.count - 1)])
            func ssc(_ value: Int) -> Data { Data(count: 14) + Data([UInt8(value >> 8), UInt8(value & 255)]) }
            let commandSSC = ssc(secureCounter)
            var index = 0, encrypted: Data?, le: Data?, authenticated = Data()
            while index < objects.count {
                let field = try DER.element(objects, at: index)
                if field.tag == 0x8E {
                    let expected = Data(try CEIPrimitives.cmac(AES.iso9797Pad(commandSSC + AES.iso9797Pad(header) + authenticated), key: mac).prefix(8))
                    guard CEIPrimitives.equal(Data(objects[field.content]), expected), field.range.upperBound == objects.count else {
                        throw RomanianCEIError.invalidResponse
                    }
                } else {
                    authenticated += objects[field.range]
                    if field.tag == 0x87 { encrypted = Data(objects[(field.content.lowerBound + 1)..<field.content.upperBound]) }
                    if field.tag == 0x97 { le = Data(objects[field.content]) }
                }
                index = field.range.upperBound
            }
            checkedCommandMAC = true
            var plain = Data([0, command[1], command[2], command[3]])
            if let encrypted {
                let iv = try CEIPrimitives.aes(commandSSC, key: enc, iv: nil, encrypt: true)
                let decrypted = try CEIPrimitives.aes(encrypted, key: enc, iv: iv, encrypt: false)
                let data = AES.iso9797Unpad(decrypted)
                plain += Data([UInt8(data.count)]) + data
            }
            if let le { plain += le }
            let answer = try application?(plain) ?? Data(hex: "524F9000")
            secureCounter += 1
            let responseSSC = ssc(secureCounter)
            var response = Data()
            if answer.count > 2 {
                let iv = try CEIPrimitives.aes(responseSSC, key: enc, iv: nil, encrypt: true)
                let cipher = try CEIPrimitives.aes(AES.iso9797Pad(Data(answer.dropLast(2))), key: enc, iv: iv, encrypt: true)
                response += DER.tlv(0x87, Data([1]) + cipher)
            }
            response += DER.tlv(0x99, Data(answer.suffix(2)))
            let outer = lyingStatus ?? (repeatsStatus ? Data(answer.suffix(2)) : Data(hex: "9000"))
            let whole = response + DER.tlv(0x8E, Data(try CEIPrimitives.cmac(AES.iso9797Pad(responseSSC + response), key: mac).prefix(8))) + outer
            if handsAnswersOverInParts, isLocalReader {
                waiting = whole
                return Data([0x61, UInt8(min(whole.count - 2, 100))])
            }
            return whole
        }
        if stage == 0 {
            if command[1] == 0xA4 { return Data(hex: "9000") }
            if command[1] == 0xB0 {
                let file = paceFile(suite: 4, curve: 13)
                let offset = Int(command[2]) * 256 + Int(command[3]), length = Int(command[4])
                guard offset + length <= file.count else { throw RomanianCEIError.invalidResponse }
                return file.subdata(in: offset..<(offset + length)) + Data(hex: "9000")
            }
            XCTAssertEqual(command[1], 0x22)
            stage = 1
            return Data(hex: "9000")
        }
        XCTAssertEqual(command[1], 0x86)
        let request = Data(command[5..<(command.count - 1)])
        let outer = try DER.element(request, at: 0)
        var value = Data()
        if !outer.content.isEmpty {
            let object = try DER.element(request, at: outer.content.lowerBound)
            value = Data(request[object.content])
        }
        let tag: UInt8, response: Data
        switch stage {
        case 1:
            tag = 0x80
            response = try CEIPrimitives.aes(nonce, key: parameters.derive(Data("246810".utf8), counter: 3), iv: Data(count: 16), encrypt: true)
        case 2:
            tag = 0x82; response = try agreement.publicPoint()
            try agreement.map(nonce: nonce, peer: value)
        case 3:
            tag = 0x84; cardPoint = try agreement.publicPoint(); response = cardPoint; terminalPoint = value
            let secret = try agreement.sharedSecret(peer: value)
            enc = try parameters.derive(secret, counter: 1); mac = try parameters.derive(secret, counter: 2)
        case 4:
            guard try CEIPrimitives.equal(value, parameters.token(publicPoint: cardPoint, key: mac)) else { return Data(hex: "6300") }
            tag = 0x86
            var token = try parameters.token(publicPoint: terminalPoint, key: mac)
            if badToken { token[0] ^= 1 }
            response = token
        default: throw RomanianCEIError.invalidResponse
        }
        stage += 1
        return DER.tlv(0x7C, DER.tlv(tag, response)) + Data(hex: "9000")
    }
}

private final class ReplyTransport: CardTransport {
    let readerName = "Synthetic malformed response"
    let reply: Data
    var count = 0
    init(_ reply: Data) { self.reply = reply }
    func disconnect() {}
    func transmit(_ command: Data) throws -> Data { count += 1; return reply }
}
