using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using static MoldSign.Core.Tests.LegacySigningTests;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class LegacyCorpusTests(LegacyCorpusTests.Fixture fixture) : IClassFixture<LegacyCorpusTests.Fixture>
{
    public sealed class Fixture : IDisposable
    {
        internal TestIdentity Identity { get; } = new(keyBits: 4096);
        public void Dispose() => Identity.Dispose();
    }

    private static readonly JsonElement Files = ReadManifest();

    private static JsonElement ReadManifest()
    {
        var path = Path.Combine(VectorFile.RepoRoot, "spec", "pdf", "corpus", "manifest.json");
        using var json = JsonDocument.Parse(File.ReadAllBytes(path));
        return json.RootElement.GetProperty("files").Clone();
    }

    public static TheoryData<string> Documents() => new(Files.EnumerateObject().Select(f => f.Name));

    [Theory]
    [MemberData(nameof(Documents))]
    public void Shared_PDF_corpus_signs_or_stops_before_consent(string name)
    {
        var entry = Files.GetProperty(name);
        var original = entry.GetProperty("pdfBase64").GetBytesFromBase64();
        Assert.Equal(entry.GetProperty("sha256").GetString(), Convert.ToHexStringLower(SHA256.HashData(original)));
        using var pki = new FakePki(fixture.Identity);
        var service = Service(fixture.Identity, pki, () => new Eid(fixture.Identity));
        var selected = Assert.Single(service.Certificates(EidReader));
        var expected = entry.GetProperty("result").GetString();
        if (expected == "signed")
        {
            var signed = service.SignPdf(original, selected, _ => new string('0', 4));
            VerifyPdf(original, signed, fixture.Identity);
            var update = Encoding.Latin1.GetString(signed.AsSpan(original.Length));
            Assert.Contains($"/T({entry.GetProperty("field").GetString()})", update, StringComparison.Ordinal);
            Assert.Equal(entry.GetProperty("xref").GetString(), update.Contains("/Type/XRef", StringComparison.Ordinal) ? "stream" : "table");
            Assert.False(new PdfStructure(signed).Rebuilt);
            Assert.Equal(1, pki.TimestampRequests);
            return;
        }

        Assert.True(expected is "encrypted" or "damaged");
        var error = Assert.Throws<CardException>(() => service.SignPdf(original, selected,
            _ => throw new InvalidOperationException("Unexpected consent")));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.Equal(expected == "encrypted" ? PdfSigningFailure.Encrypted : PdfSigningFailure.Damaged, error.Message);
        Assert.Equal(0, pki.TimestampRequests);
    }
}
