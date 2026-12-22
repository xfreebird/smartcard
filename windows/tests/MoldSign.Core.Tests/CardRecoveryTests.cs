using Xunit;

namespace MoldSign.Core.Tests;

/// <summary>
/// X-06 (spec/diagnostics.md §3): a card that refuses mutual authentication is powered off and on by the reader and
/// asked once more, before any PIN is sent and never more than once.
/// </summary>
[Collection("card statics")]
public sealed class CardRecoveryTests : IDisposable
{
    private long _clock = 1_800_000_000_000;

    public CardRecoveryTests()
    {
        CardRecovery.Forget();
        CardRecovery.Now = () => _clock;
    }

    public void Dispose()
    {
        CardRecovery.Now = () => Environment.TickCount64;
        CardRecovery.Forget();
    }

    /// <summary>
    /// The card of the vectors behind a reader with a power switch. While <see cref="Refusal"/> is set the card
    /// answers EXTERNAL AUTHENTICATE with it; a power cycle clears it unless <see cref="RefusalSurvivesPower"/>.
    /// </summary>
    private sealed class Reader(bool canPowerCycle = true) : ICardTransport
    {
        private readonly Dictionary<string, string> _answers =
            CosmoXCardTests.AuthenticationScript().ToDictionary(step => step.Apdu, step => step.Response);

        public string? Refusal { get; set; }
        public bool RefusalSurvivesPower { get; set; }
        public CardException? Failure { get; set; }
        public int PowerCycles { get; private set; }
        public int Authentications { get; private set; }
        public int Exclusive { get; private set; }
        public int MostExclusive { get; private set; }
        public List<string> OutsideExclusive { get; } = [];
        public string ReaderName { get; } = "Recovery reader " + Guid.NewGuid().ToString("N");

        public byte[] Transmit(byte[] apdu)
        {
            if (Exclusive == 0) OutsideExclusive.Add(Hex.Encode(apdu.AsSpan(0, 2)));
            if (apdu.Length > 5 && apdu[1] == 0x82)
            {
                Authentications++;
                if (Failure is not null) throw Failure;
                if (Refusal is not null) return Hex.Decode(Refusal);
            }
            return Hex.Decode(_answers[Hex.Encode(apdu)]);
        }

        public bool PowerCycle()
        {
            PowerCycles++;
            if (!canPowerCycle) return false;
            if (!RefusalSurvivesPower) Refusal = null;
            return true;
        }

        public void BeginExclusive()
        {
            Exclusive++;
            MostExclusive = Math.Max(MostExclusive, Exclusive);
        }

        public void EndExclusive() => Exclusive--;

        public void Dispose() { }
    }

    [Theory]
    [InlineData("6985")]
    [InlineData("6988")]
    public void A_refused_card_is_power_cycled_and_authenticated_without_the_person_doing_anything(string status)
    {
        var reader = new Reader { Refusal = status };
        var card = new CosmoXCard(reader);
        card.Authenticate();
        Assert.True(card.HasSecureChannel);
        Assert.Equal(1, reader.PowerCycles);
        Assert.Equal(2, reader.Authentications);
    }

    [Fact]
    public void Authentication_runs_with_the_card_held_and_releases_it_after()
    {
        var reader = new Reader { Refusal = "6985" };
        new CosmoXCard(reader).Authenticate();
        Assert.Empty(reader.OutsideExclusive);
        Assert.Equal(1, reader.MostExclusive);
        Assert.Equal(0, reader.Exclusive);
    }

    [Fact]
    public void A_card_that_stays_refused_is_asked_twice_and_no_more()
    {
        var reader = new Reader { Refusal = "6985", RefusalSurvivesPower = true };
        var error = Assert.Throws<CardException>(new CosmoXCard(reader).Authenticate);
        Assert.Equal(CardErrorKind.CardStateStuck, error.Kind);
        Assert.Equal(1, reader.PowerCycles);
        Assert.Equal(2, reader.Authentications);
        Assert.Equal(0, reader.Exclusive);
    }

    [Fact]
    public void One_recovery_per_reader_in_the_interval()
    {
        var reader = new Reader { Refusal = "6985", RefusalSurvivesPower = true };
        Assert.Throws<CardException>(new CosmoXCard(reader).Authenticate);
        Assert.Throws<CardException>(new CosmoXCard(reader).Authenticate);
        Assert.Equal(1, reader.PowerCycles);
        Assert.Equal(3, reader.Authentications);
        _clock += (long)CardRecovery.Interval.TotalMilliseconds + 1;
        Assert.Throws<CardException>(new CosmoXCard(reader).Authenticate);
        Assert.Equal(2, reader.PowerCycles);
    }

    [Fact]
    public void Without_a_power_switch_the_refusal_is_reported_as_before()
    {
        var reader = new Reader(canPowerCycle: false) { Refusal = "6985" };
        var error = Assert.Throws<CardException>(new CosmoXCard(reader).Authenticate);
        Assert.Equal(CardErrorKind.CardStateStuck, error.Kind);
        Assert.Equal(1, reader.Authentications);
    }

    [Fact]
    public void A_wrong_cryptogram_or_a_missing_card_is_never_repeated()
    {
        var wrong = new Reader { Refusal = "63C2" };
        var error = Assert.Throws<CardException>(new CosmoXCard(wrong).Authenticate);
        Assert.Equal((ushort)0x63C2, error.StatusWord);
        Assert.Equal(0, wrong.PowerCycles);
        Assert.Equal(1, wrong.Authentications);

        var gone = new Reader { Failure = new CardException(CardErrorKind.NoCard, "removed") };
        Assert.Equal(CardErrorKind.NoCard, Assert.Throws<CardException>(new CosmoXCard(gone).Authenticate).Kind);
        Assert.Equal(0, gone.PowerCycles);

        Assert.False(CardRecovery.AppliesTo(CardException.FromStatusWord(0x63C2)));
        Assert.False(CardRecovery.AppliesTo(CardException.FromStatusWord(0x6983)));
        Assert.False(CardRecovery.AppliesTo(new CardException(CardErrorKind.CardNotResponding, "timeout")));
        Assert.True(CardRecovery.AppliesTo(new CardException(CardErrorKind.SmOutOfSync, "mutual authentication MAC mismatch")));
    }
}
