namespace MoldSign.Core;

/// <summary>
/// Match the desktop insertion policy. The first snapshot establishes a baseline.
/// A change in the PC/SC event counter catches a removal and reinsertion between polls.
/// A reader connected with its card already inside also counts, although Windows 7 calls it empty.
/// </summary>
public sealed class MonitorPresence
{
    private Dictionary<string, int>? _present;
    private readonly UnseenCard _unseen = new();

    public bool Update(IReadOnlyList<ReaderStatus> readers)
    {
        var current = new Dictionary<string, int>(StringComparer.Ordinal);
        var inserted = false;
        foreach (var reader in readers)
        {
            if (!reader.CardPresent) continue;
            current[reader.Name] = reader.EventCount;
            if (_present != null && (!_present.TryGetValue(reader.Name, out var previous) || previous != reader.EventCount))
                inserted = true;
        }
        // The first snapshot is a baseline here too: a reader that was already connected opens nothing.
        var unseen = _unseen.Update(readers, baseline: _present == null);
        _present = current;
        return inserted || unseen;
    }
}
