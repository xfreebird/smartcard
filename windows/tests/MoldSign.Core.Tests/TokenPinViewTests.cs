using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>The menu, checklist and endings both Windows apps show for a token PIN change. The Windows 7 tests compile this file too.</summary>
public sealed class TokenPinViewTests
{
    private static string Text(string key, object[] arguments) => arguments.Length == 0 ? key : $"{key}({string.Join(",", arguments)})";

    [Fact]
    public void A_native_token_menu_has_change_the_PUK_stub_save_or_delete_and_help_in_that_order()
    {
        var items = TokenPinMenu.Items(native: true, signaturePin: false, ready: true, available: true, saved: false);
        Assert.Equal([TokenPinAction.Change, TokenPinAction.NewWithPuk, TokenPinAction.Save, TokenPinAction.Help], items.Select(item => item.Action));
        Assert.Equal([true, false, true, true], items.Select(item => item.Enabled));
        Assert.All(items, item => Assert.Null(item.ReasonKey));
        var saved = TokenPinMenu.Items(true, false, true, true, saved: true);
        Assert.Equal([TokenPinAction.Change, TokenPinAction.NewWithPuk, TokenPinAction.ChangeSaved, TokenPinAction.Delete, TokenPinAction.Help],
            saved.Select(item => item.Action));
        Assert.Equal(("Token_ActionChangeSavedPin", true), (saved[2].TextKey, saved[2].Enabled));
        Assert.Empty(TokenPinMenu.Items(native: false, false, true, true, true));
    }

    [Theory]
    [InlineData(true, true, true, "Token_SignaturePinNoChange")]
    [InlineData(false, false, true, "Token_ConnectToChange")]
    [InlineData(false, true, false, null)]
    public void Change_is_disabled_with_a_reason_and_a_saved_PIN_can_still_be_deleted(bool signature, bool ready, bool available, string? reason)
    {
        var items = TokenPinMenu.Items(true, signature, ready, available, saved: true);
        Assert.False(items[0].Enabled);
        Assert.Equal(reason, items[0].ReasonKey);
        // Neither needs the token: the saved PIN is on this computer.
        Assert.True(items[2] is { Action: TokenPinAction.ChangeSaved, Enabled: true } && items[3] is { Action: TokenPinAction.Delete, Enabled: true });
    }

    [Fact]
    public void A_fingerprint_is_read_whole_in_groups_of_eight_and_only_a_menu_line_is_short()
    {
        var sha = string.Concat(Enumerable.Repeat("0123456789abcdef", 4));
        var full = CertificateFingerprint.Full(sha);
        Assert.Equal("01234567 89ABCDEF 01234567 89ABCDEF 01234567 89ABCDEF 01234567 89ABCDEF", full);
        Assert.Equal(sha, full.Replace(" ", "").ToLowerInvariant());
        Assert.Equal("SHA-256 " + full, CertificateFingerprint.Labelled(sha));
        Assert.Equal("01234567 89ABCDEF 01234567 89ABCDEF\n01234567 89ABCDEF 01234567 89ABCDEF", CertificateFingerprint.TwoLines(sha));
        Assert.Equal("SHA-256 0123456789ABCDEF", CertificateFingerprint.Short(sha));
    }

    [Theory]
    [InlineData(SavedPinKind.IdentityCard, "1234", true)]
    [InlineData(SavedPinKind.IdentityCard, "123456789", false)]
    [InlineData(SavedPinKind.IdentityCard, "12a4", false)]
    [InlineData(SavedPinKind.SafeNetUser, "1234567890123456", true)]
    [InlineData(SavedPinKind.SafeNetSignature, "12345678901234567", false)]
    [InlineData(SavedPinKind.EPass2003, "Fixture-1", true)]
    [InlineData(SavedPinKind.EPass2003, "abc", false)]
    public void The_saved_PIN_form_asks_for_a_valid_PIN_twice(SavedPinKind kind, string pin, bool valid)
    {
        Assert.Equal(valid, SavedPinForm.CanSave(kind, pin, pin));
        Assert.False(SavedPinForm.CanSave(kind, pin, pin + "1") || SavedPinForm.CanSave(kind, pin, "") || SavedPinForm.CanSave(kind, "", ""));
        Assert.Equal(valid, SavedPinForm.ProblemKey(kind, pin, pin) is null);
        if (valid) Assert.Equal("card_pin_mismatch", SavedPinForm.ProblemKey(kind, pin, "0"));
    }

    [Fact]
    public void The_checklist_is_neutral_until_typed_and_never_trims()
    {
        Assert.Equal(new(PinCheck.Neutral, PinCheck.Neutral, PinCheck.Neutral), TokenPinChecklist.For("87654321", "", ""));
        Assert.Equal(new(PinCheck.Unmet, PinCheck.Met, PinCheck.Unmet), TokenPinChecklist.For("87654321", "1234567", "1"));
        Assert.Equal(new(PinCheck.Met, PinCheck.Unmet, PinCheck.Met), TokenPinChecklist.For("12345678", "12345678", "12345678"));
        Assert.Equal(PinCheck.Unmet, TokenPinChecklist.For("1", "1234567a", "").Format);
        Assert.Equal(PinCheck.Unmet, TokenPinChecklist.For("1", new string('1', 17), "").Format);
        Assert.Equal(PinCheck.Met, TokenPinChecklist.For("1", new string('1', 16), "").Format);
    }

    [Fact]
    public void Attempts_say_what_the_token_says_and_fewer_than_two_stop_the_change()
    {
        TokenPinRetries Left(int value) => new(TokenPinCounterMeaning.Remaining, value);
        Assert.Equal("Pin_Attempts(3)", TokenPinChange.Attempts(Left(3), Text));
        Assert.Equal("TokenChange_AttemptsUpTo(7)", TokenPinChange.Attempts(new(Maximum: 7), Text));
        Assert.Null(TokenPinChange.Attempts(null, Text));
        Assert.True(TokenPinChange.TooFewAttempts(Left(1)) && TokenPinChange.TooFewAttempts(Left(0)));
        Assert.False(TokenPinChange.TooFewAttempts(Left(2)) || TokenPinChange.TooFewAttempts(new(Maximum: 7)) || TokenPinChange.TooFewAttempts(null));
    }

    [Theory]
    [InlineData(TokenPinChangeResultKind.Changed, TokenPinEnd.Changed, true, "PinChange_Done")]
    [InlineData(TokenPinChangeResultKind.ChangedPostcheckUnavailable, TokenPinEnd.Changed, true, "PinChange_Done|TokenChange_NoPostcheck")]
    [InlineData(TokenPinChangeResultKind.WrongCurrent, TokenPinEnd.WrongCurrent, false, "TokenChange_Wrong(2)")]
    [InlineData(TokenPinChangeResultKind.Blocked, TokenPinEnd.Blocked, true, "TokenChange_Blocked")]
    [InlineData(TokenPinChangeResultKind.AuthenticationUnknown, TokenPinEnd.Unknown, true, "TokenChange_Unknown")]
    [InlineData(TokenPinChangeResultKind.ChangeOutcomeUnknown, TokenPinEnd.Unknown, true, "TokenChange_Unknown")]
    [InlineData(TokenPinChangeResultKind.PolicyRefusedUnchanged, TokenPinEnd.Refused, false, "TokenChange_Refused")]
    [InlineData(TokenPinChangeResultKind.StoppedBeforeChange, TokenPinEnd.Stopped, true, "TokenChange_Stopped")]
    public void Every_result_has_one_ending_and_an_unknown_one_is_final(TokenPinChangeResultKind kind, TokenPinEnd end, bool final, string lines)
    {
        var summary = TokenPinChangeSummary.From(new TokenPinChangeResult(kind, 2), savedDeleted: false);
        Assert.Equal((end, final, end == TokenPinEnd.Changed), (summary.End, summary.IsFinal, summary.Succeeded));
        Assert.Equal(lines, string.Join("|", summary.Lines(Text)));
        Assert.Equal("PinChange_SavedDeleted", (summary with { SavedDeleted = true }).Lines(Text)[^1]);
    }

    [Fact]
    public void An_error_after_the_last_check_is_unknown_and_before_it_nothing_was_sent()
    {
        TokenPinEnd End(Exception error, bool sent) => TokenPinChangeSummary.From(error, sent, false).End;
        Assert.Equal(TokenPinEnd.Unknown, End(new IOException(), true));
        Assert.Equal(TokenPinEnd.Stopped, End(new IOException(), false));
        Assert.Equal(TokenPinEnd.TooFewAttempts, End(TokenPinChangeStop.RetryBudgetUnsafe(1), false));
        Assert.Equal(TokenPinEnd.CardChanged, End(new CardException(CardErrorKind.CardChanged, "fixture"), false));
    }
}
