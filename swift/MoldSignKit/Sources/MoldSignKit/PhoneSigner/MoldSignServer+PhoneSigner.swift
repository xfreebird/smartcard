import Foundation

extension MoldSignServer.RemoteCard {
    /// The card at a connected phone, offered to web pages (PS-08, spec/phone-signer.md §5). The phone is
    /// told which site asks and shows it on its approval; one approval and one PIN entry there serve the
    /// documents of one portal batch. Native file requests also need fresh approval on the computer.
    /// The phone never shares the PIN with the computer.
    ///
    /// `stage` mirrors where the phone is with the request; nil when it has answered.
    public init(phone session: PhoneSignerComputerSession, certificate: SigningService.CertificateSummary,
                stage: @escaping @Sendable (PhoneSignerStage?) -> Void = { _ in }) {
        let der = certificate.der
        self.init(certificate: certificate) { digestInfo, request, batch in
            defer { stage(nil) }
            let ask = Self.approval(for: request, batch: batch, certificate: der, digestInfo: digestInfo)
            return try session.signAndWait(ask, certificateDER: der) { stage($0) }
        }
    }

    /// A native client has no web Origin. Never use nil, which the phone reserves for
    /// documents chosen by the owner. The full paths are also presented on the host.
    static func approval(for request: BridgeRequest, batch: String, certificate: Data,
                         digestInfo: Data) -> PhoneSignerSignRequest {
        let names = request.documentNames.isEmpty ? [request.documentName ?? request.format ?? "XAdES"] : request.documentNames
        let client = request.outputPath.map { "Local app → \($0)" } ?? "Local app"
        return PhoneSignerSignRequest(batch: batch, index: 0, documents: names,
                                      origin: request.origin ?? client, certificateSHA256: certificate.sha256().hexString,
                                      digestInfo: digestInfo)
    }
}
