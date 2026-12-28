package md.moldsign.core

/** A failed inspection must never be presented as an unsigned file. No card or network access. */
object PdfSignatureInspection {
    fun inspect(pdf: ByteArray): List<ValidationReport> {
        val document = PdfStructure(pdf)
        if (document.rebuilt || document.isEncrypted || document.lastXRefOffset == null) {
            throw CardError.Format(PdfSigningFailure.DAMAGED)
        }
        val reports = OfflineValidator().verifyPdf(pdf)
        if (reports.isEmpty() && !String(pdf, Charsets.ISO_8859_1).trimEnd().endsWith("%%EOF")) {
            throw CardError.Format(PdfSigningFailure.DAMAGED)
        }
        return reports
    }

    fun signerLabel(report: ValidationReport): String? {
        val signer = report.signerName?.takeIf { it.isNotBlank() && it != "?" } ?: return null
        val company = report.certificateDetails["Subject · Organization"]?.replace(Regex("\\s+[0-9]{13}$"), "")
        return listOfNotNull(signer, company?.takeIf { it.isNotEmpty() }).joinToString(" · ")
    }
}
