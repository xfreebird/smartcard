using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// The saved copies a person has unlocked without their cards, for the saved card faces. Each belongs to one exact
/// certificate and lives only as long as the confirmation that opened it; with "every time" nothing is kept. UI thread.
/// </summary>
public sealed class OpenSavedCopies<TPicture> where TPicture : class
{
    public sealed record Copy(string Account, byte[] Certificate, IdentityDocument Document, TPicture? Portrait);

    private readonly IdentityUnlockSession _session;
    private readonly Dictionary<string, Copy> _open = new(StringComparer.OrdinalIgnoreCase);

    public OpenSavedCopies(IdentityUnlockSession session)
    {
        ArgumentNullException.ThrowIfNull(session);
        _session = session;
        session.LocalCopyExpired += account => { if (Remove(account)) Expired?.Invoke(); };
    }

    /// <summary>The confirmation of a kept copy ended: hide it.</summary>
    public event Action? Expired;

    public bool Keep(string account, byte[] certificate, IdentityDocument document, TPicture? portrait)
    {
        if (certificate is not { Length: > 0 } || !_session.ContainsLocalCopy(account)) return false;
        _open[account] = new Copy(account, certificate, document, portrait);
        return true;
    }

    public Copy? Find(byte[] certificate) => certificate is not { Length: > 0 } ? null
        : _open.Values.FirstOrDefault(copy => _session.ContainsLocalCopy(copy.Account) && copy.Certificate.AsSpan().SequenceEqual(certificate));

    public bool Remove(string account) => _open.Remove(account);

    public bool Clear()
    {
        var any = _open.Count > 0;
        _open.Clear();
        return any;
    }
}
