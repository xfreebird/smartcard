namespace MoldSign.Core;

public sealed class SavedPinRemovalException() : IOException("The saved signing PIN could not be removed.");

public sealed partial class LegacySigningService
{
    // Desktop and CLI supply an exclusive PC/SC connection. Offline hosts can instead
    // use the injected card factory, without touching a physical reader.
    internal Func<string?, ICardTransport>? PinConnect { get; init; }

    public static bool CanManagePin(LegacyCertificate? selected) =>
        selected is { Family: null } && selected.MatchesAtr(EidAtr) &&
        !string.IsNullOrWhiteSpace(selected.Reader) && selected.Reader.IndexOf('\0') < 0;

    /// <summary>Read the PIN and PUK counters without sending VERIFY or spending a try.</summary>
    public CardPinStatus PinStatus(string? reader = null, string? expectedCertificateSha1 = null,
        byte[]? expectedCertificateDer = null) =>
        PinStatus(reader, expectedCertificateSha1, expectedCertificateDer, default);

    public CardPinStatus PinStatus(string? reader, string? expectedCertificateSha1, byte[]? expectedCertificateDer,
        CancellationToken cancellation) =>
        WithPinReader(reader, expectedCertificateSha1, expectedCertificateDer, cancellation, (card, live) =>
        {
            if (!live.MatchesDer(card.ReadCertificate())) throw Changed();
            cancellation.ThrowIfCancellationRequested();
            return card.ReadPinStatus();
        });

    /// <summary>One explicit attempt using the same three PIN objects and stop rules as the modern app.</summary>
    public CardPinStatus? ChangePin(string current, string replacement, string? reader = null,
        string? expectedCertificateSha1 = null, Action<PinChangeStep>? progress = null,
        byte[]? expectedCertificateDer = null) =>
        ChangePin(current, replacement, reader, expectedCertificateSha1, progress, expectedCertificateDer, default);

    public CardPinStatus? ChangePin(string current, string replacement, string? reader,
        string? expectedCertificateSha1, Action<PinChangeStep>? progress, byte[]? expectedCertificateDer,
        CancellationToken cancellation)
    {
        CardPinRules.ValidateChange(current, replacement);
        return WithPinReader(reader, expectedCertificateSha1, expectedCertificateDer, cancellation, (card, live) =>
        {
            var vault = PinVault;
            vault?.ClearTrust(live);
            void Step(PinChangeStep step)
            {
                // A view closing or a failed progress callback must never interrupt a change in progress.
                try { progress?.Invoke(step); }
                catch (Exception error) when (error is not OutOfMemoryException) { }
                if (step.Stage != PinChangeStage.CheckingCurrentPin) return;
                cancellation.ThrowIfCancellationRequested();
                // Removing the old credential before VERIFY also covers a process exit or an
                // unanswered CHANGE. Only an explicitly approved signature may save a new PIN.
                if (vault != null && (!vault.Available || !vault.Forget(live)))
                    throw new SavedPinRemovalException();
                cancellation.ThrowIfCancellationRequested();
            }

            return card.ChangePin(current, replacement, expectedCertificateSha1, Step, live.CopyDer());
        });
    }

    private T WithPinReader<T>(string? reader, string? expectedSha1, byte[]? expectedDer,
        CancellationToken cancellation, Func<CosmoXCard, LegacyCertificate, T> operation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (reader != null && (string.IsNullOrWhiteSpace(reader) || reader.IndexOf('\0') >= 0))
            throw new CardException(CardErrorKind.NoReader, "Use the exact local reader name.");
        if (expectedDer is { Length: < 1 or > 4096 }) throw Changed();
        var frozen = (byte[]?)expectedDer?.Clone();
        if (Monitor.IsEntered(Gate))
            throw new CardException(CardErrorKind.NoCard, "The reader is busy.", innerException: new ReaderBusyException());
        while (!Monitor.TryEnter(Gate, 100)) cancellation.ThrowIfCancellationRequested();
        try
        {
            cancellation.ThrowIfCancellationRequested();
            using var transport = (PinConnect ?? _connect)(reader);
            var card = new CosmoXCard(transport);
            card.RequireLocalReader(reader);
            if (!EidAtr.AsSpan().SequenceEqual(transport.Atr)) throw Unsupported();
            var name = card.ReaderName;

            // Bind the live public EF 0001 on this handle before opening secure messaging.
            // The protected read in ChangePin / PinStatus must then match these exact bytes.
            cancellation.ThrowIfCancellationRequested();
            CosmoXCard.CheckSw(card.Transmit([0x00, 0xA4, 0x04, 0x00, (byte)CosmoXCard.IasAid.Length,
                .. CosmoXCard.IasAid, 0x00]));
            var der = IdentityDocumentConnection.PublicCertificate(transport);
            if (frozen != null && !frozen.AsSpan().SequenceEqual(der)) throw Changed();
            CosmoXCard.EnsureExpectedCard(der, expectedSha1);
            var live = new LegacyCertificate(name, EidAtr, der, null);
            card.RequireLocalReader(name);
            if (!live.MatchesAtr(transport.Atr)) throw Changed();
            cancellation.ThrowIfCancellationRequested();
            card.Authenticate();
            card.RequireLocalReader(name);
            if (!live.MatchesAtr(transport.Atr)) throw Changed();
            cancellation.ThrowIfCancellationRequested();
            return operation(card, live);
        }
        finally { Monitor.Exit(Gate); }
    }
}
