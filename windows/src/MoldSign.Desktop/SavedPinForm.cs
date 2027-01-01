using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>Which PIN is typed: it decides the accepted format and the words of the form.</summary>
public enum SavedPinKind
{
    IdentityCard, EPass2003, SafeNetUser, SafeNetSignature,
    /// <summary>The signing PIN of a Romanian identity card (spec/country-profiles.md): never its authentication PIN.</summary>
    RomanianSigning,
}

/// <summary>Rules of the form that keeps a PIN on this device: the PIN and its repetition. Nothing is sent anywhere.</summary>
public static class SavedPinForm
{
    public static bool IsValid(SavedPinKind kind, string pin) => pin is not null && (kind switch
    {
        SavedPinKind.IdentityCard => pin.Length is >= 4 and <= 8 && pin.All(c => c is >= '0' and <= '9'),
        // Six digits as issued; as many as twelve characters, letters and signs included, once its holder changed it.
        SavedPinKind.RomanianSigning => pin.Length is >= 6 and <= 12 && pin.All(c => c is >= ' ' and <= '~'),
        SavedPinKind.EPass2003 => TokenRecognizer.IsValidEPass2003Pin(pin),
        _ => TokenRecognizer.IsValidIDPrimePin(pin),
    });

    public static bool CanSave(SavedPinKind kind, string pin, string again) => IsValid(kind, pin) && string.Equals(pin, again, StringComparison.Ordinal);

    /// <summary>What is wrong with what was typed, or null.</summary>
    public static string? ProblemKey(SavedPinKind kind, string pin, string again)
    {
        if (!IsValid(kind, pin))
            return kind switch
            {
                SavedPinKind.IdentityCard => "card_pin_format", SavedPinKind.RomanianSigning => "ro_pin_hint",
                _ => pin.Length == 0 ? null : "Pin_FormatError",
            };
        return again.Length > 0 && pin != again ? "card_pin_mismatch" : null;
    }

    public static string LabelKey(SavedPinKind kind) => kind switch
    {
        SavedPinKind.IdentityCard => "PinChange_Current", SavedPinKind.RomanianSigning => "ro_signing_pin",
        SavedPinKind.EPass2003 => "Token_EpassPinHint",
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
