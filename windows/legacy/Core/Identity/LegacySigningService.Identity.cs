using System.Security.Cryptography;

namespace MoldSign.Core;

public sealed partial class LegacySigningService
{
    // A document read always reserves the selected reader. The injected connector
    // lets offline tests use a simulated card without involving the signing connection.
    internal Func<string?, ICardTransport> IdentityConnect { get; init; } = ConnectIdentity;

    private static ICardTransport ConnectIdentity(string? reader)
    {
#if NET10_0_OR_GREATER
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
#endif
        return WinSCardTransport.Connect(new WinSCardOptions { ReaderName = reader, Exclusive = true });
    }

    /// <summary>Only a live, reader-backed Moldovan eID can offer the separate chip read.
    /// A certificate's signing-validity dates are independent of the printed document dates.</summary>
    public static bool CanReadIdentityDocument(LegacyCertificate? selected) =>
        selected is { Family: null } && selected.MatchesAtr(EidAtr) &&
        !string.IsNullOrWhiteSpace(selected.Reader) && selected.Reader.IndexOf('\0') < 0;

    /// <summary>One explicit read using the printed number and YYMMDD birth and expiry dates.
    /// No signing authentication, PIN prompt, cache, persistence or retry.</summary>
    public IdentityDocument ReadIdentityDocument(LegacyCertificate selected, string documentNumber,
        string birthDate, string expiryDate, CancellationToken cancellation = default)
    {
        cancellation.ThrowIfCancellationRequested();
        if (!CanReadIdentityDocument(selected)) throw new TravelDocumentException(TravelDocumentFailure.WrongCard);
        var expected = selected.CopyDer();
        if (expected.Length is < 1 or > 4096) throw new TravelDocumentException(TravelDocumentFailure.InvalidInput);
        return ReadBoundIdentity(IdentityConnect, selected.Reader, der => expected.AsSpan().SequenceEqual(der),
            documentNumber, birthDate, expiryDate, cancellation);
    }

    // The CLI has no desktop selection. Bind EF 0001 on this same exclusive connection,
    // checking a supplied fingerprint before the printed fields are used. Do not issue
    // a separate certificate discovery request, which would open a signing session.
    internal static IdentityDocument ReadCliIdentity(Func<string?, ICardTransport> connect, string reader,
        string? expectedSha256, string documentNumber, string birthDate, string expiryDate)
    {
        bool MatchesCertificate(byte[] der)
        {
            using var certificate = SigningAsn.Certificate(der);
            return certificate.RawData.AsSpan().SequenceEqual(der) &&
                (expectedSha256 is null || string.Equals(expectedSha256, Hex.Encode(SHA256.HashData(der)),
                    StringComparison.OrdinalIgnoreCase));
        }
        return ReadBoundIdentity(connect, reader, MatchesCertificate, documentNumber, birthDate, expiryDate, default);
    }

    private static IdentityDocument ReadBoundIdentity(Func<string?, ICardTransport> connect, string reader,
        Func<byte[], bool> matchesCertificate, string documentNumber, string birthDate, string expiryDate,
        CancellationToken cancellation)
    {
        if (string.IsNullOrWhiteSpace(reader) || reader.IndexOf('\0') >= 0 ||
            !TravelDocumentReader.ValidInput(documentNumber, birthDate, expiryDate))
            throw new TravelDocumentException(TravelDocumentFailure.InvalidInput);
        if (Monitor.IsEntered(Gate)) throw new TravelDocumentException(TravelDocumentFailure.ReaderBusy);
        // A different operation may be awaiting approval. Cancellation must still
        // work while waiting for the gate, before an exclusive reader is opened.
        while (!Monitor.TryEnter(Gate, 100)) cancellation.ThrowIfCancellationRequested();
        try
        {
            cancellation.ThrowIfCancellationRequested();
            var document = IdentityDocumentConnection.Read(connect, reader, matchesCertificate,
                documentNumber, birthDate, expiryDate, cancellation);
            cancellation.ThrowIfCancellationRequested();
            return document;
        }
        finally { Monitor.Exit(Gate); }
    }

    // SCardStatusW checks reader name, negotiated protocol and current ATR on the
    // same handle. Check before and after both setup resets and again before display.
    // The shared connection checks EF 0001 against the selection before BAC.
    internal static IResettableCardTransport RequireIdentityCard(ICardTransport transport, string reader,
        CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (transport is not IResettableCardTransport connection || transport.ReaderName != reader ||
            !EidAtr.AsSpan().SequenceEqual(transport.Atr))
            throw new TravelDocumentException(TravelDocumentFailure.WrongCard);
        cancellation.ThrowIfCancellationRequested();
        return connection;
    }
}
