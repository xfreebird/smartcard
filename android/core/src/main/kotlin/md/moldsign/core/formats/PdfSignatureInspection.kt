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

    fun signer(report: ValidationReport): String? = report.signerName?.takeIf { it.isNotBlank() && it != "?" }

    /** The company without its IDNO. */
    fun company(report: ValidationReport): String? =
        report.certificateDetails["Subject · Organization"]?.replace(Regex("\\s+[0-9]{13}$"), "")?.takeIf { it.isNotEmpty() }

    fun signerLabel(report: ValidationReport): String? =
        signer(report)?.let { listOfNotNull(it, company(report)).joinToString(" · ") }

    const val SHOWN_AT_FIRST = 3

    /** The signatures shown before "Show all": every one with a problem, then the newest, in document order. */
    fun visible(reports: List<ValidationReport>, all: Boolean): List<Int> {
        if (all || reports.size <= SHOWN_AT_FIRST) return reports.indices.toList()
        val (sound, problems) = reports.indices.partition { Verdict.of(listOf(reports[it])) == Verdict.Valid }
        return (problems + sound.takeLast((SHOWN_AT_FIRST - problems.size).coerceAtLeast(0))).sorted()
    }

    /** The person about to sign has a valid signature here: the same personal number or certificate, never the name. */
    fun includes(certificate: CertificateSummary?, reports: List<ValidationReport>): Boolean {
        val der = certificate?.der?.takeIf { it.isNotEmpty() } ?: return false
        val fingerprint = Sha.sha256(der).toHex()
        val person = runCatching { IdentityDocument.holderID(der) }.getOrNull()?.takeIf(IdentityDocument::validHolderID)
        return reports.any { report ->
            Verdict.of(listOf(report)) == Verdict.Valid && (person != null && report.signerIdnp == person ||
                report.certificateDetails["SHA-256 fingerprint"].equals(fingerprint, ignoreCase = true))
        }
    }
}
