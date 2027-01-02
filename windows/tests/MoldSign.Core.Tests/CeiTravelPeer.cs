using System.Security.Cryptography;
using System.Text.Json;
using Org.BouncyCastle.Asn1.X9;
using Org.BouncyCastle.Math;
using ECPoint = Org.BouncyCastle.Math.EC.ECPoint;
using Org.BouncyCastle.Utilities;

namespace MoldSign.Core.Tests;

/// <summary>Fictional travel applet with independent PACE state and a separate contact certificate.</summary>
internal sealed class CeiTravelPeer : ICardTransport
{
    private readonly X9ECParameters _curve = ECNamedCurveTable.GetByName("brainpoolP256r1");
    private readonly byte[] _nonce = Convert.FromHexString("F123456789ABCDEF0011223344556677");
    private readonly Dictionary<int, byte[]> _files;
    private ECPoint? _generator;
    private byte[] _terminal = [], _enc = [], _mac = [];
    private int _counter, _selected;
    public bool IsLocalReader => true;
    public string ReaderName => "Synthetic CEI";
    public bool BadMac { get; init; }
    /// <summary>What the card says about a protected command, under the MAC.</summary>
    public ushort ProtectedStatus { get; set; } = 0x9000;
    /// <summary>What it says outside the protected answer. Nothing set: success.</summary>
    public ushort? OuterStatus { get; set; }
    public int VerifyCount { get; private set; }
    /// <summary>Every command the chip received.</summary>
    public int Commands { get; private set; }
    /// <summary>
    /// What the card answers to a command outside the channel in place of doing it; null: it does it. A card that
    /// keeps its travel application for the contactless side refuses here, with a status word.
    /// </summary>
    public Func<byte[], ushort?>? Refuses { get; init; }
    /// <summary>What it says to SELECT of the travel application inside the channel. Nothing set: it opens it.</summary>
    public ushort? TravelStatus { get; init; }
    /// <summary>It says that with the status word alone, outside the protected form.</summary>
    public bool BareTravelStatus { get; init; }
    /// <summary>A reader that speaks T=0: an answer with data waits in the card (61xx) until GET RESPONSE asks for it.</summary>
    public bool AnswersWait { get; init; }
    /// <summary>The last proof of the agreement is changed: what a card that is not this card would send.</summary>
    public bool WrongProof { get; init; }
    private byte[] _waiting = [];
    /// <summary>A protected answer, status included, that waits in the card.</summary>
    private byte[] _waitingProtected = [];
    public byte[] Certificate => _files[0xCE8E];
    public void Dispose() { }

    public CeiTravelPeer()
    {
        using var data = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec/vectors/cei-images.json")));
        byte[] Bytes(string name) => Convert.FromHexString(data.RootElement.GetProperty(name).GetString()!);
        _files = new()
        {
            [0x11C] = Convert.FromHexString("31143012060A04007F0007020204020402010202010D"),
            [0x11D] = Bytes("sod"), [0x101] = Bytes("dg1"), [0x102] = Bytes("dg2"),
            [0x107] = Bytes("dg7"), [0xCE8E] = Bytes("certificate")
        };
    }

    private static byte[] Key(byte[] secret, byte id) => SHA256.HashData([.. secret, 0, 0, 0, id]);
    private byte[] Token(byte[] point) => Cmac.Compute(_mac, [0x7F, 0x49, 79,
        .. Convert.FromHexString("060A04007F000702020402048641"), .. point])[..8];

    /// <summary>One step of the agreement; null when the terminal's proof is not the one this number gives (the card says 6300).</summary>
    private byte[]? Authenticate(byte[] apdu)
    {
        var request = new DerReader(apdu.AsMemory(5, apdu[4])).Only(0x7C);
        var tag = request.Done ? 0 : request.Tag;
        var data = tag == 0 ? [] : request.OnlyValue((byte)tag).ToArray();
        byte[] answer;
        switch (tag)
        {
            case 0:
                answer = AesPrimitives.EncryptCbc(Key("012345"u8.ToArray(), 3), new byte[16], _nonce);
                break;
            case 0x81:
                var mapping = BigInteger.ValueOf(7);
                _generator = _curve.G.Multiply(new BigInteger(1, _nonce)).Add(_curve.Curve.DecodePoint(data).Multiply(mapping));
                answer = _curve.G.Multiply(mapping).GetEncoded(false);
                break;
            case 0x83:
                _terminal = data;
                var ephemeral = BigInteger.ValueOf(11);
                var shared = _curve.Curve.DecodePoint(data).Multiply(ephemeral).Normalize();
                var secret = BigIntegers.AsUnsignedByteArray(32, shared.AffineXCoord.ToBigInteger());
                _enc = Key(secret, 1);
                _mac = Key(secret, 2);
                answer = _generator!.Multiply(ephemeral).GetEncoded(false);
                break;
            case 0x85:
                if (!Token(_generator!.Multiply(BigInteger.ValueOf(11)).GetEncoded(false)).AsSpan().SequenceEqual(data))
                    return null;
                _counter = 0;
                answer = Token(_terminal);
                if (WrongProof) answer[0] ^= 1;
                break;
            default: throw new InvalidOperationException();
        }
        return CeiPace.Tlv(0x7C, CeiPace.Tlv(tag == 0 ? (byte)0x80 : (byte)(tag + 1), answer));
    }

    private byte[] Next()
    {
        var ssc = new byte[16];
        ssc[^2] = (byte)(++_counter >> 8);
        ssc[^1] = (byte)_counter;
        return ssc;
    }

    private byte[] Protected(byte[] apdu)
    {
        var fields = apdu.AsMemory(5, apdu[4]);
        var counter = Next();
        var mac = Cmac.Compute(_mac, Iso9797.Pad([.. counter, .. Iso9797.Pad(apdu.AsSpan(0, 4)), .. fields.Span[..^10]]));
        Assert.True(mac.AsSpan(0, 8).SequenceEqual(fields.Span[^8..]));
        var objects = new DerReader(fields);
        byte[] data = [];
        if (objects.Tag == 0x87)
        {
            var ciphertext = objects.Read(0x87).Span[1..];
            data = Iso9797.Unpad(AesPrimitives.DecryptCbc(_enc, AesPrimitives.EncryptEcb(_enc, counter), ciphertext));
        }
        var le = objects.Tag == 0x97 ? objects.Read(0x97).Span[0] : 0;
        var refused = apdu[1] == 0xA4 && apdu[2] == 4 ? TravelStatus : null;
        if (refused is { } alone && BareTravelStatus) return [(byte)(alone >> 8), (byte)alone];
        var said = refused ?? ProtectedStatus;
        var content = refused is null ? Command(apdu, data, le) : [];
        counter = Next();
        byte[] objectsOut = [];
        if (content.Length > 0)
        {
            var encrypted = AesPrimitives.EncryptCbc(_enc, AesPrimitives.EncryptEcb(_enc, counter), Iso9797.Pad(content));
            objectsOut = CeiPace.Tlv(0x87, [1, .. encrypted]);
        }
        byte[] response = [.. objectsOut, 0x99, 2, (byte)(said >> 8), (byte)said];
        var proof = Cmac.Compute(_mac, Iso9797.Pad([.. counter, .. response]));
        if (BadMac) proof[0] ^= 1;
        // Outside, a card says success or repeats the status; a test may set anything.
        var outer = OuterStatus ?? refused ?? 0x9000;
        return [.. response, 0x8E, 8, .. proof[..8], (byte)(outer >> 8), (byte)outer];
    }

    private byte[] Command(byte[] apdu, byte[] data, int le)
    {
        switch (apdu[1])
        {
            case 0xA4:
                if (apdu[2] == 2) _selected = data[0] * 256 + data[1];
                break;
            case 0xB0:
                var offset = apdu[2] * 256 + apdu[3];
                return _files[_selected].AsSpan(offset, le).ToArray();
            case 0x20: VerifyCount++; break;
            case 0x22: break;
            default: throw new InvalidOperationException();
        }
        return [];
    }

    public byte[] Transmit(byte[] apdu)
    {
        Commands++;
        if (apdu[0] == 12)
        {
            var whole = Protected(apdu);
            if (!AnswersWait || whole.Length <= 2) return whole;
            _waitingProtected = whole;
            return [0x61, (byte)Math.Min(whole.Length - 2, 100)];
        }
        if (apdu[1] == 0xC0 && _waitingProtected.Length > 0)
        {
            // The body comes in parts of at most the asked length; the status travels with the last part.
            var body = _waitingProtected[..^2];
            var asked = apdu[4] == 0 ? 256 : apdu[4];
            var part = body[..Math.Min(asked, body.Length)];
            var rest = body[part.Length..];
            if (rest.Length == 0)
            {
                byte[] last = [.. part, .. _waitingProtected[^2..]];
                _waitingProtected = [];
                return last;
            }
            _waitingProtected = [.. rest, .. _waitingProtected[^2..]];
            return [.. part, 0x61, (byte)Math.Min(rest.Length, 255)];
        }
        if (apdu[1] == 0xC0)
        {
            // Nothing waits: a card says so.
            if (_waiting.Length == 0) return [0x6F, 0];
            Assert.Equal(_waiting.Length, apdu[4]);
            (var waited, _waiting) = (_waiting, []);
            return [.. waited, 0x90, 0];
        }
        if (Refuses?.Invoke(apdu) is { } status) return [(byte)(status >> 8), (byte)status];
        var reply = apdu[1] == 0x86 ? Authenticate(apdu)
            : Command(apdu, apdu.Length > 5 ? apdu[5..(5 + apdu[4])] : [], apdu.Length == 5 ? apdu[4] : 0);
        if (reply is null) return [0x63, 0];
        if (!AnswersWait || reply.Length == 0) return [.. reply, 0x90, 0];
        _waiting = reply;
        return [0x61, (byte)reply.Length];
    }
}
