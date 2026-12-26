using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Cli;
using MoldSign.Core.Protection;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class CliCoverageTests
{
    private sealed class Cards : ICardAccess
    {
        internal IReadOnlyList<SmartCardReaderInfo> Readers = [];
        internal Func<string?, ICardTransport>? Open;
        internal int Lists, Connections;
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false) { Lists++; return Readers; }
        public ICardTransport Connect(string? reader) { Connections++; return Open?.Invoke(reader) ?? throw new InvalidOperationException("Unexpected reader access"); }
        public ICardTransport ConnectIdentity(string? reader) => Connect(reader);
    }

    private sealed class Host
    {
        internal readonly StringWriter Out = new(), Error = new();
        internal readonly Cards Cards = new();
        internal readonly Queue<string?> Replies = new();
        internal readonly List<string> Environment = [];
        internal int Prompts;
        internal CliHost Value(string input = "", bool redirected = true, Func<LegacySigningService>? service = null) => new()
        {
            In = new StringReader(input), Out = Out, Error = Error, Cards = Cards,
            IsInputRedirected = () => redirected,
            GetEnvironmentVariable = name => { Environment.Add(name); return null; },
            PromptHidden = _ => { Prompts++; return Replies.Dequeue(); }, ServiceFactory = service
        };
        internal void NoHardwareOrPrompts()
        {
            Assert.Equal(0, Cards.Lists + Cards.Connections + Prompts);
            Assert.DoesNotContain("MSIGN_PIN", Environment);
        }
    }

    private sealed class ProbeDevice : ICardTransport
    {
        internal readonly List<byte[]> Commands = [];
        internal int Releases, Disposals;
        public string ReaderName => "Synthetic probe reader";
        public void BeginExclusive(bool required) => Assert.True(required);
        public void EndExclusive() => Releases++;
        public byte[] Transmit(byte[] command) { Commands.Add((byte[])command.Clone()); return [0x6A, 0x82]; }
        public bool PowerCycle() => throw new InvalidOperationException("A legacy probe must not cycle power");
        public void Dispose() => Disposals++;
    }

    [Fact]
    public void Reader_listing_and_probe_exports_are_usable_without_private_input()
    {
        var host = new Host();
        host.Cards.Readers = [new("Empty reader", false), new("Synthetic probe reader", true)];
        Assert.Equal(0, CliApp.Run(["readers"], host.Value()));
        Assert.Contains("Empty reader: empty", host.Out.ToString());
        Assert.Contains("Synthetic probe reader: card present", host.Out.ToString());
        using var files = new TestFiles();
        var output = Path.Combine(files.DirectoryPath, "probe.txt");
        var card = new ProbeDevice();
        host.Cards.Open = reader => { Assert.Equal(card.ReaderName, reader); return card; };
        Assert.Equal(0, CliApp.Run(["probe", "--reader", "Synthetic probe", "--out", output], host.Value()));
        var report = File.ReadAllText(output);
        Assert.StartsWith("app esemnbun-cli\neSemnBun device probe 1\n", report);
        Assert.Contains("result complete\n", report);
        Assert.EndsWith("power-cycle no\n", report);
        Assert.DoesNotContain(card.ReaderName, report);
        Assert.Equal(1, host.Cards.Connections);
        Assert.Equal(1, card.Releases);
        Assert.Equal(1, card.Disposals);
        Assert.All(card.Commands, command => Assert.Contains(command[1], new byte[] { 0xA4, 0xB0, 0xC0, 0xCA }));
        Assert.Equal(0, host.Prompts);
        Assert.Empty(host.Environment);
    }

    [Fact]
    public void Probe_prints_a_report_to_stdout_and_never_replaces_an_existing_export()
    {
        var host = new Host();
        host.Cards.Readers = [new("Synthetic probe reader", true)];
        host.Cards.Open = _ => new ProbeDevice();
        Assert.Equal(0, CliApp.Run(["probe"], host.Value()));
        Assert.Contains("# summary\n", host.Out.ToString());
        using var files = new TestFiles();
        var existing = files.Write("existing.txt", "keep this"u8.ToArray());
        var before = host.Cards.Connections;
        Assert.Equal(1, CliApp.Run(["probe", "--out", existing], host.Value()));
        Assert.Equal(before, host.Cards.Connections);
        Assert.Equal("keep this", File.ReadAllText(existing));
    }

    [Fact]
    public void Certificate_export_contains_the_live_DER_and_never_sends_a_PIN()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var devices = new List<LegacySigningTests.Eid>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { var card = new LegacySigningTests.Eid(signer); devices.Add(card); return card; });
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        var output = Path.Combine(files.DirectoryPath, "certificate.der");
        Assert.Equal(0, CliApp.Run(["cert", "--reader", LegacySigningTests.EidReader, "--out", output], host.Value(service: Service)));
        Assert.Equal(signer.Certificate, File.ReadAllBytes(output));
        Assert.Contains(Convert.ToHexString(SHA256.HashData(signer.Certificate)), host.Out.ToString(), StringComparison.OrdinalIgnoreCase);
        Assert.Contains("Holder:", host.Out.ToString());
        Assert.Contains("Issuer:", host.Out.ToString());
        Assert.Equal(0, devices.Sum(card => card.PinAttempts));
        Assert.Equal(0, host.Prompts + pki.TimestampRequests + signer.SignCalls);
    }

    [Fact]
    public void An_unmatched_signing_fingerprint_stops_before_PIN_use_or_output()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var input = files.Write("source.pdf", MinimalPdf());
        var output = Path.Combine(files.DirectoryPath, "result.pdf");
        var devices = new List<LegacySigningTests.Eid>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { var card = new LegacySigningTests.Eid(signer); devices.Add(card); return card; });
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        Assert.Equal(1, CliApp.Run(["sign", input, output, "--signing-certificate", new string('0', 64), "--pin-stdin"],
            host.Value("synthetic-unused\n", service: Service)));
        Assert.False(File.Exists(output));
        Assert.Equal(0, devices.Sum(card => card.PinAttempts));
        Assert.Equal(0, host.Prompts + signer.SignCalls + pki.TimestampRequests);
        Assert.Equal(MinimalPdf(), File.ReadAllBytes(input));
    }

    [Fact]
    public void Detached_XML_verification_distinguishes_missing_originals_from_modification_and_keeps_JSON_private()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var originals = Directory.CreateDirectory(Path.Combine(files.DirectoryPath, "originals")).FullName;
        var absent = Directory.CreateDirectory(Path.Combine(files.DirectoryPath, "absent")).FullName;
        var original = Path.Combine(originals, "private-document.txt");
        File.WriteAllBytes(original, "synthetic original"u8.ToArray());
        var xml = new XadesSigner(pki.Trust).Sign([original], XadesFormat.Bes, XadesPackaging.Detached,
            signer.Certificate, signer.Chain, signer.Sign);
        var signature = files.Write("signature.xml", xml);
        var missing = new Host();
        Assert.Equal(2, CliApp.Run(["verify", "--json", signature, absent], missing.Value()));
        using (var result = JsonDocument.Parse(missing.Out.ToString()))
        {
            var data = result.RootElement.GetProperty("data");
            Assert.Equal("incomplete", data.GetProperty("status").GetString());
            Assert.Equal(1, data.GetProperty("signatures")[0].GetProperty("missingDocumentCount").GetInt32());
        }
        var valid = new Host();
        Assert.Equal(0, CliApp.Run(["verify", "--json", signature, originals], valid.Value()));
        // Privacy checks run on decoded JSON strings so encoder escaping ('+', backslashes) cannot make them vacuous.
        var decoded = DecodedJsonText(valid.Out.ToString());
        Assert.NotEmpty(decoded);
        Assert.DoesNotContain(files.DirectoryPath, decoded);
        Assert.DoesNotContain("private-document", decoded);
        Assert.DoesNotContain(signer.PrivateCertificate.GetNameInfo(
            System.Security.Cryptography.X509Certificates.X509NameType.SimpleName, false), decoded);
        Assert.DoesNotContain(Convert.ToBase64String(signer.Certificate), decoded);
        File.WriteAllText(original, "changed synthetic original");
        var altered = new Host();
        Assert.Equal(2, CliApp.Run(["verify", signature, originals], altered.Value()));
        Assert.Contains("invalid", altered.Out.ToString());
        Assert.Contains("Content intact: False", altered.Out.ToString());
        missing.NoHardwareOrPrompts(); valid.NoHardwareOrPrompts(); altered.NoHardwareOrPrompts();
        Assert.Equal(0, pki.TimestampRequests);
    }

    /// <summary>Yields every decoded property name and string value in a JSON tree.</summary>
    private static IEnumerable<string> JsonStrings(JsonElement element)
    {
        if (element.ValueKind == JsonValueKind.String)
        {
            yield return element.GetString() ?? string.Empty;
        }
        else if (element.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in element.EnumerateArray())
            {
                foreach (var text in JsonStrings(item)) yield return text;
            }
        }
        else if (element.ValueKind == JsonValueKind.Object)
        {
            foreach (var property in element.EnumerateObject())
            {
                yield return property.Name;
                foreach (var text in JsonStrings(property.Value)) yield return text;
            }
        }
    }

    private static string DecodedJsonText(string json)
    {
        using var document = JsonDocument.Parse(json);
        return string.Join("\n", JsonStrings(document.RootElement));
    }

    [Theory]
    [InlineData("unknown.bin", "UNSUPPORTED")]
    [InlineData("missing.pdf", "INPUT_UNREADABLE")]
    public void JSON_verification_errors_are_fixed_and_do_not_echo_private_paths(string name, string code)
    {
        using var files = new TestFiles();
        var host = new Host();
        var input = Path.Combine(files.DirectoryPath, name);
        Assert.Equal(1, CliApp.Run(["verify", "--json", input], host.Value()));
        using var json = JsonDocument.Parse(host.Out.ToString());
        Assert.False(json.RootElement.GetProperty("ok").GetBoolean());
        Assert.Equal(code, json.RootElement.GetProperty("error").GetProperty("code").GetString());
        // Decoded JSON strings plus human stderr: independent of how the encoder spells path separators.
        var decoded = string.Join("\n", JsonStrings(json.RootElement)) + "\n" + host.Error.ToString();
        Assert.DoesNotContain(input, decoded);
        host.NoHardwareOrPrompts();
    }

    [Theory]
    [InlineData("0.95,0.1,0.3")]
    [InlineData("NaN,0.1")]
    [InlineData("0.1,Infinity")]
    [InlineData("0.1")]
    public void Invalid_stamp_geometry_never_reaches_a_reader(string position)
    {
        using var files = new TestFiles();
        var input = files.Write("source.pdf", MinimalPdf());
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["sign", input, output, "--stamp", "all", "--stamp-at", position, "--pin-stdin"], host.Value()));
        Assert.False(File.Exists(output));
        Assert.Equal(MinimalPdf(), File.ReadAllBytes(input));
        host.NoHardwareOrPrompts();
    }

    [Fact]
    public void A_stamped_signature_preserves_the_source_and_has_a_verified_CMS_and_appearance()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var original = MinimalPdf();
        var input = files.Write("source.pdf", original);
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () => new LegacySigningTests.Eid(signer));
        Assert.Equal(0, CliApp.Run(["sign", input, output, "--stamp", "last", "--stamp-at", "0.1,0.1,0.3",
            "--stamp-at-page", "1,0.2,0.2,0.3", "--stamp-emblem", "none", "--stamp-language", "en",
            "--stamp-no-app-name", "--reason", "Synthetic approval", "--pin-stdin"],
            host.Value("0000\n", service: Service)));
        var signed = File.ReadAllBytes(output);
        LegacySigningTests.VerifyPdf(original, signed, signer);
        Assert.Contains("/AP", Encoding.Latin1.GetString(signed));
        Assert.Contains("Synthetic approval", Encoding.Latin1.GetString(signed));
        Assert.Equal(original, File.ReadAllBytes(input));
        Assert.Equal(1, pki.TimestampRequests);
    }

    [Theory]
    [InlineData("--certificate", "--pin-stdin")]
    [InlineData("--password-stdin", "--card-public-key")]
    public void Protection_option_conflicts_do_not_touch_input_or_destination(string first, string second)
    {
        using var files = new TestFiles();
        var input = files.Write("source.bin", [1, 2, 3]);
        var output = Path.Combine(files.DirectoryPath, "new.p7m");
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["encrypt", input, output, first, second], host.Value()));
        Assert.False(File.Exists(output));
        Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(input));
        host.NoHardwareOrPrompts();
    }

    [Fact]
    public void Password_confirmation_mismatch_creates_no_output_and_does_not_echo_passwords()
    {
        using var files = new TestFiles();
        var input = files.Write("source.bin", [1, 2, 3]);
        var output = Path.Combine(files.DirectoryPath, "new.p7m");
        var host = new Host(); host.Replies.Enqueue("synthetic-secret-one"); host.Replies.Enqueue("synthetic-secret-two");
        Assert.Equal(1, CliApp.Run(["encrypt", input, output], host.Value(redirected: false)));
        Assert.Equal(2, host.Prompts);
        Assert.False(File.Exists(output));
        Assert.DoesNotContain("synthetic-secret", host.Out.ToString() + host.Error.ToString());
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections);
    }

    [Fact]
    public void Signing_only_certificate_encryption_requires_explicit_public_key_compatibility()
    {
        using var files = new TestFiles();
        var input = files.Write("source.bin", "synthetic plaintext"u8.ToArray());
        var certificate = Path.Combine(VectorFile.RepoRoot, "spec/vectors/encryption/test-signing-only.der");
        var strictOutput = Path.Combine(files.DirectoryPath, "strict.p7m");
        var compatibleOutput = Path.Combine(files.DirectoryPath, "compatible.p7m");
        var strict = new Host();
        Assert.Equal(1, CliApp.Run(["encrypt", input, strictOutput, "--certificate", certificate], strict.Value()));
        Assert.False(File.Exists(strictOutput));
        var compatible = new Host();
        Assert.Equal(0, CliApp.Run(["encrypt", input, compatibleOutput, "--certificate", certificate, "--card-public-key"], compatible.Value()));
        Assert.True(CertificateFileProtection.IsRecipientEnvelope(File.ReadAllBytes(compatibleOutput)));
        Assert.Equal("synthetic plaintext", File.ReadAllText(input));
        strict.NoHardwareOrPrompts(); compatible.NoHardwareOrPrompts();
    }

    [Fact]
    public void Removal_requires_its_separate_confirmation_and_preserves_the_file_when_omitted()
    {
        using var files = new TestFiles();
        var input = files.Write("retain.bin", [5, 6, 7]);
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["remove-file", input], host.Value()));
        Assert.Equal(new byte[] { 5, 6, 7 }, File.ReadAllBytes(input));
        host.NoHardwareOrPrompts();
    }
}
