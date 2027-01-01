import Foundation

/// The authorities that issue the certificates of the Romanian CEI, as published by the Ministry of Internal
/// Affairs (docs/18 lists where they come from and their digests). They say who issued a certificate.
/// Revocation, the time of signing and qualified status are separate questions.
enum RomanianTrust {
    private static func authority(_ name: String) -> Data? {
        Bundle.module.url(forResource: "RO-CEI-" + name, withExtension: "der").flatMap { try? Data(contentsOf: $0) }
    }
    static let subordinate = authority("sub")
    static let root = authority("root")
    private static let chainHolds: Bool = {
        guard let subordinate, let root else { return false }
        return verifies(subordinate, issuedBy: root) && verifies(root, issuedBy: root)
    }()
    private static let ecdsaSHA384 = DER.seq(DER.tlv(6, RomanianCMS.ecdsaSHA384OID))

    /// The issuer's name, and its P-384 signature over the certificate (ecdsa-with-SHA384 only).
    static func verifies(_ certificate: Data, issuedBy issuer: Data) -> Bool {
        let der = Data(certificate)
        guard der.count <= 4096, let fields = try? CertFields(der), let issuerFields = try? CertFields(Data(issuer)),
              !fields.issuerDER.isEmpty, fields.issuerDER == issuerFields.subjectDER,
              let outer = try? DER.element(der, at: 0), outer.tag == 0x30, outer.range.upperBound == der.count,
              let tbs = try? DER.element(der, at: outer.content.lowerBound), tbs.tag == 0x30,
              let algorithm = try? DER.element(der, at: tbs.range.upperBound),
              der.subdata(in: algorithm.range) == ecdsaSHA384,
              let bits = try? DER.element(der, at: algorithm.range.upperBound), bits.tag == 3,
              bits.range.upperBound == outer.content.upperBound, bits.content.count > 1,
              der[bits.content.lowerBound] == 0,
              let digest = try? CEIPrimitives.hash(der.subdata(in: tbs.range), bits: 384) else { return false }
        let signature = der.subdata(in: (bits.content.lowerBound + 1)..<bits.content.upperBound)
        return CEISignature.verify(signatureDER: signature, digest: digest, certificate: Data(issuer))
    }

    /// Issued by the CEI subordinate authority, which the CEI root issued.
    static func isTrusted(_ leaf: Data) -> Bool {
        guard chainHolds, let subordinate else { return false }
        return verifies(leaf, issuedBy: subordinate)
    }

    /// The certificates a signature carries next to its signer: the two authorities, when they issued it.
    static func issuers(of leaf: Data) -> Data {
        guard isTrusted(leaf), let subordinate, let root else { return Data() }
        return subordinate + root
    }
}
