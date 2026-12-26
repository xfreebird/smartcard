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
