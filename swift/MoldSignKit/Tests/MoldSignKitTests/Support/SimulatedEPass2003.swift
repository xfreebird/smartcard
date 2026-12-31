import Foundation
@testable import MoldSignKit

/// Single-session card side of the ePass2003 test profile. All challenges, objects
/// and signature keys are synthetic. Check both supported DigestInfo encodings independently.
final class SimulatedEPass2003: CardTransport {
    let readerName = "Simulated ePass2003"
    var isLocalReader = false
    var atr: Data?
    private(set) var calls = 0
    private(set) var pinAttempts = 0
    private(set) var signatures = 0
    private(set) var selectedHandle: UInt16?
    private(set) var disconnected = false
    private(set) var powerCycles = 0
    private(set) var readOffsets: [Int] = []
    /// 0x6300 is what a real token answers: refused, with no count.
    var wrongPINStatus: UInt16 = 0x63C2
    var blockedPIN = false
    var losePINResponse = false
    var tamperPINResponse = false
    var tamperMAC = false
    var incorrectSignature = false
    /// Holder PIN change (TOK-18): remaining budget, probe/change fault injection and the
    /// exact expected 25-byte change payload (independent synthetic vector).
    var userPINRemaining = 3
    var probeReplySW: UInt16?
    var changeReplySW: UInt16?
    var loseChangeBeforeMutation = false
    var loseChangeAfterMutation = false
    var losePostcheckRead = false
    var expectedChangePayload: Data?
    private(set) var probeReads = 0
    private(set) var changeAttempts = 0
    private(set) var mutations = 0
    private(set) var changeCommands: [Data] = []

    private enum Phase { case probe, initialize, authenticate, selectDF, reading, challenge, verified, selected, done }
    private enum Failure: Error { case unexpectedCommand }
    private var phase = Phase.probe
    private var key = Data(), counter = Data(), expectedHost = Data()
    private var selectedFile = Data()
    private let fixture: EPass2003Fixture
    private let signers: [UInt16: (Data) -> Data]
    private let cipher: EPass2003Cipher

    #if canImport(Security)
    convenience init(identities: [TestIdentity] = [.shared], includeMap: Bool = false, cipher: EPass2003Cipher = .aes128,
                     configure: (inout EPass2003Fixture) -> Void = { _ in }) throws {
        let signers: [UInt16: (Data) -> Data] = Dictionary(uniqueKeysWithValues:
            zip([UInt16(0xA020), 0xA040], identities).map { handle, identity in
                (handle, { identity.sign(digestInfo: $0) })
            })
        try self.init(certificates: identities.map(\.certDER), includeMap: includeMap, cipher: cipher,
                      signers: signers, configure: configure)
    }
    #endif

    /// Public-certificate-only operations use the same fixture on Linux and Apple, without a signing key.
    init(certificates: [Data], includeMap: Bool = false, cipher: EPass2003Cipher = .aes128,
         signers: [UInt16: (Data) -> Data] = [:], configure: (inout EPass2003Fixture) -> Void = { _ in }) throws {
        self.cipher = cipher
        atr = Data(hex: cipher == .aes128 ? "3B9F958131FE9F006646530540081871DF000000000053"
                                          : "3B9F958131FE9F006646530540301871DF00000000006B")
        var files = try EPass2003Fixture(certificates: certificates, includeMap: includeMap)
        self.signers = signers
        // Match the observed 2372-byte EF size so READ BINARY needs a second chunk.
        guard var cert = files.files[0x24C0], cert.count <= 2372 - 8 else { throw Failure.unexpectedCommand }
        let filler = 2372 - 8 - cert.count
        cert += Data([1, 0, 0, 0x80, UInt8(filler & 255), UInt8(filler >> 8), 0, 0])
        cert += Data(count: filler)
        files.files[0x24C0] = cert
        configure(&files)
        fixture = files
    }

    func disconnect() { disconnected = true }
    func powerCycle() -> Bool { powerCycles += 1; return false }

    private func pad(_ input: Data) -> Data { AES.iso9797Pad(input, blockSize: cipher.blockSize) }

    private func cryptogram(_ input: Data) throws -> Data {
        let blocks = try EPass2003Crypto.crypt(pad(input), key: key, cipher: cipher)
        return Data(blocks.suffix(cipher.blockSize).prefix(8))
    }

    func transmit(_ apdu: Data) throws -> Data {
        calls += 1
        guard !disconnected else { throw CardError.cardNotResponding }
        let command = Data(apdu)
        switch phase {
        case .probe:
            guard command == Data(hex: "00CA018600") else { throw Failure.unexpectedCommand }
            phase = .initialize
            return Data(hex: cipher == .aes128 ? "80010181020000820100830200008401019000"
                : "8001008102000082010083020000840101850A000000000000000000008601008701019000")
        case .initialize:
            guard command.count == 13, command.starts(with: Data(hex: "8050000008")) else {
                throw Failure.unexpectedCommand
            }
            let host = Data(command.suffix(8)), card = Data(hex: "1020304050607080")
            var input = Data(card.suffix(4))
            input.append(host.prefix(4))
            input.append(card.prefix(4))
            input.append(host.suffix(4))
            key = Data()
            for start in stride(from: 0, to: 16, by: cipher.blockSize) {
                key += try EPass2003Crypto.crypt(Data(input.dropFirst(start).prefix(cipher.blockSize)),
                                                 key: Data(hex: "0102030405060708090A0B0C0D0E0F10"), cipher: cipher)
            }
            expectedHost = try Data(hex: "8482030010") + cryptogram(card + host)
            let seed = try cryptogram(expectedHost)
            expectedHost += seed
            counter = seed + Data(count: cipher.blockSize - 8)
            phase = .authenticate
            return try Data(count: 12) + card + cryptogram(host + card) + Data(hex: "9000")
        case .authenticate:
            guard command == expectedHost else { throw Failure.unexpectedCommand }
            phase = .selectDF
            return Data(hex: "9000")
        default:
            return try protectedExchange(command)
        }
    }

    private func protectedExchange(_ command: Data) throws -> Data {
        guard command.count >= 15, command[0] == 0x0C || command[0] == 0x8C else { throw Failure.unexpectedCommand }
        let start = command[4] == 0 ? 7 : 5
        let count = command[4..<start].reduce(0) { $0 * 256 + Int($1) }
        let end = start + count
        guard count >= 10, end <= command.count else {
            throw Failure.unexpectedCommand
        }
        for i in counter.indices.reversed() {
            counter[i] &+= 1
            if counter[i] != 0 { break }
        }
        let header = Data(command.prefix(4))
        let objects = command.subdata(in: start..<(end - 10))
        let expected = try EPass2003Crypto.mac(pad(header) + objects, key: key, counter: counter, cipher: cipher)
        guard command[(end - 10)..<end] == DER.tlv(0x8E, expected) else { throw CardError.macVerificationFailed }

        var body = Data(), offset = 0, le = Data()
        if objects.first == 0x87 {
            let field = try DER.element(objects, at: offset)
            guard objects[field.content].first == 1 else { throw Failure.unexpectedCommand }
            let cryptogram = Data(objects[field.content].dropFirst())
            let padded = try EPass2003Crypto.crypt(cryptogram, key: key, cipher: cipher, decrypt: true)
            body = AES.iso9797Unpad(padded)
            guard pad(body) == padded else { throw Failure.unexpectedCommand }
            offset = field.range.upperBound
        }
        if offset < objects.count {
            let field = try DER.element(objects, at: offset)
            guard field.tag == 0x97, (1...2).contains(field.content.count), field.range.upperBound == objects.count
            else { throw Failure.unexpectedCommand }
            le = objects.subdata(in: field.content)
        }
        let extended = count > 255 || le.count == 2
        let outerLe = extended && le.count == 1 ? Data([0]) + le : le
        guard (start == 7) == extended, command[end...] == outerLe else { throw Failure.unexpectedCommand }
        let length: Int? = le.isEmpty ? nil : le.reduce(0) { $0 * 256 + Int($1) }
        let (result, status) = try execute(header, body, length)
        var reply = Data()
        if !result.isEmpty {
            let encrypted = try EPass2003Crypto.crypt(pad(result), key: key, cipher: cipher)
            reply = DER.tlv(0x87, Data([1]) + encrypted)
        }
        let sw = Data([UInt8(status >> 8), UInt8(status & 255)])
        reply += DER.tlv(0x99, sw)
        var tag = try EPass2003Crypto.mac(reply, key: key, counter: counter, cipher: cipher)
        if tamperMAC { tag[0] ^= 1; tamperMAC = false }
        return reply + DER.tlv(0x8E, tag) + sw
    }

    private func execute(_ header: Data, _ body: Data, _ le: Int?) throws -> (Data, UInt16) {
        switch (phase, header[1]) {
        case (.selectDF, 0xA4) where header == Data(hex: "0CA40000") && body == Data(hex: "2003") && le == 0:
            phase = .reading
            return (Data(hex: "6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"), 0x9000)
        case let (p, 0xA4) where (p == .reading || p == .challenge || p == .verified) && header == Data(hex: "0CA40000") && body.count == 2 && le == 0:
            let fid = UInt16(body[0]) << 8 | UInt16(body[1])
            if fid == 0x9F00 && losePostcheckRead && mutations > 0 { throw CardError.cardNotResponding }
            guard let file = fid == 0x6F01 ? fixture.directory : fixture.files[fid] else { throw Failure.unexpectedCommand }
            selectedFile = file
            let size = Data([UInt8(file.count >> 8), UInt8(file.count & 255)])
            let fci = Data(hex: "6F168002") + size + Data(hex: "820201008302") + body + Data(hex: "86089096FF96FFFFFFFF")
            return (fci, 0x9000)
        case let (p, 0xB0) where (p == .reading || p == .challenge || p == .verified) && body.isEmpty:
            let offset = Int(header[2]) * 256 + Int(header[3])
            guard let le, (1...0x738).contains(le), offset + le <= selectedFile.count else { throw Failure.unexpectedCommand }
            readOffsets.append(offset)
            return (selectedFile.subdata(in: offset..<(offset + le)), 0x9000)
        case let (p, 0x84) where (p == .reading || p == .challenge) && header == Data(hex: "0C840000") && body.isEmpty && le == 8:
            phase = .challenge
            return (Data(hex: "0011223344556677"), 0x9000)
        case let (p, 0x82) where (p == .reading || p == .challenge) && header == Data(hex: "0C820181") && body.isEmpty && le == nil:
            // The no-data remaining probe: it spends no attempt and changes no phase.
            probeReads += 1
            if let probeReplySW { return (Data(), probeReplySW) }
            return (Data(), 0x63C0 | UInt16(userPINRemaining))
        case (.challenge, 0x82) where header == Data(hex: "0C820181") && le == nil:
            pinAttempts += 1
            phase = .done
            if losePINResponse { throw CardError.cardNotResponding }
            if blockedPIN { return (Data(), 0x6983) }
            if tamperPINResponse { tamperMAC = true }
            guard body == Data(hex: "945DE9F70123B826") else { return (Data(), wrongPINStatus) }
            phase = .verified
            return (Data(), 0x9000)
        case (.verified, 0xE5) where header == Data(hex: "8CE50401") && le == nil:
            changeAttempts += 1
            changeCommands.append(body)
            guard body.count == 25 else { throw Failure.unexpectedCommand }
            if let changeReplySW { return (Data(), changeReplySW) }
            if loseChangeBeforeMutation { throw CardError.cardNotResponding }
            let maximum = fixture.files[0x9F00]?.first ?? 0
            guard body[0] == (maximum << 4) | maximum else { return (Data(), 0x6A80) }
            if let expectedChangePayload {
                guard body == expectedChangePayload else { return (Data(), 0x6A80) }
            }
            mutations += 1
            if loseChangeAfterMutation { throw CardError.cardNotResponding }
            return (Data(), 0x9000)
        case (.verified, 0x22) where header == Data(hex: "0C2241B8") && le == nil:
            guard body.count == 7, body.starts(with: Data(hex: "8001848102")) else { throw Failure.unexpectedCommand }
            let handle = UInt16(body[5]) << 8 | UInt16(body[6])
            guard signers[handle] != nil else { throw Failure.unexpectedCommand }
            selectedHandle = handle
            phase = .selected
            return (Data(), 0x9000)
        case (.selected, 0x2A) where header == Data(hex: "0C2A8086") && le == 0:
            guard body.count == 256, body.starts(with: [0, 1]),
                  let separator = body.dropFirst(2).firstIndex(of: 0),
                  separator >= 10, body[2..<separator].allSatisfy({ $0 == 0xFF })
            else { throw Failure.unexpectedCommand }
            let info = Data(body.dropFirst(separator + 1))
            guard (info.count == 51 && info.starts(with: Data(hex: "3031300D060960864801650304020105000420"))) ||
                  (info.count == 35 && info.starts(with: Data(hex: "3021300906052B0E03021A05000414")))
            else { throw Failure.unexpectedCommand }
            guard let selectedHandle, let signer = signers[selectedHandle] else { throw Failure.unexpectedCommand }
            phase = .done
            signatures += 1
            var signature = signer(info)
            if incorrectSignature { signature[0] ^= 1 }
            return (signature, 0x9000)
        default:
            throw Failure.unexpectedCommand
        }
    }
}
