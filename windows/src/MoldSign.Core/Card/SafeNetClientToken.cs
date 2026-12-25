using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>
/// Explicitly enabled installed-client path for original SafeNet eTokens. PC/SC establishes the
/// reader and ATR. The provider owns a separate session and rechecks the chosen DER before login.
/// </summary>
internal sealed class SafeNetClientToken : IUsbSigningToken
{
    private readonly string _reader;
    private readonly byte[] _atr;
    private readonly Func<string?, ICardTransport> _connect;
    private readonly ISafeNetClientProvider _provider;
    private readonly UsbTokenTrust _trust;
    private readonly IReadOnlyList<byte[]> _certificates;
    private int _consumed;

    internal SafeNetClientToken(string reader, byte[] atr, Func<string?, ICardTransport> connect,
        ISafeNetClientProvider provider, UsbTokenTrust trust)
    {
        if (string.IsNullOrWhiteSpace(reader) || reader.Contains('\0') ||
            TokenRecognizer.Family(atr) != TokenFamily.SafeNetJava) throw Changed();
        _reader = reader;
        _atr = (byte[])atr.Clone();
        _connect = connect;
        _provider = provider;
        _trust = trust;
        _certificates = ReadEligible();
        CheckReader();
    }

    public TokenFamily Family => TokenFamily.SafeNetJava;
    public IReadOnlyList<byte[]> Certificates => _certificates.Select(der => (byte[])der.Clone()).ToArray();

    private IReadOnlyList<byte[]> ReadEligible()
    {
        var found = _provider.Certificates(_reader);
        if (found.Count is 0 or > 32) throw Invalid();
        var seen = new List<byte[]>();
        var eligible = new List<byte[]>();
        foreach (var candidate in found)
        {
            if (candidate.Length is 0 or > 8192) throw Invalid();
            var der = (byte[])candidate.Clone();
            if (seen.Any(previous => previous.AsSpan().SequenceEqual(der))) throw Invalid();
            seen.Add(der);
            if (UsbTokenTrust.SignatureSize(der) != 0 && _trust.IsEligible(der)) eligible.Add(der);
        }
        if (eligible.Count == 0) throw Invalid();
        return eligible;
    }

    private void CheckReader()
    {
        using var live = _connect(_reader);
        if (!string.Equals(_reader, live.ReaderName, StringComparison.Ordinal) || !_atr.AsSpan().SequenceEqual(live.Atr))
            throw Changed();
    }

    public byte[] Sign(byte[] digestInfo, string pin, byte[] expectedCertificate, Action ensureEnabled)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0) throw Changed();
        var selected = _certificates.SingleOrDefault(c => c.AsSpan().SequenceEqual(expectedCertificate)) ?? throw Changed();
        var info = (byte[])digestInfo.Clone();
        UsbTokenTrust.ValidateDigestInfo(info, sha256Only: true);
        if (!TokenRecognizer.IsValidSafeNetClientPin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid SafeNet Client PIN format.");

        // Consent can outlive an insertion. Release the fresh PC/SC handle before calling the provider again.
        CheckReader();
        if (!ReadEligible().Any(c => c.AsSpan().SequenceEqual(selected))) throw Changed();
        CheckReader();
        ensureEnabled();
        byte[] signature;
        try { signature = _provider.Sign((byte[])info.Clone(), (byte[])selected.Clone(), pin, _reader); }
        catch (Exception e) when (e is not (CardException or OperationCanceledException))
        {
            throw new CardException(CardErrorKind.CardNotResponding,
                "SafeNet PIN outcome unknown. Stop and check the token before another attempt.");
        }
        if (signature.Length != UsbTokenTrust.SignatureSize(selected) || !PhoneSignerDigestPolicy.Verify(signature, info, selected))
            throw new CardException(CardErrorKind.UnexpectedResponse, "SafeNet Client signature did not verify.");
        return signature;
    }

    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "The selected SafeNet eToken changed or this signing session has ended.");
    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "No unambiguous MDQSign SafeNet eToken identities.");
}
