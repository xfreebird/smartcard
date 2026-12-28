import Foundation

/// A readable file is not necessarily a readable PDF. Queue previews must distinguish a failed
/// inspection from a complete inspection that found no recognized signature fields.
public enum PDFSignatureInspection {
    public static func signerLabel(_ report: Validator.Report) -> String? {
        guard report.signer != "?", !report.signer.isEmpty else { return nil }
        let company = report.certificateDetails["Subject · Organization"]?
            .replacingOccurrences(of: #"\s+[0-9]{13}$"#, with: "", options: .regularExpression)
        return [report.signer, company].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    public static func inspect(_ pdf: Data) throws -> [Validator.Report] {
        // Preserve the invalid-signature evidence when unsigned bytes follow a signed revision.
        // Only an empty result needs proof that the complete document was readable.
        let reports = Validator.validatePDF(pdf)
        guard reports.isEmpty else { return reports }
        let document = try PDFStructure(Data(pdf), allowRebuild: false)
        guard document.hasCompleteTrailer, !document.isEncrypted else { throw PDFStructure.damaged() }
        _ = try document.signatureFields()
        return reports
    }
}
