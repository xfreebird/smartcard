import Foundation

private func dbg(_ s: String) { MSLog.trace(s) }

/// PAdES signer — builds a CAdES detached CMS (chain + RFC3161 timestamp) and embeds it
/// in a PDF incremental update structured like the MoldSign/iText output.
public final class PAdESSigner {
    public init() {}

    // OIDs as raw DER bytes
    static let oidSha256 = Data([0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01])
    static let oidSha256WithRSA = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B])
    static let oidIdData = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01])
    static let oidIdSignedData = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02])
    static let oidContentType = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x03])
    static let oidSigningTime = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x05])
    static let oidMessageDigest = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04])
    static let oidSigningCertificateV2 = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x2F])
    static let oidTimeStampToken = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x0E])

    /// MDQTSA. Tests point it at a loopback responder; nothing in the product reassigns it.
    static var tsaURL = TrustServices.tsaURL
    static let placeholderHexLen = 37960   // same reserve as the MoldSign Java app

    // MARK: - DER helpers

    private func der(_ tag: UInt8, _ content: Data) -> Data { DER.tlv(tag, content) }

    private func seq(_ c: Data) -> Data { der(0x30, c) }
    private func set(_ c: Data) -> Data { der(0x31, c) }
    private func oid(_ o: Data) -> Data { der(0x06, o) }
    private func octetString(_ d: Data) -> Data { der(0x04, d) }

    // MARK: - PDF signing (incremental update, iText/MoldSign style)

    /// Appends one signature to `pdfData`. The original bytes are never changed. `reason` is written to the
    /// signature and shown on the stamp; a stamp that names its own reason overrides it.
    public func signPDF(_ pdfData: Data, certDER: Data, tsaUnsignedAttr: Data? = nil, appearance: PDFStampPlacement? = nil,
                 reason: PDFSignatureReason = .standard, signBlock: (Data) throws -> Data) throws -> Data {
        guard appearance?.isHandwritten != true else { throw RomanianCEIError.identityMismatch }
        return try makePDF(pdfData, certDER: certDER, appearance: appearance, reason: reason, location: "Moldova",
                    hash: { $0.sha256() }) { digest, date in
            try self.buildFullCMS(contentDigest: digest, certDER: certDER, tsaUnsignedAttr: tsaUnsignedAttr,
                                  signingDate: date, signBlock: signBlock)
        }
    }

    /// CAdES/PAdES with ECDSA P-384/SHA-384 for the Romanian CEI. `timestamp` returns an RFC 3161 token
    /// for the signature it is given; without it the signature has no timestamp. Never the Moldovan chain.
    public func signRomanianPDF(_ pdfData: Data, certificate: Data, appearance: PDFStampPlacement? = nil,
                                 reason: PDFSignatureReason = .standard,
                                 timestamp: ((Data) throws -> Data)? = nil,
                                 signDigestSHA384: (Data) throws -> Data) throws -> Data {
        try CEISignature.requireP384Certificate(certificate)
        if let handwriting = appearance?.handwriting, handwriting.certificateSHA256 != certificate.sha256() {
            throw RomanianCEIError.identityMismatch
        }
        var placement = appearance
        let language = appearance?.language ?? .current
        if placement != nil {
            placement?.country = .romania
            if placement?.emblem == .coatOfArms { placement?.emblem = .none }
            if let reason = placement?.reason { placement?.reason = reason.forCountry(.romania, language: language) }
        }
        return try makePDF(pdfData, certDER: certificate, appearance: placement,
                            reason: reason.forCountry(.romania, language: language), location: nil,
                            hash: { try CEIPrimitives.hash($0, bits: 384) }) { digest, date in
            try RomanianCMS.build(contentDigest: digest, certificate: certificate, date: date,
                                  timestamp: timestamp, sign: signDigestSHA384)
        }
    }

    private func makePDF(_ pdfData: Data, certDER: Data, appearance: PDFStampPlacement?, reason: PDFSignatureReason,
                          location: String?, hash: (Data) throws -> Data,
                          cms: (Data, Date) throws -> Data) throws -> Data {
        try appearance?.validate(document: pdfData)
        let signingDate = Date()
        let document = try PDFStructure(pdfData)
        guard !document.isEncrypted else { throw CardError.signFailed(PDFSigningFailure.encrypted) }
        let root = try document.root()
        var catalog = try document.catalog()
        dbg("S1 structure ok, root=\(root.number) stream=\(document.usesXRefStream) rebuilt=\(document.rebuilt)")
        DiagnosticLog.shared.record("pdf.sign", [
            "bytes": .int(pdfData.count), "xref": .code(document.usesXRefStream ? "stream" : "table"),
            "rebuilt": .bool(document.rebuilt), "before-header": .int(document.origin),
            "stamp": .bool(appearance != nil),
        ])

        var update = PDFIncrement(document)
        let sigNum = try update.allocate(), acroNum = try update.allocate(), fieldNum = try update.allocate()
        let language = appearance?.language ?? .current
        let reasonText = (appearance?.reason ?? reason).text(language)

        // --- signature dictionary (ByteRange + Contents use fixed-width placeholders) ---
        let brDummy = "/ByteRange [0 0000000000 0000000000 0000000000 ]"
        let contentsMarker = "/Contents<"
        let contents = contentsMarker + String(repeating: "0", count: Self.placeholderHexLen) + ">"
        let place = location.map { " /Location" + PDFValue.text($0).serialized } ?? ""
        let sigDict = "<</Type/Sig /Filter/Adobe.PPKLite /SubFilter/ETSI.CAdES.detached \(brDummy) \(contents) /M(\(pdfDate(signingDate))) /Reason\(PDFValue.text(reasonText).serialized)\(place) /ContactInfo() /Prop_Build<</App<</Name/>>>>>>"

        // --- form: a new one, or the existing one with our field appended (counter-signature) ---
        let fieldRef = PDFValue.ref(fieldNum, 0)
        var existingFields: [PDFValue] = []
        func extended(_ form: PDFDict) throws -> PDFDict {
            var form = form
            switch try document.resolve(form["/Fields"]) {
            case .array(let items)?: existingFields = items
            case nil, .null?: existingFields = []
            default: throw CardError.signFailed("Cannot resolve AcroForm /Fields safely")
            }
            form["/Fields"] = .array(existingFields + [fieldRef])
            let flags = try document.resolve(form["/SigFlags"])?.intValue ?? 0
            form["/SigFlags"] = .number(String(flags | 3))
            return form
        }
        // (object number, body) written after the signature dictionary and the field
        var formObjects: [(Int, String)] = []
        var newForm: String?
        switch catalog["/AcroForm"] {
        case .ref(let number, _)?:
            // counter-sign: the catalog keeps pointing at the form, which gets a new version
            guard let form = try document.object(number).dictValue else {
                throw CardError.signFailed("AcroForm object not found")
            }
            formObjects = [(number, try extended(form).serialized)]
        case .dict(let form)?:
            catalog["/AcroForm"] = .dict(try extended(form))
            formObjects = [(root.number, Self.addingESIC(catalog).serialized)]
        case nil, .null?:
            newForm = "<</Fields[\(fieldNum) 0 R]/SigFlags 3>>"
            catalog["/AcroForm"] = .ref(acroNum, 0)
            formObjects = [(root.number, Self.addingESIC(catalog).serialized)]
        default:
            throw PDFStructure.damaged()
        }
        let name = "Signature\(Self.highestSignatureIndex(document, fields: existingFields) + 1)"
        dbg("S2 form ok, field=\(name)")

        var field: String
        var extra: [(Int, String)] = []
        if let appearance {
            (field, extra) = try StampPDF.appearance(document: document, catalog: catalog, update: &update,
                field: fieldNum, signature: sigNum, name: name, placement: appearance, reason: reasonText,
                holder: Validator.subjectCN(certDER) ?? "", date: signingDate)
        } else {
            // first page for the widget's /P (optional)
            let page = Self.firstPage(document, catalog).map { "/P \($0.number) \($0.generation) R" } ?? ""
            field = "<</FT/Sig /T(\(name)) /Type/Annot /Subtype/Widget /Rect[0 0 0 0] /F 0 \(page) /V \(sigNum) 0 R>>"
        }
        update.put(sigNum, sigDict)
        if let newForm { update.put(acroNum, newForm) }
        update.put(fieldNum, field)
        for (number, body) in formObjects + extra { update.put(number, body) }
        dbg("S3 objects built")

        // --- cross-reference section in the form the file already uses ---
        let appendOffset = pdfData.count
        guard let contentsAt = update.position(of: contentsMarker, inObject: sigNum),
              let rangeAt = update.position(of: brDummy, inObject: sigNum) else {
            throw CardError.signFailed("Contents marker not found")
        }
        var signedPDF = pdfData + Data(try update.finish(appendOffset: appendOffset - document.origin))

        // --- ByteRange around the /Contents hex ---
        let cStart = appendOffset + contentsAt + contentsMarker.utf8.count        // first hex char
        let cEnd = cStart + Self.placeholderHexLen                                  // byte after last hex char
        let total = signedPDF.count
        let brActual = "/ByteRange [0 \(pad10(cStart - 1)) \(pad10(cEnd + 1)) \(pad10(total - cEnd - 1)) ]"
        let brStart = appendOffset + rangeAt
        guard signedPDF.subdata(in: brStart..<(brStart + brDummy.utf8.count)) == Data(brDummy.utf8),
              signedPDF[cStart - 1] == UInt8(ascii: "<"), signedPDF[cEnd] == UInt8(ascii: ">") else {
            throw CardError.signFailed("ByteRange placeholder not found")
        }
        signedPDF.replaceSubrange(brStart..<(brStart + brDummy.utf8.count), with: Data(brActual.utf8))

        // content digest over the two ranges (hex region excluded, '<'/'>' excluded)
        var digestInput = Data()
        digestInput += signedPDF.subdata(in: 0..<(cStart - 1))
        digestInput += signedPDF.subdata(in: (cEnd + 1)..<total)
        let contentDigest = try hash(digestInput)
        MSLog.debug("    Content digest: \(contentDigest.hexString)")

        // --- CMS ---
        let cmsBytes = try cms(contentDigest, signingDate)
        let cmsHex = cmsBytes.hexString.lowercased()
        guard cmsHex.count <= Self.placeholderHexLen else {
            throw CardError.signFailed("CMS too large for placeholder")
        }
        let paddedHex = cmsHex + String(repeating: "0", count: Self.placeholderHexLen - cmsHex.count)
        signedPDF.replaceSubrange(cStart..<cEnd, with: Data(paddedHex.utf8))
        return signedPDF
    }

    /// PAdES needs the ESIC extension level in the catalog. An /Extensions entry kept in another object is left alone.
    static func addingESIC(_ catalog: PDFDict) -> PDFDict {
        var catalog = catalog
        let esic = PDFValue.dict(PDFDict([("/BaseVersion", .name("/1.7")), ("/ExtensionLevel", .number("2"))]))
        switch catalog["/Extensions"] {
        case nil, .null?:
            catalog["/Extensions"] = .dict(PDFDict([("/ESIC", esic)]))
        case .dict(var extensions)?:
            if extensions["/ESIC"] == nil {
                extensions["/ESIC"] = esic
                catalog["/Extensions"] = .dict(extensions)
            }
        default:
            break
        }
        return catalog
    }

    /// The highest N among fields named "SignatureN", whatever object or object stream holds them.
    static func highestSignatureIndex(_ document: PDFStructure, fields: [PDFValue]) -> Int {
        var highest = 0
        var visited = Set<Int>()
        var pending = fields
        var steps = 0
        while let item = pending.popLast(), steps < 50_000 {
            steps += 1
            if case .ref(let number, _) = item, !visited.insert(number).inserted { continue }
            guard let field = ((try? document.resolve(item)) ?? nil)?.dictValue else { continue }
            if let title = ((try? document.resolve(field["/T"])) ?? nil)?.textValue {
                let trimmed = title.drop { $0 == " " }
                // A number that leaves no room for the next one is not a name this signer continues from.
                if trimmed.hasPrefix("Signature"), let index = Int(trimmed.dropFirst(9).prefix { $0.isASCII && $0.isNumber }),
                   index < PDFStructure.objectNumberLimit {
                    highest = max(highest, index)
                }
            }
            if let kids = ((try? document.resolve(field["/Kids"])) ?? nil)?.arrayValue { pending += kids }
        }
        return highest
    }

    /// The first leaf of the page tree.
    static func firstPage(_ document: PDFStructure, _ catalog: PDFDict) -> (number: Int, generation: Int)? {
        var node = catalog["/Pages"]
        for _ in 0..<64 {
            guard case .ref(let number, let generation)? = node,
                  let dict = (try? document.object(number))?.dictValue else { return nil }
            guard let kids = ((try? document.resolve(dict["/Kids"])) ?? nil)?.arrayValue else { return (number, generation) }
            node = kids.first
        }
        return nil
    }

    /// Build full detached CMS via buildFullCMS (legacy entry used by cms-for-hash mode).
    public func buildDetachedCMS(contentDigest: Data, certDER: Data,
                          signBlock: (Data) throws -> Data) throws -> Data {
        try buildFullCMS(contentDigest: contentDigest, certDER: certDER, signBlock: signBlock)
    }

    /// Full CAdES CMS: signedAttrs (contentType, signingTime, messageDigest, signingCertificateV2),
    /// CA chain, and an RFC3161 timestamp unsignedAttr from MDQTSA.
    /// tsaUnsignedAttr: pre-built timestamp unsignedAttr (tests); nil = fetch live from MDQTSA.
    public func buildFullCMS(contentDigest: Data, certDER: Data,
                      tsaUnsignedAttr: Data? = nil, signingDate: Date = Date(),
                      signBlock: (Data) throws -> Data) throws -> Data {
        let certInfo = try parseCertInfo(certDER)
        let signingTime = formatUTCTime(signingDate)
        let rawAttrs = try buildSignedAttrs(digest: contentDigest, certDER: certDER, signingTime: signingTime)
        let attrsHash = set(rawAttrs).sha256()
        let digestInfo = seq(seq(oid(Self.oidSha256) + Data([0x05, 0x00])) + der(0x04, attrsHash))
        let signature = try signBlock(digestInfo)
        guard !signature.isEmpty else { throw CardError.signFailed("Empty signature") }
        let unsignedAttr = try tsaUnsignedAttr ?? buildTimestampUnsignedAttr(signature: signature)
        return try buildCMS(signature: signature, signedAttrs: rawAttrs,
                            certDER: certDER, certInfo: certInfo, unsignedAttr: unsignedAttr)
    }

    // MARK: - RFC 3161 timestamp (MDQTSA)

    /// Fetch an RFC3161 TimeStampToken (ContentInfo) over the SHA-256 digest of `data` from MDQTSA.
    public static func fetchTimestampToken(data: Data) throws -> Data {
        let req = TimestampRequest.build(messageBytes: data.sha256())
        let tsResp: Data
        do {
            tsResp = try TrustServices.post(PAdESSigner.tsaURL, body: req, contentType: "application/timestamp-query")
        } catch {
            throw CardError.signFailed("TSA request failed (\(error.localizedDescription))")
        }
        return try timestampToken(from: tsResp)
    }

    static func timestampToken(from response: Data) throws -> Data {
        let data = Data(response)
        let outer = try DER.element(data, at: 0)
        guard outer.tag == 0x30 else { throw CardError.signFailed("TSA response is not a sequence") }
        let status = try DER.element(data, at: outer.content.lowerBound)
        guard status.tag == 0x30, status.range.upperBound < outer.content.upperBound else {
            throw CardError.signFailed("TSA response has no token")
        }
        let token = try DER.element(data, at: status.range.upperBound)
        guard token.tag == 0x30, token.range.upperBound <= outer.content.upperBound else {
            throw CardError.signFailed("TSA response has no token")
        }
        return data.subdata(in: token.range)
    }

    private func buildTimestampUnsignedAttr(signature: Data) throws -> Data {
        let token = try Self.fetchTimestampToken(data: signature)

        // unsignedAttr: SEQUENCE { OID id-aa-timeStampToken, SET { token } }
        return seq(oid(Self.oidTimeStampToken) + set(token))
    }

    // MARK: - Signed attributes

    private func buildSignedAttrs(digest: Data, certDER: Data, signingTime: String) throws -> Data {
        var attrs = Data()
        attrs += seq(oid(Self.oidContentType) + set(oid(Self.oidIdData)))
        attrs += seq(oid(Self.oidSigningTime) + set(der(0x17, Data(signingTime.utf8))))
        attrs += seq(oid(Self.oidMessageDigest) + set(octetString(digest)))
        // signingCertificateV2: SET { SEQ { SEQ { SEQ { OCTET STRING sha256(cert) } } } }
        let essCertIDv2 = seq(octetString(certDER.sha256()))
        attrs += seq(oid(Self.oidSigningCertificateV2) + set(seq(seq(essCertIDv2))))
        return attrs
    }

    // MARK: - CMS

    private func buildCMS(signature: Data, signedAttrs: Data, certDER: Data,
                          certInfo: CertInfo, unsignedAttr: Data?) throws -> Data {
        let version = der(0x02, Data([0x01]))
        let sha256Alg = der(0x30, der(0x06, Self.oidSha256) + Data([0x05, 0x00]))
        let digestAlgs = der(0x31, sha256Alg)
        let encapContent = der(0x30, der(0x06, Self.oidIdData))
        // signer + MDQSign CA + mdtrustca root (same set the MoldSign app embeds)
        let certs = der(0xA0, certDER + ChainCerts.mdQSign + ChainCerts.mdTrustCA)

        let siVersion = der(0x02, Data([0x01]))
        let iasn = der(0x30, certInfo.issuer + certInfo.serial)
        let siDigestAlg = der(0x30, der(0x06, Self.oidSha256) + Data([0x05, 0x00]))
        let signedAttrsImplicit = der(0xA0, signedAttrs)
        let siSigAlg = der(0x30, der(0x06, Self.oidSha256WithRSA) + Data([0x05, 0x00]))
        let siSig = der(0x04, signature)
        let unsignedPart = unsignedAttr.map { der(0xA1, $0) } ?? Data()

        let signerInfo = der(0x30, siVersion + iasn + siDigestAlg + signedAttrsImplicit + siSigAlg + siSig + unsignedPart)
        let signerInfos = der(0x31, signerInfo)
        let signedData = der(0x30, version + digestAlgs + encapContent + certs + signerInfos)
        return der(0x30, der(0x06, Self.oidIdSignedData) + der(0xA0, signedData))
    }

    // MARK: - Certificate parsing (minimal)

    struct CertInfo {
        let issuer: Data
        let serial: Data
    }

    private func parseCertInfo(_ der: Data) throws -> CertInfo {
        let fields = try CertFields(der)
        return CertInfo(issuer: fields.issuerDER, serial: fields.serialTLV)
    }

    // MARK: - Helpers

    private func formatUTCTime(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyMMddHHmmss'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    private func pdfDate(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current   // not ICU's guess on Linux (see PDFStampLanguage.lines)
        f.dateFormat = "'D:'yyyyMMddHHmmssXXX"
        let s = f.string(from: date) // +03:00 -> +03'00'
        return s.replacingOccurrences(of: ":00", with: "'00'")
    }

    private func pad10(_ v: Int) -> String {
        let s = String(v)
        return String(repeating: "0", count: max(0, 10 - s.count)) + s
    }
}

extension Data {
    func replacingData(_ target: Data, with replacement: Data) -> Data {
        var result = Data()
        var searchStart = startIndex
        while let r = range(of: target, in: searchStart..<endIndex) {
            result += subdata(in: searchStart..<r.lowerBound)
            result += replacement
            searchStart = r.upperBound
        }
        result += subdata(in: searchStart..<endIndex)
        return result
    }

    func range(of data: Data, in range: Range<Data.Index>) -> Range<Data.Index>? {
        let slice = subdata(in: range)
        guard let r = slice.range(of: data) else { return nil }
        return range.lowerBound + slice.distance(from: slice.startIndex, to: r.lowerBound)..<range.lowerBound + slice.distance(from: slice.startIndex, to: r.upperBound)
    }
}
