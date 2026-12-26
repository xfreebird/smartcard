using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

internal abstract class InstalledClientProviderFixture(TestIdentity identity, string expectedReader, string expectedPin,
    string tokenName) : ISafeNetClientProvider
{
    // Deliberately reuse the same buffer on each read to exercise the credential's private snapshot.
    private readonly byte[] _serial = "MOCK-TOKEN-00001"u8.ToArray();
    internal void ChangeSerial() => _serial[^1]++;
    internal bool ChangeAtSign { get; set; }
    internal int SignCalls { get; private set; }
    internal int LoginCount { get; private set; }
    internal int Reads { get; private set; }
    internal Action? CheckReleased { get; init; }
    internal CardErrorKind? Fault { get; init; }
    internal bool LoseResponse { get; init; }
    internal bool BadSignature { get; init; }
    internal IReadOnlyList<byte[]> Available { get; set; } = identity.Second is { } second
        ? [identity.Certificate, second.Certificate] : [identity.Certificate];

    public ClientCertificates Certificates(string reader)
    {
        Assert.Equal(expectedReader, reader);
        CheckReleased?.Invoke();
        Reads++;
        return new ClientCertificates(Available, _serial);
    }

    public byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader, byte[] expectedSerial)
    {
        Assert.Equal(expectedReader, reader);
        CheckReleased?.Invoke();
        SignCalls++;
        if (ChangeAtSign) ChangeSerial();
        if (!_serial.AsSpan().SequenceEqual(expectedSerial))
            throw new CardException(CardErrorKind.CardChanged, "Synthetic token changed.");
        Assert.Equal(expectedPin, pin);
        LoginCount++;
        if (LoseResponse) throw new IOException("Synthetic response lost");
        if (Fault is { } kind)
            throw new CardException(kind, kind == CardErrorKind.CardNotResponding
                ? $"{tokenName} PIN outcome unknown" : "Fictional provider error");
        var signer = identity.Certificate.AsSpan().SequenceEqual(certificate) ? identity : identity.Second!;
        Assert.Equal(signer.Certificate, certificate);
        var signature = signer.Sign(digestInfo);
        if (BadSignature) signature[^1] ^= 1;
        return signature;
    }
}
