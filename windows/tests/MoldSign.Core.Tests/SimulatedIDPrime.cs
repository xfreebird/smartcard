using System.Buffers.Binary;
using System.IO.Compression;
using System.Text;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Offline IDPrime fixture. Sparse slots, a reversed key map and compressed renewal certificate.</summary>
internal sealed class SimulatedIDPrime : ICardTransport
{
    internal const string UserPin = "0000", SignaturePin = "000000"; // Simulated roles only.
    internal const string Name = "Simulated SafeNet IDPrime";
    private readonly TestIdentity _identity;
    private readonly IDPrimeProfile _profile;
    private byte[]? _selected;
    private byte[]? _hash;
    private byte[]? _remaining;
    private byte[]? _pending;
    private bool _application;
    private bool _verified;
    private bool _sha1;
    public string ReaderName => Name;
    public bool IsLocalReader { get; set; }
    public byte[] Atr { get; set; }
    public bool UsesT0 { get; init; }
    internal int Case4Continuations { get; private set; }
    internal int HashCommands { get; private set; }
    internal bool RejectHashLength { get; init; }
    internal Dictionary<ushort, byte[]> Files { get; } = [];
    internal int Commands { get; private set; }
    internal int PinAttempts { get; private set; }
    internal int Transactions { get; private set; }
    internal int Unpowers { get; private set; }
    internal int Continuations { get; private set; }
    internal bool Exclusive { get; private set; }
    internal bool Disposed { get; private set; }
    internal byte? PinReference { get; private set; }
    internal byte? SelectedKey { get; private set; }
    internal bool LosePinAnswer { get; set; }
    internal bool Blocked { get; set; }
    internal bool BadEcho { get; set; }
    internal bool BadSignature { get; set; }
    internal bool RejectKey { get; set; }

    // Holder PIN change (TOK-18): the stored user value, its remaining budget and fault injection.
    internal string StoredUserPin { get; private set; } = UserPin;
    internal int UserPinRemaining { get; set; } = 3;
    internal byte[]? PinInfoReply { get; set; }
    internal byte[]? ChangeReply { get; set; }
    internal bool LoseChangeBeforeMutation { get; set; }
    internal bool LoseChangeAfterMutation { get; set; }
    internal bool LosePostcheckRead { get; set; }
    internal int StatusReads { get; private set; }
    internal int Mutations { get; private set; }
    internal List<string> ChangeCommands { get; } = [];

    internal SimulatedIDPrime(TestIdentity identity, IDPrimeProfile profile = IDPrimeProfile.Md940)
    {
        _identity = identity;
        _profile = profile;
        Atr = Hex.Decode(profile switch
        {
            IDPrimeProfile.Md930 => "3B7F96000080318065B0846160FB120FFD829000",
            IDPrimeProfile.Md930Plus => "3BFF9600008131FE4380318065B084A1B2C3120178829000AD",
            _ => "3BFF9600008131FE4380318065B085A1B2C3120FFE82900024",
        });
        var two = identity.Second is not null;
        Files[0x0204] = new byte[4 * 86];
        Files[0x0101] = new byte[64];
        Files[0x0101][0] = two ? (byte)2 : (byte)1;
        if (profile == IDPrimeProfile.Md940)
            Files[0x0005] = two ? [1, 0x74, 3, 0, 0, 0, 0, 3, 1, 0x39, 1, 0, 0, 0, 0, 1]
                               : [1, 0x39, 1, 0, 0, 0, 0, 1];
        Add(0, 1, 0x0240, identity, false);
        if (identity.Second is { } other) Add(1, 3, 0x0241, other, true);
    }

    private void Add(int index, int slot, ushort file, TestIdentity signer, bool compressed)
    {
        var container = Files[0x0204].AsSpan(slot * 86, 86);
        Encoding.Unicode.GetBytes($"TEST-CONTAINER-{slot}", container);
        container[80] = 1;
        BinaryPrimitives.WriteUInt16LittleEndian(container[(compressed ? 82 : 84)..], (ushort)signer.Key.KeySize);
        var row = Files[0x0101].AsSpan(1 + 21 * index, 21);
        BinaryPrimitives.WriteUInt16BigEndian(row, file);
        BinaryPrimitives.WriteUInt16BigEndian(row[2..], (ushort)signer.Certificate.Length);
        (compressed ? "ksc03"u8 : "kxc01"u8).CopyTo(row[4..]);
        "mscp"u8.CopyTo(row[12..]);
        Files[file] = compressed ? Compress(signer.Certificate) : signer.Certificate;
    }

    internal static byte[] Compress(byte[] der)
    {
        using var output = new MemoryStream();
        output.Write([1, 0, (byte)der.Length, (byte)(der.Length >> 8)]);
        using (var zip = new ZLibStream(output, CompressionLevel.Optimal, leaveOpen: true)) zip.Write(der);
        return output.ToArray();
    }

    public void BeginExclusive(bool required)
    {
        Assert.True(required);
        Assert.False(Disposed || Exclusive);
        Transactions++;
        Exclusive = true;
    }

    public void EndExclusive() => EndExclusive(false);

    public void EndExclusive(bool unpower)
    {
        Assert.True(Exclusive);
        if (unpower) Unpowers++;
        else Assert.False(_verified);
        _application = _verified = Exclusive = false;
        _selected = _hash = _remaining = _pending = null;
    }

    public void Dispose()
    {
        Assert.False(Exclusive);
        Disposed = true;
    }

    public byte[] Transmit(byte[] command)
    {
        Assert.True(Exclusive && !Disposed);
        Commands++;
        if (_pending is { } data)
        {
            Assert.Equal(new byte[] { 0, 0xC0, 0, 0, (byte)data.Length }, command);
            _pending = null;
            Case4Continuations++;
            return [.. data, 0x90, 0];
        }
        if (command.AsSpan().SequenceEqual(Hex.Decode("00A4040C0BA000000018800000000662")))
        {
            Assert.False(_verified);
            _application = true;
            return [0x90, 0];
        }
        if (command is [0, 0xA4, 0 or 8, 0, 2, var hi, var lo, ..])
        {
            Assert.Equal(UsesT0 ? 7 : 8, command.Length);
            if (!UsesT0) Assert.Equal(0, command[^1]);
            var file = (ushort)(hi << 8 | lo);
            var metadata = file is 0x0204 or 5 or 0x0101;
            Assert.Equal(metadata, command[2] == 8);
            if (metadata) Assert.True(_application);
            _application = false;
            if (!Files.TryGetValue(file, out _selected)) return [0x6A, 0x82];
            return Case4Reply([0x6F, 10, 0x62, 8, 0x83, 2, hi, lo, 0x80, 2,
                (byte)(_selected.Length >> 8), (byte)_selected.Length]);
        }
        if (command is [0, 0xB0, var high, var low, var count])
        {
            Assert.NotNull(_selected);
            return [.. _selected.AsSpan(high << 8 | low, count), 0x90, 0];
        }
        if (command is [0, 0xCB, 0, 0xFF, 5, ..])
        {
            Assert.True(_application);
            Assert.Equal(Hex.Decode(UsesT0 ? "00CB00FF05A003830111" : "00CB00FF05A00383011100"), command);
            StatusReads++;
            if (LosePostcheckRead && Mutations > 0) throw new IOException("Simulated lost postcheck");
            if (PinInfoReply is { } reply) return reply;
            byte[] content = [.. Hex.Decode("8301118C04F00000009C04F0000000"), 0xDF, 0x21, 4, (byte)UserPinRemaining, 0xFF, 0xA5, 0x40,
                .. Hex.Decode("DF2702FFFFDF280110")];
            return Case4Reply([0xA0, (byte)content.Length, .. content]);
        }
        if (command is [0, 0x24, 0, 0x11, 32, ..])
        {
            Assert.Equal(37, command.Length);
            Assert.False(_verified);
            ChangeCommands.Add(Hex.Encode(command));
            if (ChangeReply is { } reply) return reply;
            if (LoseChangeBeforeMutation) throw new IOException("Simulated lost change");
            if (!command.AsSpan(5, 16).SequenceEqual(Encoding.ASCII.GetBytes(StoredUserPin.PadRight(16, '\0'))))
                return --UserPinRemaining == 0 ? [0x69, 0x83] : [0x63, (byte)(0xC0 | UserPinRemaining)];
            StoredUserPin = Encoding.ASCII.GetString(command, 21, 16).TrimEnd('\0');
            Mutations++;
            if (LoseChangeAfterMutation) throw new IOException("Simulated lost reply");
            return [0x90, 0];
        }
        if (command is [0, 0x20, 0, 0x11 or 0x83, _, ..])
        {
            PinAttempts++;
            PinReference = command[3];
            if (LosePinAnswer) throw new IOException("Simulated disconnect");
            if (Blocked) return [0x69, 0x83];
            var pin = PinReference == 0x83 ? SignaturePin : StoredUserPin;
            var expected = _profile == IDPrimeProfile.Md940 ? pin.PadRight(16, '\0') : pin;
            if (command[4] != expected.Length || !command.AsSpan(5).SequenceEqual(Encoding.ASCII.GetBytes(expected)))
                return [0x63, 0xC2];
            _verified = true;
            return [0x90, 0];
        }
        Assert.True(_verified);
        if (command is [0, 0x22, 0x41, 0xB6, 6, 0x80, 1, 0x42 or 0x02, 0x84, 1, var key])
        {
            _sha1 = command[7] == 0x02;
            if (RejectKey) return [0x69, 0x85];
            SelectedKey = key;
            return [0x90, 0];
        }
        if (command is [0, 0x2A, 0x90, 0xA0, 34, 0x90, 32, ..])
        {
            Assert.False(_sha1);
            Assert.NotNull(SelectedKey);
            Assert.Equal(UsesT0 ? 39 : 40, command.Length);
            if (!UsesT0) Assert.Equal(32, command[^1]);
            HashCommands++;
            if (RejectHashLength) return [0x6C, 32];
            _hash = command[7..39];
            if (BadEcho) _hash[0] ^= 1;
            return Case4Reply(_hash);
        }
        if (command is [0, 0x2A, 0x90, 0xA0, 0x25, 0x90, 0x23, ..])
        {
            // SHA-1 takes the complete DigestInfo, SHA-256 the bare hash.
            Assert.True(_sha1);
            Assert.NotNull(SelectedKey);
            Assert.Equal(UsesT0 ? 42 : 43, command.Length);
            if (!UsesT0) Assert.Equal(0x23, command[^1]);
            HashCommands++;
            _hash = command[7..42];
            return Case4Reply(_hash);
        }
        if (command is [0, 0x2A, 0x9E, 0x9A, 0])
        {
            Assert.NotNull(_hash);
            var signer = (_profile, SelectedKey, PinReference) switch
            {
                (IDPrimeProfile.Md940, 0x39, 0x11) => _identity,
                (IDPrimeProfile.Md940, 0x74, 0x83) => _identity.Second!,
                (IDPrimeProfile.Md930 or IDPrimeProfile.Md930Plus, 0x12, 0x11) => _identity,
                (IDPrimeProfile.Md930, 0x17, 0x11) => _identity.Second!,
                (IDPrimeProfile.Md930Plus, 0x16, 0x11) => _identity.Second!,
                _ => throw new InvalidOperationException("Unexpected key or PIN reference"),
            };
            _remaining = signer.Sign(_sha1 ? _hash : DigestInfo.ForSha256Hash(_hash));
            if (BadSignature) _remaining[0] ^= 1;
            return Next();
        }
        if (command is [0, 0xC0, 0, 0, 128])
        {
            Continuations++;
            return Next();
        }
        throw new InvalidOperationException("Unexpected IDPrime command");
    }

    private byte[] Case4Reply(byte[] data)
    {
        if (!UsesT0) return [.. data, 0x90, 0];
        _pending = data;
        return [0x61, (byte)data.Length];
    }

    private byte[] Next()
    {
        Assert.NotNull(_remaining);
        var chunk = _remaining[..128];
        _remaining = _remaining[128..];
        return _remaining.Length == 0 ? [.. chunk, 0x90, 0] : [.. chunk, 0x61, 128];
    }
}
