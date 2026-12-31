namespace MoldSign.Core.Tests;

public sealed class EidEntryPointTokenGuardsTests
{
    [Fact]
    public void Direct_eid_authentication_refuses_every_recognized_token_before_transaction_or_APDU()
    {
        foreach (var (_, pattern) in TokenRecognizer.Patterns)
        {
            using var transport = new GuardTransport(pattern.Atr.ToArray());
            var card = new CosmoXCard(transport) { Channel = new SecureChannel(new byte[32], new byte[32], new byte[16]) };

            Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(card.Authenticate).Kind);
            Assert.False(card.HasSecureChannel);
            Assert.Equal(0, transport.Transmissions);
            Assert.Equal(0, transport.Transactions);
            Assert.Equal(0, transport.PowerCycles);
        }
    }

    [Fact]
    public void Direct_travel_document_read_refuses_every_recognized_token_before_any_APDU()
    {
        foreach (var (_, pattern) in TokenRecognizer.Patterns)
        {
            using var transport = new GuardTransport(pattern.Atr.ToArray());

            var error = Assert.Throws<TravelDocumentException>(() =>
                TravelDocumentReader.Read(transport, "L898902C", "690806", "940623"));

            Assert.Equal(TravelDocumentFailure.ApplicationUnavailable, error.Failure);
            Assert.Equal(0, transport.Transmissions);
            Assert.Equal(0, transport.Transactions);
            Assert.Equal(0, transport.PowerCycles);
        }
    }

    [Fact]
    public void Missing_unknown_and_eid_ATRs_keep_the_existing_direct_paths()
    {
        foreach (var atr in new byte[]?[] { null, [], [0x3B, 0], Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78") })
        {
            using var authentication = new GuardTransport(atr);
            Assert.NotEqual(CardErrorKind.UnsupportedToken,
                Assert.Throws<CardException>(new CosmoXCard(authentication).Authenticate).Kind);
            Assert.Equal(1, authentication.Transmissions);
            using var reading = new GuardTransport(atr);
            Assert.Throws<TravelDocumentException>(() =>
                TravelDocumentReader.Read(reading, "L898902C", "690806", "940623"));
            Assert.Equal(1, reading.Transmissions);
        }
    }

    private sealed class GuardTransport(byte[]? atr) : ICardTransport
    {
        public string ReaderName => "Fictional direct-entry guard";
        public byte[]? Atr => atr;
        internal int Transmissions, Transactions, PowerCycles;
        public byte[] Transmit(byte[] command) { Transmissions++; return [0x6A, 0x82]; }
        public void BeginExclusive() => Transactions++;
        public bool PowerCycle() { PowerCycles++; return false; }
        public void Dispose() { }
    }
}
