using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using MoldSign.Desktop.Mcp;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class NativeBridgeDocumentTests
{
    private static readonly string Hash = new('A', 64);
    private static readonly string Grant = Path.Combine(Environment.CurrentDirectory, "granted");
    private static readonly string Input = Path.Combine(Grant, "source.txt");

    private static NativeBridgeDocument Json(object input, bool pdf = false, string? folder = null) =>
        NativeBridgeDocument.Parse(JsonSerializer.SerializeToUtf8Bytes(input),
            "application/json; charset=utf-8", pdf, folder ?? Grant);

    private static NativeBridgeDocument Xml(string input, bool pdf = false, string? folder = null) =>
        NativeBridgeDocument.Parse(Encoding.UTF8.GetBytes(input), "text/xml", pdf, folder ?? Grant);

    [Fact]
    public void Native_XAdES_preserves_the_requested_binding_format_and_digest()
    {
        using var identity = new TestIdentity();
        var card = new LegacyCertificate("Synthetic", [0x3b, 0], identity.Certificate, null);
        using var list = JsonDocument.Parse(BridgePayload.ListCertificates([card]));
        var request = Json(new
        {
            filesToSign = new[] { Input }, destinationFile = Path.Combine(Grant, "requested.xml"),
            certificate = list.RootElement.GetProperty("certificateModel")[0], certificateSha256 = card.Sha256,
            signAlgorithm = "SHA-1", type = "Embedded", signFormat = "XAdES-BES", eachFileSeparately = true,
            pin = "discarded synthetic value", requester = "ignored"
        });
        Assert.False(request.Pdf);
        Assert.False(request.XmlResponse);
        Assert.Equal(Input, request.InputPath);
        Assert.Equal("source.txt", request.Name);
        Assert.Empty(request.Selector.Data);
        Assert.Same(card, request.Selector.Select([card]));
        Assert.Equal(new LegacySigningOptions(LegacySignatureFormat.XadesBes, XadesPackaging.Enveloping), request.Selector.Options);
        Assert.Equal("SHA-1", request.Selector.XadesAlgorithm);
    }

    [Fact]
    public void Native_PDF_reads_a_snapshot_and_returns_a_new_verified_path_never_the_requested_path()
    {
        using var files = new TestFiles();
        var original = files.Write("source.pdf", "%PDF-initial"u8.ToArray());
        var target = files.Write("existing.pdf", "%PDF-existing"u8.ToArray());
        using var folder = new AppMcpFolder(AppMcpFolder.Select(files.DirectoryPath));
        var request = Json(new
        {
            originalFile = original, signedFile = target, certificateSha256 = Hash, algorithm = "SHA-1", format = "PAdES-T"
        }, pdf: true, folder.Path);
        Assert.True(request.Pdf);
        Assert.False(request.XmlResponse);
        Assert.Equal(new LegacySigningOptions(), request.Selector.Options);
        Assert.Equal("SHA-256", request.Selector.XadesAlgorithm);
        var snapshot = request.Read(folder);
        File.WriteAllText(original, "%PDF-replaced");
        Assert.Equal("%PDF-initial"u8.ToArray(), snapshot);
        var id = Guid.NewGuid();
        var signed = "%PDF-signed"u8.ToArray();
        using var result = JsonDocument.Parse(request.Save(folder, signed, id));
        var path = result.RootElement.GetProperty("path").GetString();
        Assert.Equal(Path.Combine(folder.Path, $"source-semnat-{id.ToString("D").ToUpperInvariant()}.pdf"), path);
        Assert.Equal(signed, File.ReadAllBytes(path!));
        Assert.Equal("%PDF-existing", File.ReadAllText(target));
        Assert.ThrowsAny<IOException>(() => request.Save(folder, signed, id));
        File.WriteAllText(original, "wrong content");
        Assert.ThrowsAny<IOException>(() => request.Read(folder));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Jersey_list_and_JSON_array_read_one_document_and_serialize_the_published_location(bool xml)
    {
        using var files = new TestFiles();
        var source = files.Write("A & B.txt", "example"u8.ToArray());
        using var folder = new AppMcpFolder(AppMcpFolder.Select(files.DirectoryPath));
        var model = new XElement("SignFileInputModel",
            new XElement("filesToSign", new XElement("filesToSign", source)),
            new XElement("certificate", new XElement("certificateSha256", Hash)),
            new XElement("signatureFile"), new XElement("eachFileSeparately", false));
        var request = xml ? Xml(model.ToString(), folder: folder.Path) :
            Json(new { filesToSign = new[] { source }, certificateSha256 = Hash }, folder: folder.Path);
        Assert.Equal(xml, request.XmlResponse);
        Assert.Equal(new LegacySigningOptions(LegacySignatureFormat.XadesT, XadesPackaging.Detached), request.Selector.Options);
        Assert.Equal("example"u8.ToArray(), request.Read(folder));
        var signed = "<signed/>"u8.ToArray();
        var response = request.Save(folder, signed, Guid.NewGuid());
        string path;
        if (xml)
        {
            var root = XElement.Parse(Encoding.UTF8.GetString(response));
            Assert.Equal("XadesSignatureModelContainer", root.Name.LocalName);
            path = root.Element("fileLocation")!.Value;
            Assert.Empty(root.Element("signatures")!.Elements());
        }
        else
        {
            using var result = JsonDocument.Parse(response);
            path = result.RootElement.GetProperty("fileLocation").GetString()!;
            Assert.Empty(result.RootElement.GetProperty("signatures").EnumerateArray());
        }
        Assert.Equal(folder.Path, Path.GetDirectoryName(path));
        Assert.Equal(".xml", Path.GetExtension(path));
        Assert.Equal(signed, File.ReadAllBytes(path));
    }

    [Fact]
    public void Rejects_unsafe_names_for_both_the_input_and_ignored_destination()
    {
        var input = Path.Combine(Grant, "source.pdf");
        foreach (var bad in new[]
        {
            "relative.pdf", @"\\server\share\doc.pdf", @"\\?\C:\doc.pdf", @"\\.\NUL",
            Path.Combine(Grant + "-other", "other.pdf"), Path.Combine(Grant, "..", "other.pdf"),
            Path.Combine(Grant, ".", "other.pdf"), Path.Combine(Grant, "sub", "other.pdf"),
            Path.Combine(Grant, "stream:secret.pdf"), Path.Combine(Grant, "COM1.pdf"),
            Path.Combine(Grant, ".hidden.pdf"), Path.Combine(Grant, "spoof\u202e.pdf"),
            Path.Combine(Grant, "trailing.pdf "), Path.Combine(Grant, "trailing.pdf.")
        })
        {
            Assert.Throws<InvalidDataException>(() => Json(new { originalFile = bad, certificateSha256 = Hash }, true));
            Assert.Throws<InvalidDataException>(() => Json(new { originalFile = input, signedFile = bad, certificateSha256 = Hash }, true));
        }
        Assert.Throws<InvalidDataException>(() => Json(new { originalFile = Input, certificateSha256 = Hash }, true));
        Assert.Throws<InvalidDataException>(() => Json(new { originalFile = input, signedFile = input, certificateSha256 = Hash }, true));
    }

    [Fact]
    public void Rejects_duplicate_unsupported_or_ambiguous_JSON_fields()
    {
        var filesToSign = new[] { Input };
        foreach (var invalid in new object[]
        {
            new { filesToSign, certificateId = Hash[..40] },
            new { filesToSign, certificateSha256 = Hash, certificate = new { CertificateSha256 = Hash } },
            new { filesToSign, certificateSha256 = Hash, certificateBase64 = "" },
            new { filesToSign, certificateSha256 = Hash, algorithm = "SHA-256", signAlgorithm = "SHA-1" },
            new { filesToSign, certificateSha256 = Hash, type = "Detached", signatureType = "Embedded" },
            new { filesToSign, certificateSha256 = Hash, signatureFile = Input },
            new { filesToSign, certificateSha256 = Hash, signatureReference = "one" },
            new { filesToSign, certificateSha256 = Hash, signFormat = "PAdES-T" },
            new { filesToSign, certificateSha256 = Hash, data = "AQ==" },
            new { filesToSign, certificateSha256 = Hash, originalFile = Input },
            new { filesToSign = new[] { Input, Input }, certificateSha256 = Hash },
            new { filesToSign = Input, certificateSha256 = Hash },
            new { filesToSign = Array.Empty<string>(), certificateSha256 = Hash }
        }) Assert.Throws<InvalidDataException>(() => Json(invalid));
    }

    [Fact]
    public void Refuses_XML_expansion_ambiguous_Jersey_lists_and_oversized_requests()
    {
        var file = new XElement("filesToSign", Input).ToString();
        var selector = $"<certificateSha256>{Hash}</certificateSha256>";
        Assert.Equal(Input, Xml($"<input>{file}{selector}</input>").InputPath);
        foreach (var invalid in new[]
        {
            $"<!DOCTYPE input [<!ENTITY f 'untrusted'>]><input>{file}{selector}</input>",
            $"<input>{file}{file}{selector}</input>",
            $"<input><filesToSign>{file}{file}</filesToSign>{selector}</input>",
            $"<input>{file}{selector}<certificate>{selector}</certificate></input>",
            $"<input>{file}{selector}<signatureFile>another.xml</signatureFile></input>",
            $"<input>{file}{selector}<certificate><unknown>value</unknown></certificate></input>"
        }) Assert.Throws<InvalidDataException>(() => Xml(invalid));
        Assert.Throws<InvalidDataException>(() => NativeBridgeDocument.Parse(
            new byte[NativeBridgeDocument.MaxBodyBytes + 1], "application/xml", false, Grant));
    }
}
