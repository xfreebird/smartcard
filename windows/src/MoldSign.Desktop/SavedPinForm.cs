using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>Which PIN is typed: it decides the accepted format and the words of the form.</summary>
public enum SavedPinKind { IdentityCard, EPass2003, SafeNetUser, SafeNetSignature }

/// <summary>Rules of the form that keeps a PIN on this device: the PIN and its repetition. Nothing is sent anywhere.</summary>
public static class SavedPinForm
{
    public static bool IsValid(SavedPinKind kind, string pin) => pin is not null && (kind switch
    {
        SavedPinKind.IdentityCard => pin.Length is >= 4 and <= 8 && pin.All(c => c is >= '0' and <= '9'),
        SavedPinKind.EPass2003 => TokenRecognizer.IsValidEPass2003Pin(pin),
        _ => TokenRecognizer.IsValidIDPrimePin(pin),
    });

    public static bool CanSave(SavedPinKind kind, string pin, string again) => IsValid(kind, pin) && string.Equals(pin, again, StringComparison.Ordinal);

    /// <summary>What is wrong with what was typed, or null.</summary>
    public static string? ProblemKey(SavedPinKind kind, string pin, string again)
    {
        if (!IsValid(kind, pin))
            return kind == SavedPinKind.IdentityCard ? "card_pin_format" : pin.Length == 0 ? null : "Pin_FormatError";
        return again.Length > 0 && pin != again ? "card_pin_mismatch" : null;
    }

    public static string LabelKey(SavedPinKind kind) => kind switch
    {
        SavedPinKind.IdentityCard => "PinChange_Current", SavedPinKind.EPass2003 => "Token_EpassPinHint",
        SavedPinKind.SafeNetSignature => "Token_SafenetSignaturePinHint", _ => "Token_SafenetPinHint",
    };
}

/// <summary>How "Change saved PIN" ended. Only <see cref="Saved"/> may be shown as saved.</summary>
public enum SavedPinOutcome
{
    Saved,
    /// <summary>The two entries are not a valid, equal pair. Nothing was written.</summary>
    Invalid,
    /// <summary>The saved PIN is gone, the screen was locked or something else is running. Nothing was written.</summary>
    Withdrawn,
    /// <summary>The protected storage refused.</summary>
    Failed,
}
