using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary>
/// ICAO Doc 9303 Part 11, Appendix D, worked BAC example. The subsequent responses use the example's session keys with
/// synthetic files, encoded independently of this implementation (the Swift core's vectors).
/// </summary>
public class TravelDocumentReaderTests
{
    private static readonly byte[] s_terminal = Hex.Decode("781723860C06C2260B795240CB7049B01C19B33E32804F0B");
    internal const string Challenge = "4608F919887022129000";
    private const string Authenticated = "46B9342A41396CD7386BF5803104D7CEDC122B9132139BAF2EEDC94EE178534F2F2D235D074D74499000";
    private const string Selected = "990290008E08FA855A5D4C50A8ED9000";
    private const string Header = "8709017E6579287CE3E600990290008E088B1C69B6883C7E899000";
    private const string Tail = "870901B575408C86D02B78990290008E08EBF44273C8EF8AC99000";

    private static BacSession Open(ScriptTransport card)
    {
        using var access = BacAccess.Create("L898902C", "690806", "940623")!;
        Assert.Equal("239AB9CB282DAF66231DC5A4DF6BFBAE", Convert.ToHexString(access.Seed));
        return BacSession.Open(card, access, s_terminal);
    }

    private static TravelDocumentFailure Failure(Action action) => Assert.Throws<TravelDocumentException>(action).Failure;

    [Fact]
    public void ThePublishedExampleOpensASessionAndReadsAFile()
    {
        var card = new ScriptTransport("9000", Challenge, Authenticated, Selected, Header, Tail);
        using var session = Open(card);
        Assert.Equal("75065F01AABBCC00", Convert.ToHexString(session.File(BacFile.Face)!));
        Assert.Equal(["00A4040C07A0000002471001", "0084000008",
            "008200002872C29C2371CC9BDB65B779B8E8D37B29ECC154AA56A8799FAE2F498F76ED92F25F1448EEA8AD90A728",
            "0CA4020C15870901C8328FBC732CB68D8E088D8FDD86C456F83C00",
            "0CB000000D9701048E08ED6705417E96BA5500",
            "0CB000040D9701048E089ED029A181FA6B9100"], card.Commands);
    }

    [Fact]
    public void ReadsBeyond32And64KiBWithTheOddInstruction()
    {
        // Doc 9303-10 §3.6.6 and 9303-11 §9.8.4: INS B1 encrypts the offset DO54 and the reply DO53 inside DO85.
        var card = new ScriptTransport("9000", Challenge, Authenticated,
            "8508F09874352B9F83E7990290008E0841808FD6841DE4459000", "8508F09874352B9F83E7990290008E088A8BED1A857CC6279000");
        using var session = Open(card);
        foreach (var offset in (int[])[0x807F, 0x10203]) Assert.Equal("7F80AABB00", Convert.ToHexString(session.ReadBinary(offset, 5)));
        Assert.Equal(["0CB100001785082AFEABA37E3459609701078E08994B51ECF5216FB700",
                      "0CB100001785083722FD33E83503FD9701078E089CF93C6B5308DE0200"], card.Commands[^2..]);
    }

    [Fact]
    public void InvalidInputSendsNothing()
    {
        var card = new ScriptTransport();
        foreach (var (number, birth, expiry) in ((string, string, string)[])[("", "690806", "940623"), ("ABCDEFGHIJ", "690806", "940623"),
                     ("A<B", "690806", "940623"), ("А1", "690806", "940623"), ("ab1", "690806", "940623"), ("<<<", "690806", "940623"),
                     ("ABC", "930229", "940623"), ("ABC", "940101", "201304"), ("ABC", "1", "910101"), ("ABC", "000000", "000000")])
        {
            Assert.False(TravelDocumentReader.ValidInput(number, birth, expiry));
            Assert.Equal(TravelDocumentFailure.InvalidInput, Failure(() => TravelDocumentReader.Read(card, number, birth, expiry)));
        }
        Assert.Empty(card.Commands);
        Assert.False(TravelDocumentReader.ValidInput(null!, null!, null!));
        Assert.True(TravelDocumentReader.ValidInput("ABCDEFG12", "000229", "320229"));
        using BacAccess padded = BacAccess.Create("L898902C<", "690806", "940623")!, plain = BacAccess.Create("L898902C", "690806", "940623")!;
        Assert.Equal(plain.Seed, padded.Seed);
    }

    [Fact]
    public void StopsOnAnInvalidSelectionOrChallenge()
    {
        foreach (var replies in (string[][])[["6A82"], ["9000", "9000"], ["9000", "6985"], ["9000", "010203040506079000"]])
        {
            var card = new ScriptTransport(replies);
            Assert.Equal(replies.Length == 1 ? TravelDocumentFailure.ApplicationUnavailable : TravelDocumentFailure.AuthenticationFailed,
                         Failure(() => Open(card)));
            Assert.Equal(replies.Length, card.Commands.Count);
        }
        Assert.Equal(TravelDocumentFailure.ConnectionLost, Failure(() => Open(new ScriptTransport())));
    }

    [Fact]
    public void AFailedAuthenticationIsNeverRetriedOrFollowedByARead()
    {
        foreach (var reply in (string[])["6985", "63C2", "9000", "00" + Authenticated[2..], "84"])
        {
            var card = new ScriptTransport("9000", Challenge, reply);
            Failure(() => Open(card));
            Assert.Equal(["A4", "84", "82"], card.Commands.Select(c => c[2..4]));
        }
        // A valid MAC from another challenge must still fail the nonce binding.
        var other = new ScriptTransport("9000", "00000000000000009000", Authenticated);
        Failure(() => Open(other));
        Assert.Equal(3, other.Commands.Count);
    }

    [Fact]
    public void OnlyAnAuthenticatedMissingDetailsFileIsOptional()
    {
        const string absent = "99026A828E083FA574738A419C699000";
        using (var session = Open(new ScriptTransport("9000", Challenge, Authenticated, absent)))
            Assert.Null(session.File(BacFile.PersonalDetails));
        using (var session = Open(new ScriptTransport("9000", Challenge, Authenticated, absent)))
            Assert.Equal(TravelDocumentFailure.FileUnavailable, Failure(() => session.File(BacFile.Face)));
        foreach (var response in (string[])["6A82", "9000", "99026A828E083FA574738A419C689000", Selected[..^4] + "6988"])
        {
            using var session = Open(new ScriptTransport("9000", Challenge, Authenticated, response));
            Failure(() => session.File(BacFile.PersonalDetails));
        }
    }

    [Fact]
    public void RefusesABadMacBadPaddingAWrongFileAndAShortRead()
    {
        foreach (var reply in (string[])["8709017E6579287CE3E600990290008E088B1C69B6883C7E889000", // wrong MAC
                     "870901FFB4C9CB7970F8E0990290008E08868CFAB4998EDA7F9000",                     // invalid padding, correct MAC
                     "870901C73324C19520E12C990290008E088FDB0369045782E79000"])                    // DG1 instead of DG2
        {
            var card = new ScriptTransport("9000", Challenge, Authenticated, Selected, reply);
            using var session = Open(card);
            Failure(() => session.File(BacFile.Face));
            Assert.Equal(5, card.Commands.Count);
        }
        var truncated = new ScriptTransport("9000", Challenge, Authenticated, Selected, Header, "87090187ED6FE3E4DF8CDC990290008E08DF04153CA3A2D1499000");
        using var last = Open(truncated);
        Failure(() => last.File(BacFile.Face));
        Assert.Equal(6, truncated.Commands.Count);
    }

    [Fact]
    public void AnOversizedPortraitStopsAtItsLengthHeader()
    {
        // An authenticated length of 0xFFFFFF must be refused before any content is requested.
        var card = new ScriptTransport("9000", Challenge, Authenticated, Selected,
            "870901CFED3397A067A466990290008E08860B57781C00DE699000", "870901B8D645C54EE6C5AB990290008E08E5EE1A3B43ADC93C9000");
        using var session = Open(card);
        Assert.Equal(TravelDocumentFailure.InvalidDocument, Failure(() => session.File(BacFile.Face)));
        Assert.Equal(6, card.Commands.Count);
    }

    [Fact]
    public void EachReadUsesFreshRandomnessAndStopsOnDenial()
    {
        string Attempt()
        {
            var card = new ScriptTransport("9000", Challenge, "6982");
            Assert.Equal(TravelDocumentFailure.AuthenticationFailed,
                         Failure(() => TravelDocumentReader.Read(card, "L898902C", "690806", "940623")));
            Assert.Equal(["A4", "84", "82"], card.Commands.Select(c => c[2..4]));
            Assert.Equal((0, 0), (card.Disposals, card.PowerCycles)); // the caller owns the transport
            return card.Commands[^1];
        }
        Assert.NotEqual(Attempt(), Attempt());
    }

    [Fact]
    public void AContinuationNeverRepeatsTheAuthentication()
    {
        var card = new ScriptTransport("9000", Challenge, Authenticated[..32] + "6118", Authenticated[32..]);
        using var session = Open(card);
        Assert.Equal("00C0000018", card.Commands[^1]);
        Assert.Equal(4, card.Commands.Count);
    }

    // MARK: Whole reads against a simulated card

    private const string Holder = "0000000000001";

    private static Dictionary<byte, byte[]> Files(TestCard signer, byte[]? photo = null, bool details = true)
    {
        byte[] dg1 = Dg1(), dg2 = photo ?? Photo(), dg11 = Tlv(0x6B, Tlv(0x5F10, Utf8(Holder)), Tlv(0x5F11, Utf8("Oraș<UTO")));
        List<(int, byte[])> groups = [(1, dg1), (2, dg2)];
        var files = new Dictionary<byte, byte[]> { [1] = dg1, [2] = dg2 };
        if (details)
        {
            groups.Add((11, dg11));
            files[11] = dg11;
        }
        files[29] = Sign(signer, groups);
        return files;
    }

    private static SimulatedTravelDocument Card(Dictionary<byte, byte[]> files) => new("D23145890", "740812", "120415", files);

    private static IdentityDocument Read(ICardTransport card, string number = "D23145890", CancellationToken cancellation = default) =>
        TravelDocumentReader.Read(card, number, "740812", "120415", cancellation);

    [Fact]
    public void ReadsAWholeDocumentWithAPortraitBeyond64KiB()
    {
        using var signer = new TestCard("CN=Synthetic signer");
        // Legal JPEG application segments push the file through both read instructions.
        byte[] image = [.. Jpeg[..2], .. Enumerable.Repeat((byte[])[0xFF, 0xE2, 0xEA, 0x60, .. new byte[59_998]], 2).SelectMany(s => s), .. Jpeg[2..]];
        var card = Card(Files(signer, Photo(image)));
        var document = Read(card);
        Assert.Equal("D23145890", document.DocumentNumber);
        Assert.Equal(Holder, document.PersonalNumber);
        Assert.Equal("Oraș, UTO", document.BirthPlace);
        Assert.True(document.Portrait.Span.SequenceEqual(image));
        Assert.Single(card.Instructions, (byte)0x82);
        Assert.Contains((byte)0xB1, card.Instructions);
        Assert.All(card.Instructions, i => Assert.Contains(i, (byte[])[0xA4, 0x84, 0x82, 0xB0, 0xB1])); // no VERIFY, no signature
        Assert.Equal(0, card.Disposals);
    }

    [Fact]
    public void ReadsADocumentWithoutTheDetailsFile()
    {
        using var signer = new TestCard("CN=Synthetic signer");
        var document = Read(Card(Files(signer, details: false)));
        Assert.Equal(Jpeg, document.Portrait.ToArray());
        Assert.Null(document.PersonalNumber);
    }

    [Fact]
    public void ReportsFilesThatDoNotAgreeOrAreMissing()
    {
        using var signer = new TestCard("CN=Synthetic signer");
        var changed = Files(signer);
        changed[11] = Tlv(0x6B, Tlv(0x5F10, Utf8("0000000000002")));
        Assert.Equal(TravelDocumentFailure.IntegrityFailed, Failure(() => Read(Card(changed))));

        var missing = Files(signer);
        missing.Remove(29);
        Assert.Equal(TravelDocumentFailure.FileUnavailable, Failure(() => Read(Card(missing))));

        // Signed consistently, but not a portrait.
        Assert.Equal(TravelDocumentFailure.InvalidDocument, Failure(() => Read(Card(Files(signer, Photo([1, 2, 3, 4]))))));

        // The access data opened another document than the one its zone describes.
        var other = new SimulatedTravelDocument("OTHER1234", "740812", "120415", Files(signer));
        Assert.Equal(TravelDocumentFailure.InvalidDocument, Failure(() => Read(other, "OTHER1234")));
    }

    [Fact]
    public void WrongPrintedDetailsAreOneDeniedAttempt()
    {
        using var signer = new TestCard("CN=Synthetic signer");
        var card = Card(Files(signer));
        var error = Assert.Throws<TravelDocumentException>(() => Read(card, "D23145891"));
        Assert.Equal(TravelDocumentFailure.AuthenticationFailed, error.Failure);
        Assert.Equal("AuthenticationFailed", error.Message);
        Assert.Equal([0xA4, 0x84, 0x82], card.Instructions);
    }

    [Fact]
    public void CancellationStopsAtTheNextCommand()
    {
        using var signer = new TestCard("CN=Synthetic signer");
        foreach (var command in (int[])[0, 1, 2, 3, 4, 9])
        {
            using var source = new CancellationTokenSource();
            var card = Card(Files(signer));
            card.OnCommand = sent => { if (sent == command) source.Cancel(); };
            if (command == 0) source.Cancel();
            Assert.ThrowsAny<OperationCanceledException>(() => Read(card, cancellation: source.Token));
            Assert.Equal(command, card.Instructions.Count);
        }
    }
}
