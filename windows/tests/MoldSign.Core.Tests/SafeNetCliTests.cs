using MoldSign.Cli;
using MoldSign.Desktop.Identity;

namespace MoldSign.Core.Tests;

public sealed class SafeNetCliTests
{
    private const string Reader = "Test USB reader";
    private static readonly CertificateSummary s_user = DemoIdentity.Certificate() with { IsIDPrime = true, Der = [1] };
    private static readonly CertificateSummary s_signature = s_user with { UsesSignaturePin = true, Der = [2] };
    private static readonly string[] s_flags = ["--experimental-tokens", "--safenet", "--reader", Reader];
    private static readonly string[] s_clientFlags = ["--experimental-tokens", "--safenet-client", "--reader", Reader];
    private static readonly string[] s_acsFlags = ["--experimental-tokens", "--cryptomate-client", "--reader", Reader];

    [Fact]
    public void Token_selection_is_exclusive_and_signing_requires_an_explicit_gate_and_fingerprint()
    {
        Assert.True(CliOptions.Parse(["cert", .. s_flags]).SafeNet);
        Assert.True(CliOptions.Parse(["cert", "--safenet", "--reader", Reader]).SafeNet);
        foreach (var command in new string[][]
        {
            ["sign", "file.pdf"], ["xades", "XAdES-BES", "file", "file.xml"], ["cms-for-hash", "00"], ["sign-hex", "00"],
        })
        {
            var options = CliOptions.Parse([.. command, .. s_flags, "--signing-certificate", s_user.Sha256]);
            Assert.True(options.SafeNet);
            Assert.False(options.EPass2003);
            Assert.False(options.SafeNetClient);
            var client = CliOptions.Parse([.. command, .. s_clientFlags, "--signing-certificate", s_user.Sha256]);
            Assert.True(client.SafeNetClient);
            Assert.False(client.SafeNet);
            Assert.False(client.EPass2003);
            Assert.Throws<UsageException>(() => CliOptions.Parse([.. command, .. s_clientFlags]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(
                [.. command, "--safenet-client", "--reader", Reader, "--signing-certificate", s_user.Sha256]));
            var acs = CliOptions.Parse([.. command, .. s_acsFlags, "--signing-certificate", s_user.Sha256]);
            Assert.True(acs.CryptoMateClient && acs.RequiresSha256);
            Assert.False(acs.SafeNetClient || acs.SafeNet || acs.EPass2003);
            Assert.Throws<UsageException>(() => CliOptions.Parse([.. command, .. s_acsFlags]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(
                [.. command, "--cryptomate-client", "--reader", Reader, "--signing-certificate", s_user.Sha256]));
            Assert.Throws<UsageException>(() => CliOptions.Parse([.. command, .. s_flags]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(
                [.. command, "--safenet", "--reader", Reader, "--signing-certificate", s_user.Sha256]));
        }
        foreach (var args in new string[][]
        {
            ["cert", .. s_flags, "--epass2003"], ["cert", "--epass2003", .. s_flags], ["cert", .. s_flags, "--safenet"],
            ["cert", "--safenet"], ["cert", .. s_flags, "--pin-stdin"], ["card", .. s_flags], ["probe", .. s_flags],
            ["cert", "--safenet-client", "--reader", Reader], ["cert", "--safenet-client", "--experimental-tokens"],
            ["cert", .. s_clientFlags, "--pin-stdin"], ["card", .. s_clientFlags], ["probe", .. s_clientFlags],
            ["cert", .. s_clientFlags, "--safenet"], ["cert", .. s_flags, "--safenet-client"],
            ["cert", .. s_clientFlags, "--safenet-client"], ["cert", "--epass2003", .. s_clientFlags],
            ["cert", "--cryptomate-client", "--reader", Reader], ["cert", "--cryptomate-client", "--experimental-tokens"],
            ["cert", .. s_acsFlags, "--pin-stdin"], ["card", .. s_acsFlags], ["probe", .. s_acsFlags],
            ["cert", .. s_acsFlags, "--safenet"], ["cert", .. s_acsFlags, "--safenet-client"],
            ["cert", .. s_acsFlags, "--cryptomate-client"], ["cert", "--epass2003", .. s_acsFlags],
            ["xades", "XAdES-BES", "file", "file.xml", .. s_acsFlags, "--signing-certificate", s_user.Sha256, "--digest", "SHA-1"],
            ["xades", "XAdES-BES", "file", "file.xml", .. s_clientFlags, "--signing-certificate", s_user.Sha256, "--digest", "SHA-1"],
            ["file.pdf", "out.pdf", .. s_flags, "--signing-certificate", s_user.Sha256],
            ["xades", "XAdES-BES", "file", "file.xml", .. s_flags, "--signing-certificate", s_user.Sha256, "--digest", "SHA-1"],
        })
            Assert.Throws<UsageException>(() => CliOptions.Parse(args));
    }

    [Fact]
    public void Invalid_digest_and_existing_destinations_are_rejected_before_connecting()
    {
        using var output = new StringWriter();
        using var input = new StringReader("");
        var host = Host(output, _ => throw new InvalidOperationException(), input);
        var existing = Path.GetTempFileName();
        try
        {
            foreach (var flag in new[] { "--epass2003", "--safenet", "--safenet-client", "--cryptomate-client" })
            {
                string[] selection = ["--experimental-tokens", flag, "--reader", Reader, "--signing-certificate", s_user.Sha256];
                Assert.Equal(1, CliApp.Run(["cert", "--out", existing, .. selection], host));
                Assert.Equal(1, CliApp.Run(["sign-hex", new string('0', 102), .. selection, "--pin-stdin"], host));
                Assert.Equal(1, CliApp.Run(["sign", existing, existing + ".pdf", .. selection, "--pin-stdin"], host));
            }
            var sha1 = "3021300906052B0E03021A05000414" + new string('0', 40);
            Assert.Equal(1, CliApp.Run(["sign-hex", sha1, .. s_flags, "--signing-certificate", s_user.Sha256, "--pin-stdin"], host));
            Assert.Equal(1, CliApp.Run(["sign-hex", sha1, .. s_clientFlags, "--signing-certificate", s_user.Sha256, "--pin-stdin"], host));
            Assert.Equal(1, CliApp.Run(["sign-hex", sha1, .. s_acsFlags, "--signing-certificate", s_user.Sha256, "--pin-stdin"], host));
            Assert.Equal(0, new FileInfo(existing).Length);
            Assert.Equal("", output.ToString());
        }
        finally { File.Delete(existing); }
    }

    [Fact]
    public void The_hidden_prompt_uses_the_live_PIN_role_only_after_family_and_full_hash_match()
    {
        var prompts = new List<string>();
        using var output = new StringWriter();
        var host = Host(output, prompt => { prompts.Add(prompt); return new string('7', 8); });
        var wrongFamily = s_user with { IsIDPrime = false, IsEPass2003 = true };
        foreach (var selected in new[] { s_user, s_signature })
        {
            var options = CliOptions.Parse(["sign", "file.pdf", .. s_flags, "--signing-certificate", selected.Sha256.ToLowerInvariant()]);
            var request = new ConsentRequest { Requester = "CLI", Documents = [], Format = "PAdES-T", Certificate = selected };
            var before = prompts.Count;
            foreach (var other in new[] { wrongFamily with { Der = selected.Der }, selected with { IsIDPrime = false },
                         selected with { Der = [3] } })
                Assert.Throws<CardException>(() => PinSource.Obtain(host, options, request with { Certificate = other }));
            Assert.Equal(before, prompts.Count);
            Assert.False(PinSource.Obtain(host, options, request).IsCancelled);
            Assert.Equal(selected.UsesSignaturePin ? "SafeNet signature PIN: " : "SafeNet user PIN: ", prompts[^1]);
            var line = new string('5', 6);
            using var stdin = new StringReader(line);
            var piped = Host(output, _ => throw new InvalidOperationException(), stdin);
            Assert.Equal(line, PinSource.Obtain(piped, options with { PinStdin = true }, request).Pin);
        }
        Assert.Equal(2, prompts.Count);
        Assert.Equal("", output.ToString());
    }

    [Theory]
    [InlineData(false, "SafeNet user PIN: ")]
    [InlineData(true, "ACS CryptoMate64 PIN: ")]
    public void Installed_client_uses_only_the_selected_user_PIN_and_never_falls_back_to_another_driver(bool acs, string promptText)
    {
        var selected = s_user with { IsIDPrime = false, IsSafeNetClient = !acs, IsCryptoMateClient = acs };
        var otherClient = selected with { IsSafeNetClient = acs, IsCryptoMateClient = !acs };
        var flags = acs ? s_acsFlags : s_clientFlags;
        var native = CliOptions.Parse(["sign", "file.pdf", .. s_flags, "--signing-certificate", selected.Sha256]);
        var client = CliOptions.Parse(["sign", "file.pdf", .. flags, "--signing-certificate", selected.Sha256]);
        var request = new ConsentRequest { Requester = "CLI", Documents = [], Format = "PAdES-T", Certificate = selected };
        using var output = new StringWriter();
        var prompts = new List<string>();
        var secret = new string('x', 64);
        var host = Host(output, prompt => { prompts.Add(prompt); return secret; });
        Assert.Throws<CardException>(() => PinSource.Obtain(host, native, request));
        foreach (var other in new[] { s_user, otherClient, selected with { UsesSignaturePin = true }, selected with { Der = [2] } })
            Assert.Throws<CardException>(() => PinSource.Obtain(host, client, request with { Certificate = other }));
        Assert.Empty(prompts);
        Assert.Equal(secret, PinSource.Obtain(host, client, request).Pin);
        Assert.Equal(promptText, Assert.Single(prompts));
        using var stdin = new StringReader(" " + secret[2..] + " ");
        var piped = Host(output, _ => throw new InvalidOperationException(), stdin);
        Assert.Equal(" " + secret[2..] + " ", PinSource.Obtain(piped, client with { PinStdin = true }, request).Pin);
        Assert.Equal("", output.ToString());
        var cert = CliOptions.Parse(["cert", .. flags]);
        Assert.Throws<CardException>(() => CliApp.ShowCertificates(host, cert, [s_user]));
        Assert.Throws<CardException>(() => CliApp.ShowCertificates(host, cert, [otherClient]));
        Assert.Equal(0, CliApp.ShowCertificates(host, cert, [selected]));
        Assert.Contains("User PIN", output.ToString());
        Assert.DoesNotContain(secret, output.ToString());
    }

    [Fact]
    public void Discovery_and_signing_never_open_an_unrequested_or_unsupported_family()
    {
        var safeNet = TokenRecognizer.Patterns.Where(p => p.Family == TokenFamily.IdPrime)
            .Select(p => p.Pattern.Atr.ToArray()).First(TokenRecognizer.SupportsSigning);
        var java = TokenRecognizer.Patterns.First(p => p.Family == TokenFamily.SafeNetJava).Pattern.Atr.ToArray();
        var acs = Hex.Decode(CryptoMateClientTests.CryptoMateAtr);
        using var identity = new SigningCoreTests.TestIdentity();
        using var feitian = new SimulatedEPass2003(identity);
        foreach (var (flag, atr, reader) in new (string?, byte[], string)[]
        {
            ("--safenet", feitian.Atr!, Reader), ("--safenet", java, Reader), ("--epass2003", safeNet, Reader),
            ("--safenet", safeNet, Reader + " 2"), (null, safeNet, Reader), (null, java, Reader),
            ("--safenet-client", safeNet, Reader), ("--safenet-client", feitian.Atr!, Reader),
            ("--cryptomate-client", java, Reader), ("--cryptomate-client", safeNet, Reader),
            ("--cryptomate-client", feitian.Atr!, Reader), ("--cryptomate-client", acs, Reader + " 2"),
            ("--safenet-client", acs, Reader), ("--safenet", acs, Reader), ("--epass2003", acs, Reader), (null, acs, Reader),
        })
        {
            using var transport = new RecordingTransport(atr, reader);
            using var output = new StringWriter();
            var host = Host(output, _ => throw new InvalidOperationException(), transport: transport);
            string[] flags = flag is null ? [] : [flag];
            Assert.Equal(1, CliApp.Run(["cert", "--experimental-tokens", "--reader", Reader, .. flags], host));
            Assert.True(transport.Disposed);
            using var signing = new RecordingTransport(atr, reader);
            var signingHost = Host(output, _ => throw new InvalidOperationException(), transport: signing);
            Assert.Equal(1, CliApp.Run(["sign-hex", "3031300D060960864801650304020105000420" + new string('0', 64),
                "--experimental-tokens", "--reader", Reader, "--signing-certificate", s_user.Sha256, .. flags], signingHost));
            Assert.Equal(0, signing.Commands);
            Assert.Equal(0, transport.Commands);
            Assert.Equal("", output.ToString());
        }
    }

    [Fact]
    public void Cert_displays_the_requested_identity_and_refuses_a_different_family()
    {
        using var output = new StringWriter();
        var host = Host(output, _ => throw new InvalidOperationException());
        var options = CliOptions.Parse(["cert", .. s_flags, "--signing-certificate", s_signature.Sha256]);
        Assert.Throws<CardException>(() => CliApp.ShowCertificates(host, options, [s_signature with { IsIDPrime = false, IsEPass2003 = true }]));
        Assert.Equal("", output.ToString());
        Assert.Equal(0, CliApp.ShowCertificates(host, options, [s_user, s_signature]));
        Assert.Contains(s_signature.Sha256, output.ToString());
        Assert.DoesNotContain(s_user.Sha256, output.ToString());
    }

    private static CliHost Host(TextWriter output, Func<string, string?> prompt, TextReader? input = null,
        ICardTransport? transport = null) => new()
    {
        In = input ?? TextReader.Null, Out = output, Error = TextWriter.Null, PromptHidden = prompt,
        IsInputRedirected = () => input is not null,
        GetEnvironmentVariable = name => name == PinSource.EnvironmentVariable
            ? throw new InvalidOperationException("A token must never read the eID PIN variable.") : null,
        Cards = new TestAccess(transport),
    };

    private sealed class TestAccess(ICardTransport? transport) : ICardAccess
    {
        public IReadOnlyList<SmartCardReaderInfo> ListReaders() => throw new InvalidOperationException();
        public ICardTransport Connect(string? readerName) => transport ?? throw new InvalidOperationException();
    }

    private sealed class RecordingTransport(byte[] atr, string reader) : ICardTransport
    {
        public string ReaderName => reader;
        public byte[] Atr => atr;
        public int Commands { get; private set; }
        public bool Disposed { get; private set; }
        public byte[] Transmit(byte[] apdu) { Commands++; return [0x6A, 0x82]; }
        public void Dispose() => Disposed = true;
    }
}
