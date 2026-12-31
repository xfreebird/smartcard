import Foundation
@testable import MoldSignKit

/// Synthetic minidriver storage, independent APDU checks, and no retained PIN commands.
/// Occupied slots are 01, 03, ... and the 940 reference file is in reverse order.
final class SimulatedIDPrime: CardTransport {
    static let pin = String(repeating: "4", count: 6)
    let readerName = "Simulated IDPrime"
    var atr: Data?
    var usesPCSCT0 = false
    var isLocalReader = false
    var files: [UInt16: Data] = [:]
    var fciOverride: Data?
    var allowIsolation = true
    var verifyReply: Data? = Data([0x90, 0])
    var tamperEcho = false
    var incorrectSignature = false
    var endlessContinuation = false
    var signer: ((UInt8, Data) throws -> Data)?
    /// Holder PIN change (TOK-18): the stored user value, its remaining budget and fault injection.
    var storedUserPIN = SimulatedIDPrime.pin
    var userPINRemaining = 3
    var pinInfoReply: Data?
    var changeReply: Data?
    var loseChangeBeforeMutation = false
    var loseChangeAfterMutation = false
    var changePolicyRefusal: UInt16?
    var pinInfoFailAfterChange = false
    private(set) var pinAttempts = 0
    private(set) var signatures = 0
    private(set) var prepared = false
    private(set) var disconnected = false
    private(set) var calls = 0
    private(set) var powerCycles = 0
    private(set) var selectedFiles: [UInt16] = []
    private(set) var pinReference: UInt8?
    private(set) var selectedKey: UInt8?
    private(set) var digest: Data?
    private var signAlgorithm: XAdESSigner.DigestAlgorithm = .sha256
    private(set) var continuations = 0
    private(set) var select: Data?
    private(set) var signingCommands: [Data] = []
    private(set) var statusReads = 0
    private(set) var statusCommands: [Data] = []
    private(set) var changeAttempts = 0
    private(set) var mutations = 0
    private(set) var changeCommands: [Data] = []

    private enum Failure: Error { case unexpectedCommand, transportLost }
    private let profile: IDPrimeProfile
    private var applicationSelected = false
    private var selectedFile: UInt16?
    private var authorized = false
    private var pending = Data()
    private let success = Data([0x90, 0])

    init(certificates: [Data], profile: IDPrimeProfile = .md940, signaturePIN: Bool = false,
         exchange: Bool = false) {
        self.profile = profile
        switch profile {
        case .md930: atr = Data(hex: "3B7F96000080318065B0846160FB120FFD829000")
        case .md930Plus: atr = Data(hex: "3BFF9600008131804380318065B08411223312017882900000")
        case .md940: atr = Data(hex: "3BFF9600008131804380318065B085112233120FFE82900000")
        }
        var index = Data([UInt8(certificates.count)])
        var containers = Data(count: 2 * 86 * certificates.count)
        var references = Data()
        for (i, cert) in certificates.enumerated() {
            let slot = 2 * i + 1
            let base = slot * 86
            containers[base] = UInt8(65 + i)
            containers[base + 80] = 1
            containers[base + (exchange ? 85 : 83)] = 8
            let file = 0xA101 + UInt16(i)
            files[file] = cert
            index += Self.word(Int(file)) + Self.word(cert.count)
            index += Data((exchange ? "kxc" : "ksc").utf8)
            index += Data([UInt8(48 + slot / 10), UInt8(48 + slot % 10), 0, 0, 0])
            index += Data("mscp".utf8) + Data(count: 5)
            let row = Data([1, UInt8(0x55 + i), UInt8(slot), 0, 0, 0, 0, signaturePIN ? 3 : 1])
            references = row + references
        }
        files[0x0204] = containers
        files[0x0101] = index
        if profile == .md940 { files[0x0005] = references }
    }

    #if canImport(Security)
    convenience init(identities: [TestIdentity], signaturePIN: Bool = false,
                     profile: IDPrimeProfile = .md940, exchange: Bool = false) throws {
        self.init(certificates: identities.map(\.certDER), profile: profile, signaturePIN: signaturePIN, exchange: exchange)
        var keys: [UInt8: TestIdentity] = [:]
        for (i, identity) in identities.enumerated() {
            let first = profile == .md930 && !exchange ? 0x13 : 0x12
            let key = profile == .md940 ? 0x55 + i : first + 4 * i
            keys[UInt8(key)] = identity
            let size = try CertificateFileProtection.modulusBytes(identity.certDER)
            files[0x0204]![(2 * i + 1) * 86 + (exchange ? 85 : 83)] = UInt8(size / 32)
        }
        signer = { key, info in
            guard let identity = keys[key] else { throw Failure.unexpectedCommand }
            return identity.sign(digestInfo: info)
        }
    }
    #endif

    private static func word(_ value: Int) -> Data {
        Data([UInt8(value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    func prepareForTokenSigning() throws {
        guard allowIsolation else { throw Failure.transportLost }
        prepared = true
    }

    func disconnect() { disconnected = true; authorized = false }
    func powerCycle() -> Bool { powerCycles += 1; return false }

    func transmit(_ apdu: Data) throws -> Data {
        calls += 1
        guard !disconnected, apdu.count >= 5 else { throw Failure.unexpectedCommand }
        // Exercise Data slices with a nonzero startIndex at the transport boundary.
        let reply = try execute(Data(apdu))
        return (Data([0xFF]) + reply).dropFirst()
    }

    private func execute(_ command: Data) throws -> Data {
        if endlessContinuation { return Data([0x61, 0]) }
        if !pending.isEmpty {
            guard command == Data([0, 0xC0, 0, 0, continuationLength]) else { throw Failure.unexpectedCommand }
            continuations += 1
            return nextChunk(256)
        }
        if command == Data(hex: "00A4040C0BA000000018800000000662"), pinAttempts == 0 {
            select = command
            applicationSelected = true
            selectedFile = nil
            return success
        }
        if command.count == (usesPCSCT0 ? 7 : 8), command.starts(with: [0, 0xA4]), command[3] == 0, command[4] == 2,
           usesPCSCT0 || command.last == 0, pinAttempts == 0 {
            let fid = UInt16(command[5]) << 8 | UInt16(command[6])
            let byPath = [0x0204, 0x0005, 0x0101].contains(fid)
            guard command[2] == (byPath ? 8 : 0), !byPath || applicationSelected,
                  let file = files[fid] else { throw Failure.unexpectedCommand }
            selectedFile = fid
            selectedFiles.append(fid)
            applicationSelected = false
            let fields = DER.tlv(0x80, Self.word(file.count)) + DER.tlv(0x83, Self.word(Int(fid)))
            return case4Response(fciOverride ?? DER.tlv(0x6F, fields))
        }
        if command.count == 5, command.starts(with: [0, 0xB0]), pinAttempts == 0,
           let fid = selectedFile, let file = files[fid] {
            let start = Int(command[2]) << 8 | Int(command[3])
            let end = start + Int(command[4])
            guard end <= file.count, end > start else { throw Failure.unexpectedCommand }
            return Data(file[start..<end]) + success
        }
        if command.starts(with: [0, 0xCB, 0, 0xFF, 5, 0xA0, 3, 0x83, 1]),
           command.count == 10 || (command.count == 11 && command[10] == 0),
           command[9] == 0x11 || command[9] == 0x83 {
            statusReads += 1
            statusCommands.append(command)
            if mutations > 0 && pinInfoFailAfterChange { throw Failure.transportLost }
            if let pinInfoReply { return pinInfoReply }
            return pinInfoResponse(reference: command[9])
        }
        if command.starts(with: [0, 0x24]) {
            changeAttempts += 1
            changeCommands.append(command)
            guard prepared, command.count == 37, command[2] == 0, command[3] == 0x11, command[4] == 32 else {
                throw Failure.unexpectedCommand
            }
            if let changeReply { return changeReply }
            if loseChangeBeforeMutation { throw Failure.transportLost }
            var expectedOld = Data(storedUserPIN.utf8)
            expectedOld.append(Data(count: 16 - expectedOld.count))
            guard Data(command[5..<21]) == expectedOld else {
                if userPINRemaining > 0 { userPINRemaining -= 1 }
                return userPINRemaining == 0 ? Data([0x69, 0x83]) : Data([0x63, 0xC0 | UInt8(userPINRemaining)])
            }
            if let refusal = changePolicyRefusal { return Data([UInt8(refusal >> 8), UInt8(refusal & 0xFF)]) }
            let digits = command[21..<37].prefix(while: { $0 != 0 })
            guard (4...16).contains(digits.count), digits.allSatisfy({ (48...57).contains($0) }),
                  command[(21 + digits.count)..<37].allSatisfy({ $0 == 0 }) else { return Data([0x6A, 0x80]) }
            storedUserPIN = String(decoding: digits, as: UTF8.self)
            mutations += 1
            if loseChangeAfterMutation { throw Failure.transportLost }
            return success
        }
        if command.starts(with: [0, 0x20]) {
            pinAttempts += 1
            pinReference = command[3]
            var expected = Data(storedUserPIN.utf8)
            if profile == .md940 { expected.append(Data(count: 16 - expected.count)) }
            guard prepared, pinAttempts == 1, command[2] == 0, command[4] == expected.count,
                  command.dropFirst(5) == expected else { throw Failure.unexpectedCommand }
            guard let verifyReply else { throw Failure.transportLost }
            authorized = verifyReply == success
            return verifyReply
        }
        guard authorized else { throw Failure.unexpectedCommand }
        if command[1] == 0x22 || command[1] == 0x2A { signingCommands.append(command) }
        if command.count == 11, command.starts(with: Data(hex: "002241B6068001428401")), selectedKey == nil {
            selectedKey = command[10]
            signAlgorithm = .sha256
            return success
        }
        if command.count == 11, command.starts(with: Data(hex: "002241B6068001028401")), selectedKey == nil {
            selectedKey = command[10]
            signAlgorithm = .sha1
            return success
        }
        if command.count == (usesPCSCT0 ? 39 : 40), command.starts(with: Data(hex: "002A90A0229020")),
           usesPCSCT0 || command.last == 32, selectedKey != nil, digest == nil {
            let hash = Data(command[7..<39])
            digest = hash
            return case4Response(tamperEcho ? Data(repeating: 0xFF, count: 32) : hash)
        }
        if command.count == (usesPCSCT0 ? 42 : 43), command.starts(with: Data(hex: "002A90A0259023")),
           usesPCSCT0 || command.last == 35, selectedKey != nil, digest == nil {
            let info = Data(command[7..<42])
            digest = info
            return case4Response(tamperEcho ? Data(repeating: 0xFF, count: 35) : info)
        }
        if command == Data(hex: "002A9E9A00"), let selectedKey, let digest, signatures == 0 {
            signatures += 1
            let info = signAlgorithm == .sha1 ? digest : PhoneSignerDigestPolicy.sha256Prefix + digest
            pending = try signer?(selectedKey, info) ?? Data(count: 256)
            if incorrectSignature { pending[0] ^= 1 }
            return nextChunk(32)
        }
        throw Failure.unexpectedCommand
    }

    /// The vendor's GET DATA PIN-info answer (capture 2026-12-30): DF21[0] is the remaining
    /// count, DF28 the stored length. A read: it never spends an attempt.
    private func pinInfoResponse(reference: UInt8) -> Data {
        var content = Data([0x83, 0x01, reference])
        content += Data([0x8C, 0x04, 0xF0, 0, 0, 0])
        content += Data([0x9C, 0x04, 0xF0, 0, 0, 0])
        content += Data([0xDF, 0x21, 0x04, UInt8(userPINRemaining), 0xFF, 0xA5, reference == 0x11 ? 0x40 : 0x04])
        content += Data([0xDF, 0x27, 0x02, 0xFF, 0xFF])
        content += Data([0xDF, 0x28, 0x01, 0x10])
        return Data([0xA0, UInt8(content.count)]) + content + success
    }

    private func case4Response(_ value: Data) -> Data {
        guard usesPCSCT0 else { return value + success }
        pending = value
        return Data([0x61, continuationLength])
    }

    private var continuationLength: UInt8 { UInt8(truncatingIfNeeded: min(256, pending.count)) }

    private func nextChunk(_ size: Int) -> Data {
        let head = Data(pending.prefix(size))
        pending = Data(pending.dropFirst(size))
        return head + (pending.isEmpty ? success : Data([0x61, continuationLength]))
    }
}
