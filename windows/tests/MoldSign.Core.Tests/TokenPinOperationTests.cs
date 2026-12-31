using System.Text.Json;
using MoldSign.Desktop;
using static MoldSign.Core.Tests.SigningCoreTests;
using static MoldSign.Core.Tests.TokenPinChangeCardTests;

namespace MoldSign.Core.Tests;

/// <summary>The app's token PIN change with saved PINs. Simulated tokens and an in-memory vault only.</summary>
[Collection("token-pin-change")]
public sealed class TokenPinOperationTests : IDisposable
{
    private readonly TestIdentity _identity = new(withSecond: true);
    private readonly TestFiles _files = new();
    private readonly FakePki _pki;
    private readonly TokenPinIdentityTests.Vault _vault = new();
    private readonly TokenPinStore _store;
    private readonly TokenPinSession _session;
    private readonly List<(SimulatedIDPrime? Prime, SimulatedEPass2003? EPass)> _tokens = [];

    public TokenPinOperationTests()
    {
        _pki = new(_identity);
        _store = new(Path.Combine(_files.DirectoryPath, "TokenPins"), _vault);
        _session = new(_vault, _store);
    }

    public void Dispose()
    {
        _pki.Dispose();
        _files.Dispose();
        _identity.Dispose();
    }

    private CertificateSummary Certificate(bool safeNet) =>
        CertificateSummary.FromDer(_identity.Certificate) with { IsIDPrime = safeNet, IsEPass2003 = !safeNet };

    private SigningService Service(bool safeNet) => safeNet
        ? IDPrimeTests.Service(() => { var token = SafeNet(_identity); _tokens.Add((token, null)); return token; }, _identity, _pki)
        : EPass2003Tests.Service(() => { var token = EPass(_identity); _tokens.Add((null, token)); return token; }, _identity, _pki);

    private static string Current(bool safeNet) => safeNet ? SimulatedIDPrime.UserPin : EPassCurrent;
    private int Mutations => _tokens.Sum(token => (token.Prime?.Mutations ?? 0) + (token.EPass?.Mutations ?? 0));
    private int Sent => _tokens.Sum(token => token.Prime?.ChangeCommands.Count ?? token.EPass!.PinAttempts);

    private TokenPinChangeSummary Run(SigningService service, bool safeNet, string current, Action<TokenPinChangeStep>? progress = null)
    {
        var certificate = Certificate(safeNet);
        return TokenPinOperation.Run(service, _store, certificate, [certificate, certificate with { UsesSignaturePin = safeNet }],
            safeNet ? SimulatedIDPrime.Name : SimulatedEPass2003.Name, current, New, New, progress);
    }

    private string Save(CertificateSummary certificate, string pin, bool mpassSac = false)
    {
        var account = TokenPinIdentity.FromCertificate(certificate, mpassSac)!;
        _vault.Values[account.Account] = pin;
        return account.Account;
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Saved_PINs_are_gone_before_the_PIN_is_sent_and_the_new_one_is_not_saved_by_itself(bool safeNet)
    {
        var certificate = Certificate(safeNet);
        var user = Save(certificate, Current(safeNet));
        var sac = safeNet ? Save(certificate, "1234", mpassSac: true) : null;
        var signature = safeNet ? Save(certificate with { UsesSignaturePin = true }, SimulatedIDPrime.SignaturePin) : null;
        var steps = new List<(TokenPinChangeStep Step, int Sent)>();
        var summary = Run(Service(safeNet), safeNet, Current(safeNet), step =>
        {
            steps.Add((step, Sent));
            throw new InvalidOperationException("A closing view must not interrupt a change");
        });
        Assert.Equal(new TokenPinChangeSummary(TokenPinEnd.Changed, summary.Remaining, SavedDeleted: true), summary);
        Assert.Equal(0, steps.Single(step => step.Step == TokenPinChangeStep.Changing).Sent);
        Assert.Equal(1, Mutations);
        Assert.False(_vault.Contains(user) || sac is not null && _vault.Contains(sac));
        // Another PIN of the same token stays.
        Assert.Equal(signature is null ? [] : [signature], _vault.Values.Keys);

        // Only the person's own choice keeps the new PIN, in the account document signing uses.
        Assert.True(_session.SaveConfirmed(certificate, New));
        Assert.Equal(New, _vault.Values[user]);
        Assert.True(_session.CanLoad(certificate) && _session.HasSaved(certificate));
        Assert.Equal(user, Assert.Single(_store.List(), saved => saved.Identity.Role == "user").Identity.Account);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void A_saved_PIN_that_cannot_be_deleted_stops_before_anything_is_sent(bool safeNet)
    {
        var user = Save(Certificate(safeNet), Current(safeNet));
        _vault.RefuseDelete = true;
        var summary = Run(Service(safeNet), safeNet, Current(safeNet));
        Assert.Equal(TokenPinEnd.SavedPinNotDeleted, summary.End);
        Assert.Equal(0, Mutations + Sent);
        Assert.True(_vault.Contains(user));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void A_wrong_current_PIN_is_sent_once_and_can_be_corrected(bool safeNet)
    {
        var user = Save(Certificate(safeNet), Current(safeNet));
        var summary = Run(Service(safeNet), safeNet, safeNet ? "111111" : "wrong pin");
        Assert.Equal((TokenPinEnd.WrongCurrent, false), (summary.End, summary.IsFinal));
        Assert.Equal((1, 0), (Sent, Mutations));
        Assert.False(_vault.Contains(user));
    }

    [Fact]
    public void A_lost_answer_is_unknown_final_and_leaves_no_saved_PIN()
    {
        var certificate = Certificate(true);
        var user = Save(certificate, SimulatedIDPrime.UserPin);
        var service = IDPrimeTests.Service(() =>
        {
            var token = SafeNet(_identity);
            token.LoseChangeAfterMutation = true;
            _tokens.Add((token, null));
            return token;
        }, _identity, _pki);
        var summary = Run(service, true, SimulatedIDPrime.UserPin);
        Assert.Equal((TokenPinEnd.Unknown, true), (summary.End, summary.IsFinal));
        Assert.Equal(1, Sent);
        Assert.False(_vault.Contains(user));
    }

    [Fact]
    public void Refused_input_a_signature_PIN_or_disabled_support_leaves_everything_alone()
    {
        var certificate = Certificate(true);
        var user = Save(certificate, SimulatedIDPrime.UserPin);
        var service = Service(true);
        Assert.Equal(TokenPinEnd.Stopped, TokenPinOperation.Run(service, _store, certificate, [certificate], SimulatedIDPrime.Name,
            SimulatedIDPrime.UserPin, "123", "123").End);
        Assert.Equal(TokenPinEnd.Stopped, TokenPinOperation.Run(service, _store, certificate with { UsesSignaturePin = true }, [],
            SimulatedIDPrime.Name, SimulatedIDPrime.SignaturePin, New, New).End);
        Assert.False(TokenPinOperation.IsAvailable(service, certificate with { UsesSignaturePin = true }));
        Assert.Equal(TokenPinEnd.Stopped, Run(service, true, SimulatedIDPrime.UserPin, step =>
        {
            if (step == TokenPinChangeStep.CheckingCard) service.NativeTokensEnabled = false;
        }).End);
        Assert.Equal(0, Mutations + Sent);
        Assert.True(_vault.Contains(user) || !_session.HasSaved(certificate));
    }

    [Fact]
    public void Connected_tokens_come_first_and_a_saved_one_can_still_be_deleted_when_away()
    {
        var prime = Certificate(true);
        var signature = CertificateSummary.FromDer(_identity.Second!.Certificate) with { IsIDPrime = true, UsesSignaturePin = true };
        var away = Certificate(false);
        Assert.True(_session.SaveConfirmed(away, EPassCurrent));
        var wallet = new CardWallet();
        wallet.Apply([new ReaderSlot("Token reader", SlotState.Card, 1)]);
        var card = Assert.Single(wallet.Cards);
        Assert.True(wallet.CompleteRead(card, [prime, signature]));
        card = Assert.Single(wallet.Cards);
        var rows = SavedTokenRow.List(_store.List(), wallet.Cards);
        Assert.Equal([true, true, false], rows.Select(row => row.IsConnected));
        Assert.Equal([false, false, true], rows.Select(row => row.HasPin));
        Assert.True(rows[2].Certificate!.IsEPass2003);

        var target = CardPinChangeTarget.CaptureToken(card, prime, usePhone: false, isDemo: false)!;
        Assert.True(target.IsToken && target.Matches(null, wallet.Cards, usePhone: false, isDemo: false));
        Assert.False(target.Matches(null, wallet.Cards, usePhone: true, isDemo: false));
        Assert.Null(CardPinChangeTarget.CaptureToken(card, signature, false, false));
        Assert.Null(CardPinChangeTarget.CaptureToken(card, prime, usePhone: true, isDemo: false));
        Assert.Null(CardPinChangeTarget.CaptureToken(card, away, false, false));
        wallet.Apply([new ReaderSlot("Token reader", SlotState.Card, 2)]);
        Assert.False(target.Matches(null, wallet.Cards, false, false)); // removed and inserted again
    }

    [Fact]
    public void MPass_with_SafeNet_is_on_by_default_and_ignores_the_older_installed_client_choice()
    {
        Assert.True(new DesktopPreferences().NativeSafeNetMpass);
        Assert.True(JsonSerializer.Deserialize<DesktopPreferences>("""{"SafeNetMpassEnabled":false}""")!.NativeSafeNetMpass);
        var off = JsonSerializer.Serialize(new DesktopPreferences { NativeSafeNetMpass = false });
        Assert.False(JsonSerializer.Deserialize<DesktopPreferences>(off)!.NativeSafeNetMpass);
        Assert.DoesNotContain("SafeNetMpassEnabled", off);
    }
}
