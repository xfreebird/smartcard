using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>
/// The holder PIN change of both native USB tokens (TOK-18, spec/token-pin-change.md) against simulated cards only.
/// Wrong PINs, loss and interruption are never tried on hardware. The Windows 7 tests compile this file too.
/// </summary>
[Collection("token-pin-change")] // One test turns the process-wide owner override off.
public sealed class TokenPinChangeCardTests
{
    internal const string New = "12345678";
    // [(7<<4)|7] || SHA1("12345678") || uint32be(8), computed independently.
    internal const string EPassPayload = "777C222FB2927D828AF22F592134E8932480637C0D00000008";
    internal static readonly string EPassCurrent = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot,
        "spec", "vectors", "epass2003.json"))).RootElement.GetProperty("syntheticPIN").GetString()!;

    internal static SimulatedEPass2003 EPass(TestIdentity identity, byte maximum = 7, EPass2003Cipher cipher = EPass2003Cipher.Aes128)
    {
        var token = new SimulatedEPass2003(identity, cipher) { IsLocalReader = true };
        token.Objects.Files[0x9F00] = [maximum, 1];
        return token;
    }

    internal static SimulatedIDPrime SafeNet(TestIdentity identity, IDPrimeProfile profile = IDPrimeProfile.Md940) =>
        new(identity, profile) { IsLocalReader = true };

    private static TokenPinChangeOutcome Change(SimulatedEPass2003 token, TestIdentity identity, string? current = null,
        bool consent = true, string? reader = null, byte[]? der = null, Action<TokenPinChangeStep>? progress = null, Action? enabled = null) =>
        new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]).ChangeUserPIN(current ?? EPassCurrent, New, New,
            reader ?? token.ReaderName, "insertion", der ?? identity.Certificate, consent, progress: progress, ensureEnabled: enabled);

    private static TokenPinChangeOutcome Change(SimulatedIDPrime token, TestIdentity identity, string? current = null,
        bool consent = true, string? reader = null, byte[]? der = null, Action<TokenPinChangeStep>? progress = null, Action? enabled = null) =>
        new IDPrimeCard(token, true, identity.Chain[0], identity.Chain[1]).ChangeUserPIN(current ?? SimulatedIDPrime.UserPin, New, New,
            reader ?? token.ReaderName, "insertion", der ?? identity.Certificate, consent, progress: progress, ensureEnabled: enabled);

    internal static string Account(string family, byte[] der) =>
        $"token-v1:{family}:user:" + Convert.ToHexString(SHA256.HashData(der)).ToLowerInvariant();

    private static string Padded(string pin) => Convert.ToHexString(Encoding.ASCII.GetBytes(pin.PadRight(16, '\0')));

    private static readonly TokenPinChangeStep[] s_steps =
        [TokenPinChangeStep.CheckingCard, TokenPinChangeStep.ReadingStatus, TokenPinChangeStep.Changing, TokenPinChangeStep.Done];

    [Theory]
    [InlineData(7, EPassPayload, false)]
    [InlineData(10, "AA7C222FB2927D828AF22F592134E8932480637C0D00000008", false)]
    [InlineData(7, EPassPayload, true)]
    [InlineData(10, "AA7C222FB2927D828AF22F592134E8932480637C0D00000008", true)]
    public void EPass_sends_one_authentication_and_one_change(byte maximum, string payload, bool tdea)
    {
        using var identity = new TestIdentity();
        using var token = EPass(identity, maximum, tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128);
        token.ExpectedChangePayload = payload;
        var steps = new List<TokenPinChangeStep>();
        var outcome = Change(token, identity, progress: steps.Add);
        Assert.Equal(s_steps, steps);
        Assert.Equal(TokenPinChangeResultKind.Changed, outcome.Result.Kind);
        Assert.Equal([Account("epass2003", identity.Certificate)], outcome.AffectedAccounts);
        Assert.Equal([payload], token.ChangeCommands);
        Assert.Equal(1, token.Mutations);
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(1, token.ProbeReads);
        Assert.Equal(1, token.Unpowers);
        Assert.False(token.Exclusive);
    }

    [Fact]
    public void EPass_refused_or_lost_authentication_never_reaches_the_change()
    {
        using var identity = new TestIdentity();
        void Check(Action<SimulatedEPass2003> setup, TokenPinChangeResult expected, string? current = null)
        {
            using var token = EPass(identity);
            setup(token);
            var outcome = Change(token, identity, current);
            Assert.Equal(expected, outcome.Result);
            Assert.Equal([Account("epass2003", identity.Certificate)], outcome.AffectedAccounts);
            Assert.Equal(1, token.PinAttempts);
            Assert.Empty(token.ChangeCommands);
        }
        Check(_ => { }, new(TokenPinChangeResultKind.WrongCurrent, 2), "Wrong-99!");
        Check(token => token.WrongPinStatus = 0x6300, new(TokenPinChangeResultKind.WrongCurrent), "Wrong-99!");
        Check(token => token.Blocked = true, new(TokenPinChangeResultKind.Blocked, 0));
        Check(token => token.LosePinResponse = true, new(TokenPinChangeResultKind.AuthenticationUnknown));
    }

    [Fact]
    public void EPass_lost_or_refused_change_is_unknown_and_never_repeated()
    {
        using var identity = new TestIdentity();
        foreach (var (mutations, fault) in new (int, Action<SimulatedEPass2003>)[]
        {
            (0, token => token.LoseChangeBeforeMutation = true), (1, token => token.LoseChangeAfterMutation = true),
            (0, token => token.ChangeStatus = 0x6985),
        })
        {
            using var token = EPass(identity);
            fault(token);
            var outcome = Change(token, identity);
            Assert.Equal(new TokenPinChangeResult(TokenPinChangeResultKind.ChangeOutcomeUnknown), outcome.Result);
            Assert.Equal([Account("epass2003", identity.Certificate)], outcome.AffectedAccounts);
            Assert.Single(token.ChangeCommands);
            Assert.Equal(mutations, token.Mutations);
        }
        using var unchecked_ = EPass(identity);
        unchecked_.LosePostcheckRead = true;
        Assert.Equal(TokenPinChangeResultKind.ChangedPostcheckUnavailable, Change(unchecked_, identity).Result.Kind);
        Assert.Single(unchecked_.ChangeCommands);
    }

    [Fact]
    public void EPass_stops_before_any_secret()
    {
        using var identity = new TestIdentity();
        using var other = new TestIdentity();
        TokenPinChangeStop Stop(SimulatedEPass2003 token, Func<SimulatedEPass2003, TokenPinChangeOutcome>? change = null)
        {
            var stop = Assert.Throws<TokenPinChangeStop>(() => (change ?? (t => Change(t, identity)))(token));
            Assert.Equal(0, token.PinAttempts);
            Assert.Empty(token.ChangeCommands);
            Assert.False(token.Exclusive);
            token.Dispose();
            return stop;
        }
        foreach (var remaining in new[] { 0, 1 })
        {
            var token = EPass(identity);
            token.UserPinRemaining = remaining;
            var stop = Stop(token);
            Assert.Equal(TokenPinChangeStopKind.RetryBudgetUnsafe, stop.Kind);
            Assert.Equal(remaining, stop.Remaining);
        }
        var refused = EPass(identity);
        refused.ProbeStatus = 0x6985;
        Assert.Equal(TokenPinChangeStopKind.StatusUnknown, Stop(refused).Kind);
        Assert.Equal(TokenPinChangeStopKind.StatusUnknown, Stop(EPass(identity, maximum: 0)).Kind);
        // A model that answers the status question differently, or has no limit file, never gets the PIN.
        var silent = EPass(identity, cipher: EPass2003Cipher.Tdea);
        silent.ProbeStatus = 0x6985;
        Assert.Equal(TokenPinChangeStopKind.StatusUnknown, Stop(silent).Kind);
        using (var unlimited = EPass(identity, cipher: EPass2003Cipher.Tdea))
        {
            unlimited.Objects.Files.Remove(0x9F00);
            Assert.ThrowsAny<Exception>(() => Change(unlimited, identity));
            Assert.Equal(0, unlimited.PinAttempts);
        }
        var swapped = EPass(identity, cipher: EPass2003Cipher.Tdea);
        Assert.Equal(TokenPinChangeStopKind.CardChanged, Stop(swapped, t => Change(t, identity, progress: step =>
        {
            if (step == TokenPinChangeStep.ReadingStatus) t.Atr = Hex.Decode("3B9F958131FE9F006646530540081871DF000000000053");
        })).Kind);
        var remote = EPass(identity);
        remote.IsLocalReader = false;
        Assert.Equal(TokenPinChangeStopKind.NotLocalReader, Stop(remote).Kind);
        Assert.Equal(TokenPinChangeStopKind.ConsentRequired, Stop(EPass(identity), t => Change(t, identity, consent: false)).Kind);
        Assert.Equal(TokenPinChangeStopKind.CardChanged, Stop(EPass(identity), t => Change(t, identity, reader: "Another reader")).Kind);
        Assert.Equal(TokenPinChangeStopKind.CardChanged, Stop(EPass(identity), t => Change(t, identity, der: other.Certificate)).Kind);
    }

    [Fact]
    public void SafeNet_sends_one_change_without_a_verify()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var token = SafeNet(identity);
        var steps = new List<TokenPinChangeStep>();
        var outcome = Change(token, identity, progress: steps.Add);
        Assert.Equal(s_steps, steps);
        Assert.Equal(TokenPinChangeResultKind.Changed, outcome.Result.Kind);
        // The second certificate uses the signature PIN, which this change does not touch.
        Assert.Equal([Account("idprime", identity.Certificate)], outcome.AffectedAccounts);
        Assert.Equal(["0024001120" + Padded(SimulatedIDPrime.UserPin) + Padded(New)], token.ChangeCommands);
        Assert.Equal(New, token.StoredUserPin);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(3, token.UserPinRemaining);
        Assert.Equal(2, token.StatusReads);
        Assert.Equal(1, token.Unpowers);
    }

    [Fact]
    public void SafeNet_refused_lost_and_malformed_answers_are_classified_once()
    {
        using var identity = new TestIdentity();
        void Check(TokenPinChangeResult expected, Action<SimulatedIDPrime>? setup = null, int mutations = 0, string? current = null)
        {
            using var token = SafeNet(identity);
            setup?.Invoke(token);
            var outcome = Change(token, identity, current);
            Assert.Equal(expected, outcome.Result);
            Assert.Equal([Account("idprime", identity.Certificate)], outcome.AffectedAccounts);
            Assert.Single(token.ChangeCommands);
            Assert.Equal(mutations, token.Mutations);
        }
        var unknown = new TokenPinChangeResult(TokenPinChangeResultKind.ChangeOutcomeUnknown);
        Check(new(TokenPinChangeResultKind.WrongCurrent, 2), current: "111111");
        Check(new(TokenPinChangeResultKind.Blocked, 0), token => token.ChangeReply = [0x69, 0x83]);
        Check(unknown, token => token.LoseChangeBeforeMutation = true);
        Check(unknown, token => token.LoseChangeAfterMutation = true, mutations: 1);
        foreach (var reply in new byte[][] { [0x69, 0x85], [0x6A, 0x80], [0x90, 0, 0], [0x90] })
            Check(unknown, token => token.ChangeReply = reply);
        Check(new(TokenPinChangeResultKind.ChangedPostcheckUnavailable), token => token.LosePostcheckRead = true, mutations: 1);
    }

    [Fact]
    public void SafeNet_stops_before_any_secret()
    {
        using var identity = new TestIdentity(withSecond: true);
        TokenPinChangeStop Stop(SimulatedIDPrime token, Func<SimulatedIDPrime, TokenPinChangeOutcome>? change = null)
        {
            var stop = Assert.Throws<TokenPinChangeStop>(() => (change ?? (t => Change(t, identity)))(token));
            Assert.Empty(token.ChangeCommands);
            Assert.Equal(0, token.PinAttempts);
            token.Dispose();
            return stop;
        }
        foreach (var remaining in new[] { 0, 1 })
        {
            var token = SafeNet(identity);
            token.UserPinRemaining = remaining;
            var stop = Stop(token);
            Assert.Equal(TokenPinChangeStopKind.RetryBudgetUnsafe, stop.Kind);
            Assert.Equal(remaining, stop.Remaining);
        }
        foreach (var reply in new byte[][] { [0x90, 0], [0x69, 0x83], [0xA0, 0, 0x90, 0] })
        {
            var token = SafeNet(identity);
            token.PinInfoReply = reply;
            Assert.Equal(TokenPinChangeStopKind.StatusUnknown, Stop(token).Kind);
        }
        Assert.Equal(TokenPinChangeStopKind.UnsupportedProfile, Stop(SafeNet(identity, IDPrimeProfile.Md930)).Kind);
        var remote = SafeNet(identity);
        remote.IsLocalReader = false;
        Assert.Equal(TokenPinChangeStopKind.NotLocalReader, Stop(remote).Kind);
        Assert.Equal(TokenPinChangeStopKind.ConsentRequired, Stop(SafeNet(identity), t => Change(t, identity, consent: false)).Kind);
        Assert.Equal(TokenPinChangeStopKind.CardChanged, Stop(SafeNet(identity), t => Change(t, identity, reader: "Another reader")).Kind);
        // The signature-PIN certificate cannot select a user-PIN change.
        Assert.Equal(TokenPinChangeStopKind.CardChanged, Stop(SafeNet(identity), t => Change(t, identity, der: identity.Second!.Certificate)).Kind);
    }

    [Fact]
    public void Turning_native_support_off_before_the_secret_stops_both_changes()
    {
        using var identity = new TestIdentity();
        using var ePass = EPass(identity);
        using var safeNet = SafeNet(identity);
        foreach (var change in new Func<Action<TokenPinChangeStep>, Action, TokenPinChangeOutcome>[]
        {
            (progress, enabled) => Change(ePass, identity, progress: progress, enabled: enabled),
            (progress, enabled) => Change(safeNet, identity, progress: progress, enabled: enabled),
        })
        {
            var on = true;
            Assert.Throws<OperationCanceledException>(() => change(
                step => { if (step == TokenPinChangeStep.ReadingStatus) on = false; },
                () => { if (!on) throw new OperationCanceledException(); }));
        }
        Assert.Equal(0, ePass.PinAttempts);
        Assert.Empty(ePass.ChangeCommands);
        Assert.Empty(safeNet.ChangeCommands);
    }

    [Fact]
    public void Without_the_owner_override_the_evidence_gate_holds()
    {
        using var identity = new TestIdentity();
        using var ePass = EPass(identity);
        using var safeNet = SafeNet(identity);
        TokenPinChangeAcceptance.OwnerValidating = false;
        try
        {
            var first = Assert.Throws<TokenPinChangeStop>(() => Change(safeNet, identity));
            var second = Assert.Throws<TokenPinChangeStop>(() => Change(ePass, identity));
            Assert.All([first, second], stop => Assert.Equal(TokenPinChangeStopKind.Preparation, stop.Kind));
            Assert.Contains(TokenPinChangeIssue.PolicyEvidenceMissing, first.Issues);
            Assert.Contains(TokenPinChangeIssue.RetryMetadataUnsafe, second.Issues);
            Assert.Empty(safeNet.ChangeCommands);
            Assert.Equal(0, ePass.ProbeReads + ePass.PinAttempts + ePass.ChangeCommands.Count);
        }
        finally { TokenPinChangeAcceptance.OwnerValidating = true; }
    }
}
