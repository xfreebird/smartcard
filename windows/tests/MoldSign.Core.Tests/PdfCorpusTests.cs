using System.Globalization;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;

namespace MoldSign.Core.Tests;

/// <summary>
/// Signs every file of spec/pdf/corpus (written by scripts/pdf-corpus.py) and compares with its manifest.
/// The Swift and Kotlin cores run the same corpus.
///
/// <c>MSIGN_PDF_CORPUS_OUT=&lt;folder&gt;</c> keeps the signed files for scripts/pdf-corpus-verify.py, which reads
/// them with independent PDF libraries.
/// </summary>
public sealed class PdfCorpusTests : IClassFixture<PdfCorpusTests.CorpusSigner>
{
    private sealed record Expectation(string Result, int Pages, string Field, string XRef, bool Stamp);

    /// <summary>A real key with a self-signed certificate, so the files also verify outside this project.</summary>
    public sealed class CorpusSigner : IDisposable
    {
        private readonly RSA _key = RSA.Create(2048);
        private readonly X509Certificate2 _certificate;
        private readonly SigningCoreTests.TestIdentity _timestampAuthority = new();
        private readonly SigningCoreTests.FakePki _pki;

        public CorpusSigner()
        {
            var request = new CertificateRequest("CN=Ștefan Țurcanu,C=MD", _key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.NonRepudiation, true));
            _certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));
            _pki = new SigningCoreTests.FakePki(_timestampAuthority);
        }

        internal int SignCalls { get; private set; }

        internal byte[] Certificate => _certificate.RawData;

        internal byte[] Sign(byte[] pdf, PdfStampPlacement? placement = null, PdfSignatureReason? reason = null) =>
            new PadesSigner(_pki.Trust).Sign(pdf, Certificate, digestInfo =>
            {
                SignCalls++;
                var digest = SigningAsn.Read(digestInfo).Children()[1].Value;
                return _key.SignHash(digest, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            }, placement, reason);

        public void Dispose()
        {
            _pki.Dispose();
            _timestampAuthority.Dispose();
            _certificate.Dispose();
            _key.Dispose();
        }
    }

    private static readonly string s_folder = Path.Combine(VectorFile.RepoRoot, "spec", "pdf", "corpus");
    private static readonly Lazy<Dictionary<string, Expectation>> s_manifest = new(() =>
    {
        using var json = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(s_folder, "manifest.json")));
        return json.RootElement.GetProperty("files").EnumerateObject().ToDictionary(file => file.Name, file => new Expectation(
            file.Value.GetProperty("result").GetString() ?? "", file.Value.GetProperty("pages").GetInt32(),
            file.Value.GetProperty("field").GetString() ?? "", file.Value.GetProperty("xref").GetString() ?? "",
            file.Value.GetProperty("stamp").GetBoolean()), StringComparer.Ordinal);
    });

    private readonly CorpusSigner _signer;

    public PdfCorpusTests(CorpusSigner signer) => _signer = signer;

    public static TheoryData<string> Files()
    {
        var data = new TheoryData<string>();
        foreach (var name in s_manifest.Value.Keys.Order(StringComparer.Ordinal)) data.Add(name);
        return data;
    }

    private static void Keep(byte[] data, string name)
    {
        if (Environment.GetEnvironmentVariable("MSIGN_PDF_CORPUS_OUT") is not { Length: > 0 } output) return;
        Directory.CreateDirectory(output);
        File.WriteAllBytes(Path.Combine(output, name), data);
    }

    /// <summary>Field names of the document's form, read the way a viewer would: through the cross-reference data.</summary>
    private static List<string> FieldNames(PdfStructure document)
    {
        var form = document.Resolve(document.Catalog()["/AcroForm"])?.DictValue;
        var names = new List<string>();
        var pending = new List<PdfValue>(document.Resolve(form?["/Fields"])?.ArrayValue ?? []);
        for (var steps = 0; pending.Count > 0 && steps < 1000; steps++)
        {
            var item = pending[^1];
            pending.RemoveAt(pending.Count - 1);
            if (document.Resolve(item)?.DictValue is not { } field) continue;
            if (document.Resolve(field["/T"])?.TextValue is { } name) names.Add(name);
            pending.AddRange(document.Resolve(field["/Kids"])?.ArrayValue ?? []);
        }
        return names;
    }

    private static void Check(byte[] signed, byte[] original, string name, Expectation expectation, string field, int signatures)
    {
        Assert.True(signed.AsSpan(0, original.Length).SequenceEqual(original), $"{name}: the original bytes must stay");
        var document = new PdfStructure(signed);
        Assert.False(document.Rebuilt, $"{name}: the signed file must have sound cross-references");
        Assert.False(document.IsEncrypted);
        var names = FieldNames(document);
        Assert.True(names.Contains(field), $"{name}: field {field} in [{string.Join(", ", names)}]");
        if (expectation.Stamp) Assert.Equal(expectation.Pages, StampPdf.PageCount(signed));
        var reports = Validator.ValidatePdf(signed);
        Assert.True(reports.Count == signatures, $"{name}: {reports.Count} signatures found, {signatures} expected");
        Assert.All(reports, report =>
        {
            Assert.True(report.ContentIntact, $"{name}: {report.Notes}");
            Assert.True(report.SignatureValid, $"{name}: {report.Notes}");
        });
        // Every object the update wrote is where its cross-reference entry says.
        foreach (var (number, location) in document.Locations)
        {
            if (location.Kind != PdfLocationKind.Offset || location.First + document.Origin < original.Length) continue;
            Assert.True(new PdfParser(document.Bytes, (int)location.First).IndirectObject()?.Number == number, $"{name}: object {number}");
        }
    }

    [Fact]
    public void The_corpus_is_complete()
    {
        Assert.True(s_manifest.Value.Count >= 40);
        foreach (var name in s_manifest.Value.Keys) Assert.True(File.Exists(Path.Combine(s_folder, name + ".pdf")), name);
    }

    [Theory]
    [MemberData(nameof(Files))]
    public void Every_corpus_file_signs_or_fails_as_the_manifest_says(string name)
    {
        var expectation = s_manifest.Value[name];
        var original = File.ReadAllBytes(Path.Combine(s_folder, name + ".pdf"));
        switch (expectation.Result)
        {
            case "signed":
                var signed = _signer.Sign(original);
                Keep(signed, name + ".signed.pdf");
                Check(signed, original, name, expectation, expectation.Field, 1);
                var appended = Encoding.Latin1.GetString(signed.AsSpan(original.Length));
                Assert.Equal(expectation.XRef, appended.Contains("/Type/XRef", StringComparison.Ordinal) ? "stream" : "table");
                Assert.EndsWith("%%EOF\n", appended, StringComparison.Ordinal);

                // A second signature keeps the first one valid and takes the next name.
                var next = string.Create(CultureInfo.InvariantCulture, $"Signature{int.Parse(expectation.Field[9..], CultureInfo.InvariantCulture) + 1}");
                var twice = _signer.Sign(signed, reason: PdfSignatureReason.Approved);
                Keep(twice, name + ".twice.pdf");
                Check(twice, signed, name + " twice", expectation, next, 2);

                var placement = new PdfStampPlacement(AllPages: true, Language: PdfStampLanguage.Ro);
                Assert.Equal(expectation.Stamp, StampPdf.CanApply(placement, original));
                Assert.Equal(expectation.Stamp, placement.CanApplyTo(original));
                if (expectation.Stamp)
                {
                    var stamped = _signer.Sign(original, placement, PdfSignatureReason.Endorsed);
                    Keep(stamped, name + ".stamped.pdf");
                    Check(stamped, original, name + " stamped", expectation, expectation.Field, 1);
                    var document = new PdfStructure(stamped);
                    foreach (var page in StampPdf.Pages(document, document.Catalog()))
                        Assert.True(document.Resolve(page.Dict["/Annots"])?.ArrayValue is { Count: > 0 }, $"{name}: page {page.Number} has the stamp");
                    Assert.Contains("/Reason(Avizat)", Encoding.Latin1.GetString(stamped.AsSpan(original.Length)), StringComparison.Ordinal);
                }
                else
                {
                    var calls = _signer.SignCalls;
                    Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => _signer.Sign(original, placement)).Kind);
                    Assert.Equal(calls, _signer.SignCalls);
                }
                break;
            case "encrypted" or "damaged":
                var before = _signer.SignCalls;
                var error = Assert.Throws<CardException>(() => _signer.Sign(original));
                Assert.Equal(CardErrorKind.Format, error.Kind);
                Assert.Equal(expectation.Result == "encrypted" ? PdfSigningFailure.Encrypted : PdfSigningFailure.Damaged, error.Message);
                Assert.Equal(before, _signer.SignCalls);
                Assert.False(StampPdf.CanApply(new PdfStampPlacement(), original), name);
                Assert.Null(PdfStampDocument.PageSizes(original));
                break;
            default:
                Assert.Fail($"{name}: unknown result {expectation.Result}");
                break;
        }
    }

    /// <summary>
    /// The signer tells the diagnostic log how each file is built (spec/diagnostics.md, <c>pdf.sign</c>) and nothing
    /// of what it holds. The log is shared by the process, so this test runs with the others that start it.
    /// </summary>
    [Collection("card statics")]
    public sealed class Diagnostics(CorpusSigner signer) : IClassFixture<CorpusSigner>
    {
        [Fact]
        public void The_log_says_how_each_file_is_built()
        {
            var folder = Path.Combine(Path.GetTempPath(), "pdf-diag-" + Guid.NewGuid().ToString("N"));
            var file = Path.Combine(folder, "log.jsonl");
            byte[] Corpus(string name) => File.ReadAllBytes(Path.Combine(s_folder, name + ".pdf"));
            var plain = Corpus("classic-minimal");
            var streams = Corpus("xref-stream");
            var shifted = Corpus("junk-before-header");
            var scanned = Corpus("xref-missing");
            try
            {
                // Before the log is started nothing is written, and signing does not start it.
                signer.Sign(plain);
                Assert.False(DiagnosticLog.Shared.IsEnabled);
                Assert.True(DiagnosticLog.Shared.Start(file, "tests", "1.2.3", "Windows-11", "ro"));
                try
                {
                    signer.Sign(plain);
                    signer.Sign(streams, new PdfStampPlacement(Language: PdfStampLanguage.Ro));
                    signer.Sign(shifted);
                    signer.Sign(scanned);
                    Assert.Throws<CardException>(() => signer.Sign(Corpus("encrypted-rc4")));
                }
                finally
                {
                    DiagnosticLog.Shared.Stop();
                }
                var records = File.ReadAllLines(file).Where(line => line.Contains("\"e\":\"pdf.sign\"", StringComparison.Ordinal))
                    .Select(line => line[line.IndexOf("\"e\":", StringComparison.Ordinal)..]).ToArray();
                var header = shifted.AsSpan().IndexOf("%PDF-"u8);
                Assert.True(header > 0);
                // The encrypted file is refused before the record: there is none for it.
                Assert.Equal(
                [
                    $"\"e\":\"pdf.sign\",\"bytes\":{plain.Length},\"xref\":\"table\",\"rebuilt\":false,\"before-header\":0,\"stamp\":false}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{streams.Length},\"xref\":\"stream\",\"rebuilt\":false,\"before-header\":0,\"stamp\":true}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{shifted.Length},\"xref\":\"table\",\"rebuilt\":false,\"before-header\":{header},\"stamp\":false}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{scanned.Length},\"xref\":\"table\",\"rebuilt\":true,\"before-header\":0,\"stamp\":false}}",
                ], records);
                var text = File.ReadAllText(file);
                Assert.DoesNotContain("urcanu", text, StringComparison.OrdinalIgnoreCase);
                Assert.DoesNotContain(Convert.ToHexString(signer.Certificate.AsSpan(0, 24)), text, StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
            }
        }
    }

    /// <summary>
    /// Local files that cannot be committed (documents of third parties), from the folder MSIGN_PDF_EXTRA: they
    /// must sign and keep their pages. Without the folder the test has nothing to do.
    /// </summary>
    [Fact]
    public void Extra_local_files_sign()
    {
        if (Environment.GetEnvironmentVariable("MSIGN_PDF_EXTRA") is not { Length: > 0 } extra) return;
        foreach (var path in Directory.EnumerateFiles(extra).Where(path => Path.GetExtension(path).Equals(".pdf", StringComparison.OrdinalIgnoreCase)).Order(StringComparer.Ordinal))
        {
            var original = File.ReadAllBytes(path);
            var name = Path.GetFileNameWithoutExtension(path);
            var signed = _signer.Sign(original);
            Keep(signed, $"extra-{name}.signed.pdf");
            var reports = Validator.ValidatePdf(signed);
            Assert.True(reports.Count > 0 && reports[^1].ContentIntact, $"{name}: {string.Join("; ", reports.Select(report => report.Notes))}");
            Assert.False(new PdfStructure(signed).Rebuilt, name);
            if (StampPdf.CanApply(new PdfStampPlacement(), original))
                Keep(_signer.Sign(original, new PdfStampPlacement(Language: PdfStampLanguage.Ro), PdfSignatureReason.Approved), $"extra-{name}.stamped.pdf");
        }
    }
}
