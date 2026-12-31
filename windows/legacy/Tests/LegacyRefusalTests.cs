using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    private sealed class ReadOnlyTransport(string name, string atr) : ICardTransport
    {
        public string ReaderName => name;
        public byte[] Atr => Hex.Decode(atr);
        internal bool Disposed { get; private set; }
        internal int Commands { get; private set; }
        public byte[] Transmit(byte[] command)
        {
            Commands++;
            throw new InvalidOperationException("Unexpected native command");
        }
        public void Dispose() => Disposed = true;
    }

    [Fact]
    public void Disabled_and_unknown_devices_never_receive_an_APDU()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        foreach (var (atr, enabled) in new[]
        {
            ("3B9F958131FE9F006646530540081871DF000000000053", false), // exact ePass, disabled
            ("3B7F96000080318065B0846160FB120FFD829000", false), // IDPrime 930, disabled
            ("3B9F958131FE9F006646530500000071DF000000000000", true), // unsupported ePass profile
            ("3B7F96000080318065B0850300EF120FFE829000", true), // 840 overlaps 940
            ("3B00", true), ("", false)
        })
        {
            using var card = new ReadOnlyTransport(EidReader, atr);
            var service = Service(identity, pki, () => card, _ => throw new InvalidOperationException("Unexpected provider"));
            Assert.False(service.ExperimentalTokens);
            Assert.True(service.NativeTokensEnabled);
            service.ExperimentalTokens = enabled;
            service.NativeTokensEnabled = enabled;
            Assert.Throws<CardException>(() => service.Certificates(EidReader));
            Assert.Equal(0, card.Commands);
            Assert.True(card.Disposed);
        }
    }

    [Fact]
    public void Pinned_USB_path_ignores_expired_certificates_and_rejects_a_different_CA_with_the_same_name()
    {
        using var pair = new TestIdentity(withSecond: true, expired: true);
        using var other = new TestIdentity();
        using var pki = new FakePki(pair);
        var service = Service(pair, pki, () => new SimulatedEPass2003(pair));
        service.ExperimentalTokens = true;
        Assert.Equal(Fingerprint(pair.Second!), Assert.Single(service.Certificates(SimulatedEPass2003.Name)).Sha256);
        var wrongIssuer = Service(pair, pki, () => new SimulatedEPass2003(other));
        wrongIssuer.ExperimentalTokens = true;
        Assert.Throws<CardException>(() => wrongIssuer.Certificates(SimulatedEPass2003.Name));
        Assert.Equal(0, pki.TimestampRequests);
    }

    [Fact]
    public void Stale_reader_ATR_or_PIN_role_stops_before_consent()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        Func<ICardTransport> connect = () => new SimulatedIDPrime(identity);
        var service = Service(identity, pki, () => connect());
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        int approvals = 0;
        void Refuse(ICardTransport card)
        {
            connect = () => card;
            var error = Assert.Throws<CardException>(() =>
                service.SignPdf(MinimalPdf(), selected, _ => { approvals++; return null; }));
            Assert.Equal(CardErrorKind.CardChanged, error.Kind);
            Assert.Equal(0, approvals);
        }
        Refuse(new ReadOnlyTransport("Another reader", EidAtr));
        Refuse(new ReadOnlyTransport(SimulatedIDPrime.Name, EidAtr));
        var changed = new SimulatedIDPrime(identity);
        changed.Files[5][7] = 3;
        Refuse(changed);
        Assert.Equal(0, changed.PinAttempts + pki.TimestampRequests);
    }

    [Fact]
    public void Consent_cannot_authorize_a_changed_key_or_reenable_an_operation()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        SimulatedIDPrime? token = null;
        var service = Service(identity, pki, () => token = new SimulatedIDPrime(identity));
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var original = MinimalPdf();

        var changed = Assert.Throws<CardException>(() => service.SignPdf(original, selected, _ =>
        {
            token!.Files[5][1]++;
            return SimulatedIDPrime.UserPin;
        }));
        Assert.Equal(CardErrorKind.CardChanged, changed.Kind);
        Assert.Equal(0, token!.PinAttempts);

        var disabled = Assert.Throws<CardException>(() => service.SignPdf(original, selected, _ =>
        {
            service.NativeTokensEnabled = false;
            return SimulatedIDPrime.UserPin;
        }));
        Assert.Equal(CardErrorKind.UnsupportedToken, disabled.Kind);
        Assert.Equal(0, token.PinAttempts + identity.SignCalls + pki.TimestampRequests);
    }

    [Fact]
    public void A_file_created_during_consent_is_preserved_and_the_temporary_PDF_is_removed()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var input = files.Write("input.pdf", MinimalPdf());
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        Assert.Throws<IOException>(() => service.SignFile(input, output, selected, _ =>
        {
            File.WriteAllText(output, "created during review");
            return SimulatedIDPrime.UserPin;
        }));
        Assert.Equal("created during review", File.ReadAllText(output));
        Assert.Equal(1, identity.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.Equal([input, output], Directory.GetFiles(files.DirectoryPath).Order(StringComparer.Ordinal));

        Assert.Throws<IOException>(() => service.SignFile(input, input, selected,
            _ => throw new InvalidOperationException("Unexpected consent")));
        Assert.Equal(MinimalPdf(), File.ReadAllBytes(input));
    }

    [Theory]
    [InlineData("cancel", CardErrorKind.Cancelled, 0)]
    [InlineData("invalid", CardErrorKind.InvalidPinFormat, 0)]
    [InlineData("wrong", CardErrorKind.WrongPin, 1)]
    [InlineData("blocked", CardErrorKind.PinBlocked, 1)]
    [InlineData("lost", CardErrorKind.CardNotResponding, 1)]
    [InlineData("tamper", CardErrorKind.UnexpectedResponse, 1)]
    [InlineData("unavailable", CardErrorKind.Network, 1)]
    [InlineData("imprint", CardErrorKind.Network, 1)]
    public void Signing_stops_after_the_first_error_and_leaves_no_output(string scenario, CardErrorKind expected, int attempts)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity) { FailFirstTimestamp = scenario == "unavailable", WrongImprint = scenario == "imprint" };
        using var files = new TestFiles();
        var input = files.Write("input.pdf", MinimalPdf());
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var tokens = new List<SimulatedIDPrime>();
        var service = Service(identity, pki, () =>
        {
            var token = new SimulatedIDPrime(identity)
            {
                Blocked = scenario == "blocked", LosePinAnswer = scenario == "lost", BadSignature = scenario == "tamper"
            };
            tokens.Add(token);
            return token;
        });
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var approvals = 0;
        var error = Assert.Throws<CardException>(() => service.SignFile(input, output, selected, _ =>
        {
            approvals++;
            return scenario switch
            {
                "cancel" => null,
                "invalid" => "ABCD",
                "wrong" => new string('1', 4),
                _ => SimulatedIDPrime.UserPin,
            };
        }));
        Assert.Equal(expected, error.Kind);
        Assert.Equal(1, approvals);
        Assert.Equal(attempts, tokens.Sum(t => t.PinAttempts));
        Assert.Equal(expected == CardErrorKind.Network ? 1 : 0, pki.TimestampRequests);
        Assert.Equal(scenario is "tamper" or "imprint" or "unavailable" ? 1 : 0, identity.SignCalls);
        Assert.Equal([input], Directory.GetFiles(files.DirectoryPath));
    }
}
