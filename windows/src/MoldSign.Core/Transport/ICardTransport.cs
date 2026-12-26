namespace MoldSign.Core;

/// <summary>
/// Raw APDU in, raw response INCLUDING SW1 SW2 out (docs/09-architecture.md §3.1).
/// No GET RESPONSE handling here: <see cref="CosmoXCard"/> loops on <c>61xx</c> itself.
/// </summary>
public interface ICardTransport : IDisposable
{
    string ReaderName { get; }

#if NETFRAMEWORK
    // CLR 4 has no default interface methods. The real transport supplies every member.
    /// <summary>Only an attached reader may manage the PIN.</summary>
    bool IsLocalReader { get; }
    byte[]? Atr { get; }
    bool UsesT0 { get; }
    byte[] Transmit(byte[] apdu);
    bool PowerCycle();
    void BeginExclusive();
    void BeginExclusive(bool required);
    void EndExclusive();
    void EndExclusive(bool unpower);
#else
    /// <summary>Only an attached reader may manage the PIN. Unknown, remote and NFC transports default to false.</summary>
    bool IsLocalReader => false;

    /// <summary>Answer-to-reset of the connected card, when the transport knows it (token recognition, Phase TOK).</summary>
    byte[]? Atr => null;

    /// <summary>The active PC/SC protocol requires short case-4 commands without the trailing Le byte.</summary>
    bool UsesT0 => false;

    byte[] Transmit(byte[] apdu);

    /// <summary>
    /// Takes the card's power away and gives it back, so the card forgets what the last session left
    /// (<see cref="CardRecovery"/>, spec/diagnostics.md §3). False where the transport cannot or the card did not
    /// come back. Never called after a PIN was sent.
    /// </summary>
    bool PowerCycle() => false;

    /// <summary>
    /// Keeps other programs' commands away from the card until <see cref="EndExclusive"/>: mutual authentication
    /// is refused (6985) when a foreign command lands between its two steps. Held only for those few commands.
    /// </summary>
    void BeginExclusive() { }

    /// <summary>
    /// With <paramref name="required"/>, shared transports must throw if they cannot isolate the commands.
    /// Transports that already isolate their connection use the ordinary transaction hooks.
    /// </summary>
    void BeginExclusive(bool required) => BeginExclusive();

    void EndExclusive() { }

    /// <summary>Drop an authenticated token session before returning control to other PC/SC clients.</summary>
    void EndExclusive(bool unpower) => EndExclusive();
#endif
}
