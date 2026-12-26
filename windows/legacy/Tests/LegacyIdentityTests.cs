using MoldSign.Cli;
using MoldSign.Desktop.Identity;
using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary>Only fictional cards. The signing connector and the network cannot serve a chip read.</summary>
public sealed class LegacyIdentityTests
{
    private const string Reader = "Simulated travel document";
    private const string Holder = "0000000000001";
    private const string Subject = "CN=Fictional reader, OID.2.5.4.5=" + Holder;
    private static readonly byte[] Eid = Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78");
    private static readonly HttpClient Offline = new(new NoRequests());

    private sealed class NoRequests : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            throw new InvalidOperationException("No network access during a chip read.");
    }

    private static LegacySigningService Service(Func<string?, ICardTransport> connect) =>
        new(_ => throw new InvalidOperationException("Unexpected signing connection."), new TrustServices(Offline), [], [])
        {
            IdentityConnect = connect
        };

    private static LegacyCertificate Selected(TestCard signer) => new(Reader, Eid, signer.Certificate, null);

    private static IdentityDocument Read(LegacySigningService service, LegacyCertificate certificate,
        CancellationToken cancellation = default) =>
        service.ReadIdentityDocument(certificate, "D23145890", "740812", "120415", cancellation);

    private static TravelDocumentFailure Failure(Action operation) =>
        Assert.Throws<TravelDocumentException>(operation).Failure;

    // Expose EF 0001 and the signed travel data over the same handle. Neither side
    // accepts a signing PIN or a command for the signing secure channel.
    private sealed class Card(byte[] certificate, SimulatedTravelDocument travel) : IResettableCardTransport
    {
        internal List<byte> PublicCommands { get; } = [];
        internal List<int> Resets { get; } = [];
        internal SimulatedTravelDocument Travel { get; } = travel;
        internal Action? OnPublicCommand { get; set; }
        internal int FailReset { get; init; }
        internal bool RemovedAfterRead { get; init; }
        internal byte[] Profile { get; init; } = Eid;
        public string ReaderName { get; init; } = Reader;
        public byte[] Atr => RemovedAfterRead && Travel.Instructions.Count > 0
            ? throw new CardException(CardErrorKind.NoCard, "Removed")
            : Profile;

        public void Reset()
        {
            Resets.Add(PublicCommands.Count);
            if (Resets.Count == FailReset) throw new CardException(CardErrorKind.CardNotResponding, "Reset failed");
        }

        public byte[] Transmit(byte[] apdu)
        {
            if (Resets.Count == 2) return Travel.Transmit(apdu);
            PublicCommands.Add(apdu[1]);
            OnPublicCommand?.Invoke();
            return apdu[1] switch
            {
                0xa4 => [0x90, 0x00],
                0xb0 => [.. certificate.AsSpan(apdu[2] << 8 | apdu[3], apdu[4]), 0x90, 0x00],
                _ => throw new InvalidOperationException()
            };
        }

        public void Dispose() => Travel.Dispose();
    }

    private static SimulatedTravelDocument Document(TestCard signer, bool jp2 = false,
        string holder = Holder, bool damage = false, bool fullBirth = false)
    {
        byte[] data = Dg1(Zone.Replace("UTO", "MDA", StringComparison.Ordinal)),
            photo = jp2 ? Dg2(Record(Face(Jp2, format: 1))) : Photo(),
            details = Tlv(0x6b, Tlv(0x5f10, Utf8(holder)), fullBirth ? Tlv(0x5f2b, Utf8("19740812")) : []);
        var sod = Sign(signer, [(1, data), (2, photo), (11, details)]);
        if (damage) photo[^1] ^= 1;
        return new SimulatedTravelDocument("D23145890", "740812", "120415", new()
        {
            [1] = data, [2] = photo, [11] = details, [29] = sod
        });
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void One_selected_connection_returns_checked_details_and_original_portrait(bool jp2)
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var card = new Card(signer.Certificate, Document(signer, jp2));
        var opened = new List<string?>();
        var service = Service(reader => { opened.Add(reader); return card; });
        Assert.True(LegacySigningService.CanReadIdentityDocument(selected));
        var fields = Assert.IsType<IdentityDocumentFields>(IdentityEntry.Manual("D23145890", "12.08.1974", "15 04 2012"));
        var result = service.ReadIdentityDocument(selected, fields.DocumentNumber, fields.BirthDate, fields.ExpiryDate);
        Assert.Equal(Reader, Assert.Single(opened));
        Assert.Equal([0, card.PublicCommands.Count], card.Resets);
        Assert.Equal(Holder, result.PersonalNumber);
        Assert.True(result.MatchesSigningCertificate(signer.Certificate));
        Assert.Equal(jp2 ? Jp2 : Jpeg, result.Portrait.ToArray());
        Assert.Equal(jp2, result.PortraitIsJpeg2000);
        if (jp2) Assert.NotNull(PortraitPage.Of(result));
        Assert.Single(card.Travel.Instructions, (byte)0x82);
        Assert.DoesNotContain((byte)0x20, card.Travel.Instructions);
        Assert.Equal(1, card.Travel.Disposals);
    }

    [Fact]
    public void Rejects_unavailable_selection_bad_dates_and_cancellation_before_opening()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var usb = new LegacyCertificate(Reader, TokenRecognizer.Patterns[0].Pattern.Atr.ToArray(), signer.Certificate, null);
        var attempts = 0;
        var service = Service(_ => { attempts++; throw new InvalidOperationException(); });
        Assert.False(LegacySigningService.CanReadIdentityDocument(null));
        Assert.False(LegacySigningService.CanReadIdentityDocument(usb));
        Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(service, usb)));
        Assert.Equal(TravelDocumentFailure.InvalidInput, Failure(() =>
            service.ReadIdentityDocument(selected, "D23145890", "740831", "120431")));
        Assert.Throws<OperationCanceledException>(() => Read(service, selected, new CancellationToken(true)));
        Assert.Equal(0, attempts);
    }

    [Fact]
    public void Changed_reader_unknown_ATR_or_different_DER_never_reaches_BAC()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var replaced = (byte[])signer.Certificate.Clone();
        replaced[^1] ^= 1;
        var otherReader = new Card(signer.Certificate, Document(signer)) { ReaderName = "different" };
        var otherProfile = new Card(signer.Certificate, Document(signer)) { Profile = [0x3b, 0] };
        var otherCertificate = new Card(replaced, Document(signer));
        foreach (var card in new[] { otherReader, otherProfile, otherCertificate })
        {
            Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(Service(_ => card), selected)));
            Assert.Empty(card.Travel.Instructions);
            Assert.Equal(1, card.Travel.Disposals);
        }
        Assert.Empty(otherReader.Resets);
        Assert.Empty(otherProfile.Resets);
        Assert.Single(otherCertificate.Resets);
        Assert.NotEmpty(otherCertificate.PublicCommands);
    }

    [Fact]
    public void No_second_attempt_after_a_reset_or_access_failure()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        foreach (var reset in new[] { 1, 2 })
        {
            var card = new Card(signer.Certificate, Document(signer)) { FailReset = reset };
            Assert.Equal(TravelDocumentFailure.ConnectionLost, Failure(() => Read(Service(_ => card), selected)));
            Assert.Equal(reset, card.Resets.Count);
            Assert.Empty(card.Travel.Instructions);
            Assert.Equal(1, card.Travel.Disposals);
        }
        var wrong = new Card(signer.Certificate, Document(signer));
        var service = Service(_ => wrong);
        Assert.Equal(TravelDocumentFailure.AuthenticationFailed, Failure(() =>
            service.ReadIdentityDocument(selected, "D23145891", "740812", "120415")));
        Assert.Equal(new byte[] { 0xa4, 0x84, 0x82 }, wrong.Travel.Instructions);
        Assert.Equal(1, wrong.Travel.Disposals);
    }

    [Fact]
    public void Missing_or_unverified_details_are_never_published()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var altered = new Card(signer.Certificate, Document(signer, damage: true));
        var mismatch = new Card(signer.Certificate, Document(signer, holder: "0000000000002"));
        var removed = new Card(signer.Certificate, Document(signer)) { RemovedAfterRead = true };
        Assert.Equal(TravelDocumentFailure.IntegrityFailed, Failure(() => Read(Service(_ => altered), selected)));
        Assert.Equal(TravelDocumentFailure.WrongCard, Failure(() => Read(Service(_ => mismatch), selected)));
        Assert.Equal(TravelDocumentFailure.ConnectionLost, Failure(() => Read(Service(_ => removed), selected)));
        foreach (var card in new[] { altered, mismatch, removed })
        {
            Assert.Single(card.Travel.Instructions, (byte)0x82);
            Assert.Equal(1, card.Travel.Disposals);
        }
    }

    [Fact]
    public void A_busy_reader_or_a_cancelled_read_never_falls_back_to_signing()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var busy = Service(_ => throw new CardException(CardErrorKind.NoCard, "busy", innerException: new ReaderBusyException()));
        Assert.Equal(TravelDocumentFailure.ReaderBusy, Failure(() => Read(busy, selected)));
        using var stop = new CancellationTokenSource();
        var card = new Card(signer.Certificate, Document(signer)) { OnPublicCommand = stop.Cancel };
        var service = Service(_ => card);
        Assert.Throws<OperationCanceledException>(() => Read(service, selected, stop.Token));
        Assert.Single(card.PublicCommands);
        Assert.Empty(card.Travel.Instructions);
        Assert.Equal(1, card.Travel.Disposals);

        using var cancelled = new CancellationTokenSource();
        var active = new Card(signer.Certificate, Document(signer));
        active.Travel.OnCommand = count => { if (count == 3) cancelled.Cancel(); };
        Assert.Throws<OperationCanceledException>(() => Read(Service(_ => active), selected, cancelled.Token));
        Assert.Equal(new byte[] { 0xa4, 0x84, 0x82 }, active.Travel.Instructions);
        Assert.Equal(1, active.Travel.Disposals);
    }

    [Fact]
    public void A_chip_read_holds_the_same_gate_as_signing()
    {
        using var signer = new TestCard(Subject);
        var selected = Selected(signer);
        var card = new Card(signer.Certificate, Document(signer));
        var attempts = 0;
        var service = Service(_ => { attempts++; return card; });
        Exception? signingFailure = null, nestedFailure = null;
        card.OnPublicCommand = () =>
        {
            card.OnPublicCommand = null;
            signingFailure = Xunit.Record.Exception(() => service.Certificates(Reader));
            nestedFailure = Xunit.Record.Exception(() => Read(service, selected));
        };
        Read(service, selected);
        Assert.IsType<ReaderBusyException>(signingFailure);
        Assert.Equal(TravelDocumentFailure.ReaderBusy, Assert.IsType<TravelDocumentException>(nestedFailure).Failure);
        Assert.Equal(1, attempts);
        Assert.Single(card.Travel.Instructions, (byte)0x82);
    }

    private sealed class CliReader(Card card) : ICardAccess
    {
        internal string Input { get; init; } = "D23145890\n12 08 1974\n15 04 2012\n";
        internal List<SmartCardReaderInfo> Readers { get; } = [new(Reader, true)];
        internal List<string?> Opened { get; } = [];
        public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false)
        {
            Assert.True(withoutConnecting);
            return Readers;
        }
        public ICardTransport Connect(string? readerName) => throw new InvalidOperationException("Unexpected signing session.");
        public ICardTransport ConnectIdentity(string? readerName)
        {
            Opened.Add(readerName);
            return card;
        }
    }

    private static (int Exit, string Output, string Error) RunCli(CliReader reader, params string[] options)
    {
        using var input = new StringReader(reader.Input);
        using var output = new StringWriter();
        using var errors = new StringWriter();
        var host = new CliHost
        {
            Cards = reader, In = input, Out = output, Error = errors, IsInputRedirected = () => true,
            GetEnvironmentVariable = _ => throw new InvalidOperationException("Unexpected environment lookup."),
            PromptHidden = _ => throw new InvalidOperationException("Unexpected prompt.")
        };
        var code = CliApp.Run(["card", "--mrz-stdin", "--silent", .. options], host);
        return (code, output.ToString(), errors.ToString());
    }

    [Theory]
    [InlineData(false, "Date of birth (YYMMDD): 740812")]
    [InlineData(true, "Date of birth: 12 08 1974")]
    public void Cli_displays_only_dates_from_the_chip_even_if_the_input_has_different_centuries(bool fullBirth, string expected)
    {
        using var signer = new TestCard(Subject);
        var card = new Card(signer.Certificate, Document(signer, fullBirth: fullBirth));
        var reader = new CliReader(card) { Input = "D23145890\n12 08 2074\n15 04 2112\n" };
        var result = RunCli(reader);
        Assert.Equal(0, result.Exit);
        Assert.Contains(expected, result.Output);
        Assert.Contains("Document expiry (YYMMDD): 120415", result.Output);
        Assert.DoesNotContain("12 08 2074", result.Output);
        Assert.DoesNotContain("15 04 2112", result.Output);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Cli_uses_one_exclusive_identity_session_with_or_without_a_preselected_fingerprint(bool fingerprint)
    {
        using var signer = new TestCard(Subject);
        var card = new Card(signer.Certificate, Document(signer, jp2: true));
        var reader = new CliReader(card);
        if (fingerprint) reader.Readers.Insert(0, new("Another reader", true));
        var directory = Directory.CreateTempSubdirectory("esemnbun-test-");
        try
        {
            var path = Path.Combine(directory.FullName, "fictional.bin");
            var result = fingerprint
                ? RunCli(reader, "--reader", Reader, "--signing-certificate", signer.Sha256.ToUpperInvariant(), "--photo-out", path)
                : RunCli(reader, "--photo-out", path);
            Assert.Equal(0, result.Exit);
            Assert.Empty(result.Error);
            Assert.Equal(Reader, Assert.Single(reader.Opened));
            Assert.Equal([0, card.PublicCommands.Count], card.Resets);
            Assert.Single(card.Travel.Instructions, (byte)0x82);
            Assert.Equal(1, card.Travel.Disposals);
            Assert.Contains(Holder, result.Output);
            Assert.Equal(Jp2, File.ReadAllBytes(path));
            Assert.Equal(1, RunCli(reader, "--reader", Reader, "--photo-out", path).Exit);
            Assert.Single(reader.Opened);
        }
        finally { directory.Delete(recursive: true); }
    }

    [Fact]
    public void Cli_rejects_ambiguous_readers_partial_fingerprints_and_wrong_certificates_before_chip_authentication()
    {
        using var signer = new TestCard(Subject);
        var card = new Card(signer.Certificate, Document(signer));
        var reader = new CliReader(card);
        reader.Readers.Add(new("Another reader", true));
        Assert.Equal(1, RunCli(reader).Exit);
        Assert.Equal(1, RunCli(reader, "--reader", "Simulated").Exit);
        Assert.Equal(1, RunCli(reader, "--reader", Reader, "--signing-certificate", signer.Sha256[..63]).Exit);
        Assert.Equal(1, RunCli(reader, "--reader", Reader, "--pin-stdin").Exit);
        Assert.Empty(reader.Opened);
        var wrong = signer.Sha256[..63] + (signer.Sha256[63] == '0' ? '1' : '0');
        var result = RunCli(reader, "--reader", Reader, "--signing-certificate", wrong);
        Assert.Equal(1, result.Exit);
        Assert.Empty(result.Output);
        Assert.DoesNotContain(wrong, result.Error);
        Assert.DoesNotContain("D23145890", result.Error);
        Assert.Equal(Reader, Assert.Single(reader.Opened));
        Assert.Single(card.Resets);
        Assert.Empty(card.Travel.Instructions);
        Assert.Equal(1, card.Travel.Disposals);
    }

    [Fact]
    public void Cli_without_a_fingerprint_still_requires_a_known_card_a_real_certificate_and_consistent_holder()
    {
        using var signer = new TestCard(Subject);
        var unknown = new Card(signer.Certificate, Document(signer)) { Profile = [0x3b, 0] };
        var malformed = new Card([0x30, 0x02, 0x05, 0x00], Document(signer));
        var mismatch = new Card(signer.Certificate, Document(signer, holder: "0000000000002"));
        foreach (var card in new[] { unknown, malformed, mismatch })
        {
            var result = RunCli(new CliReader(card));
            Assert.Equal(1, result.Exit);
            Assert.Empty(result.Output);
            Assert.DoesNotContain(Holder, result.Error);
            Assert.DoesNotContain("D23145890", result.Error);
            Assert.Equal(1, card.Travel.Disposals);
        }
        Assert.Empty(unknown.PublicCommands);
        Assert.Empty(unknown.Travel.Instructions);
        Assert.Empty(malformed.Travel.Instructions);
        Assert.Single(mismatch.Travel.Instructions, (byte)0x82);
    }
}
