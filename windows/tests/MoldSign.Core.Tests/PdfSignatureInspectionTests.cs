namespace MoldSign.Core.Tests;

public sealed class PdfSignatureInspectionTests
{
    [Fact]
    public void Failed_inspection_is_distinct_from_no_recognized_signature()
    {
        Assert.Throws<CardException>(() => PdfSignatureInspection.Inspect("not a PDF"u8.ToArray()));
        Assert.Throws<CardException>(() => PdfSignatureInspection.Inspect("%PDF-1.7\n%%EOF"u8.ToArray()));
        Assert.Empty(PdfSignatureInspection.Inspect(TestPdf.Pages(1)));
    }

    [Fact]
    public void Signer_identity_never_promotes_an_invalid_whole_file_verdict()
    {
        var report = new VerificationReport { Kind = "PAdES", Name = "Signature1", Signer = "TEST PERSON",
            SignatureValid = true, ChainTrusted = true, ContentIntact = false,
            CertificateDetails = new Dictionary<string, string> { ["Subject · Organization"] = "EXEMPLU 1234567890123" } };
        var text = Assert.Single(PdfSignatureInspection.Describe([report], "none", s => "Signed by " + s, v => v.ToString()));
        Assert.Equal("Signed by TEST PERSON · EXEMPLU · Invalid", text);
        Assert.False(report.ContentIntact);
        Assert.Equal("EXEMPLU 1234567890123", report.CertificateDetails["Subject · Organization"]);
    }
}
