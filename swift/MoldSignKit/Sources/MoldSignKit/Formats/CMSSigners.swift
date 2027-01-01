import Foundation

/// A bounded view over one DER container. Child fields cannot extend into a
/// neighbouring certificate, signer or attribute.
private struct CMSCursor {
    enum Failure: Error { case invalid }

    let data: Data
    var range: Range<Int>

    init(_ data: Data, range: Range<Int>? = nil) {
        self.data = data
        self.range = range ?? data.indices
    }

    var tag: UInt8? { range.isEmpty ? nil : data[range.lowerBound] }

    @discardableResult
    mutating func take(_ expected: UInt8? = nil) throws -> DER.Element {
        let field = try DER.element(data, at: range.lowerBound)
        guard field.range.upperBound <= range.upperBound, expected == nil || field.tag == expected else {
            throw Failure.invalid
        }
        range = field.range.upperBound..<range.upperBound
        return field
    }

    mutating func enter(_ tag: UInt8) throws -> CMSCursor {
        let field = try take(tag)
        return CMSCursor(data, range: field.content)
    }

    mutating func value(_ tag: UInt8) throws -> Data {
        let field = try take(tag)
        return data.subdata(in: field.content)
    }

    func finish() throws {
        guard range.isEmpty else { throw Failure.invalid }
    }
}

/// CMS certificate sets have no positional association with SignerInfos (RFC 5652 §5.3).
/// Resolve a unique signer before using a public key or disclosing a name.
struct CMSSigners {
    private var certificates: [Data: Set<Data>] = [:]

    static func read(_ data: Data) throws -> [Validator.CMSParts?] {
        var root = CMSCursor(data)
        var envelope = try root.enter(0x30)
        try root.finish()
        guard try envelope.value(0x06) == PAdESSigner.oidIdSignedData else { throw CMSCursor.Failure.invalid }
        var explicit = try envelope.enter(0xa0)
        var signed = try explicit.enter(0x30)
        try explicit.finish()
        try envelope.finish()
        try signed.take(0x02) // version
        try signed.take(0x31) // digest algorithms
        try signed.take(0x30) // encapsulated content info
        var index = CMSSigners()
        if signed.tag == 0xa0 { try index.collect(signed.enter(0xa0)) }
        if signed.tag == 0xa1 { try signed.take() } // optional revocation information
        var signers = try signed.enter(0x31)
        try signed.finish()
        var result: [Validator.CMSParts?] = []
        while !signers.range.isEmpty {
            let signer = try signers.enter(0x30)
            // A failed signer must remain in the aggregate verdict.
            result.append(try? index.parse(signer))
        }
        return result
    }

    private mutating func collect(_ container: CMSCursor) throws {
        var items = container
        while !items.range.isEmpty {
            let item = try items.take()
            guard item.tag == 0x30 else { continue } // only X.509 certificates
            let cert = items.data.subdata(in: item.range)
            guard let fields = try? CertFields(cert) else { continue }
            let sid = DER.seq(fields.issuerDER + fields.serialTLV)
            certificates[sid, default: []].insert(cert)
            if let keyID = try? Self.subjectKeyID(cert) {
                certificates[DER.tlv(0x80, keyID), default: []].insert(cert)
            }
        }
    }

    private static func subjectKeyID(_ certificate: Data) throws -> Data? {
        var root = CMSCursor(certificate)
        var outer = try root.enter(0x30)
        var body = try outer.enter(0x30)
        while !body.range.isEmpty && body.tag != 0xa3 { try body.take() }
        guard body.tag == 0xa3 else { return nil }
        var wrapper = try body.enter(0xa3)
        var extensions = try wrapper.enter(0x30)
        while !extensions.range.isEmpty {
            var ext = try extensions.enter(0x30)
            guard try ext.value(0x06) == Data([0x55, 0x1d, 0x0e]) else { continue }
            if ext.tag == 0x01 { try ext.take() }
            var value = try ext.enter(0x04)
            let id = try value.value(0x04)
            try value.finish()
            return id.isEmpty ? nil : id
        }
        return nil
    }

    private func parse(_ container: CMSCursor) throws -> Validator.CMSParts {
        var signer = container
        try signer.take(0x02)
        let identifier = try signer.take()
        let sid = signer.data.subdata(in: identifier.range)
        var digest = try signer.enter(0x30)
        let digestOID = try digest.value(0x06)
        let ec = digestOID == RomanianCMS.sha384OID
        guard ec || digestOID == PAdESSigner.oidSha256 else { throw CMSCursor.Failure.invalid }
        let attributes = try signer.value(0xa0)
        let values = try SignedAttributes(attributes)
        let certificate = try resolve(sid, expectedHash: values.certificateHash)
        let signatureAlgorithm = try signer.take(0x30)
        if ec {
            guard signer.data.subdata(in: signatureAlgorithm.range) == DER.seq(DER.tlv(6, RomanianCMS.ecdsaSHA384OID)),
                  values.messageDigest.count == 48 else { throw CMSCursor.Failure.invalid }
        } else if values.messageDigest.count != 32 { throw CMSCursor.Failure.invalid }
        let signature = try signer.value(0x04)
        let extra = signer.tag == 0xa1 ? try signer.value(0xa1) : Data()
        try signer.finish()
        return Validator.CMSParts(messageDigest: values.messageDigest, signingTime: values.time,
                                  attrsContent: attributes, signature: signature, cert: certificate,
                                  hasTimestamp: Self.hasTimestampAttribute(extra), ecdsaSHA384: ec)
    }

    /// Detect only the attribute type. Its unsigned value cannot establish a time.
    static func hasTimestampAttribute(_ bytes: Data) -> Bool {
        var attributes = CMSCursor(bytes)
        while !attributes.range.isEmpty, var attribute = try? attributes.enter(0x30) {
            if let type = try? attribute.take(0x06), bytes[type.content].elementsEqual(PAdESSigner.oidTimeStampToken) {
                return true
            }
        }
        return false
    }

    private func resolve(_ sid: Data, expectedHash: Data?) throws -> Data {
        guard let matches = certificates[sid] else { throw CMSCursor.Failure.invalid }
        let selected = matches.filter { certificate in
            expectedHash.map { $0 == certificate.sha256() } ?? true
        }
        guard selected.count == 1, let cert = selected.first else { throw CMSCursor.Failure.invalid }
        return cert
    }

    private struct SignedAttributes {
        var messageDigest = Data()
        var time: String?
        var certificateHash: Data?

        init(_ bytes: Data) throws {
            var attributes = CMSCursor(bytes)
            while !attributes.range.isEmpty {
                var attribute = try attributes.enter(0x30)
                let oid = try attribute.value(0x06)
                var values = try attribute.enter(0x31)
                try attribute.finish()
                switch oid {
                case PAdESSigner.oidMessageDigest:
                    guard messageDigest.isEmpty else { throw CMSCursor.Failure.invalid }
                    messageDigest = try values.value(0x04)
                    guard [32, 48].contains(messageDigest.count) else { throw CMSCursor.Failure.invalid }
                case PAdESSigner.oidSigningTime:
                    let field = try values.take()
                    guard field.tag == 0x17 || field.tag == 0x18, time == nil else { throw CMSCursor.Failure.invalid }
                    time = String(data: bytes.subdata(in: field.content), encoding: .ascii)
                case PAdESSigner.oidSigningCertificateV2:
                    guard certificateHash == nil else { throw CMSCursor.Failure.invalid }
                    certificateHash = try Self.firstCertificateHash(values.enter(0x30))
                default: continue
                }
                try values.finish()
            }
            guard !messageDigest.isEmpty else { throw CMSCursor.Failure.invalid }
        }

        // RFC 5035 §3. The first reference identifies the signing certificate.
        private static func firstCertificateHash(_ attribute: CMSCursor) throws -> Data {
            var signingCertificate = attribute
            var certs = try signingCertificate.enter(0x30)
            var first = try certs.enter(0x30)
            if first.tag == 0x30 {
                var algorithm = try first.enter(0x30)
                guard try algorithm.value(0x06) == PAdESSigner.oidSha256 else { throw CMSCursor.Failure.invalid }
            }
            return try first.value(0x04)
        }
    }
}
