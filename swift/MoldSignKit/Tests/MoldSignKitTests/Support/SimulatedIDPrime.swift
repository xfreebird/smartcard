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
    private(set) var continuations = 0
    private(set) var select: Data?
    private(set) var signingCommands: [Data] = []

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
        if command.starts(with: [0, 0x20]) {
            pinAttempts += 1
            pinReference = command[3]
            var expected = Data(Self.pin.utf8)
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
            return success
        }
        if command.count == (usesPCSCT0 ? 39 : 40), command.starts(with: Data(hex: "002A90A0229020")),
           usesPCSCT0 || command.last == 32, selectedKey != nil, digest == nil {
            let hash = Data(command[7..<39])
            digest = hash
            return case4Response(tamperEcho ? Data(repeating: 0xFF, count: 32) : hash)
        }
        if command == Data(hex: "002A9E9A00"), let selectedKey, let digest, signatures == 0 {
            signatures += 1
            let info = PhoneSignerDigestPolicy.sha256Prefix + digest
            pending = try signer?(selectedKey, info) ?? Data(count: 256)
            if incorrectSignature { pending[0] ^= 1 }
            return nextChunk(32)
        }
        throw Failure.unexpectedCommand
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
