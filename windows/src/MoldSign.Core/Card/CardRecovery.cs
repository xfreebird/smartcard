namespace MoldSign.Core;

/// <summary>
/// When a card may be power-cycled to make it forget a state an earlier session left (spec/diagnostics.md §3,
/// X-06). Port of the Swift <c>CardRecovery</c>.
/// </summary>
public static class CardRecovery
{
    /// <summary>One recovery per reader in this time.</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(30);

    private static readonly object s_lock = new();
    private static readonly Dictionary<string, long> s_last = [];

    /// <summary>Tests move the clock (milliseconds).</summary>
    internal static Func<long> Now { get; set; } = () => Environment.TickCount64;

    /// <summary>
    /// Refusals that a power cycle clears. A wrong cryptogram (63xx) is not one: repeating it costs the key's
    /// counter. A transport failure is not one either: the card may be gone.
    /// </summary>
    public static bool AppliesTo(Exception error) =>
        error is CardException { Kind: CardErrorKind.CardStateStuck or CardErrorKind.SmOutOfSync };

    /// <summary>
    /// True when a recovery may start on <paramref name="reader"/> now; the attempt is counted from this call. A
    /// power cycle makes reader monitors read the card again: without the limit a card that stays refused would be
    /// power-cycled without end.
    /// </summary>
    internal static bool Begin(string reader)
    {
        lock (s_lock)
        {
            var time = Now();
            if (s_last.TryGetValue(reader, out var previous) && time >= previous && time - previous < (long)Interval.TotalMilliseconds)
                return false;
            s_last[reader] = time;
            return true;
        }
    }

    internal static void Forget()
    {
        lock (s_lock) s_last.Clear();
    }
}
