using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class InstalledClientTests
{
    [Theory]
    [InlineData(TokenFamily.SafeNetJava)]
    [InlineData(TokenFamily.CryptoMate64)]
    public void Replacing_a_token_with_the_same_ATR_and_certificate_stops_before_login(TokenFamily family)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var acs = family == TokenFamily.CryptoMate64;
        InstalledClientProviderFixture provider = acs ? new CryptoMateClientTests.Provider(identity)
                                                      : new SafeNetClientTests.Provider(identity);
        var service = acs ? CryptoMateClientTests.Service(identity, pki, provider)
                          : SafeNetClientTests.Service(identity, pki, provider);
        var pin = acs ? CryptoMateClientTests.Pin : SafeNetClientTests.Pin;
        var reader = acs ? CryptoMateClientTests.Reader : SafeNetClientTests.Reader;
        var info = DigestInfo.Sha256("Synthetic client continuity"u8);
        foreach (var duringConsent in new[] { true, false })
        {
            var error = Assert.Throws<CardException>(() => service.SignDigestInfo(info, _ =>
            {
                if (duringConsent) provider.ChangeSerial();
                else provider.ChangeAtSign = true;
                return ConsentResult.WithPin(pin);
            }, reader: reader));
            Assert.Equal(CardErrorKind.CardChanged, error.Kind);
            Assert.DoesNotContain("MOCK-TOKEN", error.Message);
            Assert.Equal(duringConsent ? 0 : 1, provider.SignCalls);
            Assert.Equal(0, provider.LoginCount);
        }
        // A later independent operation binds its own freshly discovered serial.
        provider.ChangeAtSign = false;
        service.SignDigestInfo(info, _ => ConsentResult.WithPin(pin), reader: reader);
        Assert.Equal(1, provider.LoginCount);
        Assert.Equal(1, identity.SignCalls);
    }
}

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
