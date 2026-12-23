using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary><see cref="SigningService.ReadIdentityDocument"/>: one connection bound to the selected certificate, no retry.</summary>
public class IdentityServiceTests
{
    private sealed class Resettable(params string[] replies) : ScriptTransport(replies), IResettableCardTransport
    {
        public List<int> Resets { get; } = [];
        public int FailReset { get; init; }

        public void Reset()
        {
            Resets.Add(Commands.Count);
            if (Resets.Count == FailReset) throw new CardException(CardErrorKind.CardNotResponding, "reset");
        }
    }

    // A small synthetic DER sequence: the service compares the whole certificate and reads no name from it.
    private static readonly byte[] s_certificate = Hex.Decode("3003020101");
    private static readonly string[] s_certificateReplies = ["9000", "9000", "9000", "30039000", "0201019000"];
    private static readonly string[] s_publicCommands =
        ["00A4040010A000000077030C60000000FE0000050000", "00A404040EE828BD080FD25047656E6572696300", "00A4020402000100", "00B0000002", "00B0000203"];
    private static readonly string[] s_denied = [.. s_certificateReplies, "9000", TravelDocumentReaderTests.Challenge, "6982"];

    private static SigningService Service(ICardTransport card) => new(reader =>
    {
        Assert.Equal("Simulated travel document", reader);
        return card;
    });

    private static IdentityDocument Read(SigningService service, string reader = "Simulated travel document", byte[]? expected = null,
                                         CancellationToken cancellation = default) =>
        service.ReadIdentityDocument(reader, expected ?? s_certificate, "L898902C", "690806", "940623", cancellation);

    private static TravelDocumentFailure Failure(Action action) => Assert.Throws<TravelDocumentException>(action).Failure;

    [Fact]
    public void BindsOnOneConnectionAndNeverRetriesADenial()
    {
        foreach (var card in (ScriptTransport[])[new(s_denied), new Resettable(s_denied)])
        {
            var opens = 0;
            var states = 0;
            var service = new SigningService(_ => { opens++; return card; });
            service.ReaderStateChanged += (_, _) => states++;
            Assert.Equal(TravelDocumentFailure.AuthenticationFailed, Failure(() => Read(service)));
            Assert.Equal((1, 0), (opens, states));
            Assert.Equal([.. s_publicCommands, "00A4040C07A0000002471001", "0084000008"], card.Commands[..^1]);
            Assert.StartsWith("0082", card.Commands[^1]);
            if (card is Resettable resettable) Assert.Equal([0, 5], resettable.Resets);
            Assert.Equal((1, 0), (card.Disposals, card.PowerCycles));
        }
    }

    [Fact]
    public void AReservedReaderIsUsedInsteadOfTheSharedConnection()
    {
        var card = new Resettable([.. s_certificateReplies, "6A82"]);
        var service = new SigningService((string? _) => throw new InvalidOperationException("shared connection")) { IdentityConnect = _ => card };
        Assert.Equal(TravelDocumentFailure.ApplicationUnavailable, Failure(() => Read(service)));
        Assert.Equal(1, card.Disposals);

        var attempts = 0;
        service.IdentityConnect = _ =>
        {
            attempts++;
            throw new CardException(CardErrorKind.NoCard, "busy", innerException: new ReaderBusyException());
        };
        Assert.Equal(TravelDocumentFailure.ReaderBusy, Failure(() => Read(service)));
        Assert.Equal(1, attempts);
        service.IdentityConnect = _ => throw new CardException(CardErrorKind.NoReader, "gone");
        Assert.Equal(TravelDocumentFailure.ConnectionLost, Failure(() => Read(service)));
    }

    [Fact]
    public void AnotherReaderOrAReplacedCardEndsBeforeAnyAccessAttempt()
    {
        var swapped = new Resettable(s_certificateReplies);
        Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(Service(swapped), expected: Hex.Decode("3003020102"))));
        Assert.Equal(s_publicCommands, swapped.Commands);
        var other = new Resettable(s_certificateReplies);
        Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(new SigningService(_ => other), reader: "Other reader")));
        Assert.Empty(other.Commands);
        Assert.Empty(other.Resets);
        Assert.Equal((1, 1), (swapped.Disposals, other.Disposals));
    }

    [Fact]
    public void AFailedResetSelectionOrCertificateEndsTheRead()
    {
        void Fails(Resettable card, int commands, TravelDocumentFailure expected = TravelDocumentFailure.ConnectionLost)
        {
            Assert.Equal(expected, Failure(() => Read(Service(card))));
            Assert.Equal(s_publicCommands[..commands], card.Commands);
            Assert.Equal(1, card.Disposals);
        }
        Fails(new Resettable("6A82"), 1, TravelDocumentFailure.ApplicationUnavailable);
        Fails(new Resettable(s_certificateReplies) { FailReset = 1 }, 0);
        Fails(new Resettable(s_certificateReplies) { FailReset = 2 }, 5);
        Fails(new Resettable("9000"), 2);
    }

    [Fact]
    public void ARecognizedTokenGetsNoCommand()
    {
        var card = new Resettable { Atr = TokenRecognizer.Patterns[0].Pattern.Atr.ToArray() };
        var service = Service(card);
        service.ExperimentalTokens = true;
        Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(service)));
        Assert.Empty(card.Commands);
        Assert.Empty(card.Resets);
        Assert.Equal(1, card.Disposals);
    }

    [Fact]
    public void AMissingSelectionOrFieldOpensNothing()
    {
        var service = new SigningService((string? _) => throw new InvalidOperationException("opened"));
        Assert.Equal(TravelDocumentFailure.InvalidInput, Failure(() => Read(service, reader: "")));
        Assert.Equal(TravelDocumentFailure.InvalidInput, Failure(() => Read(service, expected: [])));
        Assert.Equal(TravelDocumentFailure.InvalidInput, Failure(() => service.ReadIdentityDocument("A", [1], "", "690806", "940623")));
    }

    [Fact]
    public void CancellationStopsAtTheNextCommandAndClosesTheReader()
    {
        foreach (var command in (int[])[0, 3, 5, 7])
        {
            using var source = new CancellationTokenSource();
            var card = new Resettable(s_denied);
            card.OnCommand = sent => { if (sent == command) source.Cancel(); };
            if (command == 0) source.Cancel();
            Assert.ThrowsAny<OperationCanceledException>(() => Read(Service(card), cancellation: source.Token));
            Assert.Equal((command, command == 0 ? 0 : 1), (card.Commands.Count, card.Disposals));
        }
    }

    [Fact]
    public void TheIssuerAndTheNamedHolderMustMatchTheCertificate()
    {
        var certificate = Certificate(Attribute(5, "TEST123"));
        IdentityDocumentConnection.CheckHolder("MDA", "TEST123", certificate);
        IdentityDocumentConnection.CheckHolder("MDA", null, certificate);
        Assert.Equal(TravelDocumentFailure.InvalidDocument, Failure(() => IdentityDocumentConnection.CheckHolder("UTO", null, certificate)));
        foreach (var other in (byte[][])[certificate, Certificate()])
            Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => IdentityDocumentConnection.CheckHolder("MDA", "OTHER", other)));
    }

    /// <summary>Both applications of one fictional card: the public certificate, then the travel document.</summary>
    [Fact]
    public void ReadsTheSelectedCardsDocument()
    {
        const string id = "0000000000001";
        using var signer = new TestCard("CN=Synthetic signer");
        byte[] dg1 = Dg1(Zone.Replace("UTO", "MDA")), dg2 = Photo(), dg11 = Tlv(0x6B, Tlv(0x5F10, Utf8(id)));
        var files = new Dictionary<byte, byte[]> { [1] = dg1, [2] = dg2, [11] = dg11, [29] = Sign(signer, [(1, dg1), (2, dg2), (11, dg11)]) };
        var certificate = Certificate(Attribute(3, new string('X', 200)), Attribute(5, id));
        var card = new WholeCard(certificate, new SimulatedTravelDocument("D23145890", "740812", "120415", files));
        var document = Service(card).ReadIdentityDocument(card.ReaderName, certificate, "D23145890", "740812", "120415");
        Assert.Equal(id, document.PersonalNumber);
        Assert.Equal(Jpeg, document.Portrait.ToArray());
        Assert.True(document.MatchesSigningCertificate(certificate));
    }

    private sealed class WholeCard(byte[] certificate, SimulatedTravelDocument travel) : ICardTransport
    {
        private bool _travel;
        public string ReaderName => travel.ReaderName;

        public byte[] Transmit(byte[] apdu)
        {
            _travel |= Convert.ToHexString(apdu).StartsWith("00A4040C07A0000002471001", StringComparison.Ordinal);
            if (_travel) return travel.Transmit(apdu);
            Assert.Contains(apdu[1], (byte[])[0xA4, 0xB0]);
            return apdu[1] == 0xA4 ? [0x90, 0x00] : [.. certificate.AsSpan(apdu[2] << 8 | apdu[3], apdu[4]), 0x90, 0x00];
        }

        public void Dispose() => travel.Dispose();
    }
}
