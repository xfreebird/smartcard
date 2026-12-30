using MoldSign.Cli;
using static MoldSign.Core.Tests.SigningCoreTests;
using static MoldSign.Core.Tests.TokenPinChangeCardTests;

namespace MoldSign.Core.Tests;

/// <summary>The Windows 7 service and CLI around the shared token PIN change, with saved PINs. Simulated tokens only.</summary>
[Collection("token-pin-change")]
public sealed class LegacyTokenPinTests
{
    private const string Scope = "local:sign";

    private sealed class OneReader(string name) : ICardAccess
    {
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false) => [new(name, true)];
        public ICardTransport Connect(string? readerName) => throw new InvalidOperationException("Unexpected physical connection");
        public ICardTransport ConnectIdentity(string? readerName) => Connect(readerName);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void A_change_removes_the_saved_PIN_first_and_stores_neither_value(bool safeNet)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var cipher = new PinStorageTests.Cipher();
        var primes = new List<SimulatedIDPrime>();
        var feitians = new List<SimulatedEPass2003>();
        var service = LegacySigningTests.Service(identity, pki, () =>
        {
            if (safeNet) { primes.Add(SafeNet(identity)); return primes[^1]; }
            feitians.Add(EPass(identity));
            return feitians[^1];
        });
        var current = safeNet ? SimulatedIDPrime.UserPin : EPassCurrent;
        var selected = Assert.Single(service.Certificates(safeNet ? SimulatedIDPrime.Name : SimulatedEPass2003.Name));
        Assert.True(LegacySigningService.CanManageTokenPin(selected));
        Assert.Equal(safeNet ? new(TokenPinCounterMeaning.Remaining, 3) : new TokenPinRetries(Maximum: 7), service.TokenPinStatus(selected));

        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), cipher.Seal, cipher.Open);
        service.PinVault = vault;
        Assert.True(vault.Stage(selected, current, true, Scope, true));
        Assert.True(vault.Confirm(selected, current));
        Assert.True(vault.HasSaved(selected) && vault.IsTrusted(selected, Scope));

        // Refused input leaves the saved PIN alone and opens no reader.
        var opened = primes.Count + feitians.Count;
        Assert.Equal(TokenPinInputIssue.NewFormat, Assert.Throws<TokenPinChangeStop>(
            () => service.ChangeTokenPin(current, "123", "123", selected, true)).InputIssue);
        Assert.Equal(opened, primes.Count + feitians.Count);
        Assert.True(vault.HasSaved(selected));

        var outcome = service.ChangeTokenPin(current, New, New, selected, holderConsent: true,
            _ => throw new InvalidOperationException("A closing view must not interrupt a change"));
        Assert.Equal(TokenPinChangeResultKind.Changed, outcome.Result.Kind);
        Assert.Equal([LegacyPinVault.Account(selected)], outcome.AffectedAccounts);
        Assert.Equal(1, primes.Sum(token => token.Mutations) + feitians.Sum(token => token.Mutations));
        Assert.False(vault.HasSaved(selected) || vault.HasRecord(selected) || vault.IsTrusted(selected, Scope));
    }

    [Fact]
    public void An_unavailable_vault_or_a_disabled_driver_sends_nothing()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        var tokens = new List<SimulatedIDPrime>();
        var service = LegacySigningTests.Service(identity, pki, () => { tokens.Add(SafeNet(identity)); return tokens[^1]; });
        var certificates = service.Certificates(SimulatedIDPrime.Name);
        var selected = Assert.Single(certificates, c => !c.UsesSignaturePin);
        var signature = Assert.Single(certificates, c => c.UsesSignaturePin);
        TokenPinChangeOutcome Change(LegacyCertificate certificate) =>
            service.ChangeTokenPin(SimulatedIDPrime.UserPin, New, New, certificate, holderConsent: true);

        Assert.Throws<CardException>(() => Change(signature));
        using (var vault = new LegacyPinVault(null, (_, _) => [], (_, _) => []))
        {
            service.PinVault = vault;
            Assert.Throws<SavedPinRemovalException>(() => Change(selected));
        }
        service.PinVault = null;
        service.NativeTokensEnabled = false;
        Assert.Throws<CardException>(() => Change(selected));
        Assert.All(tokens, token => Assert.Empty(token.ChangeCommands));
    }

    [Fact]
    public void The_CLI_reads_status_and_changes_the_PIN_from_three_piped_lines()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var tokens = new List<SimulatedIDPrime>();
        using var output = new StringWriter();
        CliHost Host(string? piped) => new()
        {
            In = new StringReader(piped ?? ""), Out = output, Error = output, Cards = new OneReader(SimulatedIDPrime.Name),
            IsInputRedirected = () => piped != null,
            GetEnvironmentVariable = name => name is "MSIGN_PIN" or "MSIGN_NEW_PIN"
                ? throw new InvalidOperationException("A token must never read the eID PIN variables.") : null,
            PromptHidden = _ => throw new InvalidOperationException("Unexpected prompt."),
            ServiceFactory = () => LegacySigningTests.Service(identity, pki, () => { tokens.Add(SafeNet(identity)); return tokens[^1]; })
        };
        string[] flags = ["--safenet", "--reader", SimulatedIDPrime.Name, "--signing-certificate",
            Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(identity.Certificate))];
        Assert.Equal(0, CliApp.Run(["pin", "status", .. flags], Host(null)));
        Assert.Contains("SafeNet user PIN: 3 attempts left", output.ToString());
        Assert.Equal(3, CliApp.Run(["pin", "change", "--pin-stdin", .. flags], Host($"111111\n{New}\n{New}\n")));
        Assert.Contains("wrong current PIN, 2 attempts remaining", output.ToString());
        Assert.Equal(0, CliApp.Run(["pin", "change", "--pin-stdin", "--silent", .. flags], Host($"{SimulatedIDPrime.UserPin}\n{New}\n{New}\n")));
        Assert.Contains("PIN changed.", output.ToString());
        Assert.Equal(2, tokens.Sum(token => token.ChangeCommands.Count));
        Assert.Equal(1, tokens.Sum(token => token.Mutations));
        Assert.DoesNotContain(New, output.ToString());
    }
}
