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

    private static VerificationReport Signed(bool valid = true, string signer = "TEST PERSON", params (string, string)[] details) => new()
    {
        Kind = "PAdES", Name = "Signature1", Signer = signer, SignatureValid = valid, ContentIntact = true, ChainTrusted = true,
        CertificateDetails = details.ToDictionary(pair => pair.Item1, pair => pair.Item2),
    };

    [Theory]
    [InlineData("", false, "")]
    [InlineData("vvv", false, "0 1 2")]
    [InlineData("vvvvv", false, "2 3 4")]
    [InlineData("vvvvv", true, "0 1 2 3 4")]
    [InlineData("xvvvv", false, "0 3 4")]
    [InlineData("vxvxvv", false, "1 3 5")]
    [InlineData("xxvxxv", false, "0 1 3 4")]
    public void Rows_before_Show_all_keep_every_problem_and_the_newest_in_document_order(string signatures, bool all, string expected) =>
        Assert.Equal(expected, string.Join(" ", ExistingSigners.Visible([.. signatures.Select(c => Signed(valid: c == 'v'))], all)));

    [Fact]
    public void You_already_signed_is_the_same_person_or_certificate_with_a_valid_signature_never_the_same_name()
    {
        using var key = System.Security.Cryptography.RSA.Create(2048);
        byte[] Certificate(string? person) => new System.Security.Cryptography.X509Certificates.CertificateRequest(
            "CN=TEST PERSON" + (person is null ? "" : ", SERIALNUMBER=" + person), key, System.Security.Cryptography.HashAlgorithmName.SHA256,
            System.Security.Cryptography.RSASignaturePadding.Pkcs1).CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1)).RawData;
        var signer = Certificate("2000000000001");
        var digest = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(signer));
        (string, string) person = ("Subject · Personal identifier", "2000000000001"), other = ("Subject · Personal identifier", "2000000000002"),
            same = ("SHA-256 fingerprint", digest.ToLowerInvariant());
        Assert.True(ExistingSigners.Includes(signer, [Signed(details: [other]), Signed(signer: "ANOTHER NAME", details: [person])]));
        Assert.True(ExistingSigners.Includes(signer, [Signed(details: [same])]));
        Assert.False(ExistingSigners.Includes(signer, [Signed(details: [other]), Signed()])); // the same name only
        Assert.False(ExistingSigners.Includes(signer, [Signed(valid: false, details: [person, same])]));
        Assert.False(ExistingSigners.Includes(null, [Signed(details: [person])]));
        Assert.False(ExistingSigners.Includes([1, 2, 3], [Signed(details: [person])]));
        // Something that is not a 13-digit personal number names nobody.
        Assert.False(ExistingSigners.Includes(Certificate("123"), [Signed(details: [("Subject · Personal identifier", "123")])]));
        Assert.False(ExistingSigners.Includes(Certificate(null), [Signed()]));
    }

    [Fact]
    public void A_row_shows_the_company_without_its_IDNO_and_the_timestamp_before_the_signing_time()
    {
        var report = Signed(details: [("Subject · Organization", "EXEMPLU 1234567890123")]) with { SigningTime = "2026-12-01T10:00:00Z" };
        Assert.Equal("EXEMPLU", ExistingSigners.Company(report));
        Assert.Equal("2026-12-01T10:00:00Z", ExistingSigners.Time(report));
        var stamped = report with { TimestampTime = "2026-12-01T10:00:05Z", TimestampImprintValid = true };
        Assert.Equal("2026-12-01T10:00:05Z", ExistingSigners.Time(stamped));
        Assert.Equal("2026-12-01T10:00:00Z", ExistingSigners.Time(stamped with { TimestampImprintValid = false }));
        Assert.Null(ExistingSigners.Name(report with { Signer = "?" }));
        Assert.Null(ExistingSigners.Company(Signed()));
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
