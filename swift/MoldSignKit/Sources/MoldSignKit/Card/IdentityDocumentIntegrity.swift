import Foundation
import CEICrypto

/// ICAO Doc 9303-10 §4.6.2 and RFC 5652. Checks the consistency of the supplied chip files with
/// one document signer. The embedded certificate alone cannot establish country trust.
enum IdentityDocumentIntegrity {
    private enum Failure: Error { case invalid }
    private static let ldsObject = Data(hex: "678108010101") // 2.23.136.1.1.1
    private static let rsaEncryption = Data(hex: "2A864886F70D010101")
    private static let ecdsaSHA256 = Data(hex: "2A8648CE3D040302")

    /// All inputs include their original file tags and lengths. The SOD covers these exact DG bytes.
    static func verify(sod: Data, dg1: Data, dg2: Data, dg11: Data?, dg7: Data? = nil,
                       country: CardCountry = .moldova) throws {
        guard sod.count <= 65_536 else { throw Failure.invalid }
        var contentInfo = try Reader(sod).only(0x77).only(0x30)
        guard try contentInfo.read(0x06) == PAdESSigner.oidIdSignedData else { throw Failure.invalid }
        var signed = try contentInfo.only(0xA0).only(0x30)
        guard try signed.number() == 3 else { throw Failure.invalid }
        var digests = try signed.child(0x31)
        let digest = try digests.algorithm(country == .romania
            ? [PAdESSigner.oidSha256, RomanianCMS.sha384OID] : [PAdESSigner.oidSha256])
        try digests.finish()

        var encapsulated = try signed.child(0x30)
        guard try encapsulated.read(0x06) == ldsObject else { throw Failure.invalid }
        let lds = try encapsulated.only(0xA0).only(0x04).data
        let certificates = try signed.child(0xA0)
        let signer = try signed.only(0x31).only(0x30)
        try verifySigner(signer, certificates: certificates, lds: lds, digest: digest, country: country)
        let hashes = try groupHashes(lds, country: country)
        try check(dg1, tag: 0x61, hash: hashes[1])
        try check(dg2, tag: 0x75, hash: hashes[2])
        if let dg11 { try check(dg11, tag: 0x6B, hash: hashes[11]) }
        if let dg7 { try check(dg7, tag: 0x67, hash: hashes[7]) }
        if country == .romania, dg7 == nil, hashes[7] != nil { throw Failure.invalid }
    }

    private static func check(_ group: Data, tag: UInt8, hash: Data?) throws {
        guard let hash, group.count <= 4 * 1024 * 1024,
              try !Reader(group).only(tag).data.isEmpty,
              hash == (try CEIPrimitives.hash(group, bits: UInt32(hash.count * 8))) else { throw Failure.invalid }
    }

    private static func verifySigner(_ info: Reader, certificates: Reader, lds: Data,
                                     digest: Data, country: CardCountry) throws {
        var signer = info
        let version = try signer.number()
        let cert: Data
        switch version {
        case 1:
            let sid = try signer.read(0x30)
            cert = try matchingCertificate(in: certificates) { certificate in
                let fields = try CertFields(certificate)
                return sid == fields.issuerDER + fields.serialTLV
            }
        case 3:
            let sid = try signer.read(0x80)
            guard !sid.isEmpty else { throw Failure.invalid }
            cert = try matchingCertificate(in: certificates) { try subjectKeyIdentifier($0) == sid }
        default: throw Failure.invalid
        }
        try signer.algorithm([digest])
        let bits: UInt32 = digest == RomanianCMS.sha384OID ? 384 : 256
        let attributes = try signer.read(0xA0)
        try checkAttributes(attributes, digest: CEIPrimitives.hash(lds, bits: bits))
        var algorithms = bits == 256 ? [rsaEncryption, PAdESSigner.oidSha256WithRSA] : []
        if country == .romania { algorithms.append(bits == 384 ? RomanianCMS.ecdsaSHA384OID : ecdsaSHA256) }
        let algorithm = try signer.algorithm(algorithms)
        let signature = try signer.read(0x04)
        try signer.finish()
        // RFC 5652 §5.4 signs the DER SET, replacing the implicit [0] tag.
        let hash = try CEIPrimitives.hash(DER.tlv(0x31, attributes), bits: bits)
        if algorithm == ecdsaSHA256 || algorithm == RomanianCMS.ecdsaSHA384OID {
            let valid = cert.withUnsafeBytes { c in hash.withUnsafeBytes { d in signature.withUnsafeBytes { s in
                esb_cei_verify_lds_ec(c.bindMemory(to: UInt8.self).baseAddress, cert.count,
                                      d.bindMemory(to: UInt8.self).baseAddress, hash.count,
                                      s.bindMemory(to: UInt8.self).baseAddress, signature.count)
            } } }
            guard valid == 1 else { throw Failure.invalid }
            return
        }
        guard !signature.isEmpty, RSAVerifier.verify(certDER: cert, digest: hash, signature: signature)
        else { throw Failure.invalid }
    }

    private static func matchingCertificate(in set: Reader, matches: (Data) throws -> Bool) throws -> Data {
        var certificates = set
        var found: Data?
        while !certificates.done {
            let cert = try certificates.read(0x30, encoded: true)
            if try matches(cert) {
                guard found == nil else { throw Failure.invalid }
                found = cert
            }
        }
        guard let found else { throw Failure.invalid }
        return found
    }

    private static func subjectKeyIdentifier(_ cert: Data) throws -> Data? {
        var outer = try Reader(cert).only(0x30)
        var tbs = try outer.child(0x30)
        if tbs.tag == 0xA0 { _ = try tbs.read(0xA0) }
        _ = try tbs.read(0x02) // serial number
        for _ in 0..<5 { _ = try tbs.read(0x30) } // signature, issuer, validity, subject, key
        if tbs.tag == 0x81 { _ = try tbs.read(0x81) }
        if tbs.tag == 0x82 { _ = try tbs.read(0x82) }
        if tbs.done { return nil }
        var extensions = try tbs.only(0xA3).only(0x30)
        var identifier: Data?
        while !extensions.done {
            var item = try extensions.child(0x30)
            guard try item.read(0x06) == Data(hex: "551D0E") else { continue }
            guard identifier == nil else { throw Failure.invalid }
            if item.tag == 0x01 { _ = try item.read(0x01) }
            identifier = try item.only(0x04).only(0x04).data
        }
        return identifier
    }

    private static func checkAttributes(_ encoded: Data, digest: Data) throws {
        var attributes = Reader(encoded)
        var seen = Set<Data>()
        var previous = Data()
        while !attributes.done {
            let raw = try attributes.read(0x30, encoded: true)
            guard previous.lexicographicallyPrecedes(raw) else { throw Failure.invalid }
            previous = raw
            var attribute = try Reader(raw).only(0x30)
            let oid = try attribute.read(0x06)
            guard !oid.isEmpty, seen.insert(oid).inserted else { throw Failure.invalid }
            var values = try attribute.only(0x31)
            switch oid {
            case PAdESSigner.oidContentType:
                guard try values.only(0x06).data == ldsObject else { throw Failure.invalid }
            case PAdESSigner.oidMessageDigest:
                guard try values.only(0x04).data == digest else { throw Failure.invalid }
            default:
                // Additional signed attributes (e.g. signing time) are covered by the same signature.
                guard !values.done else { throw Failure.invalid }
                while let tag = values.tag { _ = try values.read(tag) }
            }
        }
        guard seen.contains(PAdESSigner.oidContentType), seen.contains(PAdESSigner.oidMessageDigest)
        else { throw Failure.invalid }
    }

    private static func groupHashes(_ lds: Data, country: CardCountry) throws -> [UInt8: Data] {
        var object = try Reader(lds).only(0x30)
        let version = try object.number()
        let digest = try object.algorithm(country == .romania
            ? [PAdESSigner.oidSha256, RomanianCMS.sha384OID] : [PAdESSigner.oidSha256])
        let length = digest == RomanianCMS.sha384OID ? 48 : 32
        var groups = try object.child(0x30)
        var hashes = [UInt8: Data]()
        while !groups.done {
            var pair = try groups.child(0x30)
            let number = try pair.number()
            let digest = try pair.only(0x04).data
            guard (1...16).contains(number), hashes[number] == nil, digest.count == length else { throw Failure.invalid }
            hashes[number] = digest
        }
        guard hashes.count >= 2 else { throw Failure.invalid }
        if version == 1 {
            var versions = try object.child(0x30)
            for length in [4, 6] {
                let value = try versions.read(0x13)
                guard value.count == length, value.allSatisfy({ (48...57).contains($0) }) else { throw Failure.invalid }
            }
            try versions.finish()
        } else if version != 0 { throw Failure.invalid }
        try object.finish()
        return hashes
    }

    /// Each reader is confined to its parent's payload. No searches for OIDs inside opaque bytes.
    private struct Reader {
        let data: Data
        private var position = 0
        var done: Bool { position == data.count }
        var tag: UInt8? { done ? nil : data[position] }

        init(_ bytes: Data) { data = Data(bytes) }

        mutating func read(_ expected: UInt8, encoded: Bool = false) throws -> Data {
            guard let item = try? DER.element(data, at: position), item.tag == expected else { throw Failure.invalid }
            let length = item.content.count
            let header = length < 128 ? 2 : length < 256 ? 3 : length < 65_536 ? 4 : 5
            guard item.content.lowerBound - position == header else { throw Failure.invalid }
            position = item.range.upperBound
            return data.subdata(in: encoded ? item.range : item.content)
        }

        mutating func child(_ tag: UInt8) throws -> Reader { Reader(try read(tag)) }

        /// Exactly one element must remain at the current level.
        func only(_ tag: UInt8) throws -> Reader {
            var copy = self
            let result = try copy.child(tag)
            try copy.finish()
            return result
        }

        func finish() throws {
            guard done else { throw Failure.invalid }
        }

        mutating func number() throws -> UInt8 {
            let value = try read(0x02)
            guard value.count == 1, let byte = value.first, byte < 128 else { throw Failure.invalid }
            return byte
        }

        @discardableResult mutating func algorithm(_ allowed: [Data]) throws -> Data {
            var value = try child(0x30)
            let oid = try value.read(0x06)
            guard allowed.contains(oid) else { throw Failure.invalid }
            if !value.done {
                guard oid != ecdsaSHA256, oid != RomanianCMS.ecdsaSHA384OID else { throw Failure.invalid }
                guard try value.only(0x05).data.isEmpty else { throw Failure.invalid }
            }
            return oid
        }
    }
}
