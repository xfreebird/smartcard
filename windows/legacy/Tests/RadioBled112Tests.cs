namespace MoldSign.Core.Tests;

public sealed class RadioBled112Tests
{
    // Independent bytes in BLE order. The fixture has the notify characteristic
    // first, a non-adjacent CCCD, and the write characteristic second.
    private const string Service = "6488BA9B99552FBBFF46A41B63FC9EC1";
    private const string Notify = "087B15695C423F9C3D40A559F3A48C00";
    private const string Write = "2F55C4EE1339E79C964A53522E56D91C";
    private const string Report = "D0 00 010203040506 01 FF 15 020106 1107 " + Service;

    private static byte[] Bytes(string hex) => Convert.FromHexString(hex.Replace(" ", ""));
    private sealed class Serial : IBled112Port
    {
        private readonly Queue<(byte[] Expected, byte[] Reply)> _commands = new();
        private readonly Queue<byte> _input = new();
        private int _read;
        public void Expect(string command, string reply) => _commands.Enqueue((Bytes(command), Bytes(reply)));
        public void Event(string hex) { foreach (var b in Bytes(hex)) _input.Enqueue(b); }
        public int Read(byte[] data, int offset, int length)
        {
            Assert.NotEmpty(_input);
            Assert.InRange(length, 1, 60);
            if (++_read % 5 == 0) return 0; // a serial timeout in the middle of a frame
            data[offset] = _input.Dequeue();
            return 1;
        }
        public void Write(byte[] frame)
        {
            var (expected, reply) = _commands.Dequeue();
            Assert.Equal(expected, frame);
            foreach (var b in reply) _input.Enqueue(b);
        }
        public void Done() { Assert.Empty(_commands); Assert.Empty(_input); }
        public void Dispose() { }
    }

    private static Bled112Protocol Scan(Serial serial, CancellationToken token = default)
    {
        serial.Expect("00000008", "000C0008 0100 0A00 0000 0000 0000 0000");
        serial.Expect("00050607 5000 4000 01", "00020607 0000");
        serial.Expect("00010602 02", "00020602 0000");
        var radio = new Bled112Protocol(serial, token);
        radio.Initialize();
        radio.Scan();
        return radio;
    }

    private static Bled112Protocol.Peer Select(Serial serial, Bled112Protocol radio, bool wrong = false)
    {
        serial.Event("80200600 " + Report);
        serial.Event("80200600 " + Report);
        int calls = 0;
        var peer = radio.Find(_ => ++calls == 2);
        Assert.Equal(2, calls);
        serial.Expect("00000604", "00020604 0000");
        serial.Expect("000F0603 010203040506 01 1800 2800 9001 0000",
            "00030603 0000 02 80100300 02 05 " + (wrong ? "060504030201" : "010203040506") + " 01 1800 9001 0000 FF");
        return peer;
    }

    private static void Discover(Serial serial, string writeFlags = "08", bool noCccd = false, bool rejectSubscription = false)
    {
        serial.Expect("00080401 02 0100 FFFF 02 0028",
            "00030401 020000 80160402 02 2000 4000 10 " + Service + " 80050401 0200004000");
        serial.Expect("00080402 02 2000 4000 02 0328",
            "00030402 020000 80180405 02 2100 03 13 10 2200 " + Notify +
            " 80180405 02 2800 03 13 " + writeFlags + " 2900 " + Write + " 80050401 0200002900");
        if (writeFlags != "08") return;
        serial.Expect("00050403 02 2300 2700", "00030403 020000 80060404 02 2500 02 " +
            (noCccd ? "0129" : "0229") + " 80050401 0200002500");
        if (noCccd) return;
        serial.Expect("00060405 02 2500 02 0100", "00030405 020000 80050401 02 " +
            (rejectSubscription ? "0304" : "0000") + " 2500");
    }

    private static void Disconnect(Serial serial, Bled112Protocol radio)
    {
        serial.Expect("00010300 02", "00030300 020000 80030304 020000");
        radio.Release();
        serial.Done();
    }

    [Fact]
    public void Full_discovery_subscribes_before_writing_and_delivers_notifications_in_order()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        Discover(serial);
        radio.Connect(peer);
        var pieces = new List<byte[]>();
        serial.Expect("00070405 02 2900 03 000102",
            "80080405 02 2200 01 03 AABBCC 00030405 020000 80060405 02 2200 01 01 DD 80050401 0200002900");
        radio.Send([0, 1, 2], pieces.Add);
        Assert.Collection(pieces, part => Assert.Equal(Bytes("AABBCC"), part),
            part => Assert.Equal(Bytes("DD"), part));
        Assert.Throws<Bled112PeerException>(() => radio.Send(new byte[21], pieces.Add));
        Disconnect(serial, radio);
    }

    [Fact]
    public void Adapter_acceptance_is_not_an_ATT_acknowledgement_and_failure_is_never_replayed()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        Discover(serial);
        radio.Connect(peer);
        serial.Expect("00050405 02 2900 01 42", "00030405 020000 80050401 02 0304 2900");
        Assert.Throws<Bled112PeerException>(() => radio.Send([0x42], _ => Assert.Fail("Unexpected notification")));
        Disconnect(serial, radio);
    }

    [Fact]
    public void Connection_status_must_match_the_exact_selected_address()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio, wrong: true);
        Assert.Throws<Bled112PeerException>(() => radio.Connect(peer));
        Disconnect(serial, radio);
    }

    [Fact]
    public void A_descriptor_from_another_characteristic_cannot_enable_notifications()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        Discover(serial, noCccd: true);
        Assert.Throws<Bled112PeerException>(() => radio.Connect(peer));
        Disconnect(serial, radio);
    }

    [Fact]
    public void No_application_write_can_follow_a_rejected_CCCD_subscription()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        Discover(serial, rejectSubscription: true);
        Assert.Throws<Bled112PeerException>(() => radio.Connect(peer));
        Assert.Throws<Bled112PeerException>(() => radio.Send([1], _ => Assert.Fail("Unexpected notification")));
        Disconnect(serial, radio);
    }

    [Fact]
    public void Write_without_response_alone_is_not_accepted()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        Discover(serial, writeFlags: "04");
        Assert.Throws<Bled112PeerException>(() => radio.Connect(peer));
    }

    [Fact]
    public void A_service_change_refreshes_setup_and_ends_a_live_link()
    {
        using var serial = new Serial();
        var radio = Scan(serial);
        var peer = Select(serial, radio);
        const string changed = "80090405 02 0300 02 04 0100FFFF";
        serial.Expect("00080401 02 0100 FFFF 02 0028", "00030401 020000 " + changed + " 80050401 0200004000");
        Discover(serial);
        radio.Connect(peer);
        serial.Event(changed);
        Assert.Throws<Bled112PeerException>(() =>
        {
            for (int i = 0; i < 24; i++) radio.Poll(_ => Assert.Fail("Unexpected notification"));
        });
        Disconnect(serial, radio);
    }

    [Fact]
    public void Cancellation_stops_the_scan_without_connecting()
    {
        using var serial = new Serial();
        using var stop = new CancellationTokenSource();
        var radio = Scan(serial, stop.Token);
        stop.Cancel();
        Assert.Throws<OperationCanceledException>(() => radio.Find(_ => true));
        serial.Expect("00000604", "00020604 0000");
        radio.Release();
        serial.Done();
    }

    [Fact]
    public void Rejects_oversized_frame_before_reading_the_body()
    {
        using var serial = new Serial();
        serial.Expect("00000008", "003D0008");
        var radio = new Bled112Protocol(serial, default);
        Assert.Throws<InvalidOperationException>(radio.Initialize);
        serial.Done();
    }

    [Fact]
    public void Advertisement_requires_the_service_UUID_not_a_local_name_or_unrelated_AD_payload()
    {
        Assert.NotNull(Bled112Protocol.Advertisement(Bytes(Report)));
        Assert.Null(Bled112Protocol.Advertisement(Bytes(Report.Replace("1107", "1109"))));
        Assert.Null(Bled112Protocol.Advertisement(Bytes(Report.Replace("1107", "1106").Replace("6488", "6489"))));
        Assert.Null(Bled112Protocol.Advertisement(Bytes(Report.Replace("1107", "1207"))));
        Assert.Null(Bled112Protocol.Advertisement(Bytes(Report.Replace("D0 00", "D0 02"))));
        Assert.Null(Bled112Protocol.Advertisement(Bytes(Report + " 00")));
    }

    [Fact]
    public void Only_an_explicit_production_USB_serial_port_is_eligible()
    {
        Assert.True(Bled112Radio.IsPort("COM1"));
        Assert.True(Bled112Radio.IsPort("com256"));
        foreach (var port in new[] { "", "COM0", "COM01", "COM257", "COM1:", @"\\.\COM2", "COM3\0", "COM42 " })
            Assert.False(Bled112Radio.IsPort(port));
        Assert.True(Bled112Radio.IsDevice(@"USB\VID_2458&PID_0001\synthetic"));
        Assert.False(Bled112Radio.IsDevice(@"USB\VID_2458&PID_FFFE\synthetic"));
        Assert.False(Bled112Radio.IsDevice(@"USB\VID_2458&PID_00010\synthetic"));
    }
}
