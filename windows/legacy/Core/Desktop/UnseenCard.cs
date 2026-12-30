namespace MoldSign.Core;

/// <summary>
/// The Windows 7 reader driver reports an empty slot when a reader is connected with the card already inside, and
/// keeps doing so until the card is taken out and inserted again. No request from a program changes that. Such a
/// reader is empty and its event counter is still 0: after any insertion or removal the counter is higher.
/// </summary>
public sealed class UnseenCard
{
    /// <summary>A token or a card seen at once needs a moment after its reader appears.</summary>
    public const int Checks = 3;

    private readonly Dictionary<string, int> _empty = new(StringComparer.Ordinal);

    /// <summary>A reader is connected in which no card was seen since it was connected.</summary>
    public bool Waiting => _empty.Values.Any(count => count >= Checks);

    /// <summary>True once per connected reader, when it is still empty after <see cref="Checks"/> looks.</summary>
    public bool Update(IReadOnlyList<ReaderStatus> readers, bool baseline = false)
    {
        var found = false;
        var untouched = readers.Where(reader => !reader.CardPresent && reader.EventCount == 0)
            .Select(reader => reader.Name).ToArray();
        foreach (var gone in _empty.Keys.Except(untouched, StringComparer.Ordinal).ToArray()) _empty.Remove(gone);
        foreach (var name in untouched)
        {
            _empty.TryGetValue(name, out var count);
            if (baseline) count = Checks;
            else if (count < Checks) found |= ++count == Checks;
            _empty[name] = count;
        }
        return found;
    }
}
