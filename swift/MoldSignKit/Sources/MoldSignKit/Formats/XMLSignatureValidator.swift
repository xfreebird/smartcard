import Foundation

/// Offline validation of the detached and enveloping MoldSign XAdES profiles.
struct XMLSig {
    let doc: String
    let files: [String: Data]

    func signatures() -> [Validator.Report] {
        var report = Validator.Report(kind: "XAdES", name: "?", signer: "?", contentIntact: false,
                                      signatureValid: false, chainTrusted: false,
                                      signingTime: "-", timestampTime: nil, level: "XAdES-BES")
        guard let root = XAdESDocument.parse(doc) else {
            // Preserve an invalid report for recognizable, malformed signature documents.
            return doc.contains("<ds:Signature") ? [report] : []
        }
        guard let id = root.attributes["Id"],
              let info = root.only("ds:SignedInfo"),
              let signature = root.only("ds:SignatureValue")?.base64, !signature.isEmpty,
              let cert = root.only("ds:KeyInfo")?.only("ds:X509Data")?.only("ds:X509Certificate")?.base64,
              !cert.isEmpty else { return [report] }
        report.name = id

        guard let references = References(info) else {
            report.details = ["Unsupported XAdES signature method or references."]
            return [report]
        }
        let algorithm = references.algorithm
        let infoDigest = algorithm.hash(info.canonical())
        if algorithm == .sha384 {
            // XML signatures carry r and s side by side, 48 bytes each for P-384.
            guard infoDigest.count == 48, let encoded = try? CEISignature.der(fromRaw: signature),
                  CEISignature.verify(signatureDER: encoded, digest: infoDigest, certificate: cert) else { return [report] }
        } else {
            guard RSAVerifier.verify(certDER: cert, digest: infoDigest,
                                     signature: signature, algorithm: algorithm) else { return [report] }
        }
        report.signatureValid = true
        if algorithm == .sha1 {
            report.usesLegacySHA1 = true
            report.details.append("Legacy SHA-1 signature. Trust remains unconfirmed even if the certificate chain verifies.")
        }

        // Resolve the signed properties within this signature. Check both the digest and the
        // certificate binding before exposing the signer's metadata or claimed signing time.
        guard var objects = Objects(root),
              let properties = objects.qualifying.only("xades:SignedProperties"),
              let propertiesID = properties.attributes["Id"],
              references.propertiesURI == "#" + propertiesID,
              algorithm.hash(properties.canonical()) == references.propertiesDigest,
              let signed = properties.only("xades:SignedSignatureProperties"),
              let certDigest = signed.only("xades:SigningCertificate")?.only("xades:Cert")?.only("xades:CertDigest"),
              References.digest(certDigest, algorithm: algorithm) == algorithm.hash(cert),
              let time = signed.only("xades:SigningTime")?.value, !time.isEmpty else { return [report] }
        report.signer = Validator.subjectCN(cert) ?? "?"
        report.certificateDetails = Validator.certificateDetails(cert)
        report.chainTrusted = algorithm == .sha384 ? RomanianTrust.isTrusted(cert) : Validator.verifiesOfflineChain(leafDER: cert)
        report.signingTime = Validator.readableDate(time)
        // The unsigned block is not evidence of a verified timestamp or a higher signature level.
        if let unsigned = objects.qualifying.only("xades:UnsignedProperties")?.only("xades:UnsignedSignatureProperties") {
            report.hasUnverifiedTimestamp = unsigned.children.contains { $0.name == "xades:SignatureTimeStamp" }
        }

        var missing: [String] = []
        for (uri, digest) in references.documents {
            if uri.hasPrefix("#FileObject-") {
                guard let object = objects.embedded.removeValue(forKey: uri),
                      algorithm.hash(object.canonical()) == digest else { return [report] }
            } else {
                guard uri.hasPrefix("file:/") else { return [report] }
                let name = String(uri.dropFirst(6))
                guard XAdESSigner.isDetachedName(name) else { return [report] }
                guard let data = files[name] else {
                    missing.append(name)
                    continue
                }
                guard algorithm.hash(data) == digest else { return [report] }
            }
        }
        guard objects.embedded.isEmpty else { return [report] }
        report.missingDetachedReferences = missing
        report.contentIntact = missing.isEmpty
        return [report]
    }

    private struct Objects {
        let qualifying: XAdESElement
        var embedded: [String: XAdESElement]

        init?(_ root: XAdESElement) {
            var properties: XAdESElement?
            var indexed: [String: XAdESElement] = [:]
            for child in root.children where child.name == "ds:Object" {
                if let candidate = child.only("xades:QualifyingProperties") {
                    guard properties == nil, child.children.count == 1, let id = root.attributes["Id"],
                          candidate.attributes["Target"] == "#" + id else { return nil }
                    properties = candidate
                } else {
                    guard let id = child.attributes["Id"], id.hasPrefix("FileObject-"),
                          child.attributes["Encoding"] == "UTF-8", child.children.isEmpty else { return nil }
                    // The parser enforces document-wide Id uniqueness.
                    indexed["#" + id] = child
                }
            }
            guard let properties else { return nil }
            qualifying = properties
            embedded = indexed
        }
    }

    private struct References {
        let algorithm: XAdESSigner.DigestAlgorithm
        let propertiesURI: String
        let propertiesDigest: Data
        let documents: [(String, Data)]

        init?(_ info: XAdESElement) {
            // The provider switches the signature, every reference and the signing certificate
            // digest together. Never retry a failed SHA-256 signature with the legacy algorithm.
            let profiles: [XAdESSigner.DigestAlgorithm] = [.sha256, .sha1, .sha384]
            let children = info.children
            guard (4...(XAdESSigner.maxDocuments + 3)).contains(children.count),
                  children[0].name == "ds:CanonicalizationMethod", children[0].children.isEmpty,
                  let method = children[0].attributes["Algorithm"],
                  method == XAdESSigner.algC14N || method == XAdESSigner.algC14N + "#WithComments",
                  children[1].name == "ds:SignatureMethod", children[1].children.isEmpty,
                  let signatureURI = children[1].attributes["Algorithm"],
                  let algorithm = profiles.first(where: { $0.signatureURI == signatureURI }) else { return nil }
            var properties: (String, Data)?
            var documents: [(String, Data)] = []
            var seen = Set<String>()
            for reference in children.dropFirst(2) {
                guard reference.name == "ds:Reference", let uri = reference.attributes["URI"],
                      seen.insert(uri).inserted,
                      let digest = Self.digest(reference, algorithm: algorithm) else { return nil }
                if reference.attributes["Type"] == "http://uri.etsi.org/01903#SignedProperties" {
                    guard properties == nil, uri.hasPrefix("#SignedProperties-") else { return nil }
                    properties = (uri, digest)
                } else {
                    guard reference.attributes["Type"] == nil else { return nil }
                    documents.append((uri, digest))
                }
            }
            guard let properties, !documents.isEmpty else { return nil }
            self.algorithm = algorithm
            propertiesURI = properties.0
            propertiesDigest = properties.1
            self.documents = documents
        }

        /// This profile uses no additional transforms. Never infer missing or unknown algorithms.
        static func digest(_ node: XAdESElement, algorithm: XAdESSigner.DigestAlgorithm) -> Data? {
            let children = node.children
            guard children.count == 2, children[0].name == "ds:DigestMethod", children[0].children.isEmpty,
                  children[0].attributes["Algorithm"] == algorithm.digestURI,
                  children[1].name == "ds:DigestValue", let value = children[1].base64,
                  value.count == algorithm.digestLength else { return nil }
            return value
        }
    }
}
