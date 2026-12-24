using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using MoldSign.Cli;

namespace MoldSign.Core.Tests;

/// <summary>Actual CLI dispatch, one simulated reader and an offline timestamp authority.</summary>
[Collection("card statics")]
public sealed class CliDocumentTests : IDisposable
{
    private readonly SigningCoreTests.TestFiles files = new();

    public void Dispose() => files.Dispose();

    private sealed class Reader(SigningCoreTests.TestIdentity identity, ushort verifyStatus = 0x9000) : ICardAccess
    {
        public List<CosmoXCardTests.SimulatedSmCard> Connections { get; } = [];
        public IReadOnlyList<SmartCardReaderInfo> ListReaders() => throw new InvalidOperationException();
        public ICardTransport Connect(string? readerName)
        {
            Assert.Equal("Simulated", readerName);
            var sim = IdentityGuardTests.Simulator(identity.Certificate, CosmoXCardTests.SessionAfterAuthentication());
            sim.VerifyStatus = verifyStatus;
            sim.InternalAuthenticate = identity.Sign;
            Connections.Add(sim);
            return new IdentityGuardTests.AuthenticatingTransport(sim, readerName!);
        }
    }

    private static (int Code, string Text) Run(string[] args, int expected, Reader? reader = null, TrustServices? trust = null, string? pin = null)
    {
        var output = new StringWriter();
        var error = new StringWriter();
        var code = CliApp.Run(args, new CliHost
        {
            In = TextReader.Null, Out = output, Error = error, Trust = trust, Cards = reader!,
            IsInputRedirected = () => throw new InvalidOperationException("Unexpected prompt"),
            PromptHidden = _ => throw new InvalidOperationException("Unexpected prompt"),
            GetEnvironmentVariable = name => name == "MSIGN_PIN" ? pin ?? throw new InvalidOperationException("Unexpected PIN request") : null,
        });
        Assert.True(code == expected, $"exit {code}, expected {expected}: {error}");
        return (code, output.ToString());
    }

    private static void Verify(string file, int expected, string status, params string[] directories)
    {
        var (_, text) = Run(["verify", "--json", file, .. directories], expected);
        var data = JsonNode.Parse(text)!["data"]!;
        Assert.Equal(status, data["status"]!.GetValue<string>());
        Assert.False(data["revocationChecked"]!.GetValue<bool>());
        Assert.DoesNotContain("TEST SIGNER", text);
        Assert.DoesNotContain(Path.GetFileName(file), text);
    }

    [Fact]
    public void Signs_mixed_pages_and_detects_an_appended_update()
    {
        using var id = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(id);
        var reader = new Reader(id);
        var input = files.Write("one.pdf", TestPdf.Build([
            (1, "<< /Type /Pages /Kids [10 0 R 11 0 R] /Count 2 /MediaBox [0 0 600 800] >>"),
            (10, "<< /Type /Page /Parent 1 0 R >>"),
            (11, "<< /Type /Page /Parent 1 0 R /Rotate 90 >>"),
            (20, "<< /Type /Catalog /Pages 1 0 R >>")], root: 20));
        Verify(input, 2, "no_recognized_signature");
        var output = SigningService.DefaultOutputPath(input);
        var fingerprint = Convert.ToHexString(SHA256.HashData(id.Certificate));
        Run(["sign", input, "--reader", "Simulated", "--reason", "approved", "--stamp", "all",
             "--stamp-at", "0.1,0.2,0.4", "--stamp-at-page", "2,0.5,0.1,0.25", "--stamp-language", "en",
             "--stamp-no-app-name", "--stamp-emblem", "none", "--signing-certificate", fingerprint], 0, reader, pki.Trust, "0000");
        var result = Encoding.Latin1.GetString(File.ReadAllBytes(output));
        Assert.Contains("/Reason(Approved)", result);
        Assert.Contains("/Rect [60.00000 544.00000 300.00000 640.00000]", result);
        Assert.Contains("/Rect [60.00000 400.00000 140.00000 600.00000]", result);
        Assert.Single(Assert.Single(reader.Connections).Commands, command => command[1] == 0x20);
        Verify(output, 0, "unconfirmed");
        File.AppendAllText(output, "\n% extra data\n");
        Verify(output, 2, "invalid");
        Run(["verify", output], 2);
    }

    [Fact]
    public void Detached_references_are_read_only_from_the_supplied_directory()
    {
        using var id = new SigningCoreTests.TestIdentity();
        var reader = new Reader(id);
        var input = files.Write("letter.txt", "letter"u8.ToArray());
        var output = Path.Combine(files.DirectoryPath, "signed.xml");
        Run(["xades", "XAdES-BES", input, output, "--reader", "Simulated", "--digest", "SHA-1"], 0, reader, pin: "0000");
        Assert.Contains(XadesXml.RsaSha1, File.ReadAllText(output));
        Verify(output, 0, "unconfirmed", files.DirectoryPath);
        File.WriteAllText(input, "changed");
        Verify(output, 2, "invalid", files.DirectoryPath);
        File.Delete(input);
        Verify(output, 2, "incomplete", files.DirectoryPath);
        if (!OperatingSystem.IsWindows())
        {
            var other = files.Write("other.txt", "letter"u8.ToArray());
            File.CreateSymbolicLink(input, other);
            Verify(output, 2, "incomplete", files.DirectoryPath);
        }
    }

    [Fact]
    public void Cms_does_not_print_a_certificate_or_signature_after_a_rejected_PIN()
    {
        using var id = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(id);
        var reader = new Reader(id, verifyStatus: 0x63C2);
        var (_, text) = Run(["cms-for-hash", new string('1', 64), "--reader", "Simulated"], 3, reader, pki.Trust, "0000");
        Assert.Empty(text);
        Assert.Single(Assert.Single(reader.Connections).Commands, command => command[1] == 0x20);
    }

    [Fact]
    public void Mismatched_signer_is_rejected_before_PIN_and_CMS_signs_once()
    {
        using var id = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(id);
        var reader = new Reader(id);
        var input = files.Write("data.pdf", TestPdf.Pages(1));
        Run(["sign", input, "--reader", "Simulated", "--signing-certificate", new string('0', 64)], 1, reader, pki.Trust);
        Assert.DoesNotContain(Assert.Single(reader.Connections).Commands, c => c[1] == 0x20);
        Assert.False(File.Exists(SigningService.DefaultOutputPath(input)));
        var (_, cms) = Run(["cms-for-hash", new string('1', 64), "--reader", "Simulated"], 0, reader, pki.Trust, "0000");
        var lines = cms.TrimEnd().ReplaceLineEndings("\n").Split('\n');
        Assert.Equal(2, lines.Length);
        Assert.Equal($"CMS_CERT:{Hex.Encode(id.Certificate)}", lines[0]);
        Assert.StartsWith("CMS_HEX:", lines[1]);
        Assert.Equal(SigningAsn.SignedDataOid, SigningAsn.Read(Convert.FromHexString(lines[1][8..])).Children()[0].ObjectIdentifier());
        Assert.Equal(2, reader.Connections.Count);
        Assert.Single(reader.Connections[1].Commands, c => c[1] == 0x20);
    }

    private PdfStampPlacement WithEmblem(string filename, byte[] image)
    {
        var path = files.Write(filename, image);
        var options = CliOptions.Parse(["sign", "source.pdf", "--stamp", "all", "--stamp-emblem", path]);
        return StampCommand.Parse(options, TestPdf.Pages(2));
    }

    [Fact]
    public void Raster_stamp_writes_a_PDF_image_and_rejects_truncated_files()
    {
        var png = PdfStampEmblem.EncodeRaster(2, 1, [255, 0, 0, 255, 0, 0, 255, 128])!;
        var placement = WithEmblem("logo.png", png);
        Assert.Equal(PdfStampEmblemKind.Raster, placement.Emblem!.Kind);
        Assert.True(PdfStampEmblem.CanUseRaster(placement.Emblem.RasterData.ToArray()));
        Assert.Contains("/Subtype /Image", Encoding.ASCII.GetString(placement.Preview("Ana")), StringComparison.Ordinal);
        Assert.Throws<UsageException>(() => WithEmblem("partial.png", png[..^3]));
        Assert.Throws<UsageException>(() => WithEmblem("partial.jpg", IdentityFixtures.Jpeg[..^3]));
    }

#if WINDOWS
    [Fact]
    public void JPEG_is_normalized_to_a_PNG_before_signing()
    {
        var placement = WithEmblem("logo.jpg", IdentityFixtures.Jpeg);
        Assert.Equal(PdfStampEmblemKind.Raster, placement.Emblem!.Kind);
        Assert.True(PdfStampEmblem.CanUseRaster(placement.Emblem.RasterData.ToArray()));
        Assert.Contains("/Width 2 /Height 2", Encoding.ASCII.GetString(placement.Preview("Ana")), StringComparison.Ordinal);
    }
#endif

    [Theory]
    [InlineData("--stamp-at-page", "2,0,0")]
    [InlineData("--stamp-at-page", "1,0.2")]
    [InlineData("--stamp-at", "0.9,0.2,0.4")]
    [InlineData("--stamp-at", "NaN,0.5")]
    [InlineData("--stamp-language", "invalid")]
    public void Invalid_placements_are_refused_before_card_access(string option, string value)
    {
        var input = files.Write("source.pdf", TestPdf.Pages(2));
        Run(["sign", input, "--stamp", "1", option, value], 1);
    }
}
