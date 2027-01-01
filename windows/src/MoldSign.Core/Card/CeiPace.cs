#if !LEGACY
using System.Security.Cryptography;
using Org.BouncyCastle.Asn1.X9;
using Org.BouncyCastle.Security;
using Org.BouncyCastle.Utilities;
using BigInteger = Org.BouncyCastle.Math.BigInteger;
using ECPoint = Org.BouncyCastle.Math.EC.ECPoint;

namespace MoldSign.Core;

/// <summary>
/// CAN-based ECDH Generic Mapping. The caller owns the exclusive reader connection.
/// On this platform the channel is opened through a reader only, and whether a card opens it there is for the card
/// to say (spec/country-profiles.md, "Photo and handwritten signature"): a status word that refuses a step on the
/// way to the photo is <see cref="CardErrorKind.ContactlessOnly"/>. <c>63xx</c> never is: that is the card's word
/// about the number printed on it. A lost connection and an answer that is not what the protocol says stay what
/// they were. Nothing is asked twice.
/// </summary>
internal sealed class CeiPace : IDisposable
{
    private readonly ICardTransport _reader;
    private readonly byte[] _enc, _mac;
    private readonly byte[] _counter = new byte[16];
    private bool _closed;

    private CeiPace(ICardTransport reader, byte[] enc, byte[] mac)
    {
        _reader = reader;
        _enc = enc;
        _mac = mac;
    }

    internal static byte[] Tlv(byte tag, ReadOnlySpan<byte> bytes) =>
        bytes.Length < 128 ? [tag, (byte)bytes.Length, .. bytes] : [tag, 0x81, checked((byte)bytes.Length), .. bytes];

    private static void Require(bool ok)
    {
        if (!ok) throw new IdentityDocumentException();
    }

    /// <summary>
    /// What a status word that refuses a step means. 63xx is the card's word about the number printed on it, and
    /// stays the failure it was; any other is the card's own "no" to this way of reading it.
    /// </summary>
    private static Exception Refusal(ushort status) => status >> 8 == 0x63 ? new IdentityDocumentException()
        : new CardException(CardErrorKind.ContactlessOnly,
            $"The card does not give its photo and handwritten signature through the reader ({status:X4}).", status);

    private static (byte[] Oid, byte Id, X9ECParameters Curve, int Size) Parameters(byte[] bytes)
    {
        var entries = new DerReader(bytes).Only(0x31);
        byte[]? best = null;
        byte id = 0;
        int size = 0;
        string? curve = null;
        for (var count = 0; !entries.Done; count++)
        {
            Require(count < 32);
            var entry = entries.Child(0x30);
            var oid = entry.Read(6).Span;
            if (oid.Length != 10 || !oid[..9].SequenceEqual(Convert.FromHexString("04007F000702020402")) ||
                oid[9] is < 2 or > 4) continue;
            Require(entry.Number() == 2);
            var parameter = entry.Number();
            entry.Finish();
            var name = parameter switch
            {
                12 => "secp256r1", 13 => "brainpoolP256r1", 15 => "secp384r1", 16 => "brainpoolP384r1", _ => null
            };
            var length = oid[9] * 8;
            if (name == null || length <= size) continue;
            (best, id, size, curve) = (oid.ToArray(), (byte)parameter, length, name);
        }
        if (best == null || curve == null) throw new IdentityDocumentException();
        return (best, id, ECNamedCurveTable.GetByName(curve), size);
    }

    internal static CeiPace Open(ICardTransport reader, string can, CancellationToken cancellation)
    {
        // The number printed on the card has its own rule: it is not a PIN, and a PIN's rule never applies to it.
        Require(RomanianCEIProfile.AcceptsCan(can));
        byte[] Exchange(byte[] cmd)
        {
            using var answer = new MemoryStream();
            for (var i = 0; i < 16; i++)
            {
                cancellation.ThrowIfCancellationRequested();
                var response = reader.Transmit(cmd);
                Require(response.Length is >= 2 and <= 258 && answer.Length + response.Length - 2 <= 4096);
                answer.Write(response, 0, response.Length - 2);
                var status = (ushort)((response[^2] << 8) | response[^1]);
                if (status == 0x9000) return answer.ToArray();
                // More of the answer waits (a reader that speaks T=0): not a refusal.
                if (response[^2] == 0x61) { cmd = [0, 0xC0, 0, 0, response[^1]]; continue; }
                throw Refusal(status);
            }
            throw new IdentityDocumentException();
        }
        Exchange([0, 0xA4, 0, 0x0C, 2, 0x3F, 0]);
        Exchange([0, 0xA4, 2, 0x0C, 2, 1, 0x1C]);
        var access = Exchange([0, 0xB0, 0, 0, 4]);
        Require(access.Length == 4);
        var (header, payload) = DerElement.Header(access, 0);
        var total = header + payload;
        Require(total is >= 4 and <= 4096);
        while (access.Length < total)
        {
            var count = Math.Min(192, total - access.Length);
            var part = Exchange([0, 0xB0, (byte)(access.Length >> 8), (byte)access.Length, (byte)count]);
            Require(part.Length == count);
            access = [.. access, .. part];
        }
        var (oid, id, curve, length) = Parameters(access);
        byte[] setup = [.. Tlv(0x80, oid), 0x83, 1, 2, 0x84, 1, id];
        Exchange([0, 0x22, 0xC1, 0xA4, (byte)setup.Length, .. setup]);

        byte[] Authenticate(byte tag, byte[] value)
        {
            var container = Tlv(0x7C, tag == 0 ? [] : Tlv(tag, value));
            var reply = Exchange([tag == 0x85 ? (byte)0 : (byte)0x10, 0x86, 0, 0, (byte)container.Length, .. container, 0]);
            return new DerReader(reply).Only(0x7C).OnlyValue(tag == 0 ? (byte)0x80 : (byte)(tag + 1)).ToArray();
        }
        byte[] Derive(byte[] secret, byte counter)
        {
            byte[] seed = [.. secret, 0, 0, 0, counter];
            try { return (length == 16 ? SHA1.HashData(seed) : SHA256.HashData(seed))[..length]; }
            finally { CryptographicOperations.ZeroMemory(seed); }
        }
        var random = new SecureRandom();
        var width = (curve.N.BitLength + 7) / 8;
        BigInteger Scalar() => BigIntegers.CreateRandomInRange(BigInteger.One, curve.N.Subtract(BigInteger.One), random);
        ECPoint Point(byte[] encoded)
        {
            Require(encoded.Length == 1 + 2 * width && encoded[0] == 4);
            var point = curve.Curve.DecodePoint(encoded);
            Require(!point.IsInfinity && point.IsValid());
            return point;
        }
        byte[] Token(byte[] point, byte[] key) =>
            Cmac.Compute(key, [0x7F, .. Tlv(0x49, [.. Tlv(6, oid), .. Tlv(0x86, point)])])[..8];

        var encrypted = Authenticate(0, []);
        Require(encrypted.Length is >= 16 and <= 64 && encrypted.Length % 16 == 0);
        var password = System.Text.Encoding.ASCII.GetBytes(can);
        var passwordKey = Derive(password, 3);
        CryptographicOperations.ZeroMemory(password);
        var nonce = AesPrimitives.DecryptCbc(passwordKey, new byte[16], encrypted);
        CryptographicOperations.ZeroMemory(passwordKey);
        var map = Scalar();
        var peerMap = Point(Authenticate(0x81, curve.G.Multiply(map).GetEncoded(false)));
        var generator = curve.G.Multiply(new BigInteger(1, nonce)).Add(peerMap.Multiply(map)).Normalize();
        CryptographicOperations.ZeroMemory(nonce);
        Require(!generator.IsInfinity);
        var ephemeral = Scalar();
        var terminal = generator.Multiply(ephemeral).GetEncoded(false);
        var peer = Authenticate(0x83, terminal);
        Require(!peer.AsSpan().SequenceEqual(terminal));
        var shared = Point(peer).Multiply(ephemeral).Normalize();
        var secret = BigIntegers.AsUnsignedByteArray(width, shared.AffineXCoord.ToBigInteger());
        var session = new CeiPace(reader, Derive(secret, 1), Derive(secret, 2));
        CryptographicOperations.ZeroMemory(secret);
        try
        {
            var proof = Authenticate(0x85, Token(peer, session._mac));
            Require(CryptographicOperations.FixedTimeEquals(proof, Token(terminal, session._mac)));
            return session;
        }
        catch { session.Dispose(); throw; }
    }

    private byte[] Next()
    {
        for (var i = _counter.Length - 1; i >= 0; i--)
            if (++_counter[i] != 0) return _counter;
        throw new IdentityDocumentException();
    }

    /// <summary>
    /// Opens the application that holds the photo and the handwritten signature. The card's "no" ends the channel
    /// and is <see cref="CardErrorKind.ContactlessOnly"/>, whether it comes under the MAC or as the status word
    /// alone, outside the protected form: a card that has no such application through its contacts may answer so.
    /// </summary>
    internal void SelectTravelApplication()
    {
        var status = Protected(0xA4, 0x0400, Convert.FromHexString("A0000002471001"), null, bareRefusal: true).Status;
        if (status == 0x9000) return;
        Dispose();
        throw Refusal(status);
    }

    internal (byte[] Data, ushort Status) Send(byte instruction, int parameters, byte[]? data = null, int? le = null) =>
        Protected(instruction, parameters, data, le, bareRefusal: false);

    private (byte[] Data, ushort Status) Protected(byte instruction, int parameters, byte[]? data, int? le, bool bareRefusal)
    {
        Require(!_closed);
        byte[] header = [0x0C, instruction, (byte)(parameters >> 8), (byte)parameters];
        var counter = Next();
        byte[] objects = [];
        if (data != null)
        {
            var encrypted = AesPrimitives.EncryptCbc(_enc, AesPrimitives.EncryptEcb(_enc, counter), Iso9797.Pad(data));
            objects = Tlv(0x87, [1, .. encrypted]);
        }
        if (le.HasValue) objects = [.. objects, 0x97, 1, (byte)le.Value];
        var tag = Cmac.Compute(_mac, Iso9797.Pad([.. counter, .. Iso9797.Pad(header), .. objects]));
        var reply = _reader.Transmit([.. header, checked((byte)(objects.Length + 10)), .. objects, 0x8E, 8, .. tag[..8], 0]);
        // Through a reader's contacts a card may keep a protected answer and say only "61 xx, so many bytes wait":
        // GET RESPONSE brings it, in parts when it is long. That is how the answer travels, not a refusal. An
        // answer that comes with its body is judged as it is.
        if (reply is [0x61, _])
        {
            byte[] parts = [];
            do
            {
                parts = [.. parts, .. reply[..^2]];
                Require(parts.Length <= 4096);
                reply = _reader.Transmit([0, 0xC0, 0, 0, reply[^1]]);
            } while (reply.Length >= 2 && reply[^2] == 0x61);
            reply = [.. parts, .. reply];
        }
        // Two bytes and no protected form. A "no" is taken as the card's: no data comes with it and nothing more is
        // sent on this channel. Success in two bytes is not what the protocol says.
        if (bareRefusal && reply is [var first and not (0x90 or 0x61), var second])
            return ([], (ushort)((first << 8) | second));
        Require(reply.Length is >= 16 and <= 4096);
        counter = Next();
        var body = reply.AsSpan(0, reply.Length - 2);
        var status = body.Length - 14;
        Require(body[status] == 0x99 && body[status+1] == 2 && body[^10] == 0x8E && body[^9] == 8);
        var expected = Cmac.Compute(_mac, Iso9797.Pad([.. counter, .. body[..^10]]));
        Require(CryptographicOperations.FixedTimeEquals(expected.AsSpan(0, 8), body[^8..]));
        // What the card says about the command travels inside, under the MAC. The status outside is success or
        // repeats it: cards do either, and anything else is not believed.
        Require(reply[^2] == 0x90 && reply[^1] == 0 || reply[^2] == body[status+2] && reply[^1] == body[status+3]);
        byte[] plain = [];
        if (status > 0)
        {
            var cipher = new DerReader(reply.AsMemory(0, status)).OnlyValue(0x87).Span;
            Require(cipher.Length > 1 && cipher[0] == 1 && cipher.Length % 16 == 1);
            plain = Iso9797.Unpad(AesPrimitives.DecryptCbc(_enc, AesPrimitives.EncryptEcb(_enc, counter), cipher[1..]));
        }
        return (plain, (ushort)(body[status+2] * 256 + body[status+3]));
    }

    public void Dispose()
    {
        _closed = true;
        CryptographicOperations.ZeroMemory(_enc);
        CryptographicOperations.ZeroMemory(_mac);
    }
}
#endif
