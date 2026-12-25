using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Original eToken transport/provider handoff, entirely in process. Never loads a vendor library.</summary>
public sealed class SafeNetClientTests
{
    internal const string Reader = "Fictional eToken reader";
    internal const string Pin = "synthetic-provider-pin";
    private const string JavaAtr = "3BD518008131FE7D8073C82110F4";
    private static byte[] Info => DigestInfo.Sha256("SafeNet optional provider fixture"u8);

    private sealed class Connection(string reader = Reader, string atr = JavaAtr) : ICardTransport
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

    internal sealed class Provider(TestIdentity identity) : ISafeNetClientProvider
    {
        internal int LoginCount { get; private set; }
        internal int Reads { get; private set; }
        internal Action? CheckReleased { get; init; }
        internal CardErrorKind? Fault { get; init; }
        internal bool BadSignature { get; init; }
        internal IReadOnlyList<byte[]> Available { get; set; } = identity.Second is { } second
            ? [identity.Certificate, second.Certificate] : [identity.Certificate];

        public IReadOnlyList<byte[]> Certificates(string reader)
        {
            Assert.Equal(Reader, reader);
            CheckReleased?.Invoke();
            Reads++;
            return Available;
        }

        public byte[] Sign(byte[] digestInfo, byte[] certificate, string pin, string reader)
        {
            Assert.Equal(Reader, reader);
            CheckReleased?.Invoke();
            Assert.Equal(Pin, pin);
            LoginCount++;
            if (Fault is { } kind)
                throw new CardException(kind, kind == CardErrorKind.CardNotResponding
                    ? "SafeNet PIN outcome unknown" : "Fictional provider error");
            var signer = identity.Certificate.AsSpan().SequenceEqual(certificate) ? identity : identity.Second!;
            Assert.Equal(signer.Certificate, certificate);
            var signature = signer.Sign(digestInfo);
            if (BadSignature) signature[^1] ^= 1;
            return signature;
        }
    }

    internal static SigningService Service(TestIdentity identity, FakePki pki, ISafeNetClientProvider provider,
        Func<string?, ICardTransport>? connect = null) =>
        new(connect ?? (_ => new Connection()), pki.Trust)
        {
            ExperimentalTokens = true, SafeNetClientEnabled = true, RequiredSafeNetClientReader = Reader,
            SyntheticSafeNetClient = (provider, new UsbTokenTrust(identity.Chain[0], identity.Chain[1])),
        };

    [Fact]
    public void Client_is_opt_in_and_never_opens_for_another_reader_or_family()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        var provider = new Provider(identity);
        foreach (var (experimental, client, reader, atr) in new[]
        {
            (false, true, Reader, JavaAtr), (true, false, Reader, JavaAtr), (true, true, Reader + " 2", JavaAtr),
            (true, true, Reader, "3B7F96000080318065B0846160FB120FFD829000"),
            (true, true, Reader, "3B9F958131FE9F006646530540081871DF000000000053"),
        })
        {
            var service = Service(identity, pki, provider, _ => new Connection(reader, atr));
            service.ExperimentalTokens = experimental;
            service.SafeNetClientEnabled = client;
            Assert.Throws<CardException>(() => service.Certificates(Reader));
        }
        Assert.False(new SigningService(() => new Connection()).SafeNetClientEnabled);
        Assert.Equal(0, provider.Reads);
        Assert.Equal(0, provider.LoginCount);
    }

    [Fact]
    public void Selection_releases_pcsc_before_all_provider_access_and_only_the_selected_key_signs()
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
            Assert.True(c.IsUsbToken && c.IsSafeNetClient);
            Assert.False(c.IsIDPrime || c.IsEPass2003 || c.UsesSignaturePin);
        });
        Assert.Throws<CardException>(() => service.Certificate(Reader));
        Assert.Equal(0, provider.LoginCount);
        var selected = choices.Single(c => c.Der.AsSpan().SequenceEqual(pair.Second!.Certificate));
        var (signature, summary) = service.SignDigestInfo(Info, request =>
        {
            selected.EnsureSameCard(request.Certificate);
            Assert.All(connections, c => Assert.True(c.Disposed));
            return ConsentResult.WithPin(Pin);
        }, reader: Reader, expectedCertificateSha256: selected.Sha256);
        Assert.True(PhoneSignerDigestPolicy.Verify(signature, Info, summary.Der));
        Assert.Equal(1, provider.LoginCount);
        Assert.Equal(1, pair.Second!.SignCalls);
        Assert.Equal(0, pair.SignCalls);
        Assert.All(connections, c => Assert.True(c.Disposed));
        Assert.Throws<CardException>(() => summary.EnsureSameCard(summary with { IsSafeNetClient = false, IsIDPrime = true }));
    }

    [Fact]
    public void Untrusted_duplicate_and_malformed_certificates_cannot_reach_consent()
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
    }

    [Fact]
    public void Changes_after_consent_stop_before_login_and_the_provider_accepts_only_valid_pins_and_sha256()
    {
        Assert.True(TokenRecognizer.IsValidSafeNetClientPin(new string('!', 64)));
        Assert.False(TokenRecognizer.IsValidSafeNetClientPin(new string('A', 65)));
        Assert.False(TokenRecognizer.IsValidSafeNetClientPin("1234\n"));
        Assert.False(TokenRecognizer.IsValidSafeNetClientPin("abc"));
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        foreach (var fault in new[] { "reader", "atr", "certificate", "disabled", "pin", "sha1" })
        {
            var provider = new Provider(pair);
            var current = false;
            var service = Service(pair, pki, provider, _ => (current, fault) switch
            {
                (true, "reader") => new Connection(Reader + " 2"),
                (true, "atr") => new Connection(Reader, "3BD5180081313A7D8073C8211030"),
                _ => new Connection(),
            });
            var info = fault == "sha1" ? Hex.Decode("3021300906052B0E03021A05000414" + new string('0', 40)) : Info;
            Assert.Throws<CardException>(() => service.SignDigestInfo(info, _ =>
            {
                current = true;
                if (fault == "certificate") provider.Available = [pair.Second!.Certificate];
                if (fault == "disabled") service.SafeNetClientEnabled = false;
                return ConsentResult.WithPin(fault == "pin" ? "bad" : Pin);
            }, reader: Reader, expectedCertificateSha256: CertificateSummary.FromDer(pair.Certificate).Sha256));
            Assert.Equal(fault != "sha1", current);
            Assert.Equal(0, provider.LoginCount);
        }
    }

    [Fact]
    public void Dedicated_IDPrime_and_client_requests_do_not_bundle_two_documents_into_one_login()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        var provider = new Provider(identity);
        var fingerprint = CertificateSummary.FromDer(identity.Second!.Certificate).Sha256;
        using var native = new SimulatedIDPrime(identity);
        foreach (var service in new[] { Service(identity, pki, provider), IDPrimeTests.Service(() => native, identity, pki) })
        {
            var error = Assert.Throws<CardException>(() => service.SignXades(["first.txt", "second.txt"],
                XadesFormat.Bes, XadesPackaging.Detached, "ignored", _ => throw new InvalidOperationException(),
                expectedCertificateSha256: fingerprint));
            Assert.Equal(CardErrorKind.Format, error.Kind);
        }
        Assert.Equal(0, provider.LoginCount + native.PinAttempts);
    }

    [Fact]
    public void Provider_pin_failures_unknown_outcomes_and_invalid_signatures_never_retry_or_timestamp()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        foreach (var kind in new[] { CardErrorKind.WrongPin, CardErrorKind.PinBlocked, CardErrorKind.CardNotResponding,
                                    CardErrorKind.UnexpectedResponse })
        {
            var bad = kind == CardErrorKind.UnexpectedResponse;
            var provider = new Provider(identity) { Fault = bad ? null : kind, BadSignature = bad };
            var service = Service(identity, pki, provider);
            var error = Assert.Throws<CardException>(() => service.SignPdfBytes(MinimalPdf(),
                _ => ConsentResult.WithPin(Pin), reader: Reader));
            Assert.Equal(kind, error.Kind);
            Assert.DoesNotContain(Pin, error.Message);
            Assert.Equal(1, provider.LoginCount);
        }
        Assert.Equal(0, pki.TimestampRequests);
    }
}
