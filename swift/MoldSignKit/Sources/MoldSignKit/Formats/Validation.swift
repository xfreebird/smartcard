import Foundation

/// Offline signature validation for PAdES PDFs and XAdES documents produced by
/// this app or the MoldSign middleware. No card required.
public enum Validator {

    public struct Report {
        /// Detached originals absent from the caller-provided bytes. False contentIntact is
        /// inconclusive while this is nonempty, not evidence of document modification.
        public var missingDetachedReferences: [String] = []
        public var certificateDetails: [String: String] = [:]
        public var signerIDNP: String? {
            guard let value = certificateDetails["Subject · Personal identifier"], value.count == 13, value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return value
        }
        public var kind: String              // "PAdES" / "XAdES"
        public var name: String              // signature field name or Signature Id
        public var signer: String            // CN from signing cert
        public var contentIntact: Bool       // referenced content digest matches
        public var signatureValid: Bool      // RSA signature over attrs/SignedInfo valid
        public var chainTrusted: Bool        // chain builds to embedded mdtrustca root
        public var signingTime: String
        public var timestampTime: String?    // RFC3161 genTime if present
        public var level: String             // "PAdES-B-T" / "XAdES-C" etc.
        // Keep the original CMS times for machine-readable reports. Display strings
        // are localized and cannot be reliably converted back to UTC.
        var cmsSigningTime: String?
        var cmsTimestampTime: String?
        var certificateValidity: X509Validity?
        /// Why the content is not intact, or what the signature covers: English, for technical details.
        public var details: [String] = []

        /// Built piece by piece: as one expression it was more than the compilers of CI could type-check
        /// (Swift 6.2 on Linux, the Xcode before the newest).
        public var summary: String {
            let ok = contentIntact && signatureValid
            let complete = missingDetachedReferences.isEmpty
            let status: String = complete ? (ok ? "VALID" : "INVALID") : "INCOMPLETE"
            var text: String = "\(name): \(status) — \(signer), \(level)"
            text += ", signed \(signingTime)"
            if let timestampTime { text += ", tst \(timestampTime)" }
            text += chainTrusted ? ", chain trusted" : ", chain untrusted"
            if !complete {
                text += ", original document unavailable"
            } else if !contentIntact {
                text += ", content modified!"
            }
            if !signatureValid { text += ", bad signature!" }
            if !details.isEmpty { text += " (" + details.joined(separator: "; ") + ")" }
            return text
        }
    }

    public static func readableDate(_ value: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyMMddHHmmss'Z'", "yyyyMMddHHmmss'Z'", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            parser.dateFormat = format
            if let date = parser.date(from: value) {
                return date.formatted(date: .abbreviated, time: .standard)
            }
        }
        return value
    }

    static func certificateDetails(_ rawDER: Data) -> [String: String] {
        certificateInfo(rawDER).details
    }

    private static func certificateInfo(_ rawDER: Data) -> (details: [String: String], validity: X509Validity?) {
        guard let (header, length) = try? DER.header(rawDER, at: 0), header + length <= rawDER.count else { return ([:], nil) }
        let der = Data(rawDER.prefix(header + length))
        let cert = SigningService.CertificateSummary(der: der)
        var details = ["Serial number": cert.serialDecimal, "SHA-256 fingerprint": der.sha256().hexString]
        let labels = ["CN": "Name", "SN": "Surname", "GN": "Given names", "serialNumber": "Personal identifier",
                      "C": "Country", "L": "City", "ST": "Region", "O": "Organization", "OU": "Department",
                      "organizationIdentifier": "Organization identifier", "2.5.4.20": "Telephone", "T": "Title"]
        for (group, subject) in [("Subject", true), ("Issuer", false)] {
            if let name = try? XAdESSigner.nameDER(der, subject: subject) {
                for attribute in X509Name.attributes(name) {
                    let key = group + " · " + (labels[attribute.type] ?? attribute.type)
                    details[key] = details[key].map { $0 + "; " + attribute.value } ?? attribute.value
                }
            }
        }
        let validity = try? X509Validity(der)
        if let date = validity?.notBefore { details["Valid from"] = date.formatted(date: .abbreviated, time: .standard) }
        if let date = cert.notAfter { details["Valid until"] = date.formatted(date: .abbreviated, time: .standard) }
        func children(_ data: Data) -> [(UInt8, Data)] {
            guard let (header, length) = try? DER.header(data, at: 0), header + length <= data.count else { return [] }
            var result: [(UInt8, Data)] = [], position = header
            while position < header + length {
                guard let (h, n) = try? DER.header(data, at: position), position + h + n <= data.count else { break }
                result.append((data[position], Data(data[(position + h)..<(position + h + n)])))
                position += h + n
            }
            return result
        }
        // Inspect SubjectPublicKeyInfo without relying on a platform trust service.
        let outerHeader = (try? DER.header(der, at: 0))?.0 ?? 0
        if outerHeader < der.count, let (h, n) = try? DER.header(der, at: outerHeader), outerHeader + h + n <= der.count {
            let tbs = Data(der[outerHeader..<(outerHeader + h + n)])
            let fields = children(tbs)
            let keyIndex = fields.first?.0 == 0xA0 ? 6 : 5
            if fields.indices.contains(keyIndex) {
                let spki = children(Data([0x30]) + lengthBytes(fields[keyIndex].1.count) + fields[keyIndex].1)
                if spki.count > 1, spki[1].1.count > 1 {
                    let rsa = children(Data(spki[1].1.dropFirst()))
                    if let modulus = rsa.first, modulus.0 == 0x02 {
                        let bytes = modulus.1.drop(while: { $0 == 0 })
                        details["Public key"] = "RSA \(bytes.count * 8) bits"
                    }
                }
            }
        }
        func sequence(_ content: Data) -> Data { Data([0x30]) + lengthBytes(content.count) + content }
        func dotted(_ bytes: Data) -> String {
            guard let first = bytes.first else { return "" }
            var parts = [Int(first) / 40, Int(first) % 40], value = 0
            for byte in bytes.dropFirst() {
                value = (value << 7) | Int(byte & 0x7f)
                if byte & 0x80 == 0 { parts.append(value); value = 0 }
            }
            return parts.map(String.init).joined(separator: ".")
        }
        func strings(_ data: Data, depth: Int = 0) -> [String] {
            guard depth < 20, let tag = data.first, let (h, n) = try? DER.header(data, at: 0), h + n <= data.count else { return [] }
            let content = Data(data[h..<(h + n)])
            if tag == 0x86 || tag == 0x81 || tag == 0x82 || tag == 0x16 { return [String(decoding: content, as: UTF8.self)] }
            if tag & 0x20 != 0 { return children(data).flatMap { strings(Data([$0.0]) + lengthBytes($0.1.count) + $0.1, depth: depth + 1) } }
            return []
        }
        let certificate = children(der)
        if let tbs = certificate.first {
            let fields = children(sequence(tbs.1))
            if let extensions = fields.first(where: { $0.0 == 0xA3 }) {
                for entry in children(extensions.1) {
                    let fields = children(sequence(entry.1))
                    guard let oid = fields.first, let value = fields.last, value.0 == 0x04 else { continue }
                    let id = dotted(oid.1)
                    let names = ["2.5.29.31": "Revocation lists", "1.3.6.1.5.5.7.1.1": "Authority information",
                                 "2.5.29.17": "Alternative names", "2.5.29.32": "Certificate policies"]
                    if id == "1.3.6.1.5.5.7.1.1" {
                        for access in children(value.1) {
                            let fields = children(sequence(access.1))
                            guard fields.count > 1, fields[1].0 == 0x86 else { continue }
                            let method = dotted(fields[0].1)
                            let name = method == "1.3.6.1.5.5.7.48.1" ? "OCSP responder" : method == "1.3.6.1.5.5.7.48.2" ? "Issuer certificate URL" : "Authority " + method
                            details[name] = String(decoding: fields[1].1, as: UTF8.self)
                        }
                        continue
                    }
                    if id == "2.5.29.32" {
                        for policy in children(value.1) {
                            let fields = children(sequence(policy.1))
                            guard let oid = fields.first else { continue }
                            let policyID = dotted(oid.1)
                            let qualifiers = strings(sequence(policy.1))
                            details["Certificate policy " + policyID] = qualifiers.isEmpty ? policyID : qualifiers.joined(separator: "\n")
                        }
                        continue
                    }
                    if id == "1.3.6.1.5.5.7.1.3" {
                        details["Qualified certificate statements"] = children(value.1).compactMap { statement in
                            guard let oid = children(sequence(statement.1)).first else { return nil }
                            let statementID = dotted(oid.1)
                            return statementID == "0.4.0.1862.1.1" ? "QC compliance declaration (" + statementID + ")" : statementID
                        }.joined(separator: "\n")
                        continue
                    }
                    let decoded = strings(value.1)
                    if !decoded.isEmpty { details[names[id] ?? "Extension " + id] = decoded.joined(separator: "\n") }
                    else if id == "2.5.29.14", let (h, n) = try? DER.header(value.1, at: 0), h + n <= value.1.count {
                        details["Subject key identifier"] = Data(value.1[h..<(h+n)]).hexString
                    } else if id == "2.5.29.35", let key = children(value.1).first(where: { $0.0 == 0x80 }) {
                        details["Authority key identifier"] = key.1.hexString
                    } else if id == "2.5.29.15", let (h, n) = try? DER.header(value.1, at: 0), n > 1, h + n <= value.1.count {
                        let bits = Array(value.1[(h+1)..<(h+n)])
                        let names = ["Digital signature", "Content commitment", "Key encipherment", "Data encipherment", "Key agreement", "Certificate signing", "CRL signing", "Encipher only", "Decipher only"]
                        details["Key usage"] = names.enumerated().compactMap { index, name in
                            index / 8 < bits.count && bits[index / 8] & (0x80 >> (index % 8)) != 0 ? name : nil
                        }.joined(separator: ", ")
                    } else { details["Extension " + id] = value.1.hexString }
                }
            }
            if certificate.count > 1 {
                let algorithm = children(sequence(certificate[1].1)).first.map { dotted($0.1) } ?? ""
                details["Certificate signature algorithm"] = algorithm == "1.2.840.113549.1.1.11" ? "SHA-256 with RSA" : algorithm
            }
        }
        return (details, validity)
    }

    // MARK: - PAdES

    /// One report for every `/ByteRange` in the file. The content counts as intact only when the range
    /// starts at the beginning of the file, lies inside it, leaves out exactly one hexadecimal string that is
    /// the value of a `/Contents` key (the signature is read from that string) and, for the signature that
    /// reaches furthest, ends at the end of the file: hashing the two ranges alone would call a file valid
    /// that was extended after signing, or a signed file placed inside another one. An earlier signature of
    /// a counter-signed file ends before the end; it stays intact for the document as it was, and its report
    /// says so. What this does not look at, and how the Kotlin and C# validators differ:
    /// docs/05-offline-validation.md.
    public static func validatePDF(_ pdf: Data) -> [Report] {
        let pdf = Data(pdf)   // offsets below start at 0, whatever slice the caller passed
        // Latin-1: one character per byte, so a place in the text is a place in the file.
        guard let text = String(data: pdf, encoding: .isoLatin1),
              let re = try? NSRegularExpression(pattern: #"/ByteRange\s*\[\s*([0-9]+)\s+([0-9]+)\s+([0-9]+)\s+([0-9]+)\s*\]"#) else { return [] }
        let length = pdf.count
        var found: [(report: Report, end: Int?)] = []
        for (idx, m) in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).enumerated() {
            guard let r0 = Range(m.range, in: text) else { continue }
            let name = fieldNameForSigObject(text: text, byteRangePos: r0.lowerBound) ?? "Signature\(idx + 1)"
            // Never left out: a signature that cannot be read is a signature that does not verify.
            func unreadable(_ why: String) {
                var report = Report(kind: "PAdES", name: name, signer: "?", contentIntact: false, signatureValid: false,
                                    chainTrusted: false, signingTime: "-", timestampTime: nil, level: "PAdES-B-B")
                report.details = [why]
                found.append((report, nil))
            }
            let nums = (1...4).compactMap { g -> Int? in Range(m.range(at: g), in: text).flatMap { Int(text[$0]) } }
            guard nums.count == 4 else { unreadable("the ByteRange cannot be read"); continue }
            let (a, b, c, d) = (nums[0], nums[1], nums[2], nums[3])
            guard a == 0 else { unreadable("the ByteRange does not start at the beginning of the file"); continue }
            // The numbers come from the file: compared with its length before anything is added or cut.
            guard b > 0, b < c, c <= length, d <= length - c else { unreadable("the ByteRange does not fit the file"); continue }
            guard followsContentsKey(pdf, at: b), let cms = signatureBytes(inGap: pdf.subdata(in: b..<c)) else {
                unreadable("the ByteRange does not enclose a /Contents string")
                continue
            }
            // After the signature the string holds only the zeros a signer leaves in the space it reserved.
            let signature = stripDERPadding(cms)
            guard !signature.isEmpty, cms.dropFirst(signature.count).allSatisfy({ $0 == 0 }) else {
                unreadable("the /Contents string holds more than the signature")
                continue
            }
            var content = pdf.subdata(in: 0..<b)
            content.append(pdf.subdata(in: c..<(c + d)))
            found.append((validateCMS(signature, content: content, name: name, kind: "PAdES"), c + d))
        }
        // The signature that reaches furthest answers for the whole file. Bytes after it are signed by nobody.
        let furthest = found.compactMap(\.end).max()
        for index in found.indices {
            guard let end = found[index].end, end < length else { continue }
            if end == furthest {
                found[index].report.contentIntact = false
                found[index].report.details.append("\(length - end) bytes after the signed range are not covered")
            } else {
                found[index].report.details.append("covers the document as it was before a later signature: the first \(end) of \(length) bytes")
            }
        }
        return found.map(\.report)
    }

    /// The string that starts at `offset` is the value of a `/Contents` key: the key stands right before it, with
    /// at most PDF white space between (iText writes `/Contents <…>`, this repo's signers `/Contents<…>`). This
    /// looks at the key only; it does not check that the key is in the dictionary that holds the `/ByteRange`.
    static func followsContentsKey(_ pdf: Data, at offset: Int) -> Bool {
        let pdf = Data(pdf)
        let key = Array("/Contents".utf8)
        var end = min(max(offset, 0), pdf.count)
        while end > 0, [0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20].contains(pdf[end - 1]) { end -= 1 }
        guard end >= key.count else { return false }
        return pdf[(end - key.count)..<end].elementsEqual(key)
    }

    /// The signature of a gap that is exactly `<`, hexadecimal digits and `>`. White space between the digits
    /// is PDF syntax; anything else in the gap would be bytes of the file that no signature covers.
    static func signatureBytes(inGap gap: Data) -> Data? {
        guard gap.count >= 4, gap.first == 0x3C, gap.last == 0x3E else { return nil }
        var hex: [UInt8] = []
        hex.reserveCapacity(gap.count)
        for byte in gap.dropFirst().dropLast() {
            switch byte {
            case 0x30...0x39, 0x41...0x46, 0x61...0x66: hex.append(byte)
            case 0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20: continue
            default: return nil
            }
        }
        guard !hex.isEmpty, hex.count % 2 == 0 else { return nil }
        return Data(hexString: String(decoding: hex, as: UTF8.self))
    }

    // MARK: - XAdES

    public static func validateXAdES(_ xml: Data, referencedFiles: [String: Data]) -> [Report] {
        guard let doc = String(data: xml, encoding: .utf8) else { return [] }
        var reports: [Report] = []
        // for each root-level ds:Signature
        let signer = XMLSig(doc: doc, files: referencedFiles)
        for sig in signer.signatures() {
            reports.append(sig)
        }
        return reports
    }

    // MARK: - CMS validation (shared by PAdES)

    static func validateCMS(_ cmsFull: Data, content: Data, name: String, kind: String) -> Report {
        var r = Report(kind: kind, name: name, signer: "?", contentIntact: false,
                       signatureValid: false, chainTrusted: false,
                       signingTime: "-", timestampTime: nil, level: kind + "-B-B")
        // DER total length -> strip zero padding
        guard cmsFull.count > 4 else { return r }
        let cms = stripDERPadding(cmsFull)
        guard let parts = parseSignedData(cms) else { return r }

        // signer identity
        if let c = parts.cert {
            let subj = subjectCN(c)
            r.signer = subj ?? "?"
            (r.certificateDetails, r.certificateValidity) = certificateInfo(c)
        }
        r.cmsSigningTime = parts.signingTime
        r.cmsTimestampTime = parts.tstGenTime
        r.signingTime = readableDate(parts.signingTime ?? "-")
        r.contentIntact = (parts.messageDigest == content.sha256())
        if parts.hasTimestamp {
            r.level = kind + "-B-T"
            r.timestampTime = parts.tstGenTime.map(readableDate)
        }

        // RSA verify: signature over sha256(SET(attrs)) with signer cert key
        if let certDER = parts.cert {
            let attrsHash = "31".hexByte + lengthBytes(parts.attrsContent.count) + parts.attrsContent
            r.signatureValid = RSAVerifier.verify(certDER: certDER, digest: attrsHash.sha256(), signature: parts.signature)
        }

        // chain: manual offline check (no SecTrust — it can hang fetching intermediates):
        // leaf signed by MDQSign CA (issuer match + RSA verify), CA is child of embedded root.
        if let certDER = parts.cert {
            r.chainTrusted = Self.verifiesOfflineChain(leafDER: certDER)
        }
        return r
    }

    /// Resolve a display name for the signature near the given position (object-local scan).
    private static func fieldNameForSigObject(text: String, byteRangePos: String.Index) -> String? {
        let lo = text.index(byteRangePos, offsetBy: -6000, limitedBy: text.startIndex) ?? text.startIndex
        let hi = text.index(byteRangePos, offsetBy: 6000, limitedBy: text.endIndex) ?? text.endIndex
        let window = text[lo..<hi]
        if let r = window.range(of: "/T(", options: .backwards),
           let e = window[r.upperBound...].firstIndex(of: ")") {
            let candidate = String(window[r.upperBound..<e])
            if candidate.contains("Signature") { return candidate }
        }
        if let r = window.range(of: "/T("),
           let e = window[r.upperBound...].firstIndex(of: ")") {
            let candidate = String(window[r.upperBound..<e])
            if candidate.contains("Signature") { return candidate }
        }
        return nil
    }

    /// Offline chain verification (no SecTrust — it hangs fetching missing intermediates):
    /// issuer DN match + TBS RSA-verify against embedded MDQSign CA and mdtrustca root.
    static func verifiesOfflineChain(leafDER: Data) -> Bool {
        guard let (leafTBS, leafIss, leafSig) = certBits(leafDER),
              let (caTBS, caIss, caSig) = certBits(ChainCerts.mdQSign) else { return false }
        let caSubj = subjectDNData(ChainCerts.mdQSign)
        let rootSubj = subjectDNData(ChainCerts.mdTrustCA)
        guard leafIss == caSubj, caIss == rootSubj else { return false }
        let ok1 = RSAVerifier.verify(certDER: ChainCerts.mdQSign, digest: leafTBS.sha256(), signature: leafSig)
        let ok2 = RSAVerifier.verify(certDER: ChainCerts.mdTrustCA, digest: caTBS.sha256(), signature: caSig)
        return ok1 && ok2
    }

    private static func tlvPair(_ d: Data, _ off: Int) -> (Int, Int) {
        let l1 = Int(d[off + 1])
        if l1 < 0x80 { return (2, 2 + l1) }
        if l1 == 0x81 { return (3, 3 + Int(d[off + 2])) }
        if l1 == 0x82 { return (4, 4 + Int(d[off + 2]) * 256 + Int(d[off + 3])) }
        return (5, 5 + Int(d[off + 2]) * 65536 + Int(d[off + 3]) * 256 + Int(d[off + 4]))
    }

    private static func tbsNames(_ tbs: Data) -> (Data, Data)? {
        var pos = tlvPair(tbs, 0).0
        guard pos < tbs.count else { return nil }
        if tbs[pos] == 0xA0 { pos += tlvPair(tbs, pos).1 }
        pos += tlvPair(tbs, pos).1
        pos += tlvPair(tbs, pos).1
        let (hi, li) = tlvPair(tbs, pos)
        guard pos + li <= tbs.count else { return nil }
        let issuer = tbs.subdata(in: pos..<(pos + li))
        pos += li
        pos += tlvPair(tbs, pos).1
        let (hs, ls) = tlvPair(tbs, pos)
        guard pos + ls <= tbs.count else { return nil }
        return (issuer, tbs.subdata(in: pos..<(pos + ls)))
    }

    private static func certBits(_ der: Data) -> (tbs: Data, issuerRaw: Data, sig: Data)? {
        guard der.count > 8 else { return nil }
        var pos = tlvPair(der, 0).0
        guard pos < der.count else { return nil }
        let (_, lt) = tlvPair(der, pos)
        guard pos + lt <= der.count else { return nil }
        let tbs = der.subdata(in: pos..<(pos + lt))
        pos += lt
        pos += tlvPair(der, pos).1
        guard pos + 2 < der.count else { return nil }
        let (hb, lb) = tlvPair(der, pos)
        guard pos + lb <= der.count, lb - hb > 1 else { return nil }
        let sig = der.subdata(in: (pos + hb + 1)..<(pos + lb))
        guard let names = tbsNames(tbs) else { return nil }
        return (tbs, names.0, sig)
    }

    private static func subjectDNData(_ der: Data) -> Data {
        guard let (tbs, _, _) = certBits(der), let names = tbsNames(tbs) else { return Data() }
        return names.1
    }

    struct CMSParts {
        var messageDigest: Data
        var signingTime: String?
        var attrsContent: Data      // inside the [0] signedAttrs (for re-hashing as SET)
        var signature: Data
        var cert: Data?
        var hasTimestamp: Bool
        var tstGenTime: String?
    }

    static func parseSignedData(_ d: Data) -> CMSParts? {
        func tlv(_ off: Int) -> (Int, Int, Int) { // (tag, headerLen, contentLen)
            let l1 = Int(d[off + 1])
            if l1 < 0x80 { return (Int(d[off]), 2, l1) }
            if l1 == 0x81 { return (Int(d[off]), 3, Int(d[off + 2])) }
            if l1 == 0x82 { return (Int(d[off]), 4, Int(d[off + 2]) * 256 + Int(d[off + 3])) }
            return (Int(d[off]), 5, Int(d[off + 2]) * 65536 + Int(d[off + 3]) * 256 + Int(d[off + 4]))
        }
        guard d.count > 8 else { return nil }
        var pos = tlv(0).1                       // into ContentInfo SEQ
        var (_, h, l) = tlv(pos); pos += h + l   // skip OID
        _ = l; (_, h, _) = tlv(pos); pos += h    // into [0]
        (_, h, l) = tlv(pos); pos += h           // into SignedData SEQ
        var certDER: Data? = nil
        var signerInfoRange: Range<Int>? = nil
        let end = pos + l
        pos += tlv(pos).1 + tlv(pos).2           // version
        pos += tlv(pos).1 + tlv(pos).2           // digestAlgs
        pos += tlv(pos).1 + tlv(pos).2           // encapContent
        while pos < end {
            let (tag, hh, ll) = tlv(pos)
            if tag == 0xA0 && certDER == nil {   // certificates
                certDER = d.subdata(in: (pos + hh)..<(pos + hh + Swift.min(ll, d.count - pos - hh)))
            } else if tag == 0x31 {              // signerInfos
                signerInfoRange = (pos + hh)..<(pos + hh + ll)
            }
            pos += hh + ll
        }
        guard let siRange = signerInfoRange else { return nil }
        // SignerInfo SEQ -> children; find [0] signedAttrs, OCTET STRING sig, signingTime, unsignedAttrs
        pos = siRange.lowerBound
        var attrsContent = Data(), signature = Data(), md = Data()
        var signingTime: String? = nil, hasTS = false, tstTime: String? = nil
        let siEnd = siRange.upperBound
        pos += tlv(pos).1                        // into SignerInfo content
        pos += tlv(pos).1 + tlv(pos).2           // version
        pos += tlv(pos).1 + tlv(pos).2           // sid
        pos += tlv(pos).1 + tlv(pos).2           // digestAlg
        if pos < siEnd {
            let (tag, hh, ll) = tlv(pos)
            if tag == 0xA0 {
                attrsContent = d.subdata(in: (pos + hh)..<(pos + hh + ll))
                let attrs = attrsContent
                // messageDigest OID inside attrs
                if let r = attrs.range(of: Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04])) {
                    var p = r.upperBound
                    if attrs[p] == 0x31 { p += skipH(attrs, at: p) }
                    if attrs[p] == 0x04 {
                        let hl = skipH(attrs, at: p)
                        let ml = tlvLen(attrs, at: p) - hl
                        md = attrs.subdata(in: (p + hl)..<(p + hl + ml))
                    }
                }
                if let r = attrs.range(of: Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x05])) {
                    var p = r.upperBound
                    if attrs[p] == 0x31 { p += skipH(attrs, at: p) }
                    if attrs[p] == 0x17 || attrs[p] == 0x18 {
                        let hl = skipH(attrs, at: p)
                        let tl = tlvLen(attrs, at: p) - hl
                        let s = String(decoding: attrs.subdata(in: (p + hl)..<(p + hl + tl)), as: UTF8.self)
                        signingTime = s
                    }
                }
                pos += hh + ll
            }
        }
        pos += tlv(pos).1 + tlv(pos).2           // signatureAlg
        if pos < siEnd {
            let (tag, hh, ll) = tlv(pos)
            if tag == 0x04 {
                signature = d.subdata(in: (pos + hh)..<(pos + hh + ll))
                pos += hh + ll
            }
        }
        // unsignedAttrs [1]
        if pos < siEnd, let unsigned = try? DER.element(d, at: pos),
           unsigned.tag == 0xA1, unsigned.range.upperBound <= siEnd {
            (hasTS, tstTime) = timestampMetadata(d.subdata(in: unsigned.content))
        }
        return CMSParts(messageDigest: md, signingTime: signingTime, attrsContent: attrsContent,
                        signature: signature, cert: certDER, hasTimestamp: hasTS, tstGenTime: tstTime)
    }

    /// Read the reported RFC 3161 time without asserting trust in the token.
    /// A message imprint can itself contain the byte for GeneralizedTime.
    static func timestampMetadata(_ attributes: Data) -> (present: Bool, time: String?) {
        var offset = 0
        while offset < attributes.count {
            guard let attribute = try? DER.element(attributes, at: offset), attribute.tag == 0x30,
                  let type = try? DER.element(attributes, at: attribute.content.lowerBound),
                  type.tag == 0x06, type.range.upperBound <= attribute.content.upperBound else { break }
            if attributes[type.content].elementsEqual(PAdESSigner.oidTimeStampToken) {
                return (true, timestampTime(attributes, in: type.range.upperBound..<attribute.content.upperBound))
            }
            offset = attribute.range.upperBound
        }
        return (false, nil)
    }

    private static func timestampTime(_ bytes: Data, in values: Range<Int>) -> String? {
        // Walk only expected children, retaining the enclosing bounds at each level.
        var remaining = values
        func take(_ tag: UInt8, enter: Bool = false) -> Range<Int>? {
            guard !remaining.isEmpty, let part = try? DER.element(bytes, at: remaining.lowerBound),
                  part.tag == tag, part.range.upperBound <= remaining.upperBound else { return nil }
            remaining = enter ? part.content : part.range.upperBound..<remaining.upperBound
            return part.content
        }
        let infoOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x01, 0x04]
        // Attribute values, ContentInfo, SignedData and its encapsulated TSTInfo.
        guard take(0x31, enter: true) != nil, take(0x30, enter: true) != nil,
              let type = take(0x06), bytes[type].elementsEqual(PAdESSigner.oidIdSignedData),
              take(0xA0, enter: true) != nil, take(0x30, enter: true) != nil,
              take(0x02) != nil, take(0x31) != nil, take(0x30, enter: true) != nil,
              let oid = take(0x06), bytes[oid].elementsEqual(infoOID),
              take(0xA0, enter: true) != nil, take(0x04, enter: true) != nil,
              take(0x30, enter: true) != nil else { return nil }
        // TSTInfo version, policy, messageImprint, serialNumber, genTime.
        guard take(0x02) != nil, take(0x06) != nil, take(0x30) != nil, take(0x02) != nil,
              let time = take(0x18), (15...30).contains(time.count) else { return nil }
        return String(data: bytes.subdata(in: time), encoding: .ascii)
    }

    private static func skipH(_ d: Data, at off: Int) -> Int {
        let l1 = Int(d[off + 1])
        if l1 < 0x80 { return 2 }
        if l1 == 0x81 { return 3 }
        if l1 == 0x82 { return 4 }
        return 5
    }
    private static func tlvLen(_ d: Data, at off: Int) -> Int {
        let l1 = Int(d[off + 1])
        if l1 < 0x80 { return 2 + l1 }
        if l1 == 0x81 { return 3 + Int(d[off + 2]) }
        if l1 == 0x82 { return 4 + Int(d[off + 2]) * 256 + Int(d[off + 3]) }
        return 2
    }
    private static func lengthBytes(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        if n < 0x100 { return Data([0x81, UInt8(n)]) }
        if n < 0x10000 { return Data([0x82, UInt8(n >> 8), UInt8(n & 0xFF)]) }
        return Data([0x83, UInt8(n >> 16), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
    }
    static func stripDERPadding(_ d: Data) -> Data {
        let data = Data(d)
        guard let element = try? DER.element(data, at: 0) else { return Data() }
        return data.subdata(in: element.range)
    }
    /// Subject CN decoded for display ("Ștefan Mîndru", not "M\C3\AEndru"); full subject if there is no CN.
    public static func subjectCN(_ der: Data) -> String? {
        guard let name = try? XAdESSigner.nameDER(Data(der), subject: true) else { return nil }
        return X509Name.commonName(name) ?? X509Name.displayString(name)
    }
}

extension String {
    var hexByte: Data { Data(hex: self) }
}
extension Data {
    init?(hexString: String) {
        guard hexString.count % 2 == 0 else { return nil }
        self.init(hex: hexString)
        if self.count != hexString.count / 2 { return nil }
    }
}
