namespace MoldSign.Core;

internal sealed partial class SafeNetClientProvider
{
    private readonly bool _mpass;
    private SafeNetClientProvider(bool mpass) { _mpass = mpass; _isCryptoMate = false; }
    private SafeNetClientProvider(bool mpass, nint functions) : this(mpass) =>
        _testFunctions = functions != 0 ? functions : throw new ArgumentException(nameof(functions));

    internal static SafeNetClientProvider ForMpass() => new(true);
    internal static SafeNetClientProvider ForMpassTest(nint functions) => new(true, functions);
    internal bool MpassModuleAvailable
    {
        get
        {
            if (!_mpass) return false;
            if (_testFunctions != 0) return true;
            using var approved = MpassSacApprovedModule.TryOpen();
            return approved is not null;
        }
    }

    internal MpassSacProviderBinding MpassBinding(string reader, byte[] certificate)
    {
        if (!_mpass) throw Unsupported();
        return WithSession(reader, session =>
        {
            var selected = session.PublicCertificates().SingleOrDefault(entry => entry.Der.AsSpan().SequenceEqual(certificate))
                ?? throw Changed();
            var serial = session.Discover();
            try { return new MpassSacProviderBinding(reader, selected.Der, serial.Serial, selected.Id); }
            finally { serial.Dispose(); }
        });
    }

    internal byte[] SignMpassOnce(MpassSacProviderBinding expected, byte[] info, string manualPin, Action beforePin)
    {
        if (!_mpass || !TokenRecognizer.IsValidIDPrimePin(manualPin) || info.Length != 35 ||
            !info.AsSpan(0, 15).SequenceEqual(Hex.Decode("3021300906052B0E03021A05000414"))) throw Unsupported();
        return WithSession(expected.Reader, session =>
        {
            if (!session.MatchesSerial(expected.Serial)) throw Changed();
            var selected = session.PublicCertificates().SingleOrDefault(entry =>
                entry.Der.AsSpan().SequenceEqual(expected.Certificate) && entry.Id.AsSpan().SequenceEqual(expected.KeyId)) ?? throw Changed();
            return session.SignOnce(selected.Id, manualPin, info, beforePin);
        });
    }
}
