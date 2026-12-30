using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>PIN actions of a USB token, in the order every menu shows them.</summary>
public enum TokenPinAction { Change, NewWithPuk, ChangeSaved, Save, Delete, Help }

/// <summary>One menu entry. <paramref name="ReasonKey"/> says in words why it cannot be used.</summary>
public sealed record TokenPinMenuItem(TokenPinAction Action, string TextKey, bool Enabled = true, string? ReasonKey = null)
{
    public string AutomationId => "TokenPin" + Action;
}

/// <summary>The PIN part of a token's menu, the same for the face, the tray and the settings.</summary>
public static class TokenPinMenu
{
    /// <summary>Not implemented yet, on a token or an ID card.</summary>
    public static TokenPinMenuItem NewWithPuk { get; } = new(TokenPinAction.NewWithPuk, "Token_ActionNewPinPuk", Enabled: false);

    /// <param name="native">ePass2003 or SafeNet over this app's own driver, never an installed client.</param>
    /// <param name="signaturePin">The certificate signs with the SafeNet signature PIN.</param>
    /// <param name="ready">The token is in a local reader, was read, and nothing is running.</param>
    /// <param name="available">The core offers the change for this family.</param>
    /// <param name="saved">This computer keeps the PIN of the certificate.</param>
    /// <param name="canSave">This computer may keep PINs.</param>
    public static IReadOnlyList<TokenPinMenuItem> Items(bool native, bool signaturePin, bool ready, bool available, bool saved, bool canSave = true)
    {
        if (!native) return [];
        // "Change saved PIN" needs no token, only the PIN this computer keeps.
        TokenPinMenuItem[] kept = saved
            ? [new(TokenPinAction.ChangeSaved, "Token_ActionChangeSavedPin"), new(TokenPinAction.Delete, "Token_ActionDeletePin")]
            : [new(TokenPinAction.Save, "Token_ActionSavePin", canSave && ready)];
        return
        [
            new(TokenPinAction.Change, "Token_ActionChangePin", ready && available && !signaturePin,
                signaturePin ? "Token_SignaturePinNoChange" : ready ? null : "Token_ConnectToChange"),
            NewWithPuk,
            .. kept,
            new(TokenPinAction.Help, "Token_PinChangeHelpTitle"),
        ];
    }
}

/// <summary>One line of the checklist under the new PIN: neutral until something was typed.</summary>
public enum PinCheck { Neutral, Met, Unmet }

/// <summary>The three rules a person can see being met while typing.</summary>
public sealed record TokenPinChecklist(PinCheck Format, PinCheck Different, PinCheck Match)
{
    public static TokenPinChecklist For(string current, string replacement, string repeated)
    {
        ArgumentNullException.ThrowIfNull(current);
        ArgumentNullException.ThrowIfNull(replacement);
        ArgumentNullException.ThrowIfNull(repeated);
        static PinCheck Is(bool met) => met ? PinCheck.Met : PinCheck.Unmet;
        return new(
            replacement.Length == 0 ? PinCheck.Neutral : Is(replacement.Length is >= 8 and <= 16 && replacement.All(c => c is >= '0' and <= '9')),
            replacement.Length == 0 || current.Length == 0 ? PinCheck.Neutral : Is(replacement != current),
            repeated.Length == 0 ? PinCheck.Neutral : Is(repeated == replacement));
    }
}

/// <summary>How a token PIN change ended, for its dialog.</summary>
public enum TokenPinEnd
{
    Changed,
    /// <summary>The typed current PIN was refused. It is typed again, never sent again as it is.</summary>
    WrongCurrent,
    Blocked,
    /// <summary>The PIN may or may not have changed: no further attempt is offered.</summary>
    Unknown,
    /// <summary>The token accepted the current PIN and refused the new one.</summary>
    Refused,
    TooFewAttempts,
    /// <summary>Nothing was sent, because a saved PIN could not be deleted first.</summary>
    SavedPinNotDeleted,
    CardChanged,
    /// <summary>Stopped before the PIN was sent.</summary>
    Stopped,
}

/// <summary>The result of one token PIN change. It carries no PIN.</summary>
public sealed record TokenPinChangeSummary(TokenPinEnd End, int? Remaining = null, bool PostcheckMissing = false, bool SavedDeleted = false)
{
    public bool Succeeded => End == TokenPinEnd.Changed;

    /// <summary>Only a person can correct a wrong or refused PIN and submit again.</summary>
    public bool IsFinal => End is not (TokenPinEnd.WrongCurrent or TokenPinEnd.Refused);

    public static TokenPinChangeSummary From(TokenPinChangeResult result, bool savedDeleted)
    {
        ArgumentNullException.ThrowIfNull(result);
        return new(result.Kind switch
        {
            TokenPinChangeResultKind.Changed or TokenPinChangeResultKind.ChangedPostcheckUnavailable => TokenPinEnd.Changed,
            TokenPinChangeResultKind.WrongCurrent => TokenPinEnd.WrongCurrent,
            TokenPinChangeResultKind.Blocked => TokenPinEnd.Blocked,
            TokenPinChangeResultKind.PolicyRefusedUnchanged => TokenPinEnd.Refused,
            TokenPinChangeResultKind.AuthenticationUnknown or TokenPinChangeResultKind.ChangeOutcomeUnknown => TokenPinEnd.Unknown,
            _ => TokenPinEnd.Stopped,
        }, result.Remaining, result.Kind == TokenPinChangeResultKind.ChangedPostcheckUnavailable, savedDeleted);
    }

    /// <param name="mayHaveBeenSent">The core passed its last check before the PIN: what followed is not known.</param>
    public static TokenPinChangeSummary From(Exception error, bool mayHaveBeenSent, bool savedDeleted)
    {
        var end = mayHaveBeenSent ? TokenPinEnd.Unknown : error switch
        {
            TokenPinChangeStop { Kind: TokenPinChangeStopKind.RetryBudgetUnsafe } => TokenPinEnd.TooFewAttempts,
            CardException { Kind: CardErrorKind.CardChanged or CardErrorKind.NoCard or CardErrorKind.NoReader } => TokenPinEnd.CardChanged,
            _ => TokenPinEnd.Stopped,
        };
        return new(end, (error as TokenPinChangeStop)?.Remaining, SavedDeleted: savedDeleted);
    }

    /// <summary>What the dialog says, most important first.</summary>
    public IReadOnlyList<string> Lines(Func<string, object[], string> text)
    {
        ArgumentNullException.ThrowIfNull(text);
        var lines = new List<string>
        {
            End switch
            {
                TokenPinEnd.Changed => text("PinChange_Done", []),
                TokenPinEnd.WrongCurrent when Remaining is { } left => text("TokenChange_Wrong", [left]),
                TokenPinEnd.WrongCurrent => text("TokenChange_WrongNoCount", []),
                TokenPinEnd.Blocked => text("TokenChange_Blocked", []),
                TokenPinEnd.Unknown => text("TokenChange_Unknown", []),
                TokenPinEnd.Refused => text("TokenChange_Refused", []),
                TokenPinEnd.TooFewAttempts => text("TokenChange_TooFew", []),
                TokenPinEnd.SavedPinNotDeleted => text("TokenChange_SavedNotDeleted", []),
                TokenPinEnd.CardChanged => text("TokenChange_CardChanged", []),
                _ => text("TokenChange_Stopped", []),
            },
        };
        if (PostcheckMissing) lines.Add(text("TokenChange_NoPostcheck", []));
        if (SavedDeleted) lines.Add(text("PinChange_SavedDeleted", []));
        return lines;
    }
}

/// <summary>Words and rules of the token variant of the Change PIN dialog.</summary>
public static class TokenPinChange
{
    /// <summary>With fewer attempts one typing error could block the token.</summary>
    public const int MinimumAttempts = 2;

    /// <summary>The last known count leaves no room for a typing error.</summary>
    public static bool TooFewAttempts(TokenPinRetries? retries) =>
        retries is { HasExactRemaining: true, Value: < MinimumAttempts };

    /// <summary>The public counter in words; null when the token said nothing usable.</summary>
    public static string? Attempts(TokenPinRetries? retries, Func<string, object[], string> text)
    {
        ArgumentNullException.ThrowIfNull(text);
        return retries switch
        {
            { HasExactRemaining: true, Value: { } left } => text("Pin_Attempts", [left]),
            { Maximum: { } maximum } => text("TokenChange_AttemptsUpTo", [maximum]),
            _ => null,
        };
    }

    public static string Step(TokenPinChangeStep step, Func<string, object[], string> text)
    {
        ArgumentNullException.ThrowIfNull(text);
        return text(step switch
        {
            TokenPinChangeStep.ReadingStatus => "TokenChange_StepStatus",
            TokenPinChangeStep.Changing => "TokenChange_StepChanging",
            TokenPinChangeStep.Done => "PinChange_Done",
            _ => "TokenChange_StepCard",
        }, []);
    }

    /// <summary>
    /// Previews with fictional tokens: the steps are shown, nothing is sent anywhere and the typed PINs are not read.
    /// </summary>
    public static TokenPinChangeSummary Simulate(string? state, Action<TokenPinChangeStep>? progress, TimeSpan pause)
    {
        foreach (var step in new[] { TokenPinChangeStep.CheckingCard, TokenPinChangeStep.ReadingStatus, TokenPinChangeStep.Changing })
        {
            progress?.Invoke(step);
            if (pause > TimeSpan.Zero) Thread.Sleep(pause);
        }
        return state switch
        {
            "wrong" => new(TokenPinEnd.WrongCurrent, 2, SavedDeleted: true),
            "blocked" => new(TokenPinEnd.Blocked, 0, SavedDeleted: true),
            "unknown" => new(TokenPinEnd.Unknown, SavedDeleted: true),
            "postcheck" => new(TokenPinEnd.Changed, PostcheckMissing: true, SavedDeleted: true),
            _ => new(TokenPinEnd.Changed, SavedDeleted: true),
        };
    }
}
