using System.Text;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class PdfVerificationTests
{
    [Fact]
    public void Binary_image_does_not_obscure_metadata_or_counter_signatures()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var signer = new PadesSigner(pki.Trust);
        var pixels = new byte[1024 * 1024];
        for (var i = 0; i < pixels.Length; i++) pixels[i] = unchecked((byte)i);
        // Image bytes cannot end the stream's object, rename a field or add a signature.
        "/T(Fictional) /V 6 0 R (endstream)\nendobj\n7 1 obj <</ByteRange [0 2 500 3]/Contents<00>>> endobj"u8.CopyTo(pixels);
        var input = TestPdf.Build([
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 256 256] >>"),
            (3, "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im 4 0 R >> >> /Contents 5 0 R >>"),
            (4, "<</Type/XObject/Subtype/Image/Width 1024/Height 1024/ColorSpace/DeviceGray" +
                "/BitsPerComponent 8/Length 1048576>>\nstream\n" + Encoding.Latin1.GetString(pixels) + "\nendstream"),
            (5, "<</Length 29>>\nstream\nq 128 0 0 128 0 0 cm /Im Do Q\nendstream")
        ], root: 1);
        var first = signer.Sign(input, identity.Certificate, identity.Sign);
        var twice = signer.Sign(first, identity.Certificate, identity.Sign);
        var reports = Validator.ValidatePdf(twice);
        Assert.Equal(["Signature1", "Signature2"], reports.Select(r => r.Name));
        Assert.All(reports, report =>
        {
            Assert.False(report.VerificationIncomplete);
            Assert.Equal(Verdict.Indeterminate, report.Verdict);
            Assert.True(report.SignatureValid && report.ContentIntact && report.TimestampImprintValid == true);
            Assert.NotEmpty(report.Signer);
            Assert.NotEmpty(report.CertificateDetails);
            Assert.NotEmpty(report.SigningTime);
        });

        var suffix = Validator.ValidatePdf([.. twice, (byte)'\n']);
        Assert.True(suffix[0].ContentIntact);
        Assert.Equal(Verdict.Invalid, suffix[1].Verdict);
        Assert.Equal(Verdict.Invalid, PdfSignatureInspection.Inspect([.. twice, (byte)'\n'])[1].Verdict);
        twice[input.Length / 2] ^= 1;
        Assert.All(Validator.ValidatePdf(twice), report =>
        {
            Assert.False(report.VerificationIncomplete);
            Assert.True(report.SignatureValid);
            Assert.False(report.ContentIntact);
            Assert.Equal(Verdict.Invalid, report.Verdict);
        });
    }

    [Theory]
    [InlineData("7 0 obj")]
    [InlineData("7 1 obj")]
    [InlineData("7 00 obj")]
    [InlineData("junk7 0 obj")]
    [InlineData("7\u00A00\u000Bobj!")]
    public void Malformed_signature_cannot_hide_behind_stream_text_or_a_later_revision(string header)
    {
        var input = Encoding.Latin1.GetBytes("%PDF-1.7\n" + header +
            "\n<</Reason(stream (endobj) \\(escaped\\))/endobj 5 % endobj\n" +
            "/ByteRange [0 2 500 3]/Contents<00>>>\nendobj\n7 0 obj <<>> endobj\n%%EOF");
        var report = Assert.Single(Validator.ValidatePdf(input));
        Assert.Equal(Verdict.Invalid, report.Verdict);
        Assert.False(report.VerificationIncomplete);
        Assert.Contains("ByteRange", report.Notes);
    }

    [Fact]
    public void An_earlier_invalid_signature_still_counts_when_the_latest_revision_is_signed()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var input = TestPdf.Build([
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 256 256] >>"),
            (3, "<< /Type /Page /Parent 2 0 R >>"),
            (4, "<</Reason(endobj)/ByteRange [0 2 500 3]/Contents<00>>>"),
        ], root: 1);
        var signed = new PadesSigner(pki.Trust).Sign(input, identity.Certificate, identity.Sign);
        var reports = Validator.ValidatePdf(signed);
        Assert.Equal(2, reports.Count);
        Assert.Equal(Verdict.Invalid, reports[0].Verdict);
        Assert.Contains("ByteRange", reports[0].Notes);
        Assert.True(reports[1].SignatureValid && reports[1].ContentIntact);
        Assert.Equal(Verdict.Invalid, Validator.OverallVerdict(reports));
    }

    [Fact]
    public void Generation_numbers_bind_labels_and_an_untrusted_stream_length_cannot_skip_an_object()
    {
        var input = Encoding.ASCII.GetBytes("%PDF-1.7\n1 0 obj <</Length 999999>>\nstream\nendobj\nendstream\nendobj\n" +
            "7 01 obj <</Reason(endobj)/ByteRange [0 2 500 3]/Contents<00>>> endobj\n" +
            "8 0 obj <</T(First)/V 7 1 R>> endobj\n9 0 obj <</T(Other)/V 7 0 R>> endobj\n%%EOF");
        var report = Assert.Single(Validator.ValidatePdf(input));
        Assert.Equal("First", report.Name);
        Assert.Equal(Verdict.Invalid, report.Verdict);
        Assert.Contains("ByteRange", report.Notes);
    }

    [Fact]
    public void Object_count_limit_is_incomplete_and_fails_closed()
    {
        var input = Encoding.ASCII.GetBytes("%PDF-1.7\n" + string.Concat(Enumerable.Repeat("1 0 obj <<>> endobj\n", 100_001)));
        var report = Assert.Single(Validator.ValidatePdf(input));
        Assert.True(report.VerificationIncomplete);
        Assert.Equal(Verdict.Invalid, report.Verdict);
        Assert.False(report.ContentIntact || report.SignatureValid);
    }
}
