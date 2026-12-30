using System.Security.Cryptography;
using System.Text;
using MoldSign.Desktop;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>"Change saved PIN" replaces what this computer keeps and nothing else. Synthetic PINs only.</summary>
public sealed class SavedPinReplacementTests
{
    private static readonly TokenPinIdentity s_user = new("idprime", "user", new string('b', 64));
    private static readonly TokenPinIdentity s_signature = s_user with { Role = "signature" };
    private const string Card = "0123456789ABCDEF0123456789ABCDEF01234567";

    private sealed class Fixture : IDisposable
    {
        private readonly TestFiles _files = new();
        internal readonly TokenPinIdentityTests.Vault Vault = new();
        internal readonly TokenPinStore Store;
        internal readonly TokenPinSession Session;
        internal bool Ready = true;

        internal Fixture()
        {
            Store = new TokenPinStore(Path.Combine(_files.DirectoryPath, "TokenPins"), Vault);
            Session = new TokenPinSession(Vault, Store);
            Vault.Values[s_user.Account] = "1111";
            Vault.Values[s_signature.Account] = "2222";
            Vault.Values[Card] = "3333";
        }

        internal string InvalidMark(TokenPinIdentity identity)
        {
            var folder = Directory.CreateDirectory(Path.Combine(_files.DirectoryPath, "TokenPins")).FullName;
            return Path.Combine(folder, Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(identity.Account))) + ".json.invalid");
        }

        internal SavedPinReplacement? Begin(bool card) => card ? SavedPinReplacement.ForCard(Vault, Card, () => Ready)
            : Session.BeginReplacement(s_user, () => Ready);

        internal string Value(bool card) => Vault.Values.GetValueOrDefault(card ? Card : s_user.Account) ?? "";
        public void Dispose() => _files.Dispose();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void It_replaces_only_that_account_without_reading_the_old_PIN(bool card)
    {
        using var fixture = new Fixture();
        var form = fixture.Begin(card)!;
        Assert.Equal(SavedPinOutcome.Invalid, form.Save("4444", "4445"));
        Assert.Equal(card ? "3333" : "1111", fixture.Value(card));
        Assert.Equal(SavedPinOutcome.Saved, form.Save("4444", "4444"));
        Assert.Equal("4444", fixture.Value(card));
        Assert.Equal(card ? "1111" : "3333", fixture.Value(!card));
        Assert.Equal("2222", fixture.Vault.Values[s_signature.Account]);
        Assert.Equal((3, 0), (fixture.Vault.Values.Count, fixture.Vault.LoadCalls));
    }

    [Fact]
    public void The_earlier_verdict_about_the_old_PIN_is_dropped()
    {
        using var fixture = new Fixture();
        File.WriteAllText(fixture.InvalidMark(s_user), "fixture");
        Assert.False(fixture.Store.CanLoad(s_user));
        Assert.Equal(SavedPinOutcome.Saved, fixture.Begin(card: false)!.Save("4444", "4444"));
        Assert.True(fixture.Store.CanLoad(s_user));
    }

    [Fact]
    public void Only_a_native_or_card_account_with_a_saved_PIN_offers_it()
    {
        using var fixture = new Fixture();
        foreach (var family in new[] { "sac-mpass", "safenet-client", "cryptomate-client" })
        {
            var provider = new TokenPinIdentity(family, "user", new string('b', 64));
            fixture.Vault.Values[provider.Account] = "5555";
            Assert.Null(fixture.Session.BeginReplacement(provider, () => true));
        }
        Assert.Null(fixture.Session.BeginReplacement(s_user with { CertificateSha256 = new string('c', 64) }, () => true));
        Assert.Null(SavedPinReplacement.ForCard(fixture.Vault, new string('9', 40), () => true));
        Assert.Null(SavedPinReplacement.ForCard(fixture.Vault, s_user.Account, () => true));
        fixture.Ready = false;
        Assert.Null(fixture.Begin(card: false));
        Assert.Null(fixture.Begin(card: true));
    }

    [Theory]
    [InlineData(false, "deleted")]
    [InlineData(true, "deleted")]
    [InlineData(false, "all")]
    [InlineData(true, "all")]
    [InlineData(false, "locked")]
    [InlineData(true, "locked")]
    [InlineData(false, "running")]
    [InlineData(true, "running")]
    public void A_form_left_open_writes_nothing_after_a_deletion_a_lock_or_a_started_operation(bool card, string what)
    {
        using var fixture = new Fixture();
        var form = fixture.Begin(card)!;
        switch (what)
        {
            case "deleted" when card: fixture.Vault.Delete(Card); break;
            case "deleted": Assert.True(fixture.Store.Forget(s_user)); break;
            case "all": Assert.True(fixture.Store.ForgetAll()); break;
            case "locked": form.Withdraw(); break;
            default: fixture.Ready = false; break;
        }
        var before = fixture.Vault.Values.ToArray();
        Assert.False(form.IsAvailable);
        Assert.Equal(SavedPinOutcome.Withdrawn, form.Save("4444", "4444"));
        Assert.Equal(before, fixture.Vault.Values);
    }

    [Fact]
    public void A_PIN_saved_again_after_a_deletion_is_not_overwritten_by_the_old_form()
    {
        using var fixture = new Fixture();
        var form = fixture.Begin(card: false)!;
        Assert.True(fixture.Store.Forget(s_user));
        fixture.Vault.Values[s_user.Account] = "6666";
        Assert.Equal(SavedPinOutcome.Withdrawn, form.Save("4444", "4444"));
        Assert.Equal("6666", fixture.Value(card: false));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void A_refused_write_is_never_called_saved(bool card)
    {
        using var fixture = new Fixture();
        var form = fixture.Begin(card)!;
        fixture.Vault.DuringSave = () => throw new InvalidOperationException("Synthetic locker failure");
        Assert.Equal(SavedPinOutcome.Failed, form.Save("4444", "4444"));
        // The locker lost the credential: neither saved nor open for another try.
        fixture.Vault.DuringSave = () => fixture.Vault.Values.Clear();
        Assert.Equal(SavedPinOutcome.Withdrawn, form.Save("4444", "4444"));
        Assert.False(form.IsAvailable);
    }

    [Fact]
    public void Saved_cards_list_ID_cards_only_and_the_token_page_lists_every_other_saved_PIN()
    {
        using var fixture = new Fixture();
        using var files = new TestFiles();
        TokenPinIdentity[] others = [new("epass2003", "user", new string('a', 64)), new("sac-mpass", "user", new string('b', 64)),
            new("safenet-client", "user", new string('c', 64)), new("cryptomate-client", "user", new string('d', 64))];
        foreach (var other in others) fixture.Vault.Values[other.Account] = "5555";
        var cards = new SavedCards(files.DirectoryPath, fixture.Vault, copy => copy, copy => copy).List();
        Assert.Equal(Card, Assert.Single(cards).Id);
        // Disconnected, of installed clients, without metadata: none becomes impossible to delete.
        var tokens = SavedTokenRow.List(fixture.Store.List(), []);
        Assert.Equal(others.Append(s_user).Append(s_signature).Select(identity => identity.Account).Order(),
            tokens.Select(token => token.Identity.Account).Order());
        Assert.Equal(fixture.Vault.Values.Count, cards.Count + tokens.Count);
        Assert.All(tokens, token => Assert.True(token.HasPin && fixture.Store.Forget(token.Identity)));
        Assert.Equal([Card], fixture.Vault.Values.Keys);
    }
}
