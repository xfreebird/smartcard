using System.Text;

namespace MoldSign.Core.Tests;

/// <summary>PAdES incremental update over catalog syntax variants, and the failures that must stop before a signature.</summary>
public sealed class PadesParsingTests : IDisposable
{
    private readonly SigningCoreTests.TestIdentity _identity = new();
    private readonly SigningCoreTests.FakePki _pki;

    public PadesParsingTests() => _pki = new SigningCoreTests.FakePki(_identity);

    public void Dispose()
    {
        _pki.Dispose();
        _identity.Dispose();
    }

    internal static byte[] Pdf(string catalog)
    {
        var text = "%PDF-1.7\n";
        string[] bodies = [catalog, "<</Type/Pages /Kids[3 0 R] /Count 1>>",
            "<</Type/Page /Parent 2 0 R /MediaBox[0 0 200 200] /Contents 4 0 R>>", "<</Length 5>>\nstream\nHello\nendstream"];
        var offsets = new List<int>();
        for (var i = 0; i < bodies.Length; i++)
        {
            offsets.Add(text.Length);
            text += $"{i + 1} 0 obj\n{bodies[i]}\nendobj\n";
        }
        var xref = text.Length;
        text += $"xref\n0 {bodies.Length + 1}\n0000000000 65535 f \n";
        foreach (var offset in offsets) text += $"{offset:D10} 00000 n \n";
        text += $"trailer\n<</Size {bodies.Length + 1} /Root 1 0 R>>\nstartxref\n{xref}\n%%EOF\n";
        return Encoding.Latin1.GetBytes(text);
    }

    [Fact]
    public void Inline_acroform_dictionaries_stay_in_the_catalog_and_are_flagged_for_signatures()
    {
        // Strings with escaped and nested parentheses, a comment and a hex string inside the inline dictionary.
        var pdf = Pdf("<</Type/Catalog /Pages 2 0 R /AcroForm <</Fields[] %not the end >>\n/DA(\\(Helv\\) 0 Tf (x)) /DR<</Note<48656C6C6F>>> >> /Lang(ro)>>");
        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign);

        var update = Encoding.Latin1.GetString(signed[pdf.Length..]);
        Assert.Equal(pdf, signed[..pdf.Length]);
        // The catalog is written again with its own entries as they were, the new field and the ESIC level.
        Assert.Contains("1 0 obj\n<</Type/Catalog/Pages 2 0 R/AcroForm<</Fields[7 0 R]/DA(\\(Helv\\) 0 Tf (x))/DR<</Note<48656C6C6F>>>/SigFlags 3>>" +
            "/Lang(ro)/Extensions<</ESIC<</BaseVersion/1.7/ExtensionLevel 2>>>>>>\nendobj\n", update);
        Assert.Contains("7 0 obj\n<</FT/Sig /T(Signature1) /Type/Annot /Subtype/Widget /Rect[0 0 0 0] /F 0 /P 3 0 R /V 5 0 R>>\nendobj\n", update);
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
    }

    [Fact]
    public void The_update_has_the_layout_every_core_writes()
    {
        var pdf = Pdf("<</Type/Catalog /Pages 2 0 R>>");
        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign);
        var update = Encoding.Latin1.GetString(signed[pdf.Length..]);
        // Signature dictionary, new form, field, catalog; then one table with a subsection per object.
        Assert.StartsWith("\n5 0 obj\n<< /Type/Sig /Filter/Adobe.PPKLite /SubFilter/ETSI.CAdES.detached /ByteRange [0 ", update);
        Assert.Matches(@"> /M\(D:\d{14}Z\) /Reason\(MoldSign Signature\) /Location\(Moldova\) /ContactInfo\(\) /Prop_Build<</App<</Name/>>>> >>\nendobj\n" +
            @"6 0 obj\n<</Fields\[7 0 R\]/SigFlags 3>>\nendobj\n7 0 obj\n<</FT/Sig /T\(Signature1\) ", update);
        Assert.Contains("1 0 obj\n<</Type/Catalog/Pages 2 0 R/AcroForm 6 0 R/Extensions<</ESIC<</BaseVersion/1.7/ExtensionLevel 2>>>>>>\nendobj\nxref\n0 1\n0000000000 65535 f \n1 1\n", update);
        var offsets = System.Text.RegularExpressions.Regex.Matches(update, @"(?<=\n)(\d+) 1\n(\d{10}) (\d{5}) n \n");
        Assert.Equal(["1", "5", "6", "7"], offsets.Select(entry => entry.Groups[1].Value));
        foreach (System.Text.RegularExpressions.Match entry in offsets)
            Assert.StartsWith($"{entry.Groups[1].Value} 0 obj\n", Encoding.Latin1.GetString(signed, int.Parse(entry.Groups[2].Value, System.Globalization.CultureInfo.InvariantCulture), 12));
        var previous = Encoding.Latin1.GetString(pdf).IndexOf("xref\n0 5\n", StringComparison.Ordinal);
        var table = pdf.Length + update.LastIndexOf("xref\n0 1\n", StringComparison.Ordinal);
        Assert.EndsWith($"trailer\n<</Size 8 /Root 1 0 R /Prev {previous}>>\nstartxref\n{table}\n%%EOF\n", update);
    }

    [Theory]
    [InlineData("<</Type/Catalog /Pages 2 0 R /AcroForm [1 2 3]>>")]
    [InlineData("<</Type/Catalog /Pages 2 0 R /AcroForm (text)>>")]
    [InlineData("<</Type/Catalog /Pages 2 0 R /AcroForm <</Fields[] (unterminated")]
    [InlineData("<</Type/Catalog>>")]
    public void Unsupported_catalogs_fail_before_the_card_signs(string catalog)
    {
        var error = Assert.Throws<CardException>(() => new PadesSigner(_pki.Trust).Sign(Pdf(catalog), _identity.Certificate, _identity.Sign));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.Equal(PdfSigningFailure.Damaged, error.Message);
        Assert.Equal(0, _identity.SignCalls);
    }

    [Fact]
    public void A_form_that_is_not_there_fails_before_the_card_signs()
    {
        var error = Assert.Throws<CardException>(() => new PadesSigner(_pki.Trust).Sign(
            Pdf("<</Type/Catalog /Pages 2 0 R /AcroForm 9 0 R>>"), _identity.Certificate, _identity.Sign));
        Assert.Equal("AcroForm object not found", error.Message);
        Assert.Equal(0, _identity.SignCalls);
    }

    [Fact]
    public void Missing_trailers_and_changed_documents_fail_before_the_card_signs()
    {
        var signer = new PadesSigner(_pki.Trust);
        var noTrailer = Encoding.Latin1.GetBytes("%PDF-1.7\n1 0 obj\n<</Type/Catalog>>\nendobj\n");
        Assert.Equal(PdfSigningFailure.Damaged,
            Assert.Throws<CardException>(() => signer.Sign(noTrailer, _identity.Certificate, _identity.Sign)).Message);
        Assert.Equal(PdfSigningFailure.Damaged,
            Assert.Throws<CardException>(() => signer.Sign("no header at all"u8.ToArray(), _identity.Certificate, _identity.Sign)).Message);
        var stale = new PdfStampPlacement(DocumentSHA256: new string('0', 64));
        Assert.Contains("The PDF changed after stamp placement",
            Assert.Throws<CardException>(() => signer.Sign(SigningCoreTests.MinimalPdf(), _identity.Certificate, _identity.Sign, stale)).Message);
        Assert.Equal(0, _identity.SignCalls);
    }

    [Fact]
    public void A_card_signature_from_another_key_is_never_embedded()
    {
        using var other = new SigningCoreTests.TestIdentity();
        var error = Assert.Throws<CardException>(() =>
            new PadesSigner(_pki.Trust).Sign(SigningCoreTests.MinimalPdf(), _identity.Certificate, other.Sign));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.Contains("The card signature does not match the signing certificate", error.Message);
        Assert.Equal(0, _pki.TimestampRequests);
    }
}
