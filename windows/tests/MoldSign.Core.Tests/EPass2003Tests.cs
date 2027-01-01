using System.Security.Cryptography;
using MoldSign.Cli;
using System.Text.Json;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class EPass2003Tests
{
    private static readonly JsonElement Vectors = JsonDocument.Parse(
        File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "epass2003.json"))).RootElement;
    private static byte[] Bytes(string field) => Hex.Decode(Vectors.GetProperty(field).GetString()!);
    internal static string SyntheticPin => Vectors.GetProperty("syntheticPIN").GetString()!;

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Shared_vectors_cover_handshake_both_directions_and_tamper_detection(bool tdea)
    {
        var cipher = tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128;
        var vectors = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors",
            tdea ? "epass2003-tdea.json" : "epass2003.json"))).RootElement;
        byte[] Bytes(string field) => Hex.Decode(vectors.GetProperty(field).GetString()!);
        var host = Bytes("host");
        var response = Bytes("initializeResponse");
        var invalid = response.ToArray();
        invalid[21] ^= 1;
        Assert.Throws<CardException>(() => EPass2003Channel.Handshake(host, invalid, cipher));
        var (command, key) = EPass2003Channel.Handshake(host, response, cipher);
        Assert.Equal(Bytes("authenticate"), command);
        byte[] counter = [.. command[^8..], .. new byte[EPass2003Crypto.BlockSize(cipher) - 8]];

        void Check(string name, string header, byte[] input, ushort? le, byte[] output)
        {
            var pair = vectors.GetProperty(name);
            counter[^1]++;
            var actual = EPass2003Channel.Wrap(Hex.Decode(header), input, le, key, counter, cipher);
            Assert.Equal(Hex.Decode(pair.GetProperty("command").GetString()!), actual);
            var reply = Hex.Decode(pair.GetProperty("reply").GetString()!);
            Assert.Equal(output, EPass2003Channel.Unwrap(reply, key, counter, cipher));
            foreach (var index in new[] { 0, reply.Length - 3, reply.Length - 1 })
            {
                var modified = reply.ToArray();
                modified[index] ^= 1;
                Assert.Throws<CardException>(() => EPass2003Channel.Unwrap(modified, key, counter, cipher));
            }
            Assert.Throws<CardException>(() => EPass2003Channel.Unwrap(reply[^2..], key, counter, cipher));
        }

        Check("select", "0CA40000", [0x20, 3], 0,
            Hex.Decode("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"));
        var challenge = Hex.Decode("0011223344556677");
        Check("challenge", "0C840000", [], 8, challenge);
        Check("external", "0C820181", EPass2003Crypto.Answer(challenge, SyntheticPin), null, []);
        Check("mse", "0C2241B8", Hex.Decode("8001848102A020"), null, []);
        Check("pso", "0C2A8086", EPass2003Card.SignatureBlock(Bytes("digestInfo")), 0,
            Enumerable.Range(0, 256).Select(i => (byte)i).ToArray());
        Check("pinChange", "8CE50401", [0x77, .. EPass2003Crypto.PinHash("12345678")], null, []);
    }

    [Fact]
    public void Large_reads_and_signature_use_consistent_apdu_lengths()
    {
        foreach (var cipher in new[] { EPass2003Cipher.Aes128, EPass2003Cipher.Tdea })
        {
            var key = Enumerable.Range(1, 16).Select(value => (byte)value).ToArray();
            var counter = new byte[EPass2003Crypto.BlockSize(cipher)];
            foreach (ushort le in new ushort[] { 255, 256, 0x738 })
            {
                var command = EPass2003Channel.Wrap(Hex.Decode("0CB00000"), [], le, key, counter, cipher);
                if (le == 255)
                {
                    Assert.Equal(19, command.Length);
                    Assert.Equal(Hex.Decode("0CB000000D9701FF"), command[..8]);
                    Assert.Equal(255, command[^1]);
                }
                else
                {
                    Assert.Equal(23, command.Length);
                    Assert.Equal(Hex.Decode("0CB0000000000E9702"), command[..9]);
                    Assert.Equal(new byte[] { (byte)(le >> 8), (byte)le }, command[9..11]);
                    Assert.Equal(command[9..11], command[^2..]);
                }
            }
            var signature = EPass2003Channel.Wrap(Hex.Decode("0C2A8086"), new byte[256], 0, key, counter, cipher);
            Assert.Equal(0, signature[4]);
            var length = signature[5] * 256 + signature[6];
            Assert.Equal(7 + length + 2, signature.Length);
            Assert.Equal(new byte[] { 0, 0 }, signature[^2..]);
        }
    }

    [Fact]
    public void Rejects_non_printable_or_invalid_length_pin_challenge_and_raw_signing_blocks()
    {
        foreach (var pin in new[] { "", "abc", new string('x', 17), "12\n34", "testé" })
        {
            Assert.False(EPass2003Card.IsValidPin(pin));
            Assert.Throws<CardException>(() => EPass2003Crypto.Answer(new byte[8], pin));
        }
        Assert.True(EPass2003Card.IsValidPin(SyntheticPin));
        Assert.True(EPass2003Card.IsValidPin(new string('A', 16)));
        Assert.Throws<CardException>(() => EPass2003Crypto.Answer(new byte[7], SyntheticPin));
        foreach (var input in new[] { new byte[256], new byte[51], new byte[35] })
            Assert.Throws<CardException>(() => EPass2003Card.SignatureBlock(input));
    }

    [Theory]
    [InlineData("wrong")]
    [InlineData("lost")]
    [InlineData("mac")]
    public void Tdea_login_failure_never_retries_or_power_cycles(string failure)
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedEPass2003(identity, EPass2003Cipher.Tdea)
        {
            LosePinResponse = failure == "lost",
        };
        var card = Open(token, identity);
        token.TamperMacOn = failure == "mac" ? "0C820181" : null;
        Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), failure == "wrong" ? "wrong" : SyntheticPin, identity.Certificate));
        Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), SyntheticPin, identity.Certificate));
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(0, identity.SignCalls + token.PowerCycles);
    }

    private static byte[] Certificate(string name = "test-signing-only.der") =>
        File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "encryption", name));

    [Fact]
    public void Discovery_only_reads_metadata_and_rejects_unsafe_directories_before_following_references()
    {
        var der = Certificate();
        var fixture = new EPass2003Files(der);
        var table = fixture.Directory();
        table[90] = 0x40;
        table[91] = 0x24;
        table[120] = table[121] = 0xFF;
        var reads = new List<ushort>();
        var objects = EPass2003Objects.Load(table, (file, length) =>
        {
            reads.Add(file);
            Assert.Equal(length, fixture.Files[file].Length);
            return fixture.Files[file];
        });
        Assert.Equal(der, objects.Certificate);
        Assert.Equal(0xA020, objects.PrivateHandle);
        Assert.Equal(new ushort[] { 0x2480, 0x24A0, 0x24C0 }, reads.Order());
        var duplicate = table.ToArray();
        table[..30].CopyTo(duplicate, 90);
        var second = duplicate.ToArray();
        second[90] = 0xE0;
        second[109] = (byte)'2';
        var badId = table.ToArray();
        badId[1] = 0x80;
        var badName = table.ToArray();
        badName[12] = (byte)'c';
        var oversized = table.ToArray();
        oversized.AsSpan(26, 4).Fill(0xFF);
        var truncated = table.ToArray();
        truncated[29] = 0;
        foreach (var directory in new[] { duplicate, second, badId, badName, oversized, truncated, table[..^1] })
            Assert.Throws<CardException>(() => EPass2003Objects.Load(directory, (_, _) =>
                throw new InvalidOperationException("Unsafe directory led to a file read")));
    }

    [Fact]
    public void Attribute_streams_must_be_complete_unique_and_agree_with_the_signing_certificate()
    {
        static void Reject(EPass2003Files files) =>
            Assert.Throws<CardException>(() => EPass2003Objects.Load(files.Directory(), (file, _) => files.Files[file]));
        var der = Certificate();
        var valid = new EPass2003Files(der);
        Assert.Throws<CardException>(() => EPass2003Objects.Load(valid.Directory(), (file, _) => valid.Files[file][..^1]));
        foreach (var extra in new[] { "00", "00010000FFFFFFFF", "080100000100000001" })
        {
            var files = new EPass2003Files(der);
            files.Files[0x24A0] = [.. files.Files[0x24A0], .. Hex.Decode(extra)];
            Reject(files);
        }
        (ushort File, string Marker)[] changes =
        [
            (0x24C0, "000000000400000001"), (0x24A0, "020100001400000001"), // class, CKA_ID
            (0x24A0, "080100000100000001"), (0x24A0, "020200000100000000"), // sign, always authenticate
            (0x24A0, "20A00000"), (0x2480, "00800000"), (0x2480, "2201000003000000010001"),
        ];
        foreach (var (file, marker) in changes)
        {
            var files = new EPass2003Files(der);
            var pattern = Hex.Decode(marker);
            var offset = files.Files[file].AsSpan().IndexOf(pattern);
            Assert.True(offset >= 0);
            files.Files[file][offset + pattern.Length - 1] ^= 1;
            Reject(files);
        }
        // Matching metadata on the two keys does not override the public key in the certificate.
        foreach (var file in new ushort[] { 0x2480, 0x24A0 })
        {
            var offset = valid.Files[file].AsSpan().IndexOf(Hex.Decode("2001000000010000"));
            Assert.True(offset >= 0);
            valid.Files[file][offset + 9] ^= 1;
        }
        Reject(valid);
        Reject(new EPass2003Files(Certificate("test-recipient.der")));
    }

    private static EPass2003Card Open(SimulatedEPass2003 token, TestIdentity identity) =>
        new(token, true, identity.Chain[0], identity.Chain[1]);

    private static SigningService Service(SimulatedEPass2003 token, TestIdentity identity, FakePki pki) =>
        Service(() => token, identity, pki);

    internal static SigningService Service(Func<SimulatedEPass2003> connect, TestIdentity identity, FakePki pki) =>
        new(connect, pki.Trust)
        {
            ExperimentalTokens = true,
            RequiredEPass2003Reader = SimulatedEPass2003.Name,
            OpenEPass2003 = (transport, enabled) => new EPass2003Card(transport, enabled, identity.Chain[0], identity.Chain[1]),
        };

    [Theory]
    [InlineData("SHA-1", false)]
    [InlineData("SHA-1", true)]
    [InlineData("SHA-256", false)]
    [InlineData("SHA-256", true)]
    public void Signing_service_signs_detached_xml_after_consent_in_a_separate_transaction(string algorithm, bool tdea)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var token = new SimulatedEPass2003(identity, tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128);
        var service = Service(token, identity, pki);
        var input = files.Write("document.txt", "synthetic document"u8.ToArray());
        var output = Path.Combine(files.DirectoryPath, "signed.xml");
        var consents = 0;
        service.SignXades([input], XadesFormat.Bes, XadesPackaging.Detached, output, request =>
        {
            Assert.True(request.Certificate.IsEPass2003);
            Assert.Equal(identity.Certificate, request.Certificate.Der);
            Assert.False(token.Exclusive);
            Assert.Equal(0, token.PinAttempts);
            consents++;
            return ConsentResult.WithPin(SyntheticPin);
        }, reader: token.ReaderName, expectedCertificateSha1: CertificateSummary.FromDer(identity.Certificate).Sha1,
           digestAlgorithm: algorithm);
        var report = Assert.Single(service.Verify(output, [input]));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Equal(1, consents);
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(1, token.Unpowers);
        Assert.True(token.Disposed);
    }

    [Theory]
    [InlineData("cancel", CardErrorKind.Cancelled)]
    [InlineData("disabled", CardErrorKind.UnsupportedToken)]
    [InlineData("wrong-certificate", CardErrorKind.CardChanged)]
    [InlineData("changed-during-consent", CardErrorKind.CardChanged)]
    [InlineData("malformed-digest", CardErrorKind.Format)]
    public void Service_requires_consent_matching_identity_and_enabled_setting_before_login(string scenario,
        CardErrorKind expected)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var token = new SimulatedEPass2003(identity);
        var service = Service(token, identity, pki);
        var info = scenario == "malformed-digest" ? new byte[256] : Bytes("digestInfo");
        var sha1 = scenario == "wrong-certificate" ? new string('0', 40) : null;
        var error = Assert.Throws<CardException>(() => service.SignDigestInfo(info, request =>
        {
            Assert.True(request.Certificate.IsEPass2003);
            Assert.False(token.Exclusive);
            if (scenario == "cancel") return ConsentResult.Cancelled;
            if (scenario == "changed-during-consent") request.Certificate.Der[^1] ^= 1;
            else
            {
                Assert.Equal("disabled", scenario);
                service.NativeTokensEnabled = false;
            }
            return ConsentResult.WithPin(SyntheticPin);
        }, reader: token.ReaderName, expectedCertificateSha1: sha1));
        Assert.Equal(expected, error.Kind);
        Assert.Equal(0, token.PinAttempts);
        Assert.True(token.Disposed);
        Assert.Equal(1, token.Transactions);
    }

    [Fact]
    public void Explicit_reader_and_disabled_or_unrelated_operations_send_no_commands()
    {
        using var identity = new TestIdentity();
        using var disabled = new SimulatedEPass2003(identity);
        using var other = new SimulatedEPass2003(identity);
        using var similar = new SimulatedEPass2003(identity);
        using var encryption = new SimulatedEPass2003(identity);
        var disabledService = new SigningService(() => disabled) { NativeTokensEnabled = false };
        var wrongReader = new SigningService(() => other) { ExperimentalTokens = true, RequiredEPass2003Reader = "Simulated" };
        var wallet = new SigningService(() => similar) { ExperimentalTokens = true };
        var encryptService = new SigningService(() => encryption) { ExperimentalTokens = true };
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => disabledService.Certificate()).Kind);
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => wrongReader.Certificate()).Kind);
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => wallet.Certificates("Simulated")).Kind);
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => encryptService.EncryptionIdentities()).Kind);
        Assert.Equal(0, disabled.Calls + other.Calls + similar.Calls + encryption.Calls);
    }

    [Fact]
    public void Cli_binds_the_token_to_its_reader_and_fingerprint_before_asking_for_a_pin()
    {
        var summary = CertificateSummary.FromDer(Certificate()) with { IsEPass2003 = true };
        var fingerprint = Convert.ToHexString(SHA256.HashData(summary.Der));
        var request = new ConsentRequest { Format = "PAdES-T", Documents = [], Requester = "CLI", Certificate = summary };
        var prompts = 0;
        var host = new CliHost
        {
            In = TextReader.Null, Out = TextWriter.Null, Error = TextWriter.Null,
            IsInputRedirected = () => false, GetEnvironmentVariable = _ => throw new InvalidOperationException("Unexpected environment lookup"),
            PromptHidden = _ => { prompts++; return SyntheticPin; },
            Cards = new NoHardware(),
        };
        string[] arguments = ["sign", "example.pdf", "--epass2003", "--reader", "Test reader"];
        Assert.Throws<UsageException>(() => CliOptions.Parse(arguments));
        Assert.Throws<UsageException>(() => CliOptions.Parse(["cert", "--experimental-tokens", "--epass2003"]));
        Assert.Throws<UsageException>(() => CliOptions.Parse(["cert", "--epass2003", "--reader", "Test reader", "--pin-stdin"]));
        var options = CliOptions.Parse([.. arguments, "--signing-certificate", fingerprint]);
        var wrong = CliOptions.Parse([.. arguments, "--signing-certificate", new string('0', 64)]);
        Assert.Throws<CardException>(() => PinSource.Obtain(host, wrong, request));
        var eid = summary with { IsEPass2003 = false };
        Assert.Throws<CardException>(() => summary.EnsureSameCard(eid));
        Assert.Throws<CardException>(() => PinSource.Obtain(host, options, request with { Certificate = eid }));
        Assert.Equal(0, prompts);
        Assert.Equal(SyntheticPin, PinSource.Obtain(host, options, request).Pin);
        Assert.Equal(1, prompts);
    }

    private sealed class NoHardware : ICardAccess
    {
        public IReadOnlyList<SmartCardReaderInfo> ListReaders() => throw new InvalidOperationException();
        public ICardTransport Connect(string? readerName) => throw new InvalidOperationException();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Discovery_issues_no_pin_then_one_verified_pdf_signature_is_timestamped(bool tdea)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var token = new SimulatedEPass2003(identity, tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128);
        var card = Open(token, identity);
        Assert.Equal(identity.Certificate, card.Certificate);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(new[] { 0, 0, 0x738, 0, 0 }, token.ReadOffsets);
        Assert.False(token.Exclusive);
        var pdf = MinimalPdf();
        var signed = new PadesSigner(pki.Trust).Sign(pdf, card.Certificate, info =>
            card.Sign(info, SyntheticPin, identity.Certificate));
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.SignatureValid && report.ContentIntact, report.Notes);
        Assert.True(report.TimestampImprintValid);
        Assert.Equal(1, pki.TimestampRequests);
        signed[15] ^= 1;
        Assert.False(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);
        Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), SyntheticPin, identity.Certificate));
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(1, identity.SignCalls);
        Assert.Equal(2, token.Transactions);
        Assert.Equal(1, token.Unpowers);
        Assert.False(token.Exclusive);
        Assert.Equal(0, token.PowerCycles);
    }

    [Fact]
    public void Disabled_gate_wrong_cos_and_bad_mac_never_reach_login()
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedEPass2003(identity);
        Assert.Throws<CardException>(() => new EPass2003Card(token, false));
        Assert.Equal(0, token.Calls);
        var atr = token.Atr;
        token.Atr = Hex.Decode("3B9F958131FE9F006646530501001171DF00000000005A");
        Assert.Equal(TokenFamily.EPass2003, TokenRecognizer.Family(token.Atr));
        Assert.Throws<CardException>(() => Open(token, identity));
        Assert.Equal(0, token.Calls);
        token.Atr = atr;
        token.TamperMac = true;
        Assert.Throws<CardException>(() => Open(token, identity));
        Assert.Equal(4, token.Calls);
        Assert.False(token.Exclusive);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(0, token.PowerCycles);
    }

    [Fact]
    public void Bundled_issuer_check_refuses_a_synthetic_identity_before_consent_or_pin()
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedEPass2003(identity);
        var service = new SigningService(() => token) { ExperimentalTokens = true };
        Assert.Throws<CardException>(() => service.SignPdfBytes(MinimalPdf(), _ =>
            throw new InvalidOperationException("Untrusted signer reached consent")));
        Assert.Equal(0, token.PinAttempts);
        Assert.True(token.Disposed);
        Assert.False(token.Exclusive);
        Assert.Equal(0, token.PowerCycles);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Checks_selected_certificate_and_fresh_token_before_pin(bool swapAfterDiscovery)
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedEPass2003(identity);
        var card = Open(token, identity);
        var expected = identity.Certificate;
        if (swapAfterDiscovery) token.Objects = new EPass2003Files(Certificate());
        else expected[^1] ^= 1;
        Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), SyntheticPin, expected));
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(0, identity.SignCalls);
        Assert.False(token.Exclusive);
        Assert.Equal(0, token.PowerCycles);
    }

    [Theory]
    [InlineData("wrong")]
    [InlineData("uncounted")]
    [InlineData("blocked")]
    [InlineData("lost")]
    [InlineData("signature")]
    public void No_retry_or_timestamp_after_login_failure_or_an_invalid_signature(string fault)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var token = new SimulatedEPass2003(identity)
        {
            LosePinResponse = fault == "lost", BadSignature = fault == "signature", Blocked = fault == "blocked",
            WrongPinStatus = fault == "uncounted" ? (ushort)0x6300 : (ushort)0x63C2,
        };
        var card = Open(token, identity);
        var pin = fault is "wrong" or "uncounted" ? "not-the-test-pin" : SyntheticPin;
        byte[] Sign(byte[] info) => card.Sign(info, pin, identity.Certificate);
        var error = Assert.Throws<CardException>(() =>
            new PadesSigner(pki.Trust).Sign(MinimalPdf(), card.Certificate, Sign));
        if (fault is "wrong" or "uncounted")
        {
            Assert.Equal(CardErrorKind.WrongPin, error.Kind);
            Assert.Equal(fault == "wrong" ? 2 : null, error.RemainingAttempts);
        }
        if (fault == "blocked") Assert.Equal(CardErrorKind.PinBlocked, error.Kind);
        if (fault == "lost")
        {
            Assert.Equal(CardErrorKind.CardNotResponding, error.Kind);
            Assert.Contains("unknown", error.Message, StringComparison.OrdinalIgnoreCase);
        }
        if (fault == "signature") Assert.Equal(CardErrorKind.UnexpectedResponse, error.Kind);
        Assert.DoesNotContain(pin, error.Message);
        Assert.Throws<CardException>(() => Sign(Bytes("digestInfo")));
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(fault == "signature" ? 1 : 0, identity.SignCalls);
        Assert.Equal(0, pki.TimestampRequests);
        Assert.Equal(2, token.Transactions);
        Assert.Equal(1, token.Unpowers);
        Assert.False(token.Exclusive);
        Assert.Equal(0, token.PowerCycles);
    }
}
