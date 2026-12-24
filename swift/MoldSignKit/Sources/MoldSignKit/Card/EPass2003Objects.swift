import Foundation

/// Single-container Castle profile (TOK-07). Only the three metadata EFs listed
/// below may be read. A key handle is a reference, never an EF to open.
struct EPass2003Objects {
    let certificate: Data
    let privateHandle: UInt16

    private enum Failure: LocalizedError {
        case directory, object, identity

        var errorDescription: String? {
            switch self {
            case .directory: return "Unsupported ePass2003 directory layout"
            case .object: return "Invalid ePass2003 object metadata"
            case .identity: return "No matching ePass2003 signing certificate and RSA key"
            }
        }
    }

    private enum File: UInt16, CaseIterable {
        case certificate = 0x24C0, publicKey = 0x2480, privateKey = 0x24A0

        var name: String {
            switch self {
            case .certificate: return "cert0001"
            case .publicKey: return "pubk0001"
            case .privateKey: return "prvk0001"
            }
        }
    }

    private enum Attribute: UInt32 {
        case objectClass = 0, value = 0x11, certificateType = 0x80, keyType = 0x100, id = 0x102
        case sign = 0x108, modulus = 0x120, modulusBits = 0x121, exponent = 0x122
        case alwaysAuthenticate = 0x202, handle = 0x80000100
    }

    static func load(directory: Data, read: (UInt16, Int) throws -> Data) throws -> EPass2003Objects {
        let sizes = try objectSizes(directory)
        func object(_ file: File) throws -> [Attribute: Data] {
            guard let size = sizes[file] else { throw Failure.directory }
            let data = try read(file.rawValue, size)
            guard data.count == size else { throw Failure.object }
            return try attributes(data)
        }

        let cert = try object(.certificate)
        let pub = try object(.publicKey)
        let priv = try object(.privateKey)
        func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let exponent = Data([1, 0, 1])
        guard cert[.objectClass] == word(1), cert[.certificateType] == word(0),
              pub[.objectClass] == word(2), priv[.objectClass] == word(3),
              pub[.keyType] == word(0), priv[.keyType] == word(0),
              let id = cert[.id], id.count == 20, id.contains(where: { $0 != 0 }),
              pub[.id] == id, priv[.id] == id,
              priv[.sign] == Data([1]), priv[.alwaysAuthenticate] == Data([0]),
              pub[.handle] == word(0x8000), priv[.handle] == word(0xA020),
              let modulus = pub[.modulus], modulus.count == 256, modulus[0] & 0x80 != 0,
              priv[.modulus] == modulus, pub[.modulusBits] == word(2048), pub[.exponent] == exponent,
              priv[.exponent] == nil || priv[.exponent] == exponent,
              let der = cert[.value], (try? matches(der, modulus: modulus, exponent: exponent)) == true
        else { throw Failure.identity }
        return EPass2003Objects(certificate: der, privateHandle: 0xA020)
    }

    /// Validate all 50 CardFS records before following any reference. A second
    /// container or a different placement needs its own confirmed profile.
    private static func objectSizes(_ directory: Data) throws -> [File: Int] {
        guard directory.count == 1500 else { throw Failure.directory }
        let bytes = [UInt8](directory)
        func le16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        var result: [File: Int] = [:]
        for i in stride(from: 0, to: bytes.count, by: 30) {
            let fid = le16(i)
            if fid == 0xffff { continue } // directory label
            let folder = bytes[(i + 2)..<(i + 12)]
            guard folder.starts(with: "pkcs11".utf8) || File(rawValue: fid) != nil else { continue }
            let used = Int(le16(i + 26)), allocated = Int(le16(i + 28))
            guard let file = File(rawValue: fid), result[file] == nil,
                  folder.elementsEqual("pkcs11\0\0\0\0".utf8),
                  bytes[(i + 12)..<(i + 25)].elementsEqual((file.name + "\0\0\0\0\0").utf8),
                  (1...4096).contains(used), used <= allocated else { throw Failure.directory }
            result[file] = used
        }
        guard result.count == File.allCases.count else { throw Failure.directory }
        return result
    }

    /// The initial two words are the type and length of CKA_CLASS. Validate
    /// the complete stream, including unneeded attributes, before using it.
    private static func attributes(_ data: Data) throws -> [Attribute: Data] {
        let bytes = [UInt8](data)
        func le32(_ i: Int) -> UInt32 {
            bytes[i..<(i + 4)].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
        var offset = 0
        var seen = Set<UInt32>()
        var result: [Attribute: Data] = [:]
        while offset < bytes.count {
            guard bytes.count - offset >= 8 else { throw Failure.object }
            let type = le32(offset), length = le32(offset + 4)
            offset += 8
            guard !seen.isEmpty || type == Attribute.objectClass.rawValue,
                  seen.insert(type).inserted, length <= UInt32(bytes.count - offset) else { throw Failure.object }
            if let attribute = Attribute(rawValue: type) {
                result[attribute] = Data(bytes[offset..<(offset + Int(length))])
            }
            offset += Int(length)
        }
        return result
    }

    /// Bind the public attributes to the complete RSA SubjectPublicKeyInfo.
    /// This is a consistency check. Issuer validation belongs to the caller.
    private static func matches(_ certificate: Data, modulus: Data, exponent: Data) throws -> Bool {
        let fields = try ProtectionASN1.parse(certificate).require(0x30, count: 3)
        let tbs = try fields[0].require(0x30)
        let key = DER.seq(DER.tlv(2, Data([0]) + modulus) + DER.tlv(2, exponent))
        let rsa = Data(hex: "300D06092A864886F70D0101010500")
        guard tbs.count >= 7, tbs[0].tag == 0xa0, tbs[1].tag == 2,
              tbs[6].encoded == DER.seq(rsa + DER.tlv(3, Data([0]) + key)),
              fields[1].tag == 0x30, fields[2].tag == 3 else { return false }
        for wrapper in tbs.dropFirst(7) where wrapper.tag == 0xa3 {
            let extensions = try wrapper.require(0xa3, count: 1)[0].require(0x30)
            for ext in extensions {
                let parts = try ext.require(0x30)
                guard parts.first?.content == Data(hex: "551D0F") else { continue } // KeyUsage
                guard let value = parts.last, value.tag == 4 else { return false }
                let usage = try ProtectionASN1.parse(value.content)
                // digitalSignature or contentCommitment
                guard usage.tag == 3, usage.content.count >= 2, usage.content[1] & 0xc0 != 0 else { return false }
            }
        }
        return true
    }
}
