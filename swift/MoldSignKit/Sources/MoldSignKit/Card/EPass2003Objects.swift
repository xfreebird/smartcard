import Foundation

/// Castle CardFS metadata (TOK-07). Object filenames and positions are independent.
/// Match IDs and RSA key material before allowing any key to be selected.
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

    private enum Kind: UInt16, CaseIterable {
        case certificate = 0x24C0, publicKey = 0x2480, privateKey = 0x24A0

        var prefix: String {
            switch self {
            case .certificate: return "cert"
            case .publicKey: return "pubk"
            case .privateKey: return "prvk"
            }
        }
    }

    private struct File {
        let fid: UInt16
        let size: Int
    }

    private struct Directory {
        var files: [Kind: [File]] = [:]
        var map: File?
    }

    private enum Attribute: UInt32 {
        case objectClass = 0, value = 0x11, certificateType = 0x80, keyType = 0x100, id = 0x102
        case sign = 0x108, modulus = 0x120, modulusBits = 0x121, exponent = 0x122
        case alwaysAuthenticate = 0x202, handle = 0x80000100
    }

    static func load(directory: Data, read: (UInt16, Int) throws -> Data) throws -> EPass2003Objects {
        let identities = try loadAll(directory: directory, read: read)
        guard identities.count == 1 else { throw Failure.identity }
        return identities[0]
    }

    private typealias Attributes = [Attribute: Data]
    private static func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }

    private static func handle(_ bytes: Data?, range: ClosedRange<UInt16>) throws -> UInt16 {
        guard let bytes, bytes.count == 4 else { throw Failure.object }
        let value = bytes.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard let handle = UInt16(exactly: value), range.contains(handle),
              handle.isMultiple(of: 0x20) else { throw Failure.identity }
        return handle
    }

    static func loadAll(directory: Data, read: (UInt16, Int) throws -> Data) throws -> [EPass2003Objects] {
        let index = try parseDirectory(directory)
        func contents(_ file: File) throws -> Data {
            let data = try read(file.fid, file.size)
            guard data.count == file.size else { throw Failure.object }
            return Data(data)
        }
        func objects(_ kind: Kind, _ objectClass: UInt32) throws -> [Data: Attributes] {
            var byID: [Data: Attributes] = [:]
            for file in index.files[kind] ?? [] {
                let values = try attributes(contents(file))
                guard values[.objectClass] == word(objectClass), let id = values[.id],
                      (1...64).contains(id.count), id.contains(where: { $0 != 0 }),
                      byID[id] == nil else { throw Failure.object }
                byID[id] = values
            }
            return byID
        }

        let certificates = try objects(.certificate, 1)
        let publicKeys = try objects(.publicKey, 2)
        let privateKeys = try objects(.privateKey, 3)
        let exponent = Data([1, 0, 1])
        var seenCerts = Set<Data>()
        var publicHandles = Set<UInt16>()
        var pairs: [UInt16: UInt16] = [:]
        var result: [EPass2003Objects] = []
        // A stable order for display only. Signing always selects by exact certificate.
        for id in certificates.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            guard let cert = certificates[id], let pub = publicKeys[id], let priv = privateKeys[id],
                  cert[.certificateType] == word(0), let der = cert[.value], seenCerts.insert(der).inserted,
                  pub[.keyType] == word(0), priv[.keyType] == word(0),
                  let modulus = pub[.modulus], modulus.count == 256, modulus[0] & 0x80 != 0,
                  priv[.modulus] == modulus, pub[.modulusBits] == word(2048), pub[.exponent] == exponent,
                  priv[.exponent] == nil || priv[.exponent] == exponent,
                  let sign = priv[.sign], sign == Data([1]) || sign == Data([0]),
                  let auth = priv[.alwaysAuthenticate], auth == Data([1]) || auth == Data([0])
            else { throw Failure.identity }
            let publicHandle = try handle(pub[.handle], range: 0x8000...0x8FFF)
            let privateHandle = try handle(priv[.handle], range: 0xA020...0xA0FF)
            guard publicHandles.insert(publicHandle).inserted, pairs[privateHandle] == nil else { throw Failure.identity }
            pairs[privateHandle] = publicHandle
            let signingUsage = try permitsSigning(der, modulus: modulus, exponent: exponent)
            if signingUsage && sign[0] == 1 && auth[0] == 0 {
                result.append(EPass2003Objects(certificate: der, privateHandle: privateHandle))
            }
        }
        if pairs.count > 1, let map = index.map {
            guard try containerMap(contents(map)) == pairs else { throw Failure.identity }
        }
        guard !result.isEmpty else { throw Failure.identity }
        return result
    }

    /// The optional internal/containermap corroborates the direct handles. It cannot
    /// establish key ownership on its own. Ignore reserved bytes and unused slots.
    private static func containerMap(_ data: Data) throws -> [UInt16: UInt16] {
        guard data.count >= 56 else { throw Failure.directory }
        var result: [UInt16: UInt16] = [:]
        var offset = 32
        while offset + 24 <= data.count {
            let pair = data[offset..<(offset + 8)]
            if pair.allSatisfy({ $0 == 0 }) { break }
            let priv = try handle(Data(pair.prefix(4)), range: 0xA020...0xA0FF)
            let pub = try handle(Data(pair.suffix(4)), range: 0x8000...0x8FFF)
            guard result[priv] == nil else { throw Failure.identity }
            result[priv] = pub
            offset += 24
        }
        guard data[offset...].allSatisfy({ $0 == 0 }) else { throw Failure.directory }
        return result
    }

    /// Check every record before following references. Only metadata files in the
    /// known CardFS ranges can be opened. A key handle is never a file identifier.
    private static func parseDirectory(_ directory: Data) throws -> Directory {
        guard directory.count == 1500 else { throw Failure.directory }
        let bytes = [UInt8](directory)
        func le16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        var result = Directory()
        var names = Set<Data>()
        var seen = Set<UInt16>()
        for i in stride(from: 0, to: bytes.count, by: 30) {
            let fid = le16(i)
            if fid == 0xffff { continue }
            let folder = bytes[(i + 2)..<(i + 12)]
            let name = Data(bytes[(i + 12)..<(i + 25)])
            let isMap = folder.starts(with: "internal".utf8) && name.starts(with: "containermap".utf8)
            let kind = Kind(rawValue: fid & 0xFFE0)
            guard isMap || fid == 0x2420 || folder.starts(with: "pkcs11".utf8) || kind != nil else { continue }
            let used = Int(le16(i + 26)), allocated = Int(le16(i + 28))
            guard (1...4096).contains(used), used <= allocated, seen.insert(fid).inserted,
                  names.insert(name).inserted else { throw Failure.directory }
            let file = File(fid: fid, size: used)
            if isMap || fid == 0x2420 {
                guard fid == 0x2420, folder.elementsEqual("internal\0\0".utf8),
                      name.elementsEqual("containermap\0".utf8) else { throw Failure.directory }
                result.map = file
            } else {
                guard let kind, folder.elementsEqual("pkcs11\0\0\0\0".utf8),
                      name.starts(with: kind.prefix.utf8), name[4..<8].allSatisfy({ (48...57).contains($0) }),
                      name.suffix(5).allSatisfy({ $0 == 0 }) else { throw Failure.directory }
                result.files[kind, default: []].append(file)
            }
        }
        let count = result.files[.certificate]?.count ?? 0
        guard (1...7).contains(count), Kind.allCases.allSatisfy({ result.files[$0]?.count == count }) else { throw Failure.directory }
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
    private static func permitsSigning(_ certificate: Data, modulus: Data, exponent: Data) throws -> Bool {
        let fields = try ProtectionASN1.parse(certificate).require(0x30, count: 3)
        let tbs = try fields[0].require(0x30)
        let key = DER.seq(DER.tlv(2, Data([0]) + modulus) + DER.tlv(2, exponent))
        let rsa = Data(hex: "300D06092A864886F70D0101010500")
        guard tbs.count >= 7, tbs[0].tag == 0xa0, tbs[1].tag == 2,
              tbs[6].encoded == DER.seq(rsa + DER.tlv(3, Data([0]) + key)),
              fields[1].tag == 0x30, fields[2].tag == 3 else { throw Failure.identity }
        for wrapper in tbs.dropFirst(7) where wrapper.tag == 0xa3 {
            let extensions = try wrapper.require(0xa3, count: 1)[0].require(0x30)
            for ext in extensions {
                let parts = try ext.require(0x30)
                guard let oid = parts.first, oid.tag == 6, let value = parts.last, value.tag == 4 else {
                    throw Failure.object
                }
                if oid.content == Data(hex: "551D13") { // BasicConstraints
                    let constraints = try ProtectionASN1.parse(value.content).require(0x30)
                    if let ca = constraints.first, ca.tag == 1, ca.content != Data([0]) { return false }
                }
                guard oid.content == Data(hex: "551D0F") else { continue } // KeyUsage
                let usage = try ProtectionASN1.parse(value.content)
                // digitalSignature or contentCommitment
                guard usage.tag == 3, usage.content.count >= 2 else { throw Failure.object }
                if usage.content[1] & 0xc0 == 0 { return false }
            }
        }
        return true
    }
}
