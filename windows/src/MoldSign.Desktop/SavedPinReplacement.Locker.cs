namespace MoldSign.Desktop;

// The Credential Locker of the WinUI app. The Windows 7 app has its own vault (LegacyPinVault).
public sealed partial class SavedPinReplacement
{
    /// <summary>For an ID card. Null when no PIN is saved for exactly this card, or something is running.</summary>
    /// <param name="romanian">A Romanian identity card: the form takes its signing PIN of 6 to 12 characters.</param>
    public static SavedPinReplacement? ForCard(IPinVault pins, string certificateSha1, Func<bool> ready, bool romanian = false)
    {
        ArgumentNullException.ThrowIfNull(pins);
        ArgumentNullException.ThrowIfNull(ready);
        if (string.IsNullOrWhiteSpace(certificateSha1) || certificateSha1.Contains(':')) return null;
        // The locker compares names exactly; an earlier version may have used the other case.
        string? Name() => pins.SavedCards().FirstOrDefault(name => string.Equals(name, certificateSha1, StringComparison.OrdinalIgnoreCase));
        var form = new SavedPinReplacement(romanian ? SavedPinKind.RomanianSigning : SavedPinKind.IdentityCard, () => Name() is not null, pin =>
        {
            if (Name() is not { } account) return false;
            pins.Save(pin, account);
            return pins.Contains(account);
        }, ready);
        return form.IsAvailable ? form : null;
    }

    public static SavedPinKind KindOf(TokenPinIdentity identity)
    {
        ArgumentNullException.ThrowIfNull(identity);
        return identity.Family == "epass2003" ? SavedPinKind.EPass2003
            : identity.Role == "signature" ? SavedPinKind.SafeNetSignature : SavedPinKind.SafeNetUser;
    }
}
