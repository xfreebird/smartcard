using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>The Card page's PIN change: field rules, one run, the saved PIN and the words, without a card.</summary>
public sealed class DesktopPinChangeTests
{
    private const string Current = "12345678";
    private const string New = "87651234";
    private static readonly CardPinReference[] BeforeMain = [CardPinReference.Signature, CardPinReference.Encryption];

    private static string Text(string key, object[] arguments) =>
        arguments.Length == 0 ? key : $"{key}({string.Join(",", arguments)})";

    private static IReadOnlyList<string> Lines(PinChangeOutcome outcome) => outcome.Lines(Text, kind => $"card:{kind}");

    [Fact]
    public void The_fields_say_what_is_wrong_before_anything_can_be_sent()
    {
        Assert.True(CardPinChange.CanSubmit(Current, New, New));
        Assert.False(CardPinChange.CanSubmit(Current, "8765a234", "8765a234"));
        Assert.Equal("PinChange_NewFormat", CardPinChange.Hint(Current, "8765a", ""));
        Assert.False(CardPinChange.CanSubmit(Current, New, "87651235"));
        Assert.False(CardPinChange.CanSubmit("123456", New, New));
        Assert.False(CardPinChange.CanSubmit(Current, Current, Current));
        Assert.Null(CardPinChange.Hint(Current, "8765", ""));
        Assert.Null(CardPinChange.Hint(Current, New, "8765"));
        Assert.Equal("PinChange_Mismatch", CardPinChange.Hint(Current, New, "87651235"));
        Assert.Equal("PinChange_Same", CardPinChange.Hint(Current, Current, ""));
        Assert.Equal("PinChange_CurrentLength", CardPinChange.Hint("1234", "8", ""));
    }

    [Fact]
    public void A_change_replaces_only_this_cards_saved_pin()
    {
        var vault = new Vault { ["card-a"] = Current, ["card-b"] = "55556666" };
        var calls = 0;
        var outcome = CardPinChange.Run(Current, New, "card-a", vault, () => { calls++; return new CardPinStatus(10, 10); });
        Assert.True(outcome.Succeeded && outcome.IsFinal);
        Assert.Equal(1, calls);
        Assert.Equal(SavedPinAction.Replace, outcome.Saved);
        Assert.Equal(New, vault["card-a"]);
        Assert.Equal("55556666", vault["card-b"]);
        Assert.Equal(["PinChange_Done", "PinChange_Attempts(10,10)", "PinChange_SavedReplaced"], Lines(outcome));
    }

    [Fact]
    public void A_card_without_a_saved_pin_gets_none()
    {
        var vault = new Vault();
        var outcome = CardPinChange.Run(Current, New, "card-a", vault, () => null);
        Assert.Equal(SavedPinAction.Keep, outcome.Saved);
        Assert.Empty(vault);
        Assert.Equal(["PinChange_Done"], Lines(outcome));
    }

    [Fact]
    public void A_saved_pin_that_cannot_be_replaced_is_deleted()
    {
        var vault = new Vault { ["card-a"] = Current };
        vault.SaveFails = true;
        var outcome = CardPinChange.Run(Current, New, "card-a", vault, () => new CardPinStatus(10, 10));
        Assert.Equal(SavedPinAction.Delete, outcome.Saved);
        Assert.Empty(vault);
        Assert.Equal("PinChange_SavedDeleted", Lines(outcome)[^1]);
    }

    [Theory]
    [InlineData(Current, "1234", "PinChange_NewFormat")]
    [InlineData("123456", New, "PinChange_CurrentLength")]
    [InlineData(Current, Current, "PinChange_Same")]
    public void Pins_the_card_cannot_take_are_refused_before_anything_is_sent(string current, string replacement, string line)
    {
        var vault = new Vault { ["card-a"] = Current };
        var outcome = CardPinChange.Run(current, replacement, "card-a", vault, () => throw new InvalidOperationException("sent"));
        Assert.Equal(PinChangeEnd.Stopped, outcome.End);
        Assert.False(outcome.IsFinal);
        Assert.Equal([line], Lines(outcome));
        Assert.Equal(Current, vault["card-a"]);
    }

    [Fact]
    public void The_dialog_targets_one_local_wallet_card_and_one_insertion()
    {
        var certificate = CertificateSummary.FromDer(IdentityGuardTests.TestCertificate("CN=Reader A"));
        var card = new WalletCard("Reader A", 1, 1, certificate);
        Assert.Null(CardPinChangeTarget.Capture(null, false, false));
        Assert.Null(CardPinChangeTarget.Capture(card, true, false));
        Assert.Null(CardPinChangeTarget.Capture(card with { Reader = "" }, false, false));
        Assert.Null(CardPinChangeTarget.Capture(card with { Problem = CardErrorKind.NoCard }, false, false));
        Assert.Null(CardPinChangeTarget.Capture(card with { Certificate = null }, false, false));
        var target = Assert.IsType<CardPinChangeTarget>(CardPinChangeTarget.Capture(card, false, false));

        Assert.True(target.Matches(card, false, false));
        Assert.False(target.Matches(card, true, false));
        Assert.False(target.Matches(card, false, true));
        Assert.False(target.Matches(null, false, false));
        Assert.False(target.Matches(card with { Reader = "Reader B" }, false, false));
        Assert.False(target.Matches(card with { Generation = 2 }, false, false));
        Assert.False(target.Matches(card with { ReadToken = 2 }, false, false));
        certificate.Der[0] ^= 1;
        Assert.False(target.Matches(card, false, false));
    }

    [Fact]
    public void Demo_cards_only_allow_a_simulated_change()
    {
        var card = new WalletCard("Demo", 1, 1, MoldSign.Desktop.Identity.DemoIdentity.Certificate());
        Assert.Null(CardPinChangeTarget.Capture(card, false, false));
        var target = Assert.IsType<CardPinChangeTarget>(CardPinChangeTarget.Capture(card, false, true));
        Assert.True(target.Matches(card, false, true));
        Assert.False(target.Matches(card, false, false));
    }

    [Fact]
    public void Changed_identity_ends_the_dialog_and_keeps_the_saved_pin()
    {
        var vault = new Vault { ["card-a"] = Current };
        var outcome = CardPinChange.Run(Current, New, "card-a", vault,
            () => throw new CardException(CardErrorKind.CardChanged, "changed"));
        Assert.True(outcome.IsFinal);
        Assert.Equal(["PinChange_CardChanged"], Lines(outcome));
        Assert.Equal(Current, vault["card-a"]);
    }

    [Fact]
    public void Without_a_card_in_a_reader_nothing_runs()
    {
        var outcome = CardPinChange.Run(Current, New, null, new Vault(), () => throw new InvalidOperationException("sent"));
        Assert.Equal(PinChangeEnd.Unavailable, outcome.End);
        Assert.True(outcome.IsFinal);
        Assert.Equal(["PinChange_ReaderOnly"], Lines(outcome));
    }

    [Fact]
    public void A_wrong_current_pin_changes_nothing_and_keeps_the_saved_pin()
    {
        var vault = new Vault { ["card-a"] = "00001111" };
        var outcome = CardPinChange.Run(Current, New, "card-a", vault,
            () => throw new PinChangeException(PinChangeFailure.WrongPin, "wrong", remainingAttempts: 9));
        Assert.True(outcome.WrongCurrentPin);
        Assert.False(outcome.IsFinal);
        Assert.Equal(SavedPinAction.Keep, outcome.Saved);
        Assert.Equal("00001111", vault["card-a"]);
        Assert.Equal(["PinChange_Wrong(9)"], Lines(outcome));
    }

    [Fact]
    public void A_change_stopped_before_the_signing_pin_keeps_the_saved_pin_and_asks_to_run_again()
    {
        var vault = new Vault { ["card-a"] = Current };
        var outcome = CardPinChange.Run(Current, New, "card-a", vault,
            () => throw new PinChangeException(PinChangeFailure.Stopped, "stopped", CardPinReference.Main, BeforeMain));
        Assert.False(outcome.IsFinal);
        Assert.Equal(Current, vault["card-a"]);
        Assert.Equal(["PinChange_Interrupted", "PinChange_Incomplete", "PinChange_StillCurrent"], Lines(outcome));
    }

    [Fact]
    public void An_unknown_end_of_the_last_change_deletes_the_saved_pin()
    {
        var vault = new Vault { ["card-a"] = Current, ["card-b"] = "55556666" };
        var outcome = CardPinChange.Run(Current, New, "card-a", vault,
            () => throw new PinChangeException(PinChangeFailure.OutcomeUnknown, "lost", CardPinReference.Main, BeforeMain));
        Assert.Equal(SavedPinAction.Delete, outcome.Saved);
        Assert.Equal(["card-b"], vault.SavedCards());
        Assert.Equal(["PinChange_Interrupted", "PinChange_Incomplete", "PinChange_MainUnknown", "PinChange_SavedDeleted"], Lines(outcome));
    }

    [Fact]
    public void A_blocked_pin_ends_the_dialog_and_a_card_failure_can_be_tried_again()
    {
        var blocked = CardPinChange.Run(Current, New, "card-a", new Vault(),
            () => throw new PinChangeException(PinChangeFailure.Blocked, "blocked", CardPinReference.Main));
        Assert.True(blocked.IsFinal);
        Assert.Equal(["PinChange_Blocked"], Lines(blocked));

        var refused = CardPinChange.Run(Current, New, "card-a", new Vault(),
            () => throw new PinChangeException(PinChangeFailure.Refused, "refused", CardPinReference.Signature, statusWord: 0x6A80));
        Assert.Equal("PinChange_Refused(6A80)", Lines(refused)[0]);

        var vault = new Vault { ["card-a"] = Current };
        var failed = CardPinChange.Run(Current, New, "card-a", vault, () => throw new CardException(CardErrorKind.NoCard, "no card"));
        Assert.Equal(PinChangeEnd.Failed, failed.End);
        Assert.False(failed.IsFinal);
        Assert.Equal(["card:NoCard"], Lines(failed));
        Assert.Equal(Current, vault["card-a"]);
    }

    [Fact]
    public void Steps_are_numbered_in_the_cards_order_and_the_simulation_touches_nothing()
    {
        var steps = new List<string>();
        var counters = CardPinChange.Simulate(step => steps.Add(CardPinChange.Step(step, Text)), TimeSpan.Zero);
        Assert.Equal(new CardPinStatus(10, 10), counters);
        Assert.Equal(["PinChange_StepCurrent", "PinChange_StepChanging(1)", "PinChange_StepChanging(2)", "PinChange_StepChanging(3)"], steps);
        Assert.Equal("PinChange_StepCard", CardPinChange.Step(new PinChangeStep(PinChangeStage.CheckingCard), Text));
    }

    private sealed class Vault : Dictionary<string, string>, IPinVault
    {
        public bool SaveFails { get; set; }
        public void Save(string pin, string certificateSha1)
        {
            if (SaveFails) throw new InvalidOperationException("vault");
            this[certificateSha1] = pin;
        }
        public bool Contains(string certificateSha1) => ContainsKey(certificateSha1);
        public Task<string?> LoadAsync(string certificateSha1, string reason) => Task.FromResult(TryGetValue(certificateSha1, out var pin) ? pin : null);
        public void Delete(string certificateSha1) => Remove(certificateSha1);
        public void DeleteAll() => Clear();
        public IReadOnlyList<string> SavedCards() => [.. Keys];
    }
}
