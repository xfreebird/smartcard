namespace MoldSign.Core;

/// <summary>
/// Match the desktop insertion policy. The first snapshot establishes a baseline.
/// A change in the PC/SC event counter catches a removal and reinsertion between polls.
/// </summary>
public sealed class MonitorPresence
{
    private Dictionary<string, int>? _present;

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
        _present = current;
        return inserted;
    }
}
