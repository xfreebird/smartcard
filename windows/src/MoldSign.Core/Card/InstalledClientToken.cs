using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>
/// Explicitly enabled installed-client path for original SafeNet eTokens and ACS CryptoMate64. PC/SC establishes the
/// reader and ATR. Bind the installed provider's token serial and chosen DER across its separate sessions.
/// </summary>
internal sealed partial class InstalledClientToken : IUsbSigningToken, IDisposable
{
    private readonly string _reader;
    private readonly byte[] _atr;
    private readonly byte[] _serial;
    private readonly Func<string?, ICardTransport> _connect;
    private readonly ISafeNetClientProvider _provider;
    private readonly UsbTokenTrust _trust;
    private readonly IReadOnlyList<byte[]> _certificates;
    private int _consumed;

    internal InstalledClientToken(TokenFamily family, string reader, byte[] atr, Func<string?, ICardTransport> connect,
        ISafeNetClientProvider provider, UsbTokenTrust trust)
    {
        if (family is not (TokenFamily.SafeNetJava or TokenFamily.CryptoMate64) ||
            string.IsNullOrWhiteSpace(reader) || reader.IndexOf('\0') >= 0 || TokenRecognizer.Family(atr) != family)
            throw Changed();
        Family = family;
        _reader = reader;
        _atr = (byte[])atr.Clone();
        _connect = connect;
        _provider = provider;
        _trust = trust;
        using var discovery = _provider.Certificates(_reader);
        if (discovery.Serial is not { Length: 16 }) throw Changed();
        // This copy belongs only to this operation. Never add it to wallet, consent or diagnostic data.
        _serial = (byte[])discovery.Serial.Clone();
        try
        {
            _certificates = Eligible(discovery.Certificates);
            CheckReader();
        }
        catch { Dispose(); throw; }
    }

    public void Dispose()
    {
        Interlocked.Exchange(ref _consumed, 1);
        CryptographicOperations.ZeroMemory(_serial);
    }

    public TokenFamily Family { get; }
    public IReadOnlyList<byte[]> Certificates => _certificates.Select(der => (byte[])der.Clone()).ToArray();

    private IReadOnlyList<byte[]> Eligible(IReadOnlyList<byte[]> found)
    {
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
        var cryptoMate = Family == TokenFamily.CryptoMate64;
        if (!(cryptoMate ? TokenRecognizer.IsValidCryptoMatePin(pin) : TokenRecognizer.IsValidSafeNetClientPin(pin)))
            throw new CardException(CardErrorKind.InvalidPinFormat, $"Invalid {Family.DisplayName()} PIN format.");

        // Consent can outlive an insertion. Release the fresh PC/SC handle before calling the provider again.
        CheckReader();
        using var refreshed = _provider.Certificates(_reader);
        if (!_serial.AsSpan().SequenceEqual(refreshed.Serial) ||
            !Eligible(refreshed.Certificates).Any(c => c.AsSpan().SequenceEqual(selected))) throw Changed();
        CheckReader();
        ensureEnabled();
        byte[] signature;
        try { signature = _provider.Sign((byte[])info.Clone(), (byte[])selected.Clone(), pin, _reader, _serial); }
        catch (Exception e) when (e is not (CardException or OperationCanceledException))
        {
            var name = cryptoMate ? "CryptoMate" : "SafeNet";
            throw new CardException(CardErrorKind.CardNotResponding,
                $"{name} PIN outcome unknown. Stop and check the token before another attempt.");
        }
        if (signature.Length != UsbTokenTrust.SignatureSize(selected) || !PhoneSignerDigestPolicy.Verify(signature, info, selected))
            throw new CardException(CardErrorKind.UnexpectedResponse, $"{Family.DisplayName()} signature did not verify.");
        return signature;
    }

    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "The selected USB token changed or this signing session has ended.");
    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "No unambiguous MDQSign USB token identities.");
}
