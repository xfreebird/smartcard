using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core.Tests;

public sealed class PhonePairingTests
{
    private sealed class Store : IPhoneSignerStore
    {
        private PhoneSignerIdentityKey? _key;
        public IReadOnlyList<PhoneSignerPeer> Peers { get; private set; } = [];
        public PhoneSignerIdentityKey Identity() => _key ??= new PhoneSignerIdentityKey();
        public void Save(IReadOnlyList<PhoneSignerPeer> peers) => Peers = peers.ToArray();
        public void Reset() { Peers = []; _key = null; }
    }

    private sealed class Radio : IPhoneSignerCentral
    {
        public event Action<PhoneSignerAvailability>? AvailabilityChanged;
        public event Action<IPhoneSignerLink, string>? Connected;
        public bool Running { get; private set; }
        public void Start() { Running = true; AvailabilityChanged?.Invoke(PhoneSignerAvailability.Ready); }
        public void Stop() => Running = false;
        public void Ignore(string phone, TimeSpan duration) { }
        public void ResetBackoff() { }
        public void Offer(MemoryLink link) => Connected?.Invoke(link, "test");
    }

    [Fact]
    public async Task Pairing_needs_both_a_scanned_QR_and_the_code_entered_on_the_phone()
    {
        var store = new Store();
        var radio = new Radio();
        var controller = new PhoneSignerComputer(store, () => radio, "Legacy PC",
            SynchronizationContext.Current ?? new SynchronizationContext(), TestTimeouts.Patient);
        var connected = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        controller.Changed += () =>
        {
            if (controller.Pairing?.Stage == PhonePairingStage.Connected && controller.LiveSession != null)
                connected.TrySetResult();
        };
        controller.SetWanted(true);
        Assert.False(radio.Running);
        controller.BeginPairing();
        var url = Assert.IsType<string>(controller.Pairing?.Url);
        Assert.NotNull(QrCode.Create(url));
        var fields = new Uri(url).Query.TrimStart('?').Split('&')
            .Select(part => part.Split('=', 2)).ToDictionary(parts => parts[0], parts => parts[1]);
        static byte[] Decode(string text) =>
            Convert.FromBase64String(text.Replace('-', '+').Replace('_', '/').PadRight((text.Length + 3) / 4 * 4, '='));
        using var card = new TestCard();
        var (computer, phone) = MemoryLink.Pair();
        try
        {
            var peer = new TestPhone();
            radio.Offer(computer);
            var (answer, channel, accepts) = peer.AnswerPairing(await phone.ReceiveAsync(), Decode(fields["k"]), Decode(fields["s"]));
            await phone.SendAsync(answer);
            Assert.IsType<PhoneSignerMessage.Pair>(channel.Open(await phone.ReceiveAsync()));
            var digits = Assert.IsType<string>(controller.Pairing?.Code);
            Assert.Equal(6, digits.Length);
            Assert.Empty(store.Peers);
            var wrong = digits == "000000" ? "111111" : "000000";
            await phone.SendAsync(channel.Seal(new PhoneSignerMessage.PairingCode(wrong)));
            var failed = Assert.IsType<PhoneSignerMessage.Failure>(channel.Open(await phone.ReceiveAsync()));
            Assert.Equal(PhoneSignerFailureCode.WrongCode, failed.Code);
            Assert.Equal(2, failed.AttemptsLeft);
            Assert.Empty(store.Peers);
            await phone.SendAsync(channel.Seal(new PhoneSignerMessage.PairingCode(digits)));
            var confirmation = Assert.IsType<PhoneSignerMessage.Paired>(channel.Open(await phone.ReceiveAsync()));
            Assert.True(accepts(digits, confirmation.Nonce!));
            Assert.Empty(store.Peers);
            await phone.SendAsync(channel.Seal(new PhoneSignerMessage.Paired(null)));
            Assert.IsType<PhoneSignerMessage.Hello>(channel.Open(await phone.ReceiveAsync()));
            await phone.SendAsync(channel.Seal(new PhoneSignerMessage.Identity(card.Certificate, peer.Name)));
            await connected.Task.WaitAsync(TimeSpan.FromSeconds(15));
            Assert.True(Assert.Single(store.Peers).Is(peer.Identity.PublicPoint));
            controller.EndPairing();
            var bound = Assert.IsType<LegacyPhoneSigner>(LegacyPhoneSigner.Capture(controller));
            Assert.Equal(card.Certificate, bound.Certificate);
            controller.SetWanted(false);
            Assert.False(radio.Running);
            Assert.NotNull(controller.Certificate);
            Assert.False(bound.IsCurrent);
            Assert.Null(LegacyPhoneSigner.Capture(controller));
        }
        finally { controller.EndPairing(); controller.SetWanted(false); phone.Close(); }
    }
}
