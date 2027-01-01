import Foundation
import CEICrypto

/// The RO card returns fixed-width r||s. CMS carries DER INTEGERs; XMLDSig uses fixed width.
public enum CEISignature {
    public static func der(fromRaw raw: Data) throws -> Data {
        guard raw.count == 96 else { throw RomanianCEIError.invalidResponse }
        func integer(_ bytes: Data) throws -> Data {
            var value = Data(bytes.drop(while: { $0 == 0 }))
            guard !value.isEmpty else { throw RomanianCEIError.invalidResponse }
            if value[0] & 0x80 != 0 { value.insert(0, at: 0) }
            return DER.tlv(2, value)
        }
        return DER.seq(try integer(Data(raw.prefix(48))) + integer(Data(raw.suffix(48))))
    }

    public static func raw(fromDER encoded: Data) throws -> Data {
        let bytes = Data(encoded)
        guard bytes.count <= 104 else { throw RomanianCEIError.invalidResponse }
        let root = try DER.element(bytes, at: 0)
        guard root.tag == 0x30, root.range.upperBound == bytes.count else { throw RomanianCEIError.invalidResponse }
        var position = root.content.lowerBound, raw = Data()
        for _ in 0..<2 {
            let element = try DER.element(bytes, at: position)
            guard element.tag == 2, !element.content.isEmpty, element.range.upperBound <= root.content.upperBound else {
                throw RomanianCEIError.invalidResponse
            }
            var integer = Data(bytes[element.content])
            guard integer[0] & 0x80 == 0 else { throw RomanianCEIError.invalidResponse }
            if integer[0] == 0 {
                guard integer.count > 1, integer[1] & 0x80 != 0 else { throw RomanianCEIError.invalidResponse }
                integer.removeFirst(); integer = Data(integer)
            }
            guard integer.count <= 48, integer.contains(where: { $0 != 0 }) else { throw RomanianCEIError.invalidResponse }
            raw += Data(count: 48 - integer.count) + integer
            position = element.range.upperBound
        }
        guard position == root.content.upperBound,
              try der(fromRaw: raw) == bytes else { throw RomanianCEIError.invalidResponse }
        return raw
    }

    /// Verify the prehashed SHA-384 input. Does not establish certificate-chain trust.
    public static func verify(signatureDER: Data, digest: Data, certificate: Data) -> Bool {
        guard digest.count == 48, (try? raw(fromDER: signatureDER)) != nil else { return false }
        return certificate.withUnsafeBytes { cert in digest.withUnsafeBytes { hash in signatureDER.withUnsafeBytes { sig in
            esb_cei_verify_p384(cert.bindMemory(to: UInt8.self).baseAddress, certificate.count,
                                hash.bindMemory(to: UInt8.self).baseAddress,
                                sig.bindMemory(to: UInt8.self).baseAddress, signatureDER.count) == 1
        } } }
    }

    /// Check the key contract before a PIN. Certificate trust and issuer policy are separate.
    static func requireP384Certificate(_ certificate: Data) throws {
        let bytes = Data(certificate)
        guard bytes.count <= 4096 else { throw RomanianCEIError.invalidResponse }
        let outer = try DER.element(bytes, at: 0)
        guard outer.tag == 0x30, outer.range.upperBound == bytes.count else { throw RomanianCEIError.invalidResponse }
        let tbs = try DER.element(bytes, at: outer.content.lowerBound)
        guard tbs.tag == 0x30, tbs.range.upperBound < outer.content.upperBound else { throw RomanianCEIError.invalidResponse }
        var position = tbs.content.lowerBound
        func next() throws -> DER.Element {
            let field = try DER.element(bytes, at: position)
            guard field.range.upperBound <= tbs.content.upperBound else { throw RomanianCEIError.invalidResponse }
            position = field.range.upperBound
            return field
        }
        var serial = try next()
        if serial.tag == 0xA0 { serial = try next() }
        guard serial.tag == 2 else { throw RomanianCEIError.invalidResponse }
        for _ in 0..<4 { _ = try next() } // signature algorithm, issuer, validity, subject
        let spki = try next()
        guard spki.tag == 0x30 else { throw RomanianCEIError.invalidResponse }
        let algorithm = try DER.element(bytes, at: spki.content.lowerBound)
        let expected = DER.seq(DER.tlv(6, Data(hex: "2A8648CE3D0201")) + DER.tlv(6, Data(hex: "2B81040022")))
        guard algorithm.range.upperBound < spki.content.upperBound,
              bytes[algorithm.range] == expected else { throw RomanianCEIError.identityMismatch }
        let key = try DER.element(bytes, at: algorithm.range.upperBound)
        guard key.tag == 3, key.range.upperBound == spki.content.upperBound, key.content.count == 98,
              bytes[key.content.lowerBound] == 0, bytes[key.content.lowerBound + 1] == 4 else {
            throw RomanianCEIError.identityMismatch
        }
        let valid = bytes.withUnsafeBytes {
            esb_cei_p384_certificate($0.bindMemory(to: UInt8.self).baseAddress, bytes.count) == 1
        }
        guard valid else { throw RomanianCEIError.identityMismatch }
    }
}
