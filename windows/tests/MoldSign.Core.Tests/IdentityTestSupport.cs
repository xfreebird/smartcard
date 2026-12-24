using System.Security.Cryptography;
using System.Text;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core.Tests;

/// <summary>
/// Fictional travel-document files, the same samples as the Swift core's tests: the ICAO Doc 9303 example holder and
/// four-pixel images. No data of a real document ever goes into these tests.
/// </summary>
internal static class IdentityFixtures
{
    // ICAO Doc 9303 Part 5, Appendix A, Figure A-2.
    public const string Number = "I<UTOD231458907<<<<<<<<<<<<<<<";
    public const string Dates = "7408122F1204159UTO<<<<<<<<<<<6";
    public const string Names = "ERIKSSON<<ANNA<MARIA<<<<<<<<<<";
    public const string Zone = Number + Dates + Names;

    /// <summary>Four greyscale pixels, encoded by ImageMagick and OpenJPEG.</summary>
    public static readonly byte[] Jpeg = Convert.FromBase64String(
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwS" +
        "ExIQEw8QEBD/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABcQAQADAAAAAAAAAAAAAAAAAAEAETH/2gAIAQEAAD8ALECs" +
        "J//Z");
    public static readonly byte[] Jp2 = Convert.FromBase64String(
        "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAgAAAAIAAQcHAAAAAAAPY29scgEAAAAAABEAAACJ" +
        "anAyY/9P/1EAKQAAAAAAAgAAAAIAAAAAAAAAAAAAAAIAAAACAAAAAAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAJQABQ3JlYXRl" +
        "ZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAAFwAB/5PfgDAHgVdZN6f/2Q==");

    /// <summary>
    /// From <c>openssl cms -sign -binary -nodetach -md sha256 -nosmimecap -keyid -econtent_type 2.23.136.1.1.1</c>;
    /// the throwaway key was discarded. It covers <see cref="Group1"/>, <see cref="Group2"/>, <see cref="Group11"/> and a DG14.
    /// </summary>
    public static readonly byte[] SecurityObject = Convert.FromBase64String(
        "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");
    public static readonly byte[] Group1 = Hex.Decode("6103010203");
    public static readonly byte[] Group2 = Hex.Decode("750401020304");
    public static readonly byte[] Group11 = Hex.Decode("6B03040506");

    public static byte[] Big(long value, int size)
    {
        var bytes = new byte[size];
        for (var i = 0; i < size; i++) bytes[size - 1 - i] = (byte)(value >> (8 * i));
        return bytes;
    }

    public static byte[] Tlv(int tag, params byte[][] parts)
    {
        var data = parts.SelectMany(part => part).ToArray();
        var width = data.Length < 128 ? 0 : data.Length < 256 ? 1 : data.Length < 65_536 ? 2 : 3;
        byte[] prefix = width == 0 ? [] : [(byte)(0x80 | width)];
        return [.. Big(tag, tag <= 255 ? 1 : 2), .. prefix, .. Big(data.Length, Math.Max(1, width)), .. data];
    }

    public static byte[] Utf8(string text) => Encoding.UTF8.GetBytes(text);

    public static byte[] Dg1(string zone = Zone) => Tlv(0x61, Tlv(0x5F1F, Utf8(zone)));

    public static byte[] Face(byte[] image, byte format = 0, int points = 0)
    {
        byte[] block = [.. Big(32 + 8 * points + image.Length, 4), .. Big(points, 2), .. new byte[14]];
        // A JPEG marker in a feature block must never be mistaken for the image.
        for (var i = 0; i < points; i++) block = [.. block, 0xFF, 0xD8, 0xFF, 0, 0, 0, 0, 0];
        return [.. block, 1, format, 0, 2, 0, 2, 0, 0, 0, 0, 0, 0, .. image];
    }

    public static byte[] Record(byte[] blocks, int count = 1) =>
        [.. "FAC\0010\0"u8, .. Big(14 + blocks.Length, 4), .. Big(count, 2), .. blocks];

    public static byte[] Dg2(byte[] record, int tag = 0x5F2E, byte count = 1)
    {
        var header = Tlv(0xA1, [0x81, 1, 2, 0x87, 2, 1, 1, 0x88, 2, 0, 8]);
        return Tlv(0x75, Tlv(0x7F61, [2, 1, count], Tlv(0x7F60, header, Tlv(tag, record))));
    }

    public static byte[] Photo(byte[]? image = null) => Dg2(Record(Face(image ?? Jpeg)));

    public static IdentityDocument Parse(byte[]? first = null, byte[]? second = null, byte[]? details = null) =>
        new(first ?? Dg1(), second ?? Photo(), details);

    public static int IndexOf(byte[] data, byte[] part) => data.AsSpan().IndexOf(part);

    /// <summary>A certificate skeleton with the given subject attributes; only the subject is meaningful.</summary>
    public static byte[] Certificate(params byte[][] attributes) =>
        Tlv(0x30, Tlv(0x30, Hex.Decode("020101300030003000"), Tlv(0x30, attributes), Hex.Decode("3006300003020001")));

    public static byte[] Attribute(byte id, string value, byte tag = 0x13) =>
        Tlv(0x31, Tlv(0x30, [0x06, 3, 0x55, 4, id], Tlv(tag, Utf8(value))));

    public const string LdsOid = "2.23.136.1.1.1";

    /// <summary>A genuine signature by <paramref name="signer"/> over valid and deliberately invalid structures.</summary>
    public static byte[] Sign(TestCard signer, IReadOnlyList<(int Number, byte[] File)> groups, string contentType = LdsOid,
                              string attributeType = LdsOid, bool duplicateDigest = false, bool wrongSerial = false,
                              bool omitVersion = false, byte[][]? certificates = null)
    {
        byte[] Small(int value) => Tlv(0x02, [(byte)value]);
        var algorithm = SigningAsn.Algorithm(SigningAsn.Sha256Oid);
        var hashes = groups.Select(group => Tlv(0x30, Small(group.Number), Tlv(0x04, SHA256.HashData(group.File)))).ToArray();
        byte[] versions = omitVersion ? [] : Tlv(0x30, Tlv(0x13, Utf8("0107")), Tlv(0x13, Utf8("040000")));
        var lds = Tlv(0x30, Small(1), algorithm, Tlv(0x30, hashes), versions);
        var type = Tlv(0x30, SigningAsn.Oid("1.2.840.113549.1.9.3"), Tlv(0x31, SigningAsn.Oid(attributeType)));
        var digest = Tlv(0x30, SigningAsn.Oid("1.2.840.113549.1.9.4"), Tlv(0x31, Tlv(0x04, SHA256.HashData(lds))));
        byte[] attributes = [.. type, .. digest, .. duplicateDigest ? digest : []];
        using var parsed = System.Security.Cryptography.X509Certificates.X509CertificateLoader.LoadCertificate(signer.Certificate);
        var serial = wrongSerial ? Small(1) : Tlv(0x02, parsed.SerialNumberBytes.ToArray());
        var info = Tlv(0x30, Small(1), Tlv(0x30, parsed.IssuerName.RawData, serial), algorithm, Tlv(0xA0, attributes),
                       SigningAsn.Algorithm("1.2.840.113549.1.1.11"), Tlv(0x04, signer.Sign(DigestInfo.Sha256(Tlv(0x31, attributes)))));
        var signed = Tlv(0x30, Small(3), Tlv(0x31, algorithm), Tlv(0x30, SigningAsn.Oid(contentType), Tlv(0xA0, Tlv(0x04, lds))),
                         Tlv(0xA0, certificates ?? [signer.Certificate]), Tlv(0x31, info));
        return Tlv(0x77, Tlv(0x30, SigningAsn.Oid(SigningAsn.SignedDataOid), Tlv(0xA0, signed)));
    }
}

/// <summary>Answers with a fixed list of replies and records what it was sent. Never a real card.</summary>
internal class ScriptTransport(params string[] replies) : ICardTransport
{
    private readonly Queue<byte[]> _replies = new(replies.Select(Hex.Decode));

    public string ReaderName => "Simulated travel document";
    public byte[]? Atr { get; init; }
    public List<string> Commands { get; } = [];
    public int Disposals { get; private set; }
    public int PowerCycles { get; private set; }
    /// <summary>Called with the number of the command just sent, before its reply.</summary>
    public Action<int>? OnCommand { get; set; }

    public byte[] Transmit(byte[] apdu)
    {
        Commands.Add(Convert.ToHexString(apdu));
        OnCommand?.Invoke(Commands.Count);
        return _replies.TryDequeue(out var reply) ? reply : throw new CardException(CardErrorKind.CardNotResponding, "script ended");
    }

    public bool PowerCycle()
    {
        PowerCycles++;
        return false;
    }

    public void Dispose() => Disposals++;
}

/// <summary>
/// The card's side of BAC and secure messaging over fictional files, for whole reads. The published ICAO example and
/// independently encoded responses in <see cref="TravelDocumentReaderTests"/> check the cryptography itself.
/// </summary>
internal sealed class SimulatedTravelDocument(string number, string birth, string expiry, Dictionary<byte, byte[]> files) : ICardTransport
{
    private byte[]? _challenge, _current;
    private BacKeys? _keys;
    private ulong _counter;

    public string ReaderName => "Simulated travel document";
    public List<byte> Instructions { get; } = [];
    public int Disposals { get; private set; }
    public Action<int>? OnCommand { get; set; }

    public byte[] Transmit(byte[] apdu)
    {
        Instructions.Add(apdu[1]);
        OnCommand?.Invoke(Instructions.Count);
        if (_keys is not null) return Protected(apdu);
        switch (apdu[1])
        {
            case 0xA4:
                return [0x90, 0x00];
            case 0x84:
                return [.. _challenge = RandomNumberGenerator.GetBytes(8), 0x90, 0x00];
            default:
                using (var access = BacAccess.Create(number, birth, expiry)!)
                using (var keys = new BacKeys(access.Seed))
                {
                    var encrypted = apdu.AsSpan(5, 32);
                    if (!keys.Authentic(encrypted, apdu.AsSpan(37, 8))) return [0x63, 0x00];
                    var plain = keys.Decrypt(encrypted);
                    var secret = RandomNumberGenerator.GetBytes(16);
                    var answer = keys.Encrypt([.. _challenge!, .. plain.AsSpan(0, 8), .. secret]);
                    _keys = new BacKeys([.. secret.Select((b, i) => (byte)(b ^ plain[16 + i]))]);
                    foreach (var b in _challenge.AsSpan(4)) _counter = _counter << 8 | b;
                    foreach (var b in plain.AsSpan(4, 4)) _counter = _counter << 8 | b;
                    return [.. answer, .. keys.Tag(answer), 0x90, 0x00];
                }
        }
    }

    private byte[] Counter() => IdentityFixtures.Big((long)++_counter, 8);

    private byte[] Protected(byte[] apdu)
    {
        var body = apdu.AsSpan(5, apdu.Length - 6).ToArray();
        Assert.True(_keys!.Authentic([.. Counter(), .. Iso9797.Pad(apdu.AsSpan(0, 4), 8), .. body.AsSpan(0, body.Length - 10)], body.AsSpan(body.Length - 8)));
        byte[] Plain(int skip)
        {
            var padded = _keys.Decrypt(body.AsSpan(2 + skip, body[1] - skip));
            return padded[..padded.AsSpan().LastIndexOf((byte)0x80)];
        }
        switch (apdu[1])
        {
            case 0xA4:
                return files.TryGetValue(Plain(1)[1], out _current) ? Reply(0x87, []) : Reply(0x87, [], 0x6A82);
            case 0xB0:
                return Reply(0x87, _current!.AsSpan(apdu[2] << 8 | apdu[3], body[2]).ToArray());
            default:
                var offset = 0;
                foreach (var b in Plain(0).AsSpan(2)) offset = offset << 8 | b;
                var expected = body[2 + body[1] + 2];
                return Reply(0x85, IdentityFixtures.Tlv(0x53, _current!.AsSpan(offset, expected - (expected < 130 ? 2 : 3)).ToArray()));
        }
    }

    private byte[] Reply(byte tag, byte[] data, ushort status = 0x9000)
    {
        byte[] sw = [(byte)(status >> 8), (byte)status], objects = [];
        if (data.Length > 0)
        {
            var cipher = _keys!.Encrypt(Iso9797.Pad(data, 8));
            objects = IdentityFixtures.Tlv(tag, tag == 0x87 ? [1, .. cipher] : cipher);
        }
        objects = [.. objects, 0x99, 2, .. sw];
        return [.. objects, 0x8E, 8, .. _keys!.Tag([.. Counter(), .. objects]), .. sw];
    }

    public void Dispose() => Disposals++;
}
