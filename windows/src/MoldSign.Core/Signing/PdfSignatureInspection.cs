using System.Text;

namespace MoldSign.Core;

/// <summary>Queue inspection distinguishes unreadable PDFs from a completed search with no recognized signatures.</summary>
public static class PdfSignatureInspection
{
    public static IReadOnlyList<VerificationReport> Inspect(byte[] pdf)
    {
        DocumentRegex.CheckLength(pdf.Length);
        var document = new PdfStructure(pdf);
        if (document.Rebuilt || document.IsEncrypted || document.LastXRefOffset is null) throw PdfStructure.Damaged();
        var reports = Validator.ValidatePdf(pdf);
        if (reports.Count == 0 && !Encoding.Latin1.GetString(pdf).TrimEnd().EndsWith("%%EOF", StringComparison.Ordinal)) throw PdfStructure.Damaged();
        return reports;
    }

    public static IReadOnlyList<VerificationReport> InspectFile(string path)
    {
        using var source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (source.Length > DocumentRegex.MaximumDocumentBytes) throw PdfStructure.Damaged();
        var bytes = new byte[checked((int)source.Length)];
        for (var offset = 0; offset < bytes.Length;)
        {
            var read = source.Read(bytes, offset, bytes.Length - offset);
            if (read == 0) throw new EndOfStreamException();
            offset += read;
        }
        if (source.ReadByte() != -1) throw new IOException("Document changed while reading.");
        return Inspect(bytes);
    }

    public static string? SignerLabel(VerificationReport report)
    {
        if (string.IsNullOrWhiteSpace(report.Signer) || report.Signer == "?") return null;
        report.CertificateDetails.TryGetValue("Subject · Organization", out var company);
        return string.Join(" · ", new[] { report.Signer, CertificateOrganization.Display(company) }.Where(x => !string.IsNullOrEmpty(x)));
    }

    public static string[] Describe(IReadOnlyList<VerificationReport> reports, string noSignature,
        Func<string, string> signedBy, Func<Verdict, string> verdict)
    {
        if (reports.Count == 0) return [noSignature];
        return reports.Select(report =>
        {
            var status = report.Verdict;
#if LEGACY
            if (report.VerificationIncomplete) status = Verdict.Indeterminate;
#endif
            return SignerLabel(report) is { } signer ? signedBy(signer) + " · " + verdict(status) : verdict(status);
        }).ToArray();
    }

    public static string Version(string path)
    {
        try { var info = new FileInfo(path); return $"{info.Length}|{info.LastWriteTimeUtc.Ticks}|{info.CreationTimeUtc.Ticks}"; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return "unavailable"; }
    }
}
