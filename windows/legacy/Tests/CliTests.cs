using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Cli;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class CliTests
{
    private sealed class Cards : ICardAccess
    {
        internal int Lists, Connections;
        internal IReadOnlyList<SmartCardReaderInfo> Readers = [];
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false) { Lists++; return Readers; }
        public ICardTransport Connect(string? reader) { Connections++; throw new InvalidOperationException("Unexpected card access"); }
        public ICardTransport ConnectIdentity(string? reader) => Connect(reader);
    }

    private sealed class Host
    {
        internal readonly StringWriter Out = new(), Error = new();
        internal readonly Cards Cards = new();
        internal readonly List<string> EnvironmentLookups = [];
        internal int Prompts;
        internal CliHost Value(string input = "", bool redirected = true, string? pin = null,
            Func<LegacySigningService>? service = null) => new()
        {
            In = new StringReader(input), Out = Out, Error = Error, Cards = Cards,
            IsInputRedirected = () => redirected,
            GetEnvironmentVariable = name => { EnvironmentLookups.Add(name); return name == "MSIGN_PIN" ? pin : null; },
            PromptHidden = _ => { Prompts++; return pin; }, ServiceFactory = service
        };
    }

    [Fact]
    public void Discovery_is_offline_and_does_not_reuse_desktop_phone_or_saved_PIN()
    {
        var host = new Host();
        Assert.Equal(0, CliApp.Run(["capabilities", "--json"], host.Value()));
        using var json = JsonDocument.Parse(host.Out.ToString());
        var data = json.RootElement.GetProperty("data");
        Assert.Equal("windows", data.GetProperty("platform").GetString());
        Assert.False(data.GetProperty("mcpServerAvailable").GetBoolean());
        Assert.Equal(["card-reader"], data.GetProperty("signingMethods").EnumerateArray().Select(v => v.GetString()));
        Assert.Contains("card", data.GetProperty("commands").EnumerateArray().Select(v => v.GetString()));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
        Assert.Empty(host.EnvironmentLookups);
    }

    [Theory]
    [InlineData("--pin=DO-NOT-PRINT-THIS")]
    [InlineData("--use-saved-pin")]
    [InlineData("--remember-pin")]
    public void Private_input_is_never_read_from_argv_or_the_desktop_profile(string flag)
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["sign", "input.pdf", flag], host.Value()));
        Assert.DoesNotContain("DO-NOT-PRINT-THIS", host.Error.ToString());
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
        Assert.Empty(host.EnvironmentLookups);
    }

    [Theory]
    [InlineData("phone")]
    [InlineData("mcp")]
    [InlineData("server")]
    public void Desktop_features_are_not_falsely_offered_as_cli_commands(string command)
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run([command], host.Value()));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
    }

    [Fact]
    public void Unsupported_json_is_rejected_before_reader_and_PIN_access()
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["sign", "input.pdf", "--json"], host.Value()));
        using var json = JsonDocument.Parse(host.Out.ToString());
        Assert.Equal("UNSUPPORTED", json.RootElement.GetProperty("error").GetProperty("code").GetString());
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
    }

    [Theory]
    [InlineData("--safenet")]
    [InlineData("--epass2003")]
    [InlineData("--safenet-client")]
    [InlineData("--cryptomate-client")]
    public void Explicit_SHA1_is_refused_for_SHA256_only_tokens_before_hardware(string selector)
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["xades", "XAdES-BES", "input.txt", "output.xml", "--digest", "SHA-1",
            "--experimental-tokens", selector, "--reader", "fixture", "--signing-certificate", new string('A', 64)], host.Value()));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
    }

    [Fact]
    public void A_certificate_command_never_reads_a_PIN()
    {
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["cert", "--pin-stdin"], host.Value("1234\n")));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
        Assert.DoesNotContain("MSIGN_PIN", host.EnvironmentLookups);
    }

    [Fact]
    public void Usb_PIN_input_ignores_the_eID_environment_variable()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        var service = LegacySigningTests.Service(signer, pki, () => new SimulatedIDPrime(signer));
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var options = CliOptions.Parse(["sign", "input.pdf", "--experimental-tokens", "--safenet", "--reader",
            SimulatedIDPrime.Name, "--signing-certificate", selected.Sha256, "--pin-stdin"]);
        var host = new Host();
        Assert.Equal(SimulatedIDPrime.UserPin, PinSource.Obtain(host.Value(SimulatedIDPrime.UserPin + "\n", pin: "not-the-token-PIN"), options, selected));
        Assert.Empty(host.EnvironmentLookups);
    }

    [Fact]
    public void No_reader_has_the_contract_exit_code()
    {
        var host = new Host();
        Assert.Equal(5, CliApp.Run(["readers"], host.Value()));
        Assert.Equal(1, host.Cards.Lists);
        Assert.Equal(0, host.Cards.Connections + host.Prompts);
    }

    [Fact]
    public void An_existing_export_is_rejected_before_card_access()
    {
        using var files = new TestFiles();
        var file = files.Write("existing.der", [1, 2, 3]);
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["cert", "--out", file], host.Value()));
        Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(file));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
    }

    [Fact]
    public void Hidden_input_handles_editing_and_cancellation_without_echo()
    {
        var output = new StringWriter();
        var keys = new Queue<ConsoleKeyInfo>(new[] {
            new ConsoleKeyInfo('1', ConsoleKey.D1, false, false, false),
            new ConsoleKeyInfo('2', ConsoleKey.D2, false, false, false),
            new ConsoleKeyInfo('\b', ConsoleKey.Backspace, false, false, false),
            new ConsoleKeyInfo('3', ConsoleKey.D3, false, false, false),
            new ConsoleKeyInfo('\r', ConsoleKey.Enter, false, false, false)
        });
        Assert.Equal("13", CliHost.ReadHidden("PIN: ", output, keys.Dequeue));
        Assert.DoesNotContain("13", output.ToString());
        Assert.Null(CliHost.ReadHidden("PIN: ", output, () => new ConsoleKeyInfo('\0', ConsoleKey.Escape, false, false, false)));
    }

    [Fact]
    public void Offline_json_verification_omits_private_identity_and_file_paths()
    {
        using var files = new TestFiles();
        var file = files.Write("private-name.pdf", MinimalPdf());
        var host = new Host();
        Assert.Equal(2, CliApp.Run(["verify", "--json", file], host.Value()));
        using var json = JsonDocument.Parse(host.Out.ToString());
        Assert.Equal("no_recognized_signature", json.RootElement.GetProperty("data").GetProperty("status").GetString());
        Assert.DoesNotContain("private-name", host.Out.ToString());
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
        Assert.Empty(host.EnvironmentLookups);
    }

    [Fact]
    public void Verification_refuses_symlinks_and_does_not_open_a_reader()
    {
        using var files = new TestFiles();
        var original = files.Write("original.pdf", MinimalPdf());
        var link = Path.Combine(files.DirectoryPath, "link.pdf");
        File.CreateSymbolicLink(link, original);
        var host = new Host();
        Assert.Equal(1, CliApp.Run(["verify", "--json", link], host.Value()));
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections);
    }

    [Fact]
    public void Cli_signs_one_frozen_pdf_with_one_manual_PIN_and_fresh_timestamp()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var original = MinimalPdf();
        var input = files.Write("input.pdf", original);
        var output = Path.Combine(files.DirectoryPath, "output.pdf");
        var cards = new List<LegacySigningTests.Eid>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        {
            var card = new LegacySigningTests.Eid(signer); cards.Add(card); return card;
        });
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        Assert.Equal(0, CliApp.Run(["sign", input, output, "--pin-stdin", "--verbose"],
            host.Value(new string('0', 4) + "\n", service: Service)));
        Assert.Equal(1, cards.Sum(c => c.PinAttempts));
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.DoesNotContain(new string('0', 4), host.Error.ToString());
        Assert.DoesNotContain("MSIGN_PIN", host.EnvironmentLookups);
        LegacySigningTests.VerifyPdf(original, File.ReadAllBytes(output), signer);
    }

    [Theory]
    [InlineData("SHA-256")]
    [InlineData("SHA-1")]
    public void Cli_respects_an_explicit_xml_digest_without_changing_it(string algorithm)
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var input = files.Write("input.txt", "synthetic document"u8.ToArray());
        var output = Path.Combine(files.DirectoryPath, "output.xml");
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () => new LegacySigningTests.Eid(signer));
        Assert.Equal(0, CliApp.Run(["xades", "XAdES-BES", input, output, "--digest", algorithm, "--pin-stdin", "--enveloping"],
            host.Value(new string('0', 4) + "\n", service: Service)));
        var xml = Encoding.UTF8.GetString(File.ReadAllBytes(output));
        Assert.Contains(algorithm == "SHA-1" ? "rsa-sha1" : "rsa-sha256", xml);
        var report = Assert.Single(LegacyVerification.VerifyFile(output));
        Assert.True(report.SignatureValid && report.ContentIntact, report.Notes);
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(0, pki.TimestampRequests);
    }

    [Fact]
    public void Password_protection_roundtrips_without_any_card_or_PIN_access()
    {
        using var files = new TestFiles();
        var bytes = "synthetic content"u8.ToArray();
        var input = files.Write("input.txt", bytes);
        var encrypted = Path.Combine(files.DirectoryPath, "encrypted.p7m");
        var restored = Path.Combine(files.DirectoryPath, "restored.txt");
        var host = new Host();
        Assert.Equal(0, CliApp.Run(["encrypt", input, encrypted, "--password-stdin", "--silent"], host.Value("synthetic-password\n")));
        Assert.Equal(0, CliApp.Run(["decrypt", encrypted, restored, "--password-stdin", "--silent"], host.Value("synthetic-password\n")));
        Assert.Equal(bytes, File.ReadAllBytes(restored));
        Assert.Contains("does not authenticate", host.Error.ToString());
        Assert.Equal(0, host.Cards.Lists + host.Cards.Connections + host.Prompts);
        Assert.Empty(host.EnvironmentLookups);
    }

    [Fact]
    public void Raw_signature_uses_one_bound_certificate_and_one_PIN_command()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        var cards = new List<LegacySigningTests.Eid>();
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () =>
        {
            var card = new LegacySigningTests.Eid(signer); cards.Add(card); return card;
        });
        var info = DigestInfo.Sha256("synthetic raw data"u8.ToArray());
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        Assert.Equal(0, CliApp.Run(["sign-hex", Hex.Encode(info), "--pin-stdin"],
            host.Value(new string('0', 4) + "\n", service: Service)));
        var signature = Hex.Decode(host.Out.ToString().Trim());
        Assert.True(MoldSign.Core.PhoneSigner.PhoneSignerDigestPolicy.Verify(signature, info, signer.Certificate));
        Assert.Equal(1, cards.Sum(c => c.PinAttempts));
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(0, pki.TimestampRequests);
    }

    [Fact]
    public void Detached_CMS_carries_the_selected_certificate_and_signature_timestamp()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        LegacySigningService Service() => LegacySigningTests.Service(signer, pki, () => new LegacySigningTests.Eid(signer));
        var content = "synthetic CMS content"u8.ToArray();
        var host = new Host(); host.Cards.Readers = [new(LegacySigningTests.EidReader, true)];
        Assert.Equal(0, CliApp.Run(["cms-for-hash", Hex.Encode(SHA256.HashData(content)), "--pin-stdin"],
            host.Value(new string('0', 4) + "\n", service: Service)));
        var lines = host.Out.ToString().Split('\n');
        var certificate = Hex.Decode(Assert.Single(lines, l => l.StartsWith("CMS_CERT:", StringComparison.Ordinal)).Substring(9).Trim());
        var cms = Hex.Decode(Assert.Single(lines, l => l.StartsWith("CMS_HEX:", StringComparison.Ordinal)).Substring(8).Trim());
        Assert.Equal(signer.Certificate, certificate);
        var signed = new System.Security.Cryptography.Pkcs.SignedCms(new System.Security.Cryptography.Pkcs.ContentInfo(content), true);
        signed.Decode(cms); signed.CheckSignature(true);
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
    }

    [Fact]
    public void Diagnostic_log_is_schema_1_JSON_lines_without_paths_or_identity()
    {
        using var files = new TestFiles();
        var log = Path.Combine(files.DirectoryPath, "diagnostic.jsonl");
        var host = new Host();
        Assert.Equal(5, CliApp.Run(["readers", "--diagnostic-log", log], host.Value()));
        var lines = File.ReadAllLines(log);
        Assert.True(lines.Length >= 3);
        foreach (var line in lines)
        {
            using var json = JsonDocument.Parse(line);
            Assert.True(json.RootElement.TryGetProperty("t", out _));
            Assert.True(json.RootElement.TryGetProperty("e", out _));
            Assert.DoesNotContain("diagnostic.jsonl", line);
            Assert.DoesNotContain(files.DirectoryPath, line);
            Assert.False(json.RootElement.TryGetProperty("pin", out _));
            Assert.False(json.RootElement.TryGetProperty("reader", out _));
        }
    }

    [Theory]
    [InlineData(CardErrorKind.WrongPin, 3)]
    [InlineData(CardErrorKind.PinBlocked, 4)]
    [InlineData(CardErrorKind.NoReader, 5)]
    [InlineData(CardErrorKind.NoCard, 5)]
    [InlineData(CardErrorKind.Network, 6)]
    public void Error_exit_codes_remain_stable(CardErrorKind kind, int expected) =>
        Assert.Equal(expected, ExitCodes.For(new CardException(kind, "fixture")));
}
