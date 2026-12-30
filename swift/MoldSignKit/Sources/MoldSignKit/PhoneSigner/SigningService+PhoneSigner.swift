import Foundation

// Both ends of a phone-signer request (spec/phone-signer.md §5). The phone turns one accepted DigestInfo
// into a card signature; the computer builds the document around a signature it receives from elsewhere.

extension SigningService {
    /// Phone side: one card signature for a paired computer. The card's exact certificate is compared
    /// before VERIFY, the PIN is sent once, and the result is checked against that certificate before it
    /// is returned. `mpassLogin` is `PhoneSignerSignRequest.isMPassLogin`: only then a SafeNet user key signs SHA-1.
    /// Same card order as the browser-bridge signature (docs/09 §3.1b).
    public func signDigestInfo(_ digestInfo: Data, pin: String, reader: String? = nil, expectedCertificateDER: Data,
                               expectedEPass2003: Bool = false, expectedIDPrime: Bool = false,
                               expectedSignaturePIN: Bool = false, mpassLogin: Bool = false,
                               progress: ((Step) -> Void)? = nil) throws -> Data {
        guard let algorithm = PhoneSignerDigestPolicy.algorithm(of: digestInfo),
              !expectedIDPrime || algorithm == .sha256 || mpassLogin && !expectedSignaturePIN && safeNetMPassEnabled else {
            throw PhoneSignerFailure(.invalidRequest)
        }
        let nativeMPass = mpassLogin && expectedIDPrime && algorithm == .sha1
        let route = try Route(ePass2003: expectedEPass2003, idPrime: expectedIDPrime)
        return try withCredential(reader: reader, route: route, progress: progress) { credential in
            let signature = try credential.withSignature(expectedDER: expectedCertificateDER,
                                                          expectedSignaturePIN: expectedSignaturePIN,
                                                          askingPIN: { _ in pin }, progress: progress, idPrimeMPassSHA1: nativeMPass) { _, sign in
                try sign(digestInfo)
            }
            guard PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: digestInfo,
                                                 certificateDER: expectedCertificateDER) else {
                throw CardError.signFailed("The card returned a signature that does not verify")
            }
            progress?(.done)
            return signature
        }
    }

    /// Computer side: PAdES-T for `certificateDER`, with the card signature supplied by `remoteSignature`
    /// (a paired phone). No local card is involved, so this does not take the card lock.
    public func signPDF(_ pdf: Data, certificateDER: Data, appearance: PDFStampPlacement? = nil,
                        reason: PDFSignatureReason = .standard, progress: ((Step) -> Void)? = nil,
                        remoteSignature: (Data) throws -> Data) throws -> Data {
        let signed = try PAdESSigner().signPDF(pdf, certDER: certificateDER, appearance: appearance, reason: reason) { digestInfo in
            progress?(.signing)
            let signature = try remoteSignature(digestInfo)
            progress?(.timestamping)
            return signature
        }
        progress?(.done)
        return signed
    }

    /// Computer side: XAdES for `certificateDER`, with the card signature supplied by `remoteSignature`.
    public func signXAdES(files: [URL], format: XAdESSigner.Format, type: XAdESSigner.SigType = .detached,
                          digest: XAdESSigner.DigestAlgorithm = .sha256, certificateDER: Data,
                          progress: ((Step) -> Void)? = nil, remoteSignature: (Data) throws -> Data) throws -> Data {
        let xml = try XAdESSigner().sign(
            files: files, format: format, type: type, digest: digest, certDER: certificateDER,
            chainDER: [ChainCerts.mdQSign],
            signBlock: { bytes in
                progress?(.signing)
                return try remoteSignature(digest.digestInfo(of: bytes))
            },
            tsaBlock: { data in
                progress?(.timestamping)
                return try PAdESSigner.fetchTimestampToken(data: data)
            },
            ocspDerBlock: { issuer, certificate in try XAdESSigner.fetchOCSPResponse(issuerDER: issuer, certDER: certificate) })
        progress?(.done)
        return xml
    }
}
