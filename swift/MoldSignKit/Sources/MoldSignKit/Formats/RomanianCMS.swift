import Foundation

enum RomanianCMS {
    static let sha384OID = Data(hex: "608648016503040202")
    static let ecdsaSHA384OID = Data(hex: "2A8648CE3D040303")

    static func build(contentDigest: Data, certificate: Data, date: Date,
                       timestamp: ((Data) throws -> Data)? = nil,
                       sign: (Data) throws -> Data) throws -> Data {
        guard contentDigest.count == 48 else { throw RomanianCEIError.invalidInput }
        try CEISignature.requireP384Certificate(certificate)
        let fields = try CertFields(certificate)
        func oid(_ value: Data) -> Data { DER.tlv(6, value) }
        func attribute(_ id: Data, _ value: Data) -> Data { DER.seq(oid(id) + DER.tlv(0x31, value)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        // ESSCertIDv2's default hash is SHA-256, independently of the document/signature digest.
        let certificateReference = DER.seq(DER.seq(DER.seq(DER.tlv(4, certificate.sha256()))))
        let attributes = [
            attribute(PAdESSigner.oidContentType, oid(PAdESSigner.oidIdData)),
            attribute(PAdESSigner.oidSigningTime, DER.tlv(0x17, Data(formatter.string(from: date).utf8))),
            attribute(PAdESSigner.oidMessageDigest, DER.tlv(4, contentDigest)),
            attribute(PAdESSigner.oidSigningCertificateV2, certificateReference)
        ].sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +)
        let digest = try CEIPrimitives.hash(DER.tlv(0x31, attributes), bits: 384)
        let signature = try sign(digest)
        guard CEISignature.verify(signatureDER: signature, digest: digest, certificate: certificate) else {
            throw RomanianCEIError.invalidResponse
        }
        // The token covers the signature value, as it does for the Moldovan card.
        let unsigned = try timestamp.map { fetch in
            DER.tlv(0xA1, DER.seq(oid(PAdESSigner.oidTimeStampToken) + DER.tlv(0x31, try fetch(signature))))
        } ?? Data()
        let version = DER.tlv(2, Data([1]))
        let algorithm = DER.seq(oid(sha384OID))
        let signer = DER.seq(version + DER.seq(fields.issuerDER + fields.serialTLV) + algorithm +
                             DER.tlv(0xA0, attributes) + DER.seq(oid(ecdsaSHA384OID)) + DER.tlv(4, signature) + unsigned)
        let signed = DER.seq(version + DER.tlv(0x31, algorithm) + DER.seq(oid(PAdESSigner.oidIdData)) +
                             DER.tlv(0xA0, certificate + RomanianTrust.issuers(of: certificate)) + DER.tlv(0x31, signer))
        return DER.seq(oid(PAdESSigner.oidIdSignedData) + DER.tlv(0xA0, signed))
    }
}
