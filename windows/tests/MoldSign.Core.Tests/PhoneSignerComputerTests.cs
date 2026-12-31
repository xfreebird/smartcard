using System.Collections.Concurrent;
using System.Text;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core.Tests;

/// <summary>
/// The computer's phone controller (pairing dialog states, the paired-phone list, reconnecting and backing off)
/// with a scripted Bluetooth central and a test phone. PS-10.
/// </summary>
public sealed class PhoneSignerComputerTests : IDisposable
{
    /// <summary>Stands in for the UI thread: one thread, work in order.</summary>
    private sealed class UiThread : SynchronizationContext, IDisposable
    {
        private readonly BlockingCollection<(SendOrPostCallback Work, object? State)> _queue = [];

        public UiThread()
        {
            new Thread(() =>
            {
                SetSynchronizationContext(this);
                foreach (var (work, state) in _queue.GetConsumingEnumerable()) work(state);
            }) { IsBackground = true }.Start();
        }

        public override void Post(SendOrPostCallback d, object? state)
        {
            try
            {
                _queue.Add((d, state));
            }
            catch (InvalidOperationException)
            {
                // The test ended; late callbacks have nowhere to go.
            }
        }

        public Task<T> Run<T>(Func<T> work)
        {
            var done = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
            Post(_ =>
            {
                try
                {
                    done.SetResult(work());
                }
                catch (Exception e)
                {
                    done.SetException(e);
                }
            }, null);
            return done.Task;
        }

        public Task Run(Action work) => Run(() => { work(); return true; });

        public void Dispose() => _queue.CompleteAdding();
    }

    private sealed class FakeCentral : IPhoneSignerCentral
    {
        public event Action<PhoneSignerAvailability>? AvailabilityChanged;
        public event Action<IPhoneSignerLink, string>? Connected;
        public int Starts, Stops;
        public bool Running;
        public ConcurrentQueue<(string Phone, TimeSpan Duration)> Ignored { get; } = [];

        public void Start() { Starts++; Running = true; }
        public void Stop() { Stops++; Running = false; }
        public void Ignore(string phone, TimeSpan duration) => Ignored.Enqueue((phone, duration));
        public void ResetBackoff() => Ignored.Clear();
        public bool Advertise(IPhoneSignerLink link, string phone)
        {
            if (!Running || Ignored.Any(entry => entry.Phone == phone)) return false;
            Offer(link, phone);
            return true;
        }
        public void Offer(IPhoneSignerLink link, string phone) => Connected?.Invoke(link, phone);
        public void Report(PhoneSignerAvailability value) => AvailabilityChanged?.Invoke(value);
    }

    private sealed class MemoryStore : IPhoneSignerStore
    {
        private PhoneSignerIdentityKey? _identity;
        public IReadOnlyList<PhoneSignerPeer> Peers { get; set; } = [];
        public bool Broken, RefusesWrites;
        public int Resets;

        public void Save(IReadOnlyList<PhoneSignerPeer> peers)
        {
            if (!RefusesWrites) Peers = [.. peers];
        }

        public PhoneSignerIdentityKey? Identity() => Broken ? null : _identity ??= new PhoneSignerIdentityKey();
        public void Reset() { Resets++; _identity = null; Peers = []; }
    }

    /// <summary>
    /// The connection dialog listens before it asks for a code and closes itself when there is no pairing:
    /// an intermediate "no pairing" notification made the real dialog vanish as it opened.
    /// </summary>
    [Fact]
    public async Task Asking_for_a_code_never_reports_no_pairing_in_between()
    {
        var computer = await CreateAsync();
        var missing = 0;
        await _ui.Run(() =>
        {
            computer.Changed += () => { if (computer.Pairing is null) missing++; };
            computer.BeginPairing();
            var first = computer.Pairing!.Url;
            computer.BeginPairing();   // "New code"
            Assert.NotEqual(first, computer.Pairing!.Url);
        });
        Assert.Equal(0, missing);
        await _ui.Run(computer.EndPairing);
        Assert.Equal(1, missing);
    }

    [Fact]
    public void The_status_light_describes_the_phone_while_it_is_the_source()
    {
        static PhoneStatusLight Light(PhonePanelKind kind, PhoneSignerStage? stage = null) =>
            PhoneStatusLight.From(new PhonePanelState(kind, "Telefonul Anei"), stage);

        Assert.Equal(new PhoneStatusLight(StatusLight.Ready, "phone_status_connected", "Telefonul Anei"), Light(PhonePanelKind.Connected));
        Assert.Equal(new PhoneStatusLight(StatusLight.Reader, "phone_status_searching", "Telefonul Anei"), Light(PhonePanelKind.Searching));
        Assert.Equal(new PhoneStatusLight(StatusLight.Reader, "phone_status_no_card"), Light(PhonePanelKind.ChooseCard));
        Assert.Equal(new PhoneStatusLight(StatusLight.Idle, "phone_settings_none"), Light(PhonePanelKind.Intro));
        foreach (var kind in new[] { PhonePanelKind.BluetoothOff, PhonePanelKind.BluetoothDenied, PhonePanelKind.NoBluetooth })
            Assert.Equal(StatusLight.Error, Light(kind).Light);
        // While the phone is asked, the light says what the owner does there, whatever the panel shows.
        Assert.Equal(new PhoneStatusLight(StatusLight.Busy, "phone_stage_card"), Light(PhonePanelKind.Connected, PhoneSignerStage.WaitingForCard));
    }

    /// <summary>PS-13: the tray names the phone while it is the source, and is green only when its card can sign.</summary>
    [Fact]
    public void The_tray_names_the_phone_and_is_green_only_with_its_card()
    {
        static PhoneStatusLight Light(PhonePanelKind kind, PhoneSignerStage? stage = null) =>
            PhoneStatusLight.From(new PhonePanelState(kind, "Telefonul Anei"), stage);

        Assert.True(Light(PhonePanelKind.Connected).TrayConnected);
        Assert.True(Light(PhonePanelKind.Connected, PhoneSignerStage.WaitingForApproval).TrayConnected);
        foreach (var kind in new[] { PhonePanelKind.Intro, PhonePanelKind.Searching, PhonePanelKind.ChooseCard,
                                     PhonePanelKind.BluetoothOff, PhonePanelKind.BluetoothDenied, PhonePanelKind.NoBluetooth })
            Assert.False(Light(kind).TrayConnected);

        Assert.Equal("Telefon · Telefonul Anei este conectat",
            Light(PhonePanelKind.Connected).TrayText("Telefon", "Telefonul Anei este conectat", looking: true));
        Assert.Equal("Telefon · Deschide eSemnBun pe Telefonul Anei",
            Light(PhonePanelKind.Searching).TrayText("Telefon", "Deschide eSemnBun pe Telefonul Anei", looking: true));
        // The window is closed, so nothing looks for the phone: opening the app there would connect nothing.
        Assert.Equal("Telefon",
            Light(PhonePanelKind.Searching).TrayText("Telefon", "Deschide eSemnBun pe Telefonul Anei", looking: false));
        // What does not depend on the window is still said.
        Assert.Equal("Telefon · Pornește Bluetooth",
            Light(PhonePanelKind.BluetoothOff).TrayText("Telefon", "Pornește Bluetooth", looking: false));
    }

    private readonly UiThread _ui = new();
    /// <summary>The central of the controller created last: each controller owns its own.</summary>
    private FakeCentral _central = new();
    private readonly MemoryStore _store = new();
    private readonly TestCard _card = new();
    private readonly TestPhone _phone = new() { Name = "Telefonul Anei" };

    public void Dispose()
    {
        _ui.Dispose();
        _card.Dispose();
    }

    private Task<PhoneSignerComputer> CreateAsync(TimeSpan? pairingLifetime = null, PhoneSignerTimeouts? timeouts = null)
    {
        var central = _central = new FakeCentral();
        return _ui.Run(() => new PhoneSignerComputer(_store, () => central, "Test PC", _ui, timeouts ?? TestTimeouts.Patient, pairingLifetime));
    }

    /// <summary>A phone paired in an earlier run of the app.</summary>
    private async Task PairedEarlierAsync()
    {
        var earlier = await PairedAsync();
        await _ui.Run(earlier.EndPairing);
    }

    private async Task Eventually(Func<bool> reached, string what)
    {
        for (var tries = 0; tries < 250; tries++)
        {
            if (await _ui.Run(reached)) return;
            await Task.Delay(20);
        }
        Assert.Fail($"Never happened: {what}");
    }

    private static PhoneSignerPairingOffer Scan(string url)
    {
        var query = new Uri(url).Query.TrimStart('?').Split('&').Select(part => part.Split('=', 2)).ToDictionary(pair => pair[0], pair => pair[1]);
        Assert.StartsWith("esemnbun://pair?v=1&", url);
        static byte[] Bytes(string text) =>
            Convert.FromBase64String(text.Replace('-', '+').Replace('_', '/').PadRight((text.Length + 3) / 4 * 4, '='));
        return new PhoneSignerPairingOffer(Bytes(query["k"]), Bytes(query["s"]), Uri.UnescapeDataString(query["n"]));
    }

    /// <summary>The phone's side of a pairing; <paramref name="code"/> is asked for each try.</summary>
    private async Task<bool> PhonePairsAsync(MemoryLink link, PhoneSignerPairingOffer scanned, Func<Task<string>> code, byte[]? certificate)
    {
        var (answer, channel, accepts) = _phone.AnswerPairing(await link.ReceiveAsync(), scanned.ComputerKey, scanned.Secret);
        await link.SendAsync(answer);
        Assert.IsType<PhoneSignerMessage.Pair>(channel.Open(await link.ReceiveAsync()));
        while (true)
        {
            var typed = await code();
            await link.SendAsync(channel.Seal(new PhoneSignerMessage.PairingCode(typed)));
            switch (channel.Open(await link.ReceiveAsync()))
            {
                case PhoneSignerMessage.Paired { Nonce: { } nonce } when accepts(typed, nonce):
                    await link.SendAsync(channel.Seal(new PhoneSignerMessage.Paired(null)));
                    Assert.IsType<PhoneSignerMessage.Hello>(channel.Open(await link.ReceiveAsync()));
                    await link.SendAsync(channel.Seal(new PhoneSignerMessage.Identity(certificate, _phone.Name)));
                    return true;
                case PhoneSignerMessage.Failure { AttemptsLeft: > 0 }:
                    continue;
                default:
                    return false;
            }
        }
    }

    private async Task<PhoneSignerComputer> PairedAsync()
    {
        var computer = await CreateAsync();
        await _ui.Run(computer.BeginPairing);
        var scanned = Scan((await _ui.Run(() => computer.Pairing))!.Url!);
        var (link, phoneLink) = MemoryLink.Pair();
        var phone = PhonePairsAsync(phoneLink, scanned, async () =>
        {
            await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Code, "the code on screen");
            return (await _ui.Run(() => computer.Pairing))!.Code;
        }, _card.Certificate);
        _central.Offer(link, "phone-1");
        Assert.True(await phone);
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Connected, "pairing finished");
        return computer;
    }

    [Fact]
    public async Task Nothing_uses_bluetooth_until_the_owner_asks()
    {
        var computer = await CreateAsync();
        Assert.Equal(PhoneConnection.Off, await _ui.Run(() => computer.Connection));
        await _ui.Run(() => computer.SetWanted(true));   // "Phone" chosen, but no phone is paired
        Assert.Equal(0, _central.Starts);
        Assert.Equal(PhoneConnection.Off, await _ui.Run(() => computer.Connection));
        Assert.False(await _ui.Run(() => computer.CanSign));
    }

    [Fact]
    public async Task Pairing_shows_the_code_after_a_scan_and_remembers_the_phone()
    {
        var changes = 0;
        var computer = await CreateAsync();
        await _ui.Run(() => computer.Changed += () => changes++);
        await _ui.Run(computer.BeginPairing);
        var pairing = (await _ui.Run(() => computer.Pairing))!;
        Assert.Equal(PhonePairingStage.Waiting, pairing.Stage);
        Assert.True(_central.Running);
        var scanned = Scan(pairing.Url!);
        Assert.Equal("Test PC", scanned.ComputerName);
        Assert.NotNull(QrCode.Create(pairing.Url!));
        Assert.Equal(new PhonePairingView(PhonePairingKind.Scan, pairing.Url), await _ui.Run(() => PhonePairingView.From(computer)));
        Assert.Equal(new PhonePanelState(PhonePanelKind.Intro), await _ui.Run(() => PhonePanelState.From(computer)));

        var (link, phoneLink) = MemoryLink.Pair();
        var tries = 0;
        var phone = PhonePairsAsync(phoneLink, scanned, async () =>
        {
            var attempt = tries++;
            await Eventually(() => computer.Pairing is { Stage: PhonePairingStage.Code } shown
                                   && shown.AttemptsLeft == (attempt == 0 ? null : 2), "the code on screen");
            var shown = (await _ui.Run(() => computer.Pairing))!;
            Assert.Equal("Telefonul Anei", shown.Phone);
            Assert.Matches("^[0-9]{6}$", shown.Code);
            var view = (await _ui.Run(() => PhonePairingView.From(computer)))!;
            Assert.Equal((PhonePairingKind.Code, "Telefonul Anei", attempt == 0 ? null : (int?)2), (view.Kind, view.Phone, view.AttemptsLeft));
            Assert.Equal($"{shown.Code[..3]} {shown.Code[3..]}", view.SpacedCode);
            return attempt == 0 ? (shown.Code == "111111" ? "222222" : "111111") : shown.Code;
        }, _card.Certificate);
        _central.Offer(link, "phone-1");
        Assert.True(await phone);

        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Connected, "pairing finished");
        Assert.Equal(2, tries);
        Assert.Equal(PhoneConnection.Connected, await _ui.Run(() => computer.Connection));
        Assert.True(await _ui.Run(() => computer.CanSign));
        Assert.Equal("POPESCU ION", (await _ui.Run(() => computer.Certificate))!.CommonName);
        var stored = Assert.Single(_store.Peers);
        Assert.Equal(_phone.Identity.PublicPoint, stored.Key);
        Assert.Equal("Telefonul Anei", stored.Name);
        Assert.Equal(_card.Certificate, stored.Certificate);
        Assert.True(changes > 3);
        Assert.Equal(PhonePairingKind.Done, (await _ui.Run(() => PhonePairingView.From(computer)))!.Kind);
        var panel = await _ui.Run(() => PhonePanelState.From(computer));
        Assert.Equal((PhonePanelKind.Connected, "Telefonul Anei", true), (panel.Kind, panel.Phone, panel.CanSign));
        Assert.Equal("POPESCU ION", panel.Certificate!.CommonName);

        // Closing the dialog keeps the link; leaving "Phone" ends it and stops Bluetooth.
        await _ui.Run(computer.EndPairing);
        Assert.Equal(PhoneConnection.Off, await _ui.Run(() => computer.Connection));
        Assert.False(_central.Running);
        Assert.False(link.IsOpen);
        Assert.Null(await _ui.Run(() => PhonePairingView.From(computer)));
    }

    [Fact]
    public async Task A_paired_phone_reconnects_and_its_card_is_shown_while_away()
    {
        await PairedEarlierAsync();
        var identity = _store.Identity()!.PublicKey;

        // The app starts again: the card announced last time is known before any Bluetooth.
        var computer = await CreateAsync();
        Assert.Equal("POPESCU ION", (await _ui.Run(() => computer.Certificate))!.CommonName);
        Assert.Equal(PhoneConnection.Off, await _ui.Run(() => computer.Connection));
        await _ui.Run(() => computer.SetWanted(true));
        Assert.Equal(PhoneConnection.Searching, await _ui.Run(() => computer.Connection));
        Assert.False(await _ui.Run(() => computer.CanSign));
        var away = await _ui.Run(() => PhonePanelState.From(computer));
        Assert.Equal((PhonePanelKind.Searching, "Telefonul Anei", false), (away.Kind, away.Phone, away.CanSign));
        Assert.Equal("POPESCU ION", away.Certificate!.CommonName);

        var (link, phoneLink) = MemoryLink.Pair();
        var served = new TestPhoneSession(phoneLink, _phone, [identity], _card.Certificate);
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.CanSign, "connected");
        Assert.NotNull(await _ui.Run(() => computer.LiveSession));

        // A second phone that turns up while one is connected is not talked to.
        var (extra, _) = MemoryLink.Pair();
        _central.Offer(extra, "phone-2");
        await Eventually(() => !extra.IsOpen, "second link closed");

        // The phone switches to no card, then goes away.
        await served.SendAsync(new PhoneSignerMessage.Identity(null, "Telefonul Anei"));
        await Eventually(() => computer.Connection == PhoneConnection.Connected && computer.Certificate is null, "no card");
        Assert.False(await _ui.Run(() => computer.CanSign));
        Assert.Equal(new PhonePanelState(PhonePanelKind.ChooseCard, "Telefonul Anei"), await _ui.Run(() => PhonePanelState.From(computer)));
        served.Drop();
        await Eventually(() => computer.Connection == PhoneConnection.Searching, "searching again");
        Assert.Null(await _ui.Run(() => computer.LiveSession));
        Assert.Empty(_central.Ignored);
    }

    private const string Holder = "0000000000001";

    /// <summary>A certificate naming a fictional holder, and the preview the phone saved for it.</summary>
    private static (TestCard Card, byte[] Preview) PreviewCard()
    {
        var card = new TestCard($"CN=EXEMPLU ANA, OID.2.5.4.5={Holder}");
        var document = IdentityFixtures.Parse(IdentityFixtures.Dg1(IdentityFixtures.Zone.Replace("UTO", "MDA")),
            details: IdentityFixtures.Tlv(0x6B, IdentityFixtures.Tlv(0x5F10, IdentityFixtures.Utf8(Holder))));
        return (card, document.SavedPreview(card.Certificate));
    }

    [Fact]
    public async Task A_preview_is_asked_for_only_on_request_and_ends_with_the_connection()
    {
        await PairedEarlierAsync();
        var identity = _store.Identity()!.PublicKey;
        var (card, preview) = PreviewCard();
        using var _ = card;
        var computer = await CreateAsync();
        await _ui.Run(() => computer.SetWanted(true));
        Assert.Null(await _ui.Run(() => computer.Preview.Selected));   // a remembered card is not a live one

        var (link, phoneLink) = MemoryLink.Pair();
        var served = new TestPhoneSession(phoneLink, _phone, [identity], card.Certificate, supportsPreview: true);
        var asked = 0;
        served.OnMessage = async (message, phone) =>
        {
            var request = Assert.IsType<PhoneSignerMessage.PreviewRequest>(message);
            asked++;
            await phone.SendAsync(new PhoneSignerMessage.PreviewChunk(request.Id, request.CertificateSha256, 0, preview.Length, preview));
        };
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.Preview.Selected is not null, "a live card");
        var selected = (await _ui.Run(() => computer.Preview.Selected))!;
        Assert.True(selected.SupportsImport);
        var session = await _ui.Run(() => computer.SessionFor(selected));
        Assert.NotNull(session);
        Assert.Equal(0, asked);
        await await _ui.Run(() => computer.ImportPreviewAsync(selected));
        Assert.Equal(1, asked);
        Assert.Equal(Holder, await _ui.Run(() => computer.Preview.Document!.PersonalNumber));
        Assert.Equal(MoldSign.Desktop.Identity.PhoneIdentityPreview.Origin.Phone, await _ui.Run(() => computer.Preview.Source));

        // The same card announced again keeps it; another card ends it.
        await served.SendAsync(new PhoneSignerMessage.Identity(card.Certificate, "Telefonul Anei", true));
        await served.SendAsync(new PhoneSignerMessage.Identity(card.Certificate, "Renamed", true));
        await Eventually(() => computer.Phone!.Name == "Renamed", "renamed");
        Assert.NotNull(await _ui.Run(() => computer.Preview.Document));
        Assert.Same(session, await _ui.Run(() => computer.SessionFor(selected)));
        await served.SendAsync(new PhoneSignerMessage.Identity(_card.Certificate, "Renamed", true));
        await Eventually(() => computer.Certificate?.CommonName == "POPESCU ION", "another card");
        Assert.Null(await _ui.Run(() => computer.Preview.Document));
        Assert.Null(await _ui.Run(() => computer.SessionFor(selected)));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(async () => await await _ui.Run(() => computer.ImportPreviewAsync(selected)));
        Assert.Equal(1, asked);

        served.Drop();
        await Eventually(() => computer.Connection == PhoneConnection.Searching, "disconnected");
        Assert.Null(await _ui.Run(() => computer.Preview.Selected));
        Assert.Null(await _ui.Run(() => computer.SessionFor(selected)));
    }

    [Fact]
    public async Task Forgetting_a_card_does_not_match_a_damaged_peer_by_a_certificate_prefix()
    {
        await PairedEarlierAsync();
        byte[] damaged = [.. _card.Certificate, 0];
        _store.Peers = [.. _store.Peers, new PhoneSignerPeer(new PhoneSignerIdentityKey().PublicKey,
            "B", DateTimeOffset.UnixEpoch, damaged)];
        var computer = await CreateAsync();
        var id = CertificateSummary.FromDer(_card.Certificate).Sha1;
        Assert.True(await _ui.Run(() => computer.ForgetCard(id)));
        Assert.Null(_store.Peers[0].Certificate);
        Assert.Equal(damaged, _store.Peers[1].Certificate);
    }

    [Fact]
    public async Task Forgetting_a_card_clears_every_cache_and_keeps_the_pairings()
    {
        await PairedEarlierAsync();
        using var other = new TestCard("CN=ALTUL");
        PhoneSignerPeer Peer(string name, byte[] certificate) =>
            new(new PhoneSignerIdentityKey().PublicKey, name, DateTimeOffset.UnixEpoch, certificate);
        _store.Peers = [.. _store.Peers, Peer("B", other.Certificate), Peer("C", _card.Certificate)];
        var computer = await CreateAsync();
        var id = (await _ui.Run(() => computer.Certificate))!.Sha1;
        // A refused write is reported, and a retry still finds the stored copy.
        _store.RefusesWrites = true;
        Assert.False(await _ui.Run(() => computer.ForgetCard(id)));
        Assert.Null(await _ui.Run(() => computer.Certificate));
        Assert.Equal(_card.Certificate, _store.Peers[0].Certificate);
        _store.RefusesWrites = false;
        Assert.True(await _ui.Run(() => computer.ForgetCard(id.ToLowerInvariant())));
        Assert.Equal([null, other.Certificate, null], _store.Peers.Select(peer => peer.Certificate));
        Assert.Equal([null, other.Certificate, null], (await _ui.Run(() => computer.Phones)).Select(peer => peer.Certificate));
        Assert.Equal(0, _store.Resets);
        var restarted = await CreateAsync();
        Assert.Null(await _ui.Run(() => restarted.Certificate));
        Assert.True(await _ui.Run(() => restarted.ForgetCard(id)));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_forgotten_live_card_signs_only_until_the_phone_leaves(bool leavePhone)
    {
        await PairedEarlierAsync();
        var computer = await CreateAsync();
        await _ui.Run(() => computer.SetWanted(true));
        var (link, phoneLink) = MemoryLink.Pair();
        var served = new TestPhoneSession(phoneLink, _phone, [_store.Identity()!.PublicKey], _card.Certificate);
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.CanSign, "connected");
        var id = (await _ui.Run(() => computer.Certificate))!.Sha1;
        Assert.True(await _ui.Run(() => computer.ForgetCard(id)));
        Assert.Null(_store.Peers[0].Certificate);
        Assert.True(await _ui.Run(() => computer.CanSign));

        // A repeated announcement on this link must not cache it again.
        await served.SendAsync(new PhoneSignerMessage.Identity(_card.Certificate, "Renamed"));
        await Eventually(() => computer.Phone!.Name == "Renamed", "announced again");
        Assert.Null(_store.Peers[0].Certificate);
        if (leavePhone) await _ui.Run(() => computer.SetWanted(false));
        else served.Drop();
        await Eventually(() => computer.Connection == (leavePhone ? PhoneConnection.Off : PhoneConnection.Searching), "disconnected");
        Assert.Null(await _ui.Run(() => PhonePanelState.From(computer).Certificate));
        Assert.False(await _ui.Run(() => computer.CanSign));
        Assert.Single(_store.Peers);
    }

    [Fact]
    public async Task A_token_in_the_phone_is_shown_as_a_token_also_while_away()
    {
        await PairedEarlierAsync();   // by a version that did not name the device
        var computer = await CreateAsync();
        Assert.Null(await _ui.Run(() => PhonePanelState.From(computer).Token));
        await _ui.Run(() => computer.SetWanted(true));
        var (link, phoneLink) = MemoryLink.Pair();
        var served = new TestPhoneSession(phoneLink, _phone, [_store.Identity()!.PublicKey], _card.Certificate);
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.CanSign, "connected");
        Assert.Null(await _ui.Run(() => computer.Token));

        // The same certificate, now with the device it is on.
        await served.SendAsync(new PhoneSignerMessage.Identity(_card.Certificate, "Telefonul Anei", true, TokenFamily.EPass2003));
        await Eventually(() => computer.Token == TokenFamily.EPass2003, "token announced");
        var panel = await _ui.Run(() => PhonePanelState.From(computer));
        Assert.Equal((PhonePanelKind.Connected, (TokenFamily?)TokenFamily.EPass2003), (panel.Kind, panel.Token));
        Assert.Equal("phone_stage_token", PhoneStatusLight.From(panel, PhoneSignerStage.WaitingForCard).TextKey);
        Assert.Equal("phone_stage_token", PhoneStatusLight.From(panel, PhoneSignerStage.Signing).TextKey);
        Assert.Equal("phone_stage_approval", PhoneStatusLight.From(panel, PhoneSignerStage.WaitingForApproval).TextKey);
        // No identity document to preview, and none of the flags of a token in a reader of this computer.
        Assert.Null(await _ui.Run(() => computer.Preview.Selected));
        Assert.False(await _ui.Run(() => computer.LiveSession!.SupportsPreview));
        Assert.False((await _ui.Run(() => computer.Certificate))!.IsUsbToken);
        Assert.Equal(TokenFamily.EPass2003, _store.Peers[0].Token);

        served.Drop();
        await Eventually(() => computer.Connection == PhoneConnection.Searching, "disconnected");
        Assert.Equal(TokenFamily.EPass2003, await _ui.Run(() => PhonePanelState.From(computer).Token));
        var restarted = await CreateAsync();
        Assert.Equal(TokenFamily.EPass2003, await _ui.Run(() => PhonePanelState.From(restarted).Token));
        var id = (await _ui.Run(() => restarted.Certificate))!.Sha1;
        Assert.True(await _ui.Run(() => restarted.ForgetCard(id)));
        Assert.Null(await _ui.Run(() => restarted.Token));
    }

    [Fact]
    public async Task Strangers_are_left_alone_and_broken_links_are_retried_more_slowly()
    {
        await PairedEarlierAsync();
        var computer = await CreateAsync(timeouts: TestTimeouts.Patient);
        await _ui.Run(() => computer.SetWanted(true));

        // Someone else's phone running the app: it answers 0F for the only phone this computer knows.
        var (link, phoneLink) = MemoryLink.Pair();
        _ = new TestPhoneSession(phoneLink, new TestPhone(), [], null);
        _central.Offer(link, "stranger");
        await Eventually(() => _central.Ignored.Count == 1, "stranger ignored");
        Assert.Equal(("stranger", TimeSpan.FromSeconds(300)), _central.Ignored.Last());
        Assert.False(link.IsOpen);

        // A link that breaks before the phone answered: try again soon, then less often.
        foreach (var expected in (double[])[1.5, 3, 6])
        {
            var before = _central.Ignored.Count;
            var (broken, other) = MemoryLink.Pair();
            other.Close();
            _central.Offer(broken, "flaky");
            await Eventually(() => _central.Ignored.Count == before + 1, "flaky ignored");
            Assert.Equal(("flaky", TimeSpan.FromSeconds(expected)), _central.Ignored.Last());
        }
        Assert.Equal(PhoneConnection.Searching, await _ui.Run(() => computer.Connection));
    }

    private async Task CompleteFreshPairing(PhoneSignerComputer computer, string address)
    {
        var scanned = Scan((await _ui.Run(() => computer.Pairing))!.Url!);
        var (link, phoneLink) = MemoryLink.Pair();
        Assert.True(_central.Advertise(link, address));
        var paired = await PhonePairsAsync(phoneLink, scanned, async () =>
        {
            await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Code, "the new pairing code");
            return (await _ui.Run(() => computer.Pairing))!.Code;
        }, null);
        Assert.True(paired);
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Connected, "the new pairing");
        Assert.Empty(_central.Ignored);
        await _ui.Run(computer.EndPairing);
    }

    [Fact]
    public async Task Only_a_new_QR_offer_clears_the_reconnect_backoff()
    {
        await PairedEarlierAsync();
        var computer = await CreateAsync();
        await _ui.Run(() => computer.SetWanted(true));
        var (link, phoneLink) = MemoryLink.Pair();
        _ = new TestPhoneSession(phoneLink, new TestPhone(), [], null);
        Assert.True(_central.Advertise(link, "reset-phone"));
        await Eventually(() => !_central.Ignored.IsEmpty, "ordinary reconnect backoff");
        Assert.Equal(("reset-phone", TimeSpan.FromMinutes(5)), Assert.Single(_central.Ignored));
        await _ui.Run(() => { computer.SetWanted(false); computer.SetWanted(true); });
        Assert.False(_central.Advertise(link, "reset-phone"));

        await _ui.Run(computer.BeginPairing);
        await CompleteFreshPairing(computer, "reset-phone");
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_retired_handshake_cannot_suppress_the_new_QR_offer(bool oldOffer)
    {
        await PairedEarlierAsync();
        var computer = await CreateAsync();
        await _ui.Run(() =>
        {
            computer.SetWanted(true);
            if (oldOffer) computer.BeginPairing();
        });
        var (link, phoneLink) = MemoryLink.Pair();
        Assert.True(_central.Advertise(link, "busy"));
        await phoneLink.ReceiveAsync().WaitAsync(TimeSpan.FromSeconds(5));
        await _ui.Run(computer.BeginPairing);
        Assert.False(link.IsOpen);
        await CompleteFreshPairing(computer, "busy");
    }

    [Fact]
    public async Task A_queued_offer_from_the_old_scan_cannot_consume_the_new_QR()
    {
        var computer = await CreateAsync();
        var (stale, _) = MemoryLink.Pair();
        await _ui.Run(() =>
        {
            computer.BeginPairing();
            _central.Offer(stale, "queued");
            computer.BeginPairing();
        });
        await Eventually(() => !stale.IsOpen, "stale offer discarded");
        await CompleteFreshPairing(computer, "queued");
    }

    [Fact]
    public async Task A_phone_that_did_not_scan_the_code_does_not_spend_it()
    {
        var computer = await CreateAsync(timeouts: TestTimeouts.Patient);
        await _ui.Run(computer.BeginPairing);
        var scanned = Scan((await _ui.Run(() => computer.Pairing))!.Url!);

        // A paired phone of someone nearby answers the pairing offer with "not for me".
        var (link, phoneLink) = MemoryLink.Pair();
        _ = Task.Run(async () =>
        {
            await phoneLink.ReceiveAsync();
            await phoneLink.SendAsync([0x0F]);
        });
        _central.Offer(link, "bystander");
        await Eventually(() => _central.Ignored.Count == 1, "bystander ignored");
        Assert.Equal(("bystander", TimeSpan.FromSeconds(3)), _central.Ignored.Last());
        Assert.Equal(PhonePairingStage.Waiting, (await _ui.Run(() => computer.Pairing))!.Stage);

        // The owner's phone then scans and types the code: the same code still works.
        var (second, secondPhone) = MemoryLink.Pair();
        var phone = PhonePairsAsync(secondPhone, scanned, async () =>
        {
            await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Code, "the code on screen");
            return (await _ui.Run(() => computer.Pairing))!.Code;
        }, null);
        _central.Offer(second, "phone-1");
        Assert.True(await phone);
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Connected, "pairing finished");
        // Connected, but the phone has no card chosen yet.
        Assert.Equal(PhoneConnection.Connected, await _ui.Run(() => computer.Connection));
        Assert.False(await _ui.Run(() => computer.CanSign));
    }

    [Fact]
    public async Task A_code_that_was_seen_and_not_finished_is_spent()
    {
        var computer = await CreateAsync(timeouts: TestTimeouts.Patient);
        await _ui.Run(computer.BeginPairing);
        var scanned = Scan((await _ui.Run(() => computer.Pairing))!.Url!);
        var (link, phoneLink) = MemoryLink.Pair();
        _ = Task.Run(async () =>
        {
            var reply = _phone.AnswerPairing(await phoneLink.ReceiveAsync(), scanned.ComputerKey, scanned.Secret);
            await phoneLink.SendAsync(reply.Answer);
        });
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Code, "the code on screen");
        phoneLink.Close();   // the phone walks away with the digits on the computer's screen
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Failed, "pairing failed");
        Assert.Empty(_store.Peers);

        // A new code starts over.
        await _ui.Run(computer.BeginPairing);
        var fresh = (await _ui.Run(() => computer.Pairing))!;
        Assert.Equal(PhonePairingStage.Waiting, fresh.Stage);
        Assert.NotEqual(Scan(fresh.Url!).Secret, scanned.Secret);
    }

    [Fact]
    public async Task A_code_nobody_scans_expires_and_a_missing_key_store_is_reported()
    {
        var computer = await CreateAsync(pairingLifetime: TimeSpan.FromMilliseconds(120));
        await _ui.Run(computer.BeginPairing);
        await Eventually(() => computer.Pairing?.Stage == PhonePairingStage.Expired, "expired");
        Assert.Equal(new PhonePairingView(PhonePairingKind.Expired), await _ui.Run(() => PhonePairingView.From(computer)));
        Assert.False(_central.Running);
        // A phone that turns up now is not paired with the old code.
        var (link, _) = MemoryLink.Pair();
        _central.Offer(link, "late");
        await Eventually(() => !link.IsOpen, "late link closed");

        _store.Broken = true;
        await _ui.Run(computer.BeginPairing);
        var failed = (await _ui.Run(() => computer.Pairing))!;
        Assert.Equal((null, PhonePairingStage.Failed), (failed.Url, failed.Stage));
        Assert.Equal(new PhonePairingView(PhonePairingKind.Unavailable), await _ui.Run(() => PhonePairingView.From(computer)));
    }

    [Fact]
    public async Task Bluetooth_state_is_one_status_and_forgetting_the_last_phone_discards_the_key()
    {
        var computer = await PairedAsync();
        await _ui.Run(computer.EndPairing);
        await _ui.Run(() => computer.SetWanted(true));
        foreach (var (reported, expected, shown, asked) in ((PhoneSignerAvailability, PhoneConnection, PhonePanelKind, PhonePairingKind)[])[
                     (PhoneSignerAvailability.PoweredOff, PhoneConnection.BluetoothOff, PhonePanelKind.BluetoothOff, PhonePairingKind.BluetoothOff),
                     (PhoneSignerAvailability.Unauthorized, PhoneConnection.BluetoothDenied, PhonePanelKind.BluetoothDenied, PhonePairingKind.BluetoothDenied),
                     (PhoneSignerAvailability.Unsupported, PhoneConnection.Unsupported, PhonePanelKind.NoBluetooth, PhonePairingKind.NoBluetooth),
                     (PhoneSignerAvailability.Ready, PhoneConnection.Searching, PhonePanelKind.Searching, PhonePairingKind.Scan)])
        {
            _central.Report(reported);
            await Eventually(() => computer.Connection == expected, expected.ToString());
            Assert.Equal(shown, (await _ui.Run(() => PhonePanelState.From(computer))).Kind);
            // Asking for a code now says what is wrong with Bluetooth before showing a code nobody can answer.
            await _ui.Run(computer.BeginPairing);
            Assert.Equal(asked, (await _ui.Run(() => PhonePairingView.From(computer)))!.Kind);
            await _ui.Run(computer.EndPairing);
        }

        var key = _store.Identity()!.PublicKey;
        await _ui.Run(() => computer.Forget(computer.Phone!));
        Assert.Empty(await _ui.Run(() => computer.Phones));
        Assert.Equal(1, _store.Resets);
        Assert.Null(await _ui.Run(() => computer.Certificate));
        Assert.Equal(PhoneConnection.Off, await _ui.Run(() => computer.Connection));
        Assert.False(_central.Running);
        Assert.NotEqual(key, _store.Identity()!.PublicKey);
        Assert.Equal(new PhonePanelState(PhonePanelKind.Intro), await _ui.Run(() => PhonePanelState.From(computer)));
    }

    [Fact]
    public async Task Documents_are_built_here_and_signed_by_the_phone_without_any_pin_on_the_computer()
    {
        await PairedEarlierAsync();
        var computer = await CreateAsync();
        await _ui.Run(() => computer.SetWanted(true));
        var (link, phoneLink) = MemoryLink.Pair();
        var served = new TestPhoneSession(phoneLink, _phone, [_store.Identity()!.PublicKey], _card.Certificate);
        var requests = new ConcurrentQueue<PhoneSignerSignRequest>();
        served.OnMessage = async (message, phone) =>
        {
            if (message is not PhoneSignerMessage.Sign { Request: var request }) return;
            requests.Enqueue(request);
            await phone.SendAsync(new PhoneSignerMessage.Progress(request.Id, PhoneSignerStage.WaitingForCard));
            await phone.SendAsync(new PhoneSignerMessage.Signature(request.Id, _card.Sign(request.DigestInfo), _card.Certificate));
        };
        _central.Offer(link, "phone-1");
        await Eventually(() => computer.CanSign, "connected");

        var folder = Directory.CreateTempSubdirectory("esemnbun-phone-").FullName;
        try
        {
            var inputs = new[] { Path.Combine(folder, "nota.txt"), Path.Combine(folder, "anexă.txt") };
            foreach (var input in inputs) File.WriteAllText(input, $"conținut {Path.GetFileName(input)}", Encoding.UTF8);
            var session = (await _ui.Run(() => computer.LiveSession))!;
            var certificate = (await _ui.Run(() => computer.Certificate))!;
            var stages = new ConcurrentQueue<PhoneSignerStage?>();
            var service = new SigningService(() => throw new InvalidOperationException("no local card is opened"));
            var signer = new PhoneDocumentSigner(service, session, certificate.Der,
                                                 new PhoneSignerBatch([.. inputs.Select(Path.GetFileName)!]), stages.Enqueue);
            var asked = 0;
            var result = new DocumentBatchSigner(signer).Sign(
                [.. inputs.Select(input => new SigningDocumentJob(input, SignatureFormat.XadesBes))], "", certificate.Sha1,
                XadesPackaging.Detached, _ => { asked++; return ConsentResult.Cancelled; });
            Assert.Null(result.Error);
            Assert.Equal(0, asked);
            Assert.Equal(2, result.Completed.Count);
            foreach (var signed in result.Completed)
            {
                var output = Assert.Single(signed.OutputFiles);
                Assert.EndsWith("-semnat.xml", output);
                Assert.All(service.Verify(output, inputs), report => Assert.True(report.SignatureValid));
            }
            // One approval on the phone covers both: same batch, same list, positions 0 and 1.
            Assert.Equal(2, requests.Count);
            Assert.Single(requests.Select(request => request.Batch).Distinct());
            Assert.Equal([0, 1], requests.Select(request => request.Index));
            Assert.All(requests, request => Assert.Equal(["nota.txt", "anexă.txt"], request.Documents));
            Assert.Contains(PhoneSignerStage.WaitingForCard, stages);
            Assert.Null(stages.Last());
        }
        finally
        {
            Directory.Delete(folder, recursive: true);
        }
    }

    [Fact]
    public async Task The_stage_is_mirrored_once_and_forgetting_one_phone_keeps_the_others()
    {
        var computer = await PairedAsync();
        await _ui.Run(computer.EndPairing);
        var other = new PhoneSignerPeer(PhoneSignerEcKey.Create().PublicPoint, "Tableta", DateTimeOffset.UtcNow, [1, 2, 3]);
        _store.Save([.. _store.Peers, other]);
        var reopened = await CreateAsync();
        var changes = 0;
        await _ui.Run(() =>
        {
            reopened.Changed += () => changes++;
            reopened.Report(PhoneSignerStage.Signing);
            reopened.Report(PhoneSignerStage.Signing);
        });
        Assert.Equal(PhoneSignerStage.Signing, await _ui.Run(() => reopened.Stage));
        Assert.Equal(1, changes);

        await _ui.Run(() => reopened.Forget(reopened.Phone!));
        Assert.Equal(["Tableta"], (await _ui.Run(() => reopened.Phones)).Select(phone => phone.Name));
        Assert.Equal(["Tableta"], _store.Peers.Select(phone => phone.Name));
        Assert.Equal(0, _store.Resets);
        // Its last announced bytes are not a certificate: no card is shown for it.
        Assert.Null(await _ui.Run(() => reopened.Certificate));
    }

    [Fact]
    public void The_file_store_keeps_working_when_its_folder_cannot_be_written()
    {
        var root = Directory.CreateTempSubdirectory("esemnbun-store-").FullName;
        try
        {
            static byte[] Same(byte[] bytes) => bytes;
            // A file where the folder should be: nothing is written, nothing throws, and no key is made up.
            var blocked = Path.Combine(root, "blocked");
            File.WriteAllText(blocked, "");
            var store = new PhoneSignerFileStore(blocked, Same, Same);
            store.Save([new PhoneSignerPeer(PhoneSignerEcKey.Create().PublicPoint, "Telefon", DateTimeOffset.UnixEpoch)]);
            Assert.Empty(store.Peers);
            Assert.Null(store.Identity());

            // Entries that are not files are left alone when the phones are forgotten.
            var folder = Path.Combine(root, "folder");
            Directory.CreateDirectory(Path.Combine(folder, "identity.bin"));
            Directory.CreateDirectory(Path.Combine(folder, "phones.json"));
            new PhoneSignerFileStore(folder, Same, Same).Reset();
            Assert.True(Directory.Exists(Path.Combine(folder, "identity.bin")));
        }
        finally
        {
            Directory.Delete(root, recursive: true);
        }
    }

    [Fact]
    public void The_file_store_keeps_the_key_sealed_and_only_public_facts_about_phones()
    {
        var folder = Directory.CreateTempSubdirectory("esemnbun-store-").FullName;
        try
        {
            static byte[] Flip(byte[] bytes) => [.. bytes.Select(value => (byte)(value ^ 0x5A))];
            var store = new PhoneSignerFileStore(folder, Flip, Flip);
            Assert.Empty(store.Peers);
            var identity = store.Identity()!;
            Assert.Same(identity, store.Identity());
            var peer = new PhoneSignerPeer(_phone.Identity.PublicPoint, "Telefonul Anei", DateTimeOffset.FromUnixTimeSeconds(1_800_000_000), _card.Certificate, TokenFamily.IdPrime);
            store.Save([peer, new PhoneSignerPeer(PhoneSignerEcKey.Create().PublicPoint, "Alt telefon", DateTimeOffset.UtcNow)]);

            var reopened = new PhoneSignerFileStore(folder, Flip, Flip);
            Assert.Equal(identity.PublicKey, reopened.Identity()!.PublicKey);
            Assert.Equal(2, reopened.Peers.Count);
            Assert.Equal((peer.Name, peer.PairedAt), (reopened.Peers[0].Name, reopened.Peers[0].PairedAt));
            Assert.Equal(peer.Key, reopened.Peers[0].Key);
            Assert.Equal(peer.Certificate, reopened.Peers[0].Certificate);
            Assert.Null(reopened.Peers[1].Certificate);
            Assert.Equal(TokenFamily.IdPrime, reopened.Peers[0].Token);
            Assert.Null(reopened.Peers[1].Token);
            // A family of a later version leaves the phone paired.
            var saved = Path.Combine(folder, "phones.json");
            var text = File.ReadAllText(saved);
            File.WriteAllText(saved, text.Replace("idprime", "future-token"));
            Assert.Equal((2, (TokenFamily?)null), (reopened.Peers.Count, reopened.Peers[0].Token));
            File.WriteAllText(saved, text);
            // The key file is what the protector returned, never the key itself.
            Assert.Equal(Flip(identity.Export()), File.ReadAllBytes(Path.Combine(folder, "identity.bin")));

            // Another user's profile (the protector refuses): a new key, and the phones paired with the old one go.
            var foreign = new PhoneSignerFileStore(folder, Flip, _ => throw new InvalidOperationException("not this user"));
            Assert.NotEqual(identity.PublicKey, foreign.Identity()!.PublicKey);
            Assert.Empty(foreign.Peers);

            foreign.Reset();
            Assert.Empty(Directory.GetFiles(folder));
            File.WriteAllText(Path.Combine(folder, "phones.json"), "{ not json");
            Assert.Empty(new PhoneSignerFileStore(folder, Flip, Flip).Peers);
        }
        finally
        {
            Directory.Delete(folder, recursive: true);
        }
    }
}
