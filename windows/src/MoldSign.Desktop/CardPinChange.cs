using MoldSign.Core;

namespace MoldSign.Desktop;

#if !LEGACY
/// <summary>One card insertion, captured when the holder opens the dialog.</summary>
public sealed class CardPinChangeTarget
{
    private readonly WalletCard _card;
    public string Reader => _card.Reader;
    public CertificateSummary Certificate { get; }

    /// <summary>A USB token's user PIN, instead of the PINs of an ID card.</summary>
    public bool IsToken { get; }

    /// <summary>Every certificate of this insertion: they share the token's user PIN.</summary>
    public IReadOnlyList<CertificateSummary> Certificates => _card.Certificates;

    private CardPinChangeTarget(WalletCard card, CertificateSummary certificate, bool isToken = false)
    {
        _card = card;
        IsToken = isToken;
        Certificate = certificate with { Der = [.. certificate.Der] };
    }

    /// <summary>The user PIN of a native token in a local reader; <paramref name="certificate"/> is one of its choices.</summary>
    public static CardPinChangeTarget? CaptureToken(WalletCard? card, CertificateSummary? certificate, bool usePhone, bool isDemo)
    {
        if (usePhone || card is not { Problem: null } || !TokenPinOperation.IsNativeUser(certificate) || string.IsNullOrWhiteSpace(card.Reader) ||
            isDemo != (certificate!.Der.Length == 0) || !Holds(card, certificate)) return null;
        return new CardPinChangeTarget(card, certificate, isToken: true);
    }

    private static bool Holds(WalletCard card, CertificateSummary certificate) => card.Certificates.Append(card.Certificate).OfType<CertificateSummary>()
        .Any(found => found.Der.AsSpan().SequenceEqual(certificate.Der) && found.IsIDPrime == certificate.IsIDPrime &&
            found.UsesSignaturePin == certificate.UsesSignaturePin);

    /// <summary>The same insertion is still in its reader. A token need not be the card that signs.</summary>
    public bool Matches(WalletCard? selected, IEnumerable<WalletCard> cards, bool usePhone, bool isDemo) => IsToken
        ? !usePhone && isDemo == (Certificate.Der.Length == 0) && cards.Any(card => ReferenceEquals(card, _card)) && Holds(_card, Certificate)
        : Matches(selected, usePhone, isDemo);

    public static CardPinChangeTarget? Capture(WalletCard? selected, bool usePhone, bool isDemo)
    {
        // The three PINs changed here are the Moldovan card's. A Romanian identity card is not offered the change.
        if (usePhone || selected is not { Problem: null, Certificate: { } certificate } || certificate.IsUsbToken ||
            certificate.IsRomanianCEI || string.IsNullOrWhiteSpace(selected.Reader) || string.IsNullOrWhiteSpace(certificate.Sha1)) return null;
        if (isDemo ? Identity.DemoIdentity.Person(certificate) is null : certificate.Der.Length == 0) return null;
        return new CardPinChangeTarget(selected, certificate);
    }

    // CardWallet keeps the same object across reader snapshots, replacing it on a re-read or re-insertion.
    public bool Matches(WalletCard? selected, bool usePhone, bool isDemo) =>
        !usePhone && ReferenceEquals(_card, selected) && isDemo == (Certificate.Der.Length == 0) &&
        Certificate.Der.AsSpan().SequenceEqual(_card.Certificate!.Der);
}
#endif

/// <summary>How a PIN change ended.</summary>
public enum PinChangeEnd
{
    /// <summary>All three of the card's PINs are the new one.</summary>
    Changed,
    /// <summary>The card stopped the change, or the two PINs were refused before anything was sent.</summary>
    Stopped,
    /// <summary>The card or the reader failed before anything was changed.</summary>
    Failed,
    /// <summary>No card in a reader of this computer.</summary>
    Unavailable,
}

/// <summary>
/// The result of a PIN change, for its dialog. <paramref name="Saved"/> says what happened to a PIN saved for the
/// card; <paramref name="Counters"/> are missing when the card could not be read once more after the change.
/// </summary>
public sealed record PinChangeOutcome(PinChangeEnd End, SavedPinAction Saved = SavedPinAction.Keep,
                                      CardPinStatus? Counters = null, PinChangeException? Stop = null,
                                      CardErrorKind? Failure = null)
{
    public bool Succeeded => End == PinChangeEnd.Changed;

    /// <summary>The typed current PIN was refused: it is typed again, never sent again as it is.</summary>
    public bool WrongCurrentPin => Stop?.Failure == PinChangeFailure.WrongPin;

    /// <summary>False while another try with the typed PINs can still help: a wrong or refused PIN, a card that went away.</summary>
    public bool IsFinal => End switch
    {
        PinChangeEnd.Changed or PinChangeEnd.Unavailable => true,
        PinChangeEnd.Failed => Failure == CardErrorKind.CardChanged,
        _ => Stop is null || !Stop.Messages.Any(message => message is PinChangeMessage.RunAgain or PinChangeMessage.WrongPin
            or PinChangeMessage.NewPinFormat or PinChangeMessage.CurrentPinLength or PinChangeMessage.NewPinSameAsCurrent),
    };

    /// <summary>
    /// What the dialog says, most important first. <paramref name="text"/> formats a string-table key with its
    /// arguments; <paramref name="failure"/> words a card or reader failure.
    /// </summary>
    public IReadOnlyList<string> Lines(Func<string, object[], string> text, Func<CardErrorKind?, string> failure)
    {
        ArgumentNullException.ThrowIfNull(text);
        ArgumentNullException.ThrowIfNull(failure);
        var lines = new List<string>();
        switch (End)
        {
            case PinChangeEnd.Changed:
                lines.Add(text("PinChange_Done", []));
                if (Counters is { } counters) lines.Add(text("PinChange_Attempts", [counters.TriesLeft, counters.MaxTries]));
                break;
            case PinChangeEnd.Stopped when Stop is { } stop:
                lines.AddRange(stop.Messages.Select(message => CardPinChange.Message(message, stop, text)));
                break;
            case PinChangeEnd.Failed when Failure == CardErrorKind.CardChanged:
                lines.Add(text("PinChange_CardChanged", []));
                break;
            case PinChangeEnd.Unavailable:
                lines.Add(text("PinChange_ReaderOnly", []));
                break;
            default:
                lines.Add(failure(Failure));
                break;
        }
        if (Saved == SavedPinAction.Replace) lines.Add(text("PinChange_SavedReplaced", []));
        if (Saved == SavedPinAction.Delete) lines.Add(text("PinChange_SavedDeleted", []));
        return lines;
    }
}

/// <summary>
/// Changing the PIN of a card in a reader of this computer, as the Card page offers it: the rules for the three
/// fields, one run of the change, and what happens to a PIN saved for the card. Never for a card on a paired phone.
/// </summary>
public static class CardPinChange
{
    public static bool CanSubmit(string current, string replacement, string repeated) =>
        CardPinRules.IsChangeableCurrent(current) && CardPinRules.IsValidNew(replacement)
        && replacement == repeated && replacement != current;

    /// <summary>String-table key of what is wrong with the fields so far; null while nothing is.</summary>
    public static string? Hint(string current, string replacement, string repeated)
    {
        ArgumentNullException.ThrowIfNull(current);
        ArgumentNullException.ThrowIfNull(replacement);
        ArgumentNullException.ThrowIfNull(repeated);
        if (replacement.Any(c => c is < '0' or > '9')) return "PinChange_NewFormat";
        if (replacement.Length == CardPinRules.Length && replacement == current) return "PinChange_Same";
        if (repeated.Length > 0 && repeated.Length >= replacement.Length && repeated != replacement) return "PinChange_Mismatch";
        if (current.Length > 0 && current.Length < CardPinRules.Length && replacement.Length > 0) return "PinChange_CurrentLength";
        return null;
    }

    /// <summary>The progress line of a step.</summary>
    public static string Step(PinChangeStep step, Func<string, object[], string> text)
    {
        ArgumentNullException.ThrowIfNull(text);
        return step.Stage switch
        {
            PinChangeStage.CheckingCard => text("PinChange_StepCard", []),
            PinChangeStage.CheckingCurrentPin => text("PinChange_StepCurrent", []),
            PinChangeStage.Changing => text("PinChange_StepChanging",
                [Math.Max(0, CardPinRules.ChangeOrder.ToList().IndexOf(step.Reference ?? CardPinReference.Signature)) + 1]),
            _ => text("PinChange_Done", []),
        };
    }

    internal static string Message(PinChangeMessage message, PinChangeException stop, Func<string, object[], string> text) =>
        message switch
        {
            PinChangeMessage.NewPinFormat => text("PinChange_NewFormat", []),
            PinChangeMessage.CurrentPinLength => text("PinChange_CurrentLength", []),
            PinChangeMessage.NewPinSameAsCurrent => text("PinChange_Same", []),
            PinChangeMessage.WrongPin => text("PinChange_Wrong", [stop.RemainingAttempts ?? 0]),
            PinChangeMessage.Blocked => text("PinChange_Blocked", []),
            PinChangeMessage.AnotherPinBlocked => text("PinChange_BlockedOther", []),
            PinChangeMessage.DifferentPin => text("PinChange_Different", [stop.RemainingAttempts ?? 0]),
            PinChangeMessage.Refused => text("PinChange_Refused", [(stop.StatusWord ?? 0).ToString("X4", System.Globalization.CultureInfo.InvariantCulture)]),
            PinChangeMessage.Interrupted => text("PinChange_Interrupted", []),
            PinChangeMessage.RunAgain => text("PinChange_Incomplete", []),
            PinChangeMessage.SigningUsesCurrentPin => text("PinChange_StillCurrent", []),
            _ => text("PinChange_MainUnknown", []),
        };

#if !LEGACY
    /// <summary>
    /// One run of the change. <paramref name="change"/> is the card's side (the signing service, or a stand-in for
    /// fictional cards) and is called at most once: nothing is retried. A PIN already saved for the card follows
    /// the PIN that signs (<see cref="PinChangeException.SavedPinAction"/>): replaced by the new one, or deleted
    /// when it cannot be replaced or it is no longer known which PIN signs. A card without a saved PIN gets none.
    /// </summary>
    public static PinChangeOutcome Run(string current, string replacement, string? certificateSha1, IPinVault vault,
                                       Func<CardPinStatus?> change)
    {
        ArgumentNullException.ThrowIfNull(vault);
        ArgumentNullException.ThrowIfNull(change);
        try
        {
            CardPinRules.ValidateChange(current, replacement);
        }
        catch (PinChangeException refused)
        {
            return new PinChangeOutcome(PinChangeEnd.Stopped, Stop: refused);
        }
        if (string.IsNullOrEmpty(certificateSha1)) return new PinChangeOutcome(PinChangeEnd.Unavailable);

        CardPinStatus? counters = null;
        PinChangeException? stop = null;
        var wanted = SavedPinAction.Replace;
        try
        {
            counters = change();
        }
        catch (PinChangeException stopped)
        {
            stop = stopped;
            wanted = stopped.SavedPinAction;
        }
        catch (CardException failed)
        {
            // No card, another card, a lost reader: nothing was changed.
            return new PinChangeOutcome(PinChangeEnd.Failed, Failure: failed.Kind);
        }

        var saved = SavedPinAction.Keep;
        if (wanted != SavedPinAction.Keep && vault.Contains(certificateSha1))
        {
            saved = wanted;
            if (wanted == SavedPinAction.Replace)
            {
                try
                {
                    vault.Save(replacement, certificateSha1);
                }
                catch (Exception e) when (e is not OutOfMemoryException)
                {
                    // The old PIN no longer signs: better none than one that spends a try.
                    saved = SavedPinAction.Delete;
                }
            }
            if (saved == SavedPinAction.Delete) vault.Delete(certificateSha1);
        }
        return stop is null
            ? new PinChangeOutcome(PinChangeEnd.Changed, saved, counters)
            : new PinChangeOutcome(PinChangeEnd.Stopped, saved, Stop: stop);
    }

    /// <summary>Fictional cards: the steps are shown and nothing is sent anywhere.</summary>
    public static CardPinStatus Simulate(Action<PinChangeStep>? progress, TimeSpan pause)
    {
        progress?.Invoke(new PinChangeStep(PinChangeStage.CheckingCurrentPin));
        foreach (var reference in CardPinRules.ChangeOrder)
        {
            if (pause > TimeSpan.Zero) Thread.Sleep(pause);
            progress?.Invoke(new PinChangeStep(PinChangeStage.Changing, reference));
        }
        if (pause > TimeSpan.Zero) Thread.Sleep(pause);
        return new CardPinStatus(10, 10);
    }
#endif
}
