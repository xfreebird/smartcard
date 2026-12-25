import Foundation
#if os(Linux)
import CPCSC
#else
import zlib
#endif

/// A certificate and the exact public metadata selecting its private key and VERIFY role.
/// The three directories can all be in different orders. Only the 0204 slot is positional.
struct IDPrimeIdentity: Equatable {
    let certificate: Data
    let keyBytes: Int
    let keyReference: UInt8
    let usesSignaturePIN: Bool
    private let slot: Int
    private let container: Data
    private let file: UInt16
    private let exchange: Bool

    private static let invalid = CardError.signFailed("Invalid SafeNet IDPrime certificate or key metadata")
    private static let reserved: Set<UInt16> = [
        0, 0x0005, 0x0101, 0x0201, 0x0202, 0x0203, 0x0204, 0x3F00, 0x3FFF, 0xFFFF
    ]

    private struct Reference {
        let key: UInt8
        let signaturePIN: Bool
    }

    /// The MD 940 maps each key explicitly. The administrator role (2) and unknown roles
    /// must never be turned into a signature PIN prompt.
    private static func references(_ data: Data) throws -> [Int: Reference] {
        guard !data.isEmpty, data.count <= 256 * 8, data.count % 8 == 0 else { throw invalid }
        var result: [Int: Reference] = [:]
        var keys = Set<UInt8>()
        for offset in stride(from: 0, to: data.count, by: 8) where data[offset] != 0 {
            let key = data[offset + 1], slot = Int(data[offset + 2]), role = data[offset + 7]
            guard key != 0, key != 0xFF, keys.insert(key).inserted, result[slot] == nil,
                  role == 1 || role == 3 else { throw invalid }
            result[slot] = Reference(key: key, signaturePIN: role == 3)
        }
        return result
    }

    static func load(profile: IDPrimeProfile, containers: Data, keyMap: Data?, index: Data,
                     readCertificate: (UInt16) throws -> Data) throws -> [IDPrimeIdentity] {
        let map = [UInt8](containers), directory = [UInt8](index)
        guard !map.isEmpty, map.count <= 100 * 86, map.count % 86 == 0,
              let count = directory.first, count > 0, directory.count <= 8192,
              directory.count >= 1 + 21 * Int(count),
              directory.dropFirst(1 + 21 * Int(count)).allSatisfy({ $0 == 0 }),
              (profile == .md940) == (keyMap != nil) else { throw invalid }
        let explicit = try keyMap.map { try references(Data($0)) } ?? [:]
        var files = Set<UInt16>(), keys = Set<UInt8>(), certificates = Set<Data>()
        var result: [IDPrimeIdentity] = []
        var candidates = 0
        for i in 0..<Int(count) {
            let base = 1 + i * 21
            let file = UInt16(directory[base]) << 8 | UInt16(directory[base + 1])
            guard files.insert(file).inserted else { throw invalid }
            let folder = directory[(base + 12)..<(base + 20)]
            let name = directory[(base + 4)..<(base + 12)]
            let exchange = name.starts(with: "kxc".utf8)
            guard folder.starts(with: "mscp\0".utf8), exchange || name.starts(with: "ksc".utf8) else { continue }
            candidates += 1
            let declared = Int(directory[base + 2]) << 8 | Int(directory[base + 3])
            let digits = name.dropFirst(3).prefix(2)
            guard candidates <= 32, !reserved.contains(file), declared <= 8192,
                  directory[base + 9] == 0,
                  digits.allSatisfy({ (48...57).contains($0) }) else { throw invalid }
            let slot = digits.reduce(0) { $0 * 10 + Int($1 - 48) }
            let offset = 86 * slot
            // A deleted slot does not shift later slots. Certificates without private keys
            // are common, for example after renewal.
            guard offset < map.count, map[offset] != 0, map[offset + 80] & 1 == 1 else { continue }
            let reference: Reference
            switch profile {
            case .md930, .md930Plus:
                let first = profile == .md930 && !exchange ? 0x11 : 0x10
                reference = Reference(key: UInt8(first + 2 * slot), signaturePIN: false)
            case .md940:
                guard let mapped = explicit[slot] else { continue }
                reference = mapped
            }
            guard keys.insert(reference.key).inserted else { throw invalid }
            let raw = Data(try readCertificate(file))
            let der = try certificateDER(raw)
            guard declared == 0 || declared == raw.count || declared == der.count,
                  certificates.insert(der).inserted else { throw invalid }
            guard let size = try signingKeyBytes(der) else { continue }
            // The original MD 930 profile lists RSA-2048 and RSA-4096. Only the
            // 930 Plus and 940 profiles also advertise 3072-bit keys.
            if profile == .md930 && size == 384 { continue }
            let bits = offset + (exchange ? 84 : 82)
            let expected = Int(map[bits]) | Int(map[bits + 1]) << 8
            guard expected == 0 || expected == size * 8 else { throw invalid }
            result.append(.init(certificate: der, keyBytes: size, keyReference: reference.key,
                                usesSignaturePIN: reference.signaturePIN, slot: slot,
                                container: Data(map[offset..<(offset + 86)]), file: file, exchange: exchange))
        }
        return result
    }

    /// The minidriver envelope is 01 00, a little-endian DER size and exactly one zlib stream.
    /// Bound allocation by both the file size limit and the declared decompressed length.
    private static func certificateDER(_ data: Data) throws -> Data {
        guard (1...8192).contains(data.count) else { throw invalid }
        if data.first == 0x30 { return data }
        guard data.count > 4, data.starts(with: [1, 0]) else { throw invalid }
        let size = Int(data[2]) | Int(data[3]) << 8
        guard (1...8192).contains(size) else { throw invalid }
        var output = [UInt8](repeating: 0, count: size)
        var written = uLongf(size), consumed = uLong(data.count - 4)
        let status = data.withUnsafeBytes { bytes in
            uncompress2(&output, &written, bytes.bindMemory(to: UInt8.self).baseAddress?.advanced(by: 4), &consumed)
        }
        guard status == Z_OK, written == size, consumed == data.count - 4 else { throw invalid }
        return Data(output)
    }

    /// A card may also advertise CAs, encryption-only certificates and other algorithms.
    /// Validate the RSA public key and X.509 signing permissions before asking for consent.
    static func signingKeyBytes(_ der: Data) throws -> Int? {
        let outer = try ProtectionASN1.parse(der).require(0x30, count: 3)
        let tbs = try outer[0].require(0x30)
        guard tbs.count >= 7, tbs[0].encoded == Data(hex: "A003020102"), tbs[1].tag == 2,
              outer[1].tag == 0x30, outer[2].tag == 3 else { throw invalid }
        let spki = try tbs[6].require(0x30, count: 2)
        guard spki[0].encoded == Data(hex: "300D06092A864886F70D0101010500") else { return nil }
        guard spki[1].tag == 3, spki[1].content.first == 0 else { throw invalid }
        let key = try ProtectionASN1.parse(Data(spki[1].content.dropFirst())).require(0x30, count: 2)
        let modulus = key[0].content
        guard key[0].tag == 2, modulus.count >= 2, modulus[0] == 0, modulus[1] & 0x80 != 0,
              key[1].tag == 2, key[1].content == Data([1, 0, 1]) else { return nil }
        let size = modulus.count - 1
        guard [256, 384, 512].contains(size) else { return nil }
        var seen = Set<Data>(), permitsSigning = false
        for wrapper in tbs.dropFirst(7) where wrapper.tag == 0xA3 {
            for ext in try wrapper.require(0xA3, count: 1)[0].require(0x30) {
                let fields = try ext.require(0x30)
                guard let oid = fields.first, oid.tag == 6, seen.insert(oid.content).inserted,
                      let value = fields.last, value.tag == 4 else { throw invalid }
                if oid.content == Data(hex: "551D13") {
                    let flags = try ProtectionASN1.parse(value.content).require(0x30)
                    if let ca = flags.first, ca.tag == 1, ca.content != Data([0]) { return nil }
                } else if oid.content == Data(hex: "551D0F") {
                    let usage = try ProtectionASN1.parse(value.content)
                    guard usage.tag == 3, usage.content.count >= 2, usage.content[0] <= 7 else { throw invalid }
                    permitsSigning = usage.content[1] & 0xC0 != 0 // digitalSignature or contentCommitment
                }
            }
        }
        return permitsSigning ? size : nil
    }
}
