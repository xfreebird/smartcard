using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Synthetic ACOS5-64 v2 reader and installed provider. No native library or card is used.</summary>
public sealed class CryptoMateClientTests
{
    internal const string Reader = "Fictional ACS CryptoMate64 reader";
    internal const string Pin = "synthetic-acs-pin";
    internal const string CryptoMateAtr = "3BBE18000041052000A1B2C3D4E5F600009000";
    private static byte[] Info => DigestInfo.Sha256("ACS optional provider fixture"u8);

    private sealed class Connection(string reader = Reader, string atr = CryptoMateAtr) : ICardTransport
    {
        public string ReaderName => reader;
        public byte[] Atr => Hex.Decode(atr);
        public bool Disposed { get; private set; }
        public byte[] Transmit(byte[] apdu) => throw new InvalidOperationException("Unexpected native command");
        public void Dispose()
        {
            Assert.False(Disposed);
            Disposed = true;
        }
    }

    internal sealed class Provider(TestIdentity identity) : InstalledClientProviderFixture(identity, Reader, Pin, "CryptoMate");

    internal static SigningService Service(TestIdentity identity, FakePki pki, ISafeNetClientProvider provider,
        Func<string?, ICardTransport>? connect = null) =>
        new(connect ?? (_ => new Connection()), pki.Trust)
        {
            ExperimentalTokens = true, CryptoMateClientEnabled = true, RequiredCryptoMateClientReader = Reader,
            SyntheticCryptoMateClient = (provider, new UsbTokenTrust(identity.Chain[0], identity.Chain[1])),
        };

    [Fact]
    public void Neither_the_eid_nor_another_client_can_handle_a_disabled_CryptoMate()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var provider = new Provider(identity);
        var other = new SafeNetClientTests.Provider(identity);
        var trust = new UsbTokenTrust(identity.Chain[0], identity.Chain[1]);
        var service = new SigningService(() => new Connection(), pki.Trust)
        {
            SyntheticCryptoMateClient = (provider, trust), SyntheticSafeNetClient = (other, trust),
        };
        Assert.False(service.CryptoMateClientEnabled);
        foreach (var (experimental, client) in new[] { (false, false), (false, true), (true, false) })
        {
            service.ExperimentalTokens = experimental;
            service.CryptoMateClientEnabled = client;
            service.SafeNetClientEnabled = true;
            Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => service.Certificates(Reader)).Kind);
        }
        service.CryptoMateClientEnabled = true;
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => service.EncryptionIdentities(Reader)).Kind);
        foreach (var (name, atr) in new[] { (Reader + " 2", CryptoMateAtr), (Reader, "3BD518008131FE7D8073C82110F4"),
                                           (Reader, "3B7F96000080318065B0846160FB120FFD829000"), (Reader, "3B00") })
        {
            var bound = Service(identity, pki, provider, _ => new Connection(name, atr));
            Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => bound.Certificate()).Kind);
        }
        Assert.Equal(0, provider.Reads + other.Reads);
        Assert.Equal(0, provider.LoginCount + other.LoginCount);
    }

    [Fact]
    public void Only_the_selected_certificate_can_sign_and_the_provider_owns_its_connection()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        var connections = new List<Connection>();
        var provider = new Provider(pair) { CheckReleased = () => Assert.All(connections, c => Assert.True(c.Disposed)) };
        var service = Service(pair, pki, provider, reader =>
        {
            Assert.Equal(Reader, reader);
            var c = new Connection();
            connections.Add(c);
            return c;
        });
        var choices = service.Certificates(Reader);
        Assert.Equal(2, choices.Count);
        Assert.All(choices, c =>
        {
            Assert.True(c.IsUsbToken && c.IsCryptoMateClient && c.UsesInstalledClient);
            Assert.False(c.IsSafeNetClient || c.IsIDPrime || c.IsEPass2003 || c.UsesSignaturePin);
        });
        Assert.Throws<CardException>(() => service.Certificate(Reader));
        var selected = choices.Single(c => c.Der.AsSpan().SequenceEqual(pair.Second!.Certificate));
        Assert.Throws<CardException>(() => selected.EnsureSameCard(selected with { IsSafeNetClient = true, IsCryptoMateClient = false }));
        Assert.Throws<CardException>(() => selected.EnsureSameCard(selected with { IsCryptoMateClient = false }));
        var (signature, summary) = service.SignDigestInfo(Info, request =>
        {
            selected.EnsureSameCard(request.Certificate);
            return ConsentResult.WithPin(Pin);
        }, reader: Reader, expectedCertificateSha256: selected.Sha256);
        Assert.True(PhoneSignerDigestPolicy.Verify(signature, Info, summary.Der));
        Assert.Equal(1, provider.LoginCount);
        Assert.Equal(1, pair.Second!.SignCalls);
        Assert.Equal(0, pair.SignCalls);
        Assert.All(connections, c => Assert.True(c.Disposed));
    }

    [Fact]
    public void Stale_selection_invalid_PIN_or_digest_and_changed_settings_prevent_login()
    {
        Assert.True(TokenRecognizer.IsValidCryptoMatePin(" !~ "));
        Assert.True(TokenRecognizer.IsValidCryptoMatePin(new string('A', 64)));
        Assert.False(TokenRecognizer.IsValidCryptoMatePin(new string('A', 65)));
        Assert.False(TokenRecognizer.IsValidCryptoMatePin("1234\n"));
        Assert.False(TokenRecognizer.IsValidCryptoMatePin("abc"));
        Assert.False(TokenRecognizer.IsValidCryptoMatePin("123é"));
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        foreach (var fault in new[] { "reader", "serial", "certificate", "client", "experimental", "pin", "sha1" })
        {
            var provider = new Provider(pair);
            var consented = false;
            var service = Service(pair, pki, provider, _ => (consented, fault) switch
            {
                (true, "reader") => new Connection(Reader + " 2"),
                (true, "serial") => new Connection(Reader, CryptoMateAtr.Replace("A1B2", "B2C3")),
                _ => new Connection(),
            });
            var info = fault == "sha1" ? Hex.Decode("3021300906052B0E03021A05000414" + new string('0', 40)) : Info;
            Assert.Throws<CardException>(() => service.SignDigestInfo(info, _ =>
            {
                consented = true;
                if (fault == "certificate") provider.Available = [pair.Second!.Certificate];
                if (fault == "experimental") service.ExperimentalTokens = false;
                if (fault == "client") { service.CryptoMateClientEnabled = false; service.SafeNetClientEnabled = true; }
                return ConsentResult.WithPin(fault == "pin" ? "bad" : Pin);
            }, reader: Reader, expectedCertificateSha256: CertificateSummary.FromDer(pair.Certificate).Sha256));
            Assert.Equal(fault != "sha1", consented);
            Assert.Equal(0, provider.LoginCount);
        }
    }

    [Fact]
    public void Invalid_chains_and_ambiguous_certificates_stop_before_consent_and_failures_never_retry()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var unrelated = new TestIdentity();
        foreach (var candidates in new byte[][][] { [unrelated.Certificate], [identity.Certificate, identity.Certificate], [[0x30]] })
        {
            var provider = new Provider(identity) { Available = candidates };
            var service = Service(identity, pki, provider);
            Assert.Throws<CardException>(() => service.SignDigestInfo(Info, _ => throw new InvalidOperationException(), reader: Reader));
            Assert.Equal(0, provider.LoginCount);
        }
        foreach (var kind in new[] { CardErrorKind.WrongPin, CardErrorKind.PinBlocked, CardErrorKind.CardNotResponding,
                                    CardErrorKind.UnexpectedResponse })
        {
            var provider = new Provider(identity)
            {
                Fault = kind is CardErrorKind.WrongPin or CardErrorKind.PinBlocked ? kind : null,
                BadSignature = kind == CardErrorKind.UnexpectedResponse,
                LoseResponse = kind == CardErrorKind.CardNotResponding,
            };
            var service = Service(identity, pki, provider);
            var error = Assert.Throws<CardException>(() => service.SignPdfBytes(MinimalPdf(),
                _ => ConsentResult.WithPin(Pin), reader: Reader));
            Assert.Equal(kind, error.Kind);
            if (provider.LoseResponse) Assert.StartsWith("CryptoMate PIN outcome unknown", error.Message);
            Assert.DoesNotContain(Pin, error.Message);
            Assert.Equal(1, provider.LoginCount);
        }
        Assert.Equal(0, pki.TimestampRequests);
    }
}
