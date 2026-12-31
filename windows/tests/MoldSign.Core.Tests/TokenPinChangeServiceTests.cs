using MoldSign.Cli;
using static MoldSign.Core.Tests.SigningCoreTests;
using static MoldSign.Core.Tests.TokenPinChangeCardTests;

namespace MoldSign.Core.Tests;

/// <summary>The service facades and the CLI texts and exit codes of a token PIN change. Simulated tokens only.</summary>
[Collection("token-pin-change")]
public sealed class TokenPinChangeServiceTests
{
    [Fact]
    public void The_service_changes_the_exact_token_and_status_reads_spend_nothing()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var safeNet = SafeNet(identity);
        using var ePass = EPass(identity);
        var prime = IDPrimeTests.Service(() => SafeNet(identity), identity, pki);
        var feitian = EPass2003Tests.Service(() => EPass(identity), identity, pki);
        Assert.Equal(new TokenPinRetries(TokenPinCounterMeaning.Remaining, 3), prime.SafeNetUserPinStatus(safeNet.ReaderName, identity.Certificate));
        Assert.Equal(new TokenPinRetries(Maximum: 7), feitian.EPassUserPinLimit(ePass.ReaderName, identity.Certificate));
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(
            () => prime.SafeNetUserPinStatus(safeNet.ReaderName, identity.Second!.Certificate)).Kind);

        prime = IDPrimeTests.Service(() => safeNet, identity, pki);
        feitian = EPass2003Tests.Service(() => ePass, identity, pki);
        Assert.True(prime.SafeNetPinChangeCapability().IsAvailable && feitian.EPassPinChangeCapability().IsAvailable);
        Assert.Equal(TokenPinChangeResultKind.Changed, prime.ChangeSafeNetUserPIN(SimulatedIDPrime.UserPin, New, New,
            safeNet.ReaderName, identity.Certificate, "insertion", true).Result.Kind);
        Assert.Equal(TokenPinChangeResultKind.Changed, feitian.ChangeEPassUserPIN(EPassCurrent, New, New,
            ePass.ReaderName, identity.Certificate, "insertion", true).Result.Kind);
        Assert.Equal(2, safeNet.Mutations + ePass.Mutations);
        Assert.True(safeNet.Disposed && ePass.Disposed);
    }

    [Theory]
    [InlineData("87654321", "1234567", "1234567", TokenPinInputIssue.NewFormat)]
    [InlineData("87654321", "1234567a", "1234567a", TokenPinInputIssue.NewFormat)]
    [InlineData("87654321", "11111111111111111", "11111111111111111", TokenPinInputIssue.NewFormat)]
    [InlineData("87654321", New, "00000000", TokenPinInputIssue.ConfirmationMismatch)]
    [InlineData(New, New, New, TokenPinInputIssue.SameAsCurrent)]
    [InlineData("abc", New, New, TokenPinInputIssue.CurrentFormat)]
    public void Invalid_input_stops_before_any_reader_is_opened(string current, string replacement, string confirmation, TokenPinInputIssue issue)
    {
        var service = new SigningService(() => throw new InvalidOperationException("No reader may open"));
        Assert.Equal(issue, Assert.Throws<TokenPinChangeStop>(() => service.ChangeSafeNetUserPIN(current, replacement, confirmation,
            "reader", [1], "insertion", true)).InputIssue);
        Assert.Equal(issue, Assert.Throws<TokenPinChangeStop>(() => service.ChangeEPassUserPIN(current, replacement, confirmation,
            "reader", [1], "insertion", true)).InputIssue);
    }

    // ---- CLI (spec/cli.md "PIN change")

    private static readonly string s_sha = new('A', 64);
    private static string[] Flags(string family) => [family, "--reader", "Token reader", "--signing-certificate", s_sha];

    private sealed class NoCards : ICardAccess
    {
        public IReadOnlyList<SmartCardReaderInfo> ListReaders() => throw new InvalidOperationException();
        public ICardTransport Connect(string? readerName) => throw new InvalidOperationException();
    }

    private static CliHost Host(StringWriter output, StringWriter error, string? piped, string typed = "", Queue<string?>? prompts = null) => new()
    {
        In = new StringReader(piped ?? typed), Out = output, Error = error, Cards = new NoCards(),
        IsInputRedirected = () => piped is not null,
        GetEnvironmentVariable = name => name.StartsWith("MSIGN_", StringComparison.Ordinal) && name.EndsWith("PIN", StringComparison.Ordinal)
            ? throw new InvalidOperationException("A token must never read the eID PIN variables.") : null,
        PromptHidden = _ => (prompts ?? throw new InvalidOperationException("Unexpected prompt")).Dequeue(),
    };

    [Fact]
    public void Options_need_one_native_token_its_reader_and_the_full_certificate()
    {
        foreach (var family in new[] { "--safenet", "--epass2003" })
        {
            Assert.True(CliOptions.Parse(["pin", "status", .. Flags(family)]).IsUsbToken);
            Assert.True(CliOptions.Parse(["pin", "change", .. Flags(family), "--pin-stdin"]).PinStdin);
            Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "status", .. Flags(family), "--pin-stdin"]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "change", family, "--reader", "Token reader"]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "change", family, "--signing-certificate", s_sha]));
            Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "change", family, "--reader", "Token reader", "--signing-certificate", "AB"]));
        }
        foreach (var client in new[] { "--safenet-client", "--cryptomate-client" })
            Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "change", "--experimental-tokens", .. Flags(client)]));
        Assert.Throws<UsageException>(() => CliOptions.Parse(["pin", "change", "--signing-certificate", s_sha]));
        // A silent or piped change needs --pin-stdin, before any reader is opened.
        using var output = new StringWriter();
        using var error = new StringWriter();
        Assert.Equal(1, CliApp.Run(["pin", "change", "--silent", .. Flags("--safenet")], Host(output, error, null)));
        Assert.Equal(1, CliApp.Run(["pin", "change", .. Flags("--safenet")], Host(output, error, "")));
    }

    [Theory]
    [InlineData(TokenPinChangeResultKind.Changed, 0)]
    [InlineData(TokenPinChangeResultKind.ChangedPostcheckUnavailable, 0)]
    [InlineData(TokenPinChangeResultKind.WrongCurrent, 3)]
    [InlineData(TokenPinChangeResultKind.Blocked, 4)]
    [InlineData(TokenPinChangeResultKind.AuthenticationUnknown, 7)]
    [InlineData(TokenPinChangeResultKind.ChangeOutcomeUnknown, 7)]
    [InlineData(TokenPinChangeResultKind.PolicyRefusedUnchanged, 1)]
    [InlineData(TokenPinChangeResultKind.StoppedBeforeChange, 1)]
    public void Every_result_has_its_exit_code_and_prints_no_PIN(TokenPinChangeResultKind kind, int exit)
    {
        using var output = new StringWriter();
        using var error = new StringWriter();
        var options = CliOptions.Parse(["pin", "change", .. Flags("--safenet"), "--pin-stdin"]);
        var calls = 0;
        var code = TokenPinCommand.Change(Host(output, error, "87654321\r\n" + New + "\r\n" + New + "\r\n"), options,
            new TokenPinChangeCapability([], platformAccepted: true), (_, _, _) => null, (current, replacement, confirmation) =>
            {
                calls++;
                Assert.Equal(("87654321", New, New), (current, replacement, confirmation));
                return new(new(kind, 2), ["account"]);
            });
        Assert.Equal((exit, 1), (code, calls));
        Assert.NotEqual("", output.ToString() + error);
        Assert.Equal(exit == 0, output.ToString().Contains("PIN changed.", StringComparison.Ordinal));
        Assert.DoesNotContain("87654321", output.ToString() + error);
        Assert.DoesNotContain(New, output.ToString() + error);
    }

    [Fact]
    public void Consent_validation_and_stops_end_the_command_before_the_token()
    {
        using var output = new StringWriter();
        using var error = new StringWriter();
        var options = CliOptions.Parse(["pin", "change", .. Flags("--epass2003")]);
        var available = new TokenPinChangeCapability([], platformAccepted: true);
        static TokenPinChangeOutcome Never(string a, string b, string c) => throw new InvalidOperationException("Unexpected change");
        Assert.Equal(1, TokenPinCommand.Change(Host(output, error, null, "n\n"), options, available, (_, _, _) => null, Never));
        Assert.Throws<UsageException>(() => TokenPinCommand.Change(Host(output, error, null, "y\n"), options,
            new TokenPinChangeCapability(), (_, _, _) => null, Never));
        Queue<string?> Typed() => new([EPassCurrent, New, New]);
        Assert.Throws<UsageException>(() => TokenPinCommand.Change(Host(output, error, null, "y\n", Typed()), options, available,
            (_, _, _) => TokenPinInputIssue.NewFormat, Never));
        Assert.Throws<CardException>(() => TokenPinCommand.Change(Host(output, error, null, "y\n", new([null])), options, available,
            (_, _, _) => null, Never));
        Assert.Equal(1, TokenPinCommand.Change(Host(output, error, null, "y\n", Typed()), options, available, (_, _, _) => null,
            (_, _, _) => throw TokenPinChangeStop.RetryBudgetUnsafe(1)));
        Assert.Contains("too few remaining attempts (1); nothing was sent", error.ToString());
        Assert.Equal("", output.ToString());
        Assert.DoesNotContain(EPassCurrent, error.ToString());
    }
}
