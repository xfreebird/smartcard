using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core.Tests;

/// <summary>spec/vectors/phone-signer.json and qr-code.json, shared with the Swift reference.</summary>
internal static class PhoneSignerVectors
{
    private static readonly Lazy<JsonDocument> s_link = new(() => Load("phone-signer.json"));
    private static readonly Lazy<JsonDocument> s_qr = new(() => Load("qr-code.json"));

    public static JsonElement Root => s_link.Value.RootElement;
    public static JsonElement Qr => s_qr.Value.RootElement;

    private static JsonDocument Load(string name) =>
        JsonDocument.Parse(File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", name)));

    public static byte[] Bytes(this JsonElement element, string name) => Convert.FromHexString(element.GetProperty(name).GetString()!);

    public static string Text(this JsonElement element, string name) => element.GetProperty(name).GetString()!;

    public static string Hex(byte[] bytes) => Convert.ToHexStringLower(bytes);

    public static PhoneSignerEcKey Key(string name)
    {
        var key = Root.GetProperty("keys").GetProperty(name);
        return PhoneSignerEcKey.FromScalar(key.Bytes("private"), key.Bytes("public"));
    }
}

/// <summary>The phone's half of the link, for tests only: Windows is never the phone.</summary>
internal sealed class TestPhone
{
    public PhoneSignerEcKey Identity { get; init; } = PhoneSignerEcKey.Create();
    public string Name { get; init; } = "Test phone";

    private static byte[] Cat(params byte[][] parts) => parts.SelectMany(part => part).ToArray();

    private static byte[] Hkdf(byte[] material, byte[] salt, string info, int count) =>
        PhoneSignerPrimitives.Hkdf(material, salt, Encoding.UTF8.GetBytes(info), count);

    /// <summary>Answers a session offer when it comes from one of <paramref name="computers"/>; otherwise <c>0F</c>.</summary>
    public (byte[] Answer, PhoneSignerChannel? Channel) Answer(byte[] offer, IEnumerable<byte[]> computers,
                                                              PhoneSignerEcKey? ephemeral = null)
    {
        if (offer.Length != 1 + 33 + 48 || offer[0] != 0x01) return ([0x0F], null);
        var computerEphemeral = offer[1..34];
        var es = Identity.Agree(computerEphemeral);
        var k1 = Hkdf(es, SHA256.HashData(Cat(PhoneSignerKdf.Prologue, [0x01], computerEphemeral)), "m1", 32);
        byte[] announced;
        try
        {
            announced = PhoneSignerPrimitives.Open(offer.AsSpan(34), k1, new byte[12], computerEphemeral);
        }
        catch (PhoneSignerHandshakeException)
        {
            return ([0x0F], null);
        }
        var computer = computers.FirstOrDefault(key => SHA256.HashData(key).AsSpan().SequenceEqual(announced));
        if (computer is null) return ([0x0F], null);
        ephemeral ??= PhoneSignerEcKey.Create();
        var transcript = SHA256.HashData(Cat(PhoneSignerKdf.Prologue, offer, [0x02], ephemeral.PublicPoint));
        var material = Cat(es, Identity.Agree(computer), ephemeral.Agree(computerEphemeral), ephemeral.Agree(computer));
        var keys = Hkdf(material, transcript, "session", 96);
        var answer = Cat([0x02], ephemeral.PublicPoint, PhoneSignerPrimitives.Seal([], keys[..32], new byte[12], transcript));
        return (answer, new PhoneSignerChannel(sendKey: keys[64..], receiveKey: keys[32..64], transcript));
    }

    /// <summary>Answers a pairing offer with what the scanned link said. <c>Accepts</c> is the phone's check of a typed code.</summary>
    public (byte[] Answer, PhoneSignerChannel Channel, Func<string, byte[], bool> Accepts) AnswerPairing(
        byte[] offer, byte[] computerKey, byte[] secret, PhoneSignerEcKey? ephemeral = null)
    {
        Assert.Equal(1 + 33 + 32, offer.Length);
        Assert.Equal(0x11, offer[0]);
        var computerEphemeral = offer[1..34];
        var commitment = offer[34..];
        ephemeral ??= PhoneSignerEcKey.Create();
        var transcript = SHA256.HashData(Cat(PhoneSignerKdf.Prologue, offer, [0x12], ephemeral.PublicPoint));
        var shared = Cat(secret, ephemeral.Agree(computerEphemeral), ephemeral.Agree(computerKey));
        var sealedBytes = PhoneSignerPrimitives.Seal(Cat(Identity.PublicPoint, Encoding.UTF8.GetBytes(Name)),
                                                     Hkdf(shared, transcript, "pair-m2", 32), new byte[12], transcript);
        var final = SHA256.HashData(Cat(transcript, sealedBytes));
        var material = Cat(shared, Identity.Agree(computerEphemeral));
        var keys = Hkdf(material, final, "pair-session", 64);
        var codeKey = Hkdf(material, final, "pair-code", 32);
        bool Accepts(string code, byte[] nonce) =>
            SHA256.HashData(Cat(PhoneSignerKdf.Prologue, "pair-commit"u8.ToArray(), computerEphemeral, nonce)).AsSpan().SequenceEqual(commitment)
            && PhoneSignerKdf.PairingCode(codeKey, nonce) == code;
        return (Cat([0x12], ephemeral.PublicPoint, sealedBytes), new PhoneSignerChannel(keys[32..], keys[..32], final), Accepts);
    }
}

/// <summary>
/// Limits for tests that are not about time. The product's ten-second handshake limit is real time, and a busy
/// machine (the ARM64 test VM running the x64 runtime) has kept a test phone's answer waiting longer than that.
/// </summary>
internal static class TestTimeouts
{
    public static PhoneSignerTimeouts Patient { get; } =
        new(TimeSpan.FromMinutes(2), TimeSpan.FromMinutes(2), TimeSpan.FromMinutes(3));
}

/// <summary>Two ends of an in-memory record pipe.</summary>
internal sealed class MemoryLink : IPhoneSignerLink
{
    private readonly Channel<byte[]> _incoming = Channel.CreateUnbounded<byte[]>();
    private MemoryLink _other = null!;
    private int _closed;

    public static (MemoryLink Computer, MemoryLink Phone) Pair()
    {
        var (computer, phone) = (new MemoryLink(), new MemoryLink());
        (computer._other, phone._other) = (phone, computer);
        return (computer, phone);
    }

    public bool IsOpen => Volatile.Read(ref _closed) == 0;

    public List<byte[]> Sent { get; } = [];

    public Task SendAsync(byte[] record)
    {
        if (!IsOpen) throw new PhoneSignerLinkException();
        lock (Sent) Sent.Add(record);
        _other._incoming.Writer.TryWrite(record);
        return Task.CompletedTask;
    }

    public async Task<byte[]> ReceiveAsync()
    {
        try
        {
            return await _incoming.Reader.ReadAsync();
        }
        catch (ChannelClosedException)
        {
            throw new PhoneSignerLinkException();
        }
    }

    public void Close()
    {
        if (Interlocked.Exchange(ref _closed, 1) != 0) return;
        _incoming.Writer.TryComplete();
        _other.Close();
    }
}

/// <summary>A card on the test phone: a certificate and its RSA key.</summary>
internal sealed class TestCard : IDisposable
{
    private readonly RSA _key = RSA.Create(2048);

    public byte[] Certificate { get; }

    public TestCard(string name = "CN=POPESCU ION")
    {
        var request = new CertificateRequest(name, _key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));
        Certificate = certificate.RawData;
    }

    public string Sha256 => Convert.ToHexStringLower(SHA256.HashData(Certificate));

    public byte[] Sign(byte[] digestInfo) =>
        _key.SignHash(PhoneSignerDigestPolicy.Digest(digestInfo)!, PhoneSignerDigestPolicy.Algorithm(digestInfo)!.Value,
                      RSASignaturePadding.Pkcs1);

    public PhoneSignerSignRequest Request(string document = "contract.pdf", string? id = null) =>
        new("batch-1", 0, [document], Sha256, DigestInfo.Sha256(Encoding.UTF8.GetBytes(document)), id);

    public void Dispose() => _key.Dispose();
}

/// <summary>
/// A paired phone on the other end of a <see cref="MemoryLink"/>: answers the handshake and <c>hello</c>, then
/// hands every later message to <see cref="OnMessage"/>.
/// </summary>
internal sealed class TestPhoneSession
{
    private readonly MemoryLink _link;
    private readonly TaskCompletionSource<PhoneSignerChannel> _channel = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public TestPhone Phone { get; }
    public Channel<PhoneSignerMessage> Received { get; } = Channel.CreateUnbounded<PhoneSignerMessage>();
    public Func<PhoneSignerMessage, TestPhoneSession, Task>? OnMessage { get; set; }
    public Task Finished { get; }

    public int? CeiSigning { get; private set; }

    public TestPhoneSession(MemoryLink link, TestPhone phone, IEnumerable<byte[]> computers, byte[]? certificate, bool supportsPreview = false)
    {
        _link = link;
        Phone = phone;
        Finished = Task.Run(async () =>
        {
            try
            {
                var (answer, channel) = phone.Answer(await link.ReceiveAsync(), computers);
                await link.SendAsync(answer);
                if (channel is null) return;
                if (channel.Open(await link.ReceiveAsync()) is not PhoneSignerMessage.Hello hello) throw new InvalidOperationException("no hello");
                CeiSigning = hello.CeiSigning;
                await link.SendAsync(channel.Seal(new PhoneSignerMessage.Identity(certificate, phone.Name, supportsPreview)));
                _channel.TrySetResult(channel);
                while (true)
                {
                    var message = channel.Open(await link.ReceiveAsync());
                    Received.Writer.TryWrite(message);
                    if (OnMessage is { } handler) await handler(message, this);
                }
            }
            catch (PhoneSignerLinkException)
            {
                Received.Writer.TryComplete();
            }
        });
    }

    public async Task SendAsync(PhoneSignerMessage message) => await _link.SendAsync((await _channel.Task).Seal(message));

    public void Drop() => _link.Close();
}
