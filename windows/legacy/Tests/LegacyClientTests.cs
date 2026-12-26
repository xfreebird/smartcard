using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    private const string FixturePin = "synthetic-client";
    private sealed class Provider(TestIdentity identity, string reader)
        : InstalledClientProviderFixture(identity, reader, FixturePin, "Test client");

    [Theory]
    [InlineData(TokenFamily.SafeNetJava, "SafeNet Token JC 0", "3BD518008131FE7D8073C82110F4")]
    [InlineData(TokenFamily.CryptoMate64, "ACS CryptoMate64 0", "3BBE18000041052000A1B2C3D4E5F600009000")]
    public void Installed_client_requires_both_switches_and_rechecks_the_token_during_consent(
        TokenFamily family, string reader, string atr)
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        var pcsc = new List<ReadOnlyTransport>();
        var provider = new Provider(pair, reader)
        {
            CheckReleased = () => Assert.All(pcsc, t => Assert.True(t.Disposed))
        };
        var loads = 0;
        var service = Service(pair, pki, () =>
        {
            var card = new ReadOnlyTransport(reader, atr);
            pcsc.Add(card);
            return card;
        }, requested =>
        {
            loads++;
            Assert.Equal(family, requested);
            return provider;
        });
        Assert.False(service.ExperimentalTokens || service.SafeNetClientEnabled || service.CryptoMateClientEnabled);
        var acs = family == TokenFamily.CryptoMate64;
        service.SafeNetClientEnabled = service.CryptoMateClientEnabled = true;
        Assert.Throws<CardException>(() => service.Certificates(reader));
        service.ExperimentalTokens = true;
        service.SafeNetClientEnabled = acs;
        service.CryptoMateClientEnabled = !acs;
        Assert.Throws<CardException>(() => service.Certificates(reader));
        Assert.Equal(0, loads);

        service.SafeNetClientEnabled = !acs;
        service.CryptoMateClientEnabled = acs;
        var selected = Assert.Single(service.Certificates(reader), c => c.Sha256 == Fingerprint(pair.Second!));
        Assert.Equal(family, selected.Family);
        Assert.Equal(0, provider.LoginCount);

        var pdf = MinimalPdf();
        var changed = Assert.Throws<CardException>(() => service.SignPdf(pdf, selected, _ =>
        {
            provider.ChangeSerial();
            return FixturePin;
        }));
        Assert.Equal(CardErrorKind.CardChanged, changed.Kind);
        Assert.Equal(0, provider.LoginCount + pki.TimestampRequests);

        // The replacement has the same reader, ATR and public certificate. The original
        // selection is still stale before a fresh consent dialog could even be shown.
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() =>
            service.SignPdf(pdf, selected, _ => throw new InvalidOperationException("Stale consent"))).Kind);
        Assert.Equal(0, provider.LoginCount);
        selected = Assert.Single(service.Certificates(reader), c => c.Sha256 == Fingerprint(pair.Second!));
        var approvals = 0;
        var signed = service.SignPdf(pdf, selected, live =>
        {
            approvals++;
            Assert.Equal(family, live.Family);
            Assert.Equal(selected.Sha256, live.Sha256);
            return FixturePin;
        });
        VerifyPdf(pdf, signed, pair.Second!);
        Assert.Equal(1, approvals);
        Assert.Equal(1, provider.LoginCount);
        Assert.Equal(1, pair.Second!.SignCalls);
        Assert.Equal(0, pair.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.All(pcsc, t => Assert.Equal(0, t.Commands));
    }
}
