using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.Xml;
using System.Text;
using System.Text.Json;
using System.Xml;
using MoldSign.Cli;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

internal sealed class RemainingCliHost
{
    internal sealed class Cards : ICardAccess
    {
        internal IReadOnlyList<SmartCardReaderInfo> Readers = [new(LegacySigningTests.EidReader, true)];
        internal int Lists, Connections;
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false) { Lists++; return Readers; }
        public ICardTransport Connect(string? reader) { Connections++; throw new InvalidOperationException("No physical transport permitted"); }
        public ICardTransport ConnectIdentity(string? reader) => Connect(reader);
    }
    internal readonly Cards Access = new();
    internal readonly StringWriter Out = new(), Error = new();
    internal readonly Dictionary<string, string> Environment = new(StringComparer.Ordinal);
    internal readonly List<string> EnvironmentReads = [], Prompts = [];
    internal readonly Queue<string?> Replies = new();
    internal CliHost Value(string input = "", bool redirected = true, Func<LegacySigningService>? service = null) => new()
    {
        In = new StringReader(input), Out = Out, Error = Error, Cards = Access,
        IsInputRedirected = () => redirected,
        GetEnvironmentVariable = name => { EnvironmentReads.Add(name); return Environment.GetValueOrDefault(name); },
        PromptHidden = prompt => { Prompts.Add(prompt); return Replies.Dequeue(); }, ServiceFactory = service
    };
    internal void NoPhysicalAccess() => Assert.Equal(0, Access.Connections);
}

public sealed class CliRemainingWorkflowTests
{
    // Use the framework's namespace context and canonicalizer, independently of XadesXml.Canonical.
    private static byte[] CanonicalSignatureValue(XmlElement value)
    {
        var document = new XmlDocument { PreserveWhitespace = true, XmlResolver = null };
        document.LoadXml(value.OuterXml);
        foreach (var binding in value.CreateNavigator()!.GetNamespacesInScope(XmlNamespaceScope.All))
        {
            if (binding.Key == "xml") continue;
            document.DocumentElement!.SetAttribute(binding.Key.Length == 0 ? "xmlns" : "xmlns:" + binding.Key, binding.Value);
        }
        var canonical = new XmlDsigC14NTransform();
        canonical.LoadInput(document);
        using var stream = (Stream)canonical.GetOutput(typeof(Stream));
        using var bytes = new MemoryStream();
        stream.CopyTo(bytes);
        return bytes.ToArray();
    }

    [Theory]
    [InlineData("help", "Usage:")]
    [InlineData("--version", "eSemnBun CLI")]
    [InlineData("capabilities", "Structured output: capabilities --json, verify --json")]
    public void Offline_discovery_is_usable_without_any_authorization(string command, string expected)
    {
        var host = new RemainingCliHost();
        Assert.Equal(0, CliApp.Run([command, "--verbose"], host.Value()));
        Assert.Contains(expected, host.Out.ToString());
        Assert.Contains("debug: exit=0", host.Error.ToString());
        Assert.Equal(0, host.Access.Lists); host.NoPhysicalAccess();
        Assert.Empty(host.Prompts); Assert.Empty(host.EnvironmentReads);
    }

    [Theory]
    [InlineData("capabilities", "unexpected")]
    [InlineData("capabilities", "--json", "--json")]
    public void Invalid_discovery_does_not_claim_success(params string[] args)
    {
        var host = new RemainingCliHost();
        Assert.Equal(1, CliApp.Run(args, host.Value()));
        if (args.Contains("--json"))
        {
            using var result = JsonDocument.Parse(host.Out.ToString());
            Assert.False(result.RootElement.GetProperty("ok").GetBoolean());
            Assert.Equal("INVALID_ARGUMENT", result.RootElement.GetProperty("error").GetProperty("code").GetString());
        }
        Assert.Equal(0, host.Access.Lists); host.NoPhysicalAccess(); Assert.Empty(host.EnvironmentReads);
    }

    [Theory]
    [InlineData("sign-hex", "00")]
    [InlineData("sign-hex", "zz")]
    [InlineData("cms-for-hash", "00")]
    [InlineData("cms-for-hash", "gggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggggg")]
    public void Invalid_raw_inputs_stop_before_certificate_discovery_or_PIN(string command, string value)
    {
        using var signer = new TestIdentity(); using var pki = new FakePki(signer);
        var opens = 0; var host = new RemainingCliHost();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { opens++; throw new InvalidOperationException("No card should open"); });
        var cli = host.Value("not-read\n", service: Service);
        Assert.Equal(1, CliApp.Run([command, value, "--pin-stdin"], cli));
        Assert.Equal((int)'n', cli.In.Peek());
        Assert.Equal(0, opens + host.Access.Lists + signer.SignCalls + pki.TimestampRequests);
        Assert.Empty(host.Out.ToString()); Assert.Empty(host.Prompts);
        Assert.DoesNotContain("MSIGN_PIN", host.EnvironmentReads); host.NoPhysicalAccess();
    }

    [Theory]
    [InlineData(CardErrorKind.WrongPin, 3, "Wrong PIN. No automatic retry.")]
    [InlineData(CardErrorKind.PinBlocked, 4, "PIN blocked")]
    [InlineData(CardErrorKind.NoReader, 5, "No smart-card reader")]
    [InlineData(CardErrorKind.NoCard, 5, "No card is present")]
    [InlineData(CardErrorKind.Network, 6, "timestamp or revocation")]
    [InlineData(CardErrorKind.CardChanged, 1, "card or certificate changed")]
    [InlineData(CardErrorKind.UnsupportedToken, 1, "Unsupported or disabled")]
    [InlineData(CardErrorKind.InvalidPinFormat, 1, "No PIN command was sent")]
    [InlineData(CardErrorKind.SmOutOfSync, 1, "Stop and reinsert")]
    [InlineData(CardErrorKind.CardStateStuck, 1, "Stop and reinsert")]
    [InlineData(CardErrorKind.Cancelled, 1, "Cancelled")]
    [InlineData(CardErrorKind.UnexpectedResponse, 1, "No automatic retry")]
    public void Command_failures_have_stable_exit_codes_sanitized_errors_and_no_retries(CardErrorKind kind, int exit, string message)
    {
        using var signer = new TestIdentity(); using var pki = new FakePki(signer);
        var host = new RemainingCliHost(); var opens = 0;
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { opens++; throw new CardException(kind, "PRIVATE middleware name/document/PIN data"); });
        Assert.Equal(exit, CliApp.Run(["sign-hex", Hex.Encode(DigestInfo.Sha256("sample"u8)), "--pin-stdin"], host.Value("unused\n", service: Service)));
        Assert.Equal(1, opens); Assert.Contains(message, host.Error.ToString());
        Assert.DoesNotContain("PRIVATE", host.Out.ToString() + host.Error.ToString());
        Assert.Empty(host.Out.ToString()); Assert.Empty(host.Prompts);
        Assert.Equal(0, signer.SignCalls + pki.TimestampRequests); host.NoPhysicalAccess();
    }

    [Fact]
    public void USB_certificate_listing_and_export_require_the_exact_full_selection_without_a_PIN()
    {
        using var signer = new TestIdentity(withSecond: true); using var pki = new FakePki(signer); using var files = new TestFiles();
        var devices = new List<SimulatedIDPrime>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { var device = new SimulatedIDPrime(signer); devices.Add(device); return device; });
        var host = new RemainingCliHost(); host.Access.Readers = [new(SimulatedIDPrime.Name, true)];
        string[] options = ["--safenet", "--reader", SimulatedIDPrime.Name];
        Assert.Equal(0, CliApp.Run(["cert", .. options], host.Value(service: Service)));
        Assert.Contains("Certificate 1 of 2", host.Out.ToString()); Assert.Contains("Certificate 2 of 2", host.Out.ToString());
        Assert.Contains("User PIN", host.Out.ToString()); Assert.Contains("Signature PIN", host.Out.ToString());
        var output = Path.Combine(files.DirectoryPath, "selected.der");
        Assert.Equal(1, CliApp.Run(["cert", "--out", output, .. options], host.Value(service: Service)));
        Assert.False(File.Exists(output));
        var fingerprint = Convert.ToHexStringLower(SHA256.HashData(signer.Second!.Certificate));
        var connections = devices.Count;
        Assert.Equal(1, CliApp.Run(["cert", "--out", output, "--signing-certificate", fingerprint[..^1], .. options], host.Value(service: Service)));
        Assert.False(File.Exists(output)); Assert.Equal(connections, devices.Count);
        Assert.Equal(0, CliApp.Run(["cert", "--out", output, "--signing-certificate", fingerprint, .. options], host.Value(service: Service)));
        Assert.Equal(signer.Second.Certificate, File.ReadAllBytes(output));
        Assert.Equal(0, devices.Sum(device => device.PinAttempts));
        Assert.Equal(0, signer.SignCalls + signer.Second.SignCalls + pki.TimestampRequests);
        Assert.Empty(host.Prompts); Assert.DoesNotContain("MSIGN_PIN", host.EnvironmentReads); host.NoPhysicalAccess();
    }

    [Theory]
    [InlineData("wrong", 3)]
    [InlineData("blocked", 4)]
    [InlineData("unknown", 1)]
    [InlineData("bad-signature", 1)]
    [InlineData("success", 0)]
    public void USB_raw_signing_binds_the_signature_PIN_role_and_never_retries(string outcome, int exit)
    {
        using var signer = new TestIdentity(withSecond: true); using var pki = new FakePki(signer);
        var devices = new List<SimulatedIDPrime>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        {
            var device = new SimulatedIDPrime(signer) { Blocked = outcome == "blocked", LosePinAnswer = outcome == "unknown", BadSignature = outcome == "bad-signature" };
            devices.Add(device); return device;
        });
        var host = new RemainingCliHost(); host.Access.Readers = [new(SimulatedIDPrime.Name, true)];
        host.Environment["MSIGN_PIN"] = "must-not-use-desktop-env";
        var info = DigestInfo.Sha256("explicit USB raw signature"u8);
        var fingerprint = Convert.ToHexString(SHA256.HashData(signer.Second!.Certificate));
        var pin = outcome == "wrong" ? "999999" : SimulatedIDPrime.SignaturePin;
        Assert.Equal(exit, CliApp.Run(["sign-hex", Hex.Encode(info), "--safenet", "--reader", SimulatedIDPrime.Name,
            "--signing-certificate", fingerprint, "--pin-stdin"], host.Value(pin + "\n", service: Service)));
        Assert.Equal(1, devices.Sum(device => device.PinAttempts));
        Assert.Equal((byte)0x83, Assert.Single(devices, device => device.PinAttempts != 0).PinReference);
        Assert.Equal(0, signer.SignCalls + pki.TimestampRequests);
        Assert.Equal(outcome is "success" or "bad-signature" ? 1 : 0, signer.Second.SignCalls);
        Assert.DoesNotContain("MSIGN_PIN", host.EnvironmentReads); Assert.Empty(host.Prompts);
        Assert.DoesNotContain(pin, host.Error.ToString());
        if (exit == 0)
        {
            var signature = Convert.FromHexString(host.Out.ToString().Trim());
            Assert.True(signer.Second.Key.VerifyData("explicit USB raw signature"u8, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
            Assert.False(signer.Key.VerifyData("explicit USB raw signature"u8, signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        }
        else Assert.Empty(host.Out.ToString());
        host.NoPhysicalAccess();
    }

    [Theory]
    [InlineData("substring")]
    [InlineData("wrong-case")]
    [InlineData("wrong-family")]
    public void USB_selection_never_falls_back_to_a_similar_reader_or_a_different_device_family(string selection)
    {
        using var signer = new TestIdentity(); using var pki = new FakePki(signer);
        var devices = new List<SimulatedIDPrime>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { var device = new SimulatedIDPrime(signer); devices.Add(device); return device; });
        var host = new RemainingCliHost(); host.Access.Readers = [new(SimulatedIDPrime.Name, true)];
        var reader = selection switch { "substring" => "IDPrime", "wrong-case" => SimulatedIDPrime.Name.ToLowerInvariant(), _ => SimulatedIDPrime.Name };
        var family = selection == "wrong-family" ? "--epass2003" : "--safenet";
        Assert.Equal(1, CliApp.Run(["cert", family, "--experimental-tokens", "--reader", reader], host.Value(service: Service)));
        Assert.Equal(selection == "wrong-family" ? 1 : 0, devices.Count);
        Assert.Equal(0, devices.Sum(device => device.PinAttempts));
        Assert.Empty(host.Out.ToString()); Assert.Empty(host.Prompts); host.NoPhysicalAccess();
    }

    [Theory]
    [InlineData("XAdES-T", "SHA-1")]
    [InlineData("XAdES-C", "SHA-256")]
    public void Explicit_XML_levels_emit_independently_verifiable_enveloping_signatures_and_local_timestamp_evidence(string level, string digest)
    {
        using var signer = new TestIdentity(); using var pki = new FakePki(signer); using var files = new TestFiles();
        var document = "conținut sintetic <&>"u8.ToArray(); var input = files.Write("original.txt", document);
        var output = Path.Combine(files.DirectoryPath, "signature.xml"); var host = new RemainingCliHost();
        var cards = new List<LegacySigningTests.Eid>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        { var card = new LegacySigningTests.Eid(signer); cards.Add(card); return card; });
        Assert.Equal(0, CliApp.Run(["xades", level, input, output, "--digest", digest, "--enveloping", "--pin-stdin"], host.Value("0000\n", service: Service)));
        var xml = XadesXml.Parse(File.ReadAllBytes(output));
        var signed = new SignedXml(xml); signed.LoadXml(xml.DocumentElement!); Assert.True(signed.CheckSignature(signer.Key));
        Assert.Equal(digest == "SHA-1" ? SignedXml.XmlDsigRSASHA1Url : SignedXml.XmlDsigRSASHA256Url, signed.SignedInfo!.SignatureMethod);
        var payload = xml.DocumentElement!.ChildNodes.OfType<XmlElement>().Single(element => element.HasAttribute("Encoding"));
        Assert.Equal(document, Convert.FromBase64String(payload.InnerText));
        var timestamp = new SignedCms(); timestamp.Decode(Convert.FromBase64String(xml.GetElementsByTagName("EncapsulatedTimeStamp", XadesXml.Xades)[0]!.InnerText));
        timestamp.CheckSignature(true);
        Assert.True(Rfc3161TimestampTokenInfo.TryDecode(timestamp.ContentInfo.Content, out var token, out var consumed));
        Assert.Equal(timestamp.ContentInfo.Content.Length, consumed);
        Assert.Equal("2.16.840.1.101.3.4.2.1", token.HashAlgorithmId.Value);
        var value = Assert.Single(xml.GetElementsByTagName("SignatureValue", SignedXml.XmlDsigNamespaceUrl).Cast<XmlElement>());
        Assert.Equal(SHA256.HashData(CanonicalSignatureValue(value)), token.GetMessageHash().ToArray());
        foreach (var name in new[] { "CompleteCertificateRefs", "CompleteRevocationRefs" })
            Assert.Equal(level == "XAdES-C" ? 1 : 0, xml.GetElementsByTagName(name, XadesXml.Xades).Count);
        Assert.Equal(1, pki.TimestampRequests); Assert.Equal(level == "XAdES-C" ? 2 : 0, pki.CrlRequests);
        Assert.Equal(level == "XAdES-C" ? 1 : 0, pki.OcspRequests);
        Assert.Equal(1, cards.Sum(card => card.PinAttempts)); Assert.Equal(1, signer.SignCalls);
        Assert.Equal(document, File.ReadAllBytes(input));
        payload.InnerText = Convert.ToBase64String("changed"u8);
        var tampered = new SignedXml(xml); tampered.LoadXml(xml.DocumentElement!); Assert.False(tampered.CheckSignature(signer.Key));
        host.NoPhysicalAccess();
    }

    [Fact]
    public void Diagnostic_resume_trim_and_closed_fields_keep_complete_JSON_records()
    {
        using var files = new TestFiles(); var path = Path.Combine(files.DirectoryPath, "diagnostic.jsonl");
        const string prior = "{\"e\":\"log.start\",\"schema\":1}\n";
        const string row = "{\"e\":\"cli.command\",\"command\":\"readers\"}\n";
        var text = new StringBuilder(prior);
        while (text.Length + row.Length < (1 << 20) - 32) text.Append(row);
        File.WriteAllText(path, text.ToString(), new UTF8Encoding(false));
        using (var log = new CliDiagnostic(path)) { log.Command("private filename / PIN"); log.Exit(0); }
        var rows = File.ReadAllLines(path).Select(line => JsonDocument.Parse(line)).ToArray();
        try
        {
            Assert.Equal("log.trimmed", rows[0].RootElement.GetProperty("e").GetString());
            Assert.Equal("cli.exit", rows[^1].RootElement.GetProperty("e").GetString());
            Assert.Equal(0, rows[^1].RootElement.GetProperty("code").GetInt32());
            Assert.Contains(rows, row => row.RootElement.TryGetProperty("command", out var code) && code.GetString() == "invalid");
        }
        finally { foreach (var rowDocument in rows) rowDocument.Dispose(); }
        Assert.True(new FileInfo(path).Length < 1 << 20);
        Assert.DoesNotContain("private filename", File.ReadAllText(path));
        var before = File.ReadAllBytes(path);
        using (var resumed = new CliDiagnostic(path)) resumed.Exit(5);
        Assert.True(File.ReadAllBytes(path).AsSpan(0, before.Length).SequenceEqual(before));
        using var last = JsonDocument.Parse(File.ReadLines(path).Last());
        Assert.Equal("cli.exit", last.RootElement.GetProperty("e").GetString());
        Assert.Equal(5, last.RootElement.GetProperty("code").GetInt32());
    }

    [Theory]
    [InlineData("no newline")]
    [InlineData("invalid json\n")]
    [InlineData("{\"e\":\"unrelated\"}\n")]
    [InlineData("{\"e\":4}\n")]
    [InlineData("{\"other\":true}\n")]
    public void Unrelated_diagnostic_destinations_are_never_appended_or_logged(string existing)
    {
        using var files = new TestFiles(); var path = files.Write("not-a-log", Encoding.UTF8.GetBytes(existing));
        var host = new RemainingCliHost();
        Assert.Equal(1, CliApp.Run(["readers", "--diagnostic-log", path], host.Value()));
        Assert.Equal(existing, File.ReadAllText(path));
        Assert.Empty(host.Out.ToString()); Assert.Equal(0, host.Access.Lists); host.NoPhysicalAccess();
        Assert.DoesNotContain(existing, host.Error.ToString()); Assert.DoesNotContain(path, host.Error.ToString());
    }
}
