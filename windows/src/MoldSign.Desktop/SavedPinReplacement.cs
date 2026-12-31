namespace MoldSign.Desktop;

/// <summary>
/// "Change saved PIN": replaces only the PIN this computer keeps for one exact account. It never talks to a card or a
/// token, never reads the old PIN and never makes a new saved PIN. The next signature checks what was typed.
/// </summary>
public sealed partial class SavedPinReplacement
{
    private readonly Func<bool> _saved;
    private readonly Func<string, bool> _write;
    private readonly Func<bool> _ready;
    private bool _withdrawn;

    internal SavedPinReplacement(SavedPinKind kind, Func<bool> saved, Func<string, bool> write, Func<bool> ready)
    {
        (Kind, _saved, _write, _ready) = (kind, saved, write, ready);
    }

    public SavedPinKind Kind { get; }

    /// <summary>The computer was locked, or the form was closed: nothing is written any more.</summary>
    public void Withdraw() => _withdrawn = true;

    public bool IsAvailable
    {
        get
        {
            if (_withdrawn || !_ready()) return false;
            try { return _saved(); }
            catch (Exception error) when (error is not OutOfMemoryException) { return false; }
        }
    }

    public SavedPinOutcome Save(string pin, string again)
    {
        if (!SavedPinForm.CanSave(Kind, pin, again)) return SavedPinOutcome.Invalid;
        if (!IsAvailable) return SavedPinOutcome.Withdrawn;
        try { return _write(pin) ? SavedPinOutcome.Saved : IsAvailable ? SavedPinOutcome.Failed : SavedPinOutcome.Withdrawn; }
        // The locker reports a failure with whatever Windows returned.
        catch (Exception error) when (error is not OutOfMemoryException) { return SavedPinOutcome.Failed; }
    }

    /// <summary>For the form's previews with fictional cards: nothing is kept.</summary>
    public static SavedPinReplacement Fictional(SavedPinKind kind) => new(kind, () => true, _ => true, () => true);
}
