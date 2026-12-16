import Foundation

extension MoldSignServer.RemoteCard {
    /// The card at a connected phone, offered to web pages (PS-08, spec/phone-signer.md §5). The phone is
    /// told which site asks and shows it on its approval; one approval and one PIN entry there serve the
    /// documents of one portal batch. Nothing is asked on the computer and no PIN exists here.
    ///
    /// `stage` mirrors where the phone is with the request; nil when it has answered.
    public init(phone session: PhoneSignerComputerSession, certificate: SigningService.CertificateSummary,
                stage: @escaping @Sendable (PhoneSignerStage?) -> Void = { _ in }) {
        let der = certificate.der
        self.init(certificate: certificate) { digestInfo, request, batch in
            defer { stage(nil) }
            // A page hands over one document per request, and the batch is not known in advance: every
            // request names its own document.
            let ask = PhoneSignerSignRequest(batch: batch, index: 0, documents: [Self.documentName(of: request)],
                                             origin: request.origin, certificateSHA256: der.sha256().hexString,
                                             digestInfo: digestInfo)
            return try session.signAndWait(ask, certificateDER: der) { stage($0) }
        }
    }

    /// Pages often send unnamed content (XML to wrap in XAdES): the format then stands for the name.
    static func documentName(of request: BridgeRequest) -> String {
        if request.documentNames.count > 1 {
            return "\(request.documentNames[0]) (+\(request.documentNames.count - 1))"
        }
        return request.documentNames.first ?? request.documentName ?? request.format ?? "XAdES"
    }
}
