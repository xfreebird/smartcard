using System.Buffers.Binary;
using System.Formats.Asn1;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Synthetic CardFS containers. Only the certificate and public RSA metadata enter the files.</summary>
internal sealed class EPass2003Files
{
    internal Dictionary<ushort, byte[]> Files { get; } = [];

    internal EPass2003Files(byte[] certificate, byte[]? second = null)
    {
        Add(certificate, 0);
        if (second is null) return;
        Add(second, 1);
        // Put the second pair first to avoid relying on the map's order.
        var map = new byte[1024];
        BinaryPrimitives.WriteUInt32LittleEndian(map.AsSpan(32), 0xA040);
        BinaryPrimitives.WriteUInt32LittleEndian(map.AsSpan(36), 0x8020);
        BinaryPrimitives.WriteUInt32LittleEndian(map.AsSpan(56), 0xA020);
        BinaryPrimitives.WriteUInt32LittleEndian(map.AsSpan(60), 0x8000);
        Files[0x2420] = map;
    }

    private void Add(byte[] certificate, int slot)
    {
        using var cert = SigningAsn.Certificate(certificate);
        using var rsa = cert.GetRSAPublicKey()!;
        var key = rsa.ExportParameters(false);
        var id = Attribute(0x102, Enumerable.Range(1 + slot * 20, 20).Select(i => (byte)i).ToArray());
        byte[] shared = [.. Number(0x100, 0), .. id, .. Attribute(0x120, key.Modulus!)];
        Files[(ushort)(0x2480 + slot)] = [.. Number(0, 2), .. shared, .. Number(0x121, 2048), .. Attribute(0x122, key.Exponent!),
                         .. Number(0x80000100, slot == 0 ? 0x8000u : 0x8020u)];
        Files[(ushort)(0x24A0 + slot)] = [.. Number(0, 3), .. shared, .. Attribute(0x108, [1]), .. Attribute(0x202, [0]),
                         .. Number(0x80000100, slot == 0 ? 0xA020u : 0xA040u)];
        byte[] leaf = [.. Number(0, 1), .. Attribute(0x11, certificate), .. Number(0x80, 0), .. id];
        // This EF requires two READ BINARY commands, even with a short fixture certificate.
        Files[(ushort)(0x24C0 + slot)] = [.. leaf, .. Attribute(0x80000001, new byte[2372 - 8 - leaf.Length])];
    }

    internal byte[] Directory()
    {
        var data = new byte[1500];
        void Entry(int offset, ushort file, string name, string folder = "pkcs11")
        {
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(offset), file);
            Encoding.ASCII.GetBytes(folder, data.AsSpan(offset + 2));
            Encoding.ASCII.GetBytes(name, data.AsSpan(offset + 12));
            var size = checked((ushort)Files[file].Length);
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(offset + 26), size);
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(offset + 28), size);
        }
        Entry(0, 0x2480, "pubk0001");
        Entry(30, 0x24A0, "prvk0001");
        Entry(60, 0x24C0, "cert0001");
        if (Files.ContainsKey(0x2481))
        {
            Entry(90, 0x24C1, "cert0002");
            Entry(120, 0x24A1, "prvk0002");
            Entry(150, 0x2481, "pubk0002");
        }
        if (Files.ContainsKey(0x2420)) Entry(180, 0x2420, "containermap", "internal");
        return data;
    }

    private static byte[] Attribute(uint type, byte[] value)
    {
        var data = new byte[8 + value.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(data, type);
        BinaryPrimitives.WriteInt32LittleEndian(data.AsSpan(4), value.Length);
        value.CopyTo(data, 8);
        return data;
    }

    private static byte[] Number(uint type, uint value)
    {
        var word = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(word, value);
        return Attribute(type, word);
    }
}

/// <summary>Independent token side of the synthetic AES profile. Accepts only the expected command sequence.</summary>
internal sealed class SimulatedEPass2003(TestIdentity identity, EPass2003Cipher cipher = EPass2003Cipher.Aes128) : ICardTransport
{
    private enum Phase { Probe, Initialize, Authenticate, Application, Reading, Challenge, Verified, Selected, Done }
    private Phase _phase;
    private byte[] _key = [], _counter = [], _expectedHost = [], _selected = [];

    internal const string Name = "Simulated ePass2003";
    public string ReaderName => Name;
    public bool IsLocalReader { get; set; }
    public byte[] Atr { get; set; } = cipher == EPass2003Cipher.Aes128
        ? Hex.Decode("3B9F958131FE9F006646530540081871DF000000000053") : EPass2003Card.TdeaAtr.ToArray();
    internal EPass2003Files Objects { get; set; } = new(identity.Certificate, identity.Second?.Certificate);
    internal List<int> ReadOffsets { get; } = [];
    internal List<ushort> SelectedFiles { get; } = [];
    internal int Transactions { get; private set; }
    internal bool Exclusive { get; private set; }
    internal int Unpowers { get; private set; }
    internal int Calls { get; private set; }
    internal int PinAttempts { get; private set; }
    internal int PinChallenges { get; private set; }
    internal ushort? SelectedHandle { get; private set; }
    internal int PowerCycles { get; private set; }
    internal bool Disposed { get; private set; }
    internal bool LosePinResponse { get; set; }
    internal bool BadSignature { get; set; }
    internal bool TamperMac { get; set; }
    internal string? TamperMacOn { get; set; }
    internal bool Blocked { get; set; }

    // Holder PIN change (TOK-18): remaining budget, fault injection and what reached the token.
    internal int UserPinRemaining { get; set; } = 3;
    /// <summary>0x6300 is what a real token answers: refused, with no count.</summary>
    public ushort WrongPinStatus { get; set; } = 0x63C2;
    internal ushort? ProbeStatus { get; set; }
    internal ushort? ChangeStatus { get; set; }
    internal bool LoseChangeBeforeMutation { get; set; }
    internal bool LoseChangeAfterMutation { get; set; }
    internal bool LosePostcheckRead { get; set; }
    internal string? ExpectedChangePayload { get; set; }
    internal int ProbeReads { get; private set; }
    internal int Mutations { get; private set; }
    internal List<string> ChangeCommands { get; } = [];

    public void BeginExclusive(bool required)
    {
        Assert.True(required);
        Assert.False(Exclusive);
        Assert.False(Disposed);
        Transactions++;
        Exclusive = true;
        _phase = Phase.Probe;
    }

    public void EndExclusive()
    {
        Assert.True(Exclusive);
        Exclusive = false;
    }

    public void EndExclusive(bool unpower)
    {
        if (unpower) Unpowers++;
        EndExclusive();
    }

    public void Dispose() => Disposed = true;
    public bool PowerCycle() { PowerCycles++; return false; }

    private byte[] Mac(byte[] message, byte[]? iv = null) =>
        iv is null ? EPass2003Crypto.Cryptogram(message, _key, cipher) : EPass2003Crypto.Mac(message, _key, iv, cipher);

    public byte[] Transmit(byte[] apdu)
    {
        Calls++;
        Assert.True(Exclusive);
        Assert.False(Disposed);
        switch (_phase)
        {
            case Phase.Probe:
                Assert.Equal(Hex.Decode("00CA018600"), apdu);
                _phase = Phase.Initialize;
                return Hex.Decode(cipher == EPass2003Cipher.Aes128 ? "80010181020000820100830200008401019000"
                    : "8001008102000082010083020000840101850A001122334455667788998601008701019000");
            case Phase.Initialize:
                Assert.Equal(Hex.Decode("8050000008"), apdu[..^8]);
                var host = apdu[^8..];
                var card = Hex.Decode("1020304050607080");
                byte[] input = [.. card[4..], .. host[..4], .. card[..4], .. host[4..]];
                _key = new byte[16];
                var block = EPass2003Crypto.BlockSize(cipher);
                for (var offset = 0; offset < 16; offset += block)
                    EPass2003Crypto.Crypt(input.AsSpan(offset, block), Hex.Decode("0102030405060708090A0B0C0D0E0F10"), cipher).CopyTo(_key, offset);
                byte[] start = [.. Hex.Decode("8482030010"), .. Mac([.. card, .. host])];
                var seed = Mac(start);
                _counter = [.. seed, .. new byte[EPass2003Crypto.BlockSize(cipher) - 8]];
                _expectedHost = [.. start, .. seed];
                _phase = Phase.Authenticate;
                return [.. new byte[12], .. card, .. Mac([.. host, .. card]), 0x90, 0];
            case Phase.Authenticate:
                Assert.Equal(_expectedHost, apdu);
                _phase = Phase.Application;
                return [0x90, 0];
            default:
                return ProtectedExchange(apdu);
        }
    }

    private byte[] ProtectedExchange(byte[] command)
    {
        var header = command[..4];
        var start = command[4] == 0 ? 7 : 5;
        var length = start == 7 ? BinaryPrimitives.ReadUInt16BigEndian(command.AsSpan(5)) : command[4];
        var end = start + length;
        var fields = command[start..(end - 10)];
        for (var i = _counter.Length - 1; i >= 0; i--)
            if (++_counter[i] != 0) break;
        var mac = Mac([.. Iso9797.Pad(header, EPass2003Crypto.BlockSize(cipher)), .. fields], _counter);
        Assert.Equal(SecureChannel.BuildTlv(0x8E, mac), command[(end - 10)..end]);

        var reader = new AsnReader(fields, AsnEncodingRules.DER);
        byte[] body = [], le = [];
        if (reader.HasData && reader.PeekTag().TagValue == 7)
        {
            var encrypted = reader.ReadOctetString(new Asn1Tag(TagClass.ContextSpecific, 7));
            Assert.Equal(1, encrypted[0]);
            var padded = EPass2003Crypto.Crypt(encrypted.AsSpan(1), _key, cipher, decrypt: true);
            body = Iso9797.Unpad(padded);
            Assert.Equal(padded, Iso9797.Pad(body, EPass2003Crypto.BlockSize(cipher)));
        }
        if (reader.HasData) le = reader.ReadOctetString(new Asn1Tag(TagClass.ContextSpecific, 0x17));
        reader.ThrowIfNotEmpty();
        var extended = length > 255 || le.Length == 2;
        Assert.Equal(extended, start == 7);
        byte[] outerLe = extended && le.Length == 1 ? [0, .. le] : le;
        Assert.Equal(outerLe, command[end..]);
        int? count = le.Length switch { 0 => null, 1 => le[0], 2 => BinaryPrimitives.ReadUInt16BigEndian(le),
                                        _ => throw new InvalidOperationException("Invalid Le") };
        var (plain, status) = Execute(Hex.Encode(header), body, count);
        byte[] sw = [(byte)(status >> 8), (byte)status];
        byte[] result = plain.Length == 0 ? [] : SecureChannel.BuildTlv(0x87,
            [1, .. EPass2003Crypto.Crypt(Iso9797.Pad(plain, EPass2003Crypto.BlockSize(cipher)), _key, cipher)]);
        byte[] reply = [.. result, .. SecureChannel.BuildTlv(0x99, sw)];
        var tag = Mac(reply, _counter);
        if (TamperMac || TamperMacOn == Hex.Encode(header)) tag[0] ^= 1;
        return [.. reply, .. SecureChannel.BuildTlv(0x8E, tag), .. sw];
    }

    private (byte[] Data, ushort Status) Execute(string header, byte[] body, int? le)
    {
        switch (_phase, header, le)
        {
            case (Phase.Application, "0CA40000", 0):
                Assert.Equal(Hex.Decode("2003"), body);
                _phase = Phase.Reading;
                return (Hex.Decode("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF"), 0x9000);
            case (Phase.Reading or Phase.Challenge or Phase.Verified, "0CA40000", 0):
                Assert.Equal(2, body.Length);
                if (LosePostcheckRead && Mutations > 0) throw new CardException(CardErrorKind.CardNotResponding, "Lost postcheck");
                var file = BinaryPrimitives.ReadUInt16BigEndian(body);
                SelectedFiles.Add(file);
                if (file == 0x9F00 && !Objects.Files.ContainsKey(file)) return ([], 0x6A82);
                _selected = file == 0x6F01 ? Objects.Directory() : Objects.Files[file];
                return ([0x6F, 0x16, 0x80, 2, (byte)(_selected.Length >> 8), (byte)_selected.Length,
                         .. Hex.Decode("820201008302"), .. body, .. Hex.Decode("86089096FF96FFFFFFFF")], 0x9000);
            case (Phase.Reading or Phase.Challenge or Phase.Verified, var read, > 0 and <= 0x738) when read.StartsWith("0CB0", StringComparison.Ordinal):
                Assert.Empty(body);
                var offset = Convert.ToInt32(read[4..], 16);
                ReadOffsets.Add(offset);
                return (_selected[offset..(offset + le.Value)], 0x9000);
            case (Phase.Reading or Phase.Challenge, "0C840000", 8):
                Assert.Empty(body);
                PinChallenges++;
                _phase = Phase.Challenge;
                return (Hex.Decode("0011223344556677"), 0x9000);
            case (Phase.Challenge, "0C820181", null) when body.Length == 0:
                // The no-data remaining probe spends no attempt.
                ProbeReads++;
                return ([], ProbeStatus ?? (ushort)(0x63C0 | UserPinRemaining));
            case (Phase.Verified, "8CE50401", null):
                Assert.Equal(25, body.Length);
                ChangeCommands.Add(Hex.Encode(body));
                if (ChangeStatus is { } refused) return ([], refused);
                if (LoseChangeBeforeMutation) throw new CardException(CardErrorKind.CardNotResponding, "Lost change");
                var maximum = Objects.Files[0x9F00][0];
                if (body[0] != (byte)(maximum << 4 | maximum) ||
                    ExpectedChangePayload is { } expected && expected != Hex.Encode(body)) return ([], 0x6A80);
                Mutations++;
                if (LoseChangeAfterMutation) throw new CardException(CardErrorKind.CardNotResponding, "Lost reply");
                return ([], 0x9000);
            case (Phase.Challenge, "0C820181", null):
                PinAttempts++;
                _phase = Phase.Done;
                if (LosePinResponse) throw new CardException(CardErrorKind.CardNotResponding, "Lost response");
                if (Blocked) return ([], 0x6983);
                // Independent response for the challenge and fictional PIN in spec/vectors/epass2003.json.
                if (!body.SequenceEqual(Hex.Decode("945DE9F70123B826"))) return ([], WrongPinStatus);
                _phase = Phase.Verified;
                return ([], 0x9000);
            case (Phase.Verified, "0C2241B8", null):
                Assert.Equal(Hex.Decode("8001848102"), body[..^2]);
                SelectedHandle = BinaryPrimitives.ReadUInt16BigEndian(body.AsSpan(^2));
                _phase = Phase.Selected;
                return ([], 0x9000);
            case (Phase.Selected, "0C2A8086", 0):
                Assert.Equal(256, body.Length);
                var info = body[(Array.IndexOf(body, (byte)0, 2) + 1)..];
                var alg = info.Length == 35 ? Hex.Decode("3021300906052B0E03021A05000414") :
                                               Hex.Decode("3031300D060960864801650304020105000420");
                Assert.Equal(alg.Length == 15 ? 35 : 51, info.Length);
                Assert.Equal(alg, info[..alg.Length]);
                byte[] prefix = [0, 1, .. Enumerable.Repeat((byte)0xFF, 253 - info.Length), 0];
                Assert.Equal(prefix, body[..^info.Length]);
                _phase = Phase.Done;
                var signer = SelectedHandle switch
                {
                    0xA020 => identity,
                    0xA040 when identity.Second != null => identity.Second,
                    _ => throw new InvalidOperationException("Unknown signing key handle"),
                };
                var signature = signer.Sign(info);
                if (BadSignature) signature[0] ^= 1;
                return (signature, 0x9000);
            default:
                throw new InvalidOperationException($"Unexpected {header} during {_phase}");
        }
    }
}
