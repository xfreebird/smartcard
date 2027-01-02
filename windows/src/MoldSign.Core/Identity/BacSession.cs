using System.Buffers.Binary;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

/// <summary>ICAO Doc 9303-11 §9.7.2 / Appendix D. Only the standard-width TD1 document-number field is supported.</summary>
internal sealed class BacAccess : IDisposable
{
    public string Number { get; }
    public byte[] Seed { get; }

    private BacAccess(string number, byte[] seed) => (Number, Seed) = (number, seed);

    public static BacAccess? Create(string? number, string? birth, string? expiry)
    {
        if (number is not { Length: >= 1 and <= 9 } || !ValidDate(birth) || !ValidDate(expiry)) return null;
        var trimmed = number.TrimEnd('<');
        if (trimmed.Length == 0 || !trimmed.All(c => char.IsAsciiDigit(c) || char.IsAsciiLetterUpper(c))) return null;
        var information = new byte[24];
        var position = 0;
        foreach (var field in (string[])[trimmed.PadRight(9, '<'), birth!, expiry!])
        {
            var bytes = information.AsSpan(position, field.Length);
            Encoding.ASCII.GetBytes(field, bytes);
            information[position + field.Length] = IdentityDocument.Check(bytes);
            position += field.Length + 1;
        }
#pragma warning disable S4790 // ICAO 9303-11 BAC key derivation, see docs/01-card-protocol.md
        var digest = SHA1.HashData(information);
#pragma warning restore S4790
        var seed = digest.AsSpan(0, 16).ToArray();
        CryptographicOperations.ZeroMemory(information);
        CryptographicOperations.ZeroMemory(digest);
        return new BacAccess(trimmed, seed);
    }

    private static bool ValidDate(string? text)
    {
        if (text is not { Length: 6 } || !text.All(char.IsAsciiDigit)) return false;
        int Pair(int at) => (text[at] - '0') * 10 + text[at + 1] - '0';
        int year = Pair(0), month = Pair(2), day = Pair(4);
        ReadOnlySpan<int> days = [0, 31, year % 4 == 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        return month is >= 1 and <= 12 && day >= 1 && day <= days[month];
    }

    public void Dispose() => CryptographicOperations.ZeroMemory(Seed);
}

/// <summary>BAC's prescribed two-key TDEA and ISO 9797-1 algorithm 3 are local to this protocol.</summary>
internal sealed class BacKeys : IDisposable
{
#pragma warning disable S5547 // ICAO 9303-11 BAC TDEA and retail MAC, see docs/01-card-protocol.md
    private readonly TripleDES _encryption = TripleDES.Create(), _mac = TripleDES.Create();
    /// <summary>K1 of the MAC key alone: the CBC over every block before the last.</summary>
    private readonly DES _macChain = DES.Create();
#pragma warning restore S5547

    public BacKeys(ReadOnlySpan<byte> seed)
    {
        byte[] encryption = Derive(seed, 1), mac = Derive(seed, 2), chain = mac.AsSpan(0, 8).ToArray();
        try
        {
            _encryption.Key = encryption;
            _mac.Key = mac;
            _macChain.Key = chain;
        }
        catch (CryptographicException)
        {
            // .NET refuses the handful of weak DES keys.
            Dispose();
            throw new TravelDocumentException(TravelDocumentFailure.InvalidResponse);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(encryption);
            CryptographicOperations.ZeroMemory(mac);
            CryptographicOperations.ZeroMemory(chain);
        }
    }

    private static byte[] Derive(ReadOnlySpan<byte> seed, byte counter)
    {
        byte[] input = [.. seed, 0, 0, 0, counter];
#pragma warning disable S4790 // ICAO 9303-11 BAC key derivation, see docs/01-card-protocol.md
        var digest = SHA1.HashData(input);
#pragma warning restore S4790
        var key = new byte[24];
        // Adjust odd parity for each DES component and expand K1 || K2 to K1 || K2 || K1.
        for (var i = 0; i < key.Length; i++)
        {
            var b = digest[i % 16];
            key[i] = BitOperations.PopCount(b) % 2 == 0 ? (byte)(b ^ 1) : b;
        }
        CryptographicOperations.ZeroMemory(input);
        CryptographicOperations.ZeroMemory(digest);
        return key;
    }

    private static byte[] Encrypt(SymmetricAlgorithm cipher, ReadOnlySpan<byte> data) => cipher.EncryptCbc(data, new byte[8], PaddingMode.None);

    public byte[] Encrypt(ReadOnlySpan<byte> plaintext) => Encrypt(_encryption, plaintext);

    public byte[] Decrypt(ReadOnlySpan<byte> ciphertext) => _encryption.DecryptCbc(ciphertext, new byte[8], PaddingMode.None);

    public byte[] Tag(ReadOnlySpan<byte> message)
    {
        var padded = Iso9797.Pad(message, 8);
        var last = padded.AsSpan(padded.Length - 8);
        if (padded.Length > 8)
        {
            var prior = Encrypt(_macChain, padded.AsSpan(0, padded.Length - 8));
            for (var i = 0; i < 8; i++) last[i] ^= prior[prior.Length - 8 + i];
        }
        return Encrypt(_mac, last);
    }

    public bool Authentic(ReadOnlySpan<byte> bytes, ReadOnlySpan<byte> tag) => CryptographicOperations.FixedTimeEquals(Tag(bytes), tag);

    public void Dispose()
    {
        _encryption.Dispose();
        _mac.Dispose();
        _macChain.Dispose();
    }
}

internal enum BacFile : byte
{
    MachineReadableZone = 1,
    Face = 2,
    Handwriting = 7,
    PersonalDetails = 11,
    SecurityObject = 29,
}

/// <summary>One read-only BAC session. The terminal randomness is a parameter for the ICAO worked example.</summary>
internal sealed class BacSession : IDisposable
{
    private const int FaceLimit = 256 * 1024;

    private readonly ICardTransport _transport;
    private readonly BacKeys _keys;
    private readonly CancellationToken _cancellation;
    private ulong _counter;

    private BacSession(ICardTransport transport, BacKeys keys, ulong counter, CancellationToken cancellation) =>
        (_transport, _keys, _counter, _cancellation) = (transport, keys, counter, cancellation);

    public void Dispose() => _keys.Dispose();

    private static TravelDocumentException Fail(TravelDocumentFailure failure) => new(failure);

    private static bool Succeeded(byte[] reply) => reply is [.., 0x90, 0x00];

    public static BacSession Open(ICardTransport transport, BacAccess access, byte[] random, CancellationToken cancellation = default)
    {
        if (random.Length != 24) throw Fail(TravelDocumentFailure.InvalidInput);
        var selected = Exchange(transport, [0x00, 0xA4, 0x04, 0x0C, 0x07, 0xA0, 0x00, 0x00, 0x02, 0x47, 0x10, 0x01], cancellation);
        if (selected.Length != 2 || !Succeeded(selected)) throw Fail(TravelDocumentFailure.ApplicationUnavailable);
        var challenge = Exchange(transport, [0x00, 0x84, 0x00, 0x00, 0x08], cancellation);
        if (challenge.Length != 10 || !Succeeded(challenge)) throw Fail(TravelDocumentFailure.AuthenticationFailed);
        ReadOnlySpan<byte> cardNonce = challenge.AsSpan(0, 8), terminalNonce = random.AsSpan(0, 8), terminalSecret = random.AsSpan(8);

        using var accessKeys = new BacKeys(access.Seed);
        byte[] request = [.. terminalNonce, .. cardNonce, .. terminalSecret], plain = [], seed = new byte[16];
        try
        {
            var encrypted = accessKeys.Encrypt(request);
            var reply = Exchange(transport, [0x00, 0x82, 0x00, 0x00, 40, .. encrypted, .. accessKeys.Tag(encrypted), 40], cancellation);
            if (reply.Length != 42 || !Succeeded(reply) || !accessKeys.Authentic(reply.AsSpan(0, 32), reply.AsSpan(32, 8)))
                throw Fail(TravelDocumentFailure.AuthenticationFailed);
            plain = accessKeys.Decrypt(reply.AsSpan(0, 32));
            if (!plain.AsSpan(0, 8).SequenceEqual(cardNonce) || !plain.AsSpan(8, 8).SequenceEqual(terminalNonce))
                throw Fail(TravelDocumentFailure.AuthenticationFailed);
            for (var i = 0; i < 16; i++) seed[i] = (byte)(terminalSecret[i] ^ plain[16 + i]);
            var counter = (ulong)BinaryPrimitives.ReadUInt32BigEndian(cardNonce[4..]) << 32 | BinaryPrimitives.ReadUInt32BigEndian(terminalNonce[4..]);
            return new BacSession(transport, new BacKeys(seed), counter, cancellation);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(request);
            CryptographicOperations.ZeroMemory(plain);
            CryptographicOperations.ZeroMemory(seed);
        }
    }

    private static byte[] Exchange(ICardTransport transport, byte[] command, CancellationToken cancellation)
    {
        byte[] data = [];
        // GET RESPONSE continues the original command on transports that split a short APDU.
        for (var i = 0; i < 4; i++)
        {
            cancellation.ThrowIfCancellationRequested();
            byte[] reply;
            try
            {
                reply = transport.Transmit(command);
            }
            catch (Exception e) when (e is not OperationCanceledException)
            {
                cancellation.ThrowIfCancellationRequested();
                throw Fail(TravelDocumentFailure.ConnectionLost);
            }
            cancellation.ThrowIfCancellationRequested();
            if (reply.Length < 2 || reply.Length > 258 - data.Length) throw Fail(TravelDocumentFailure.InvalidResponse);
            if (reply[^2] != 0x61) return [.. data, .. reply];
            data = [.. data, .. reply.AsSpan(0, reply.Length - 2)];
            command = [0x00, 0xC0, 0x00, 0x00, reply[^1]];
        }
        throw Fail(TravelDocumentFailure.InvalidResponse);
    }

    private byte[] NextCounter()
    {
        _counter++;
        var bytes = new byte[8];
        BinaryPrimitives.WriteUInt64BigEndian(bytes, _counter);
        return bytes;
    }

    /// <summary>Short objects only: a command never carries more than one short APDU.</summary>
    private static byte[] Tlv(byte tag, ReadOnlySpan<byte> content) =>
        content.Length < 0x80 ? [tag, (byte)content.Length, .. content] : [tag, 0x81, checked((byte)content.Length), .. content];

    private (byte[] Data, ushort Status) Send(byte ins, int parameters, byte[]? data = null, int? le = null)
    {
        byte[] header = [0x0C, ins, (byte)(parameters >> 8), (byte)parameters];
        byte[] objects = [];
        var odd = ins % 2 != 0;
        if (data is not null)
        {
            var cipher = _keys.Encrypt(Iso9797.Pad(data, 8));
            objects = odd ? Tlv(0x85, cipher) : Tlv(0x87, [1, .. cipher]);
        }
        if (le is { } expected) objects = [.. objects, .. Tlv(0x97, [(byte)expected])];
        byte[] authenticated = [.. NextCounter(), .. Iso9797.Pad(header, 8), .. objects];
        objects = [.. objects, .. Tlv(0x8E, _keys.Tag(authenticated))];
        return Unwrap(Exchange(_transport, [.. header, (byte)objects.Length, .. objects, 0x00], _cancellation), odd);
    }

    private (byte[] Data, ushort Status) Unwrap(byte[] reply, bool odd)
    {
        // The authenticated status and MAC must be the final two objects, in order.
        var counter = NextCounter();
        if (reply.Length < 16) throw Fail(TravelDocumentFailure.InvalidResponse);
        ReadOnlySpan<byte> body = reply.AsSpan(0, reply.Length - 2);
        var offset = body.Length - 14;
        if (body[offset] != 0x99 || body[offset + 1] != 2 || body[offset + 4] != 0x8E || body[offset + 5] != 8
            || !_keys.Authentic([.. counter, .. body[..(offset + 4)]], body[^8..])) throw Fail(TravelDocumentFailure.InvalidResponse);
        var status = body.Slice(offset + 2, 2);
        if (!Succeeded(reply) && !reply.AsSpan(reply.Length - 2).SequenceEqual(status)) throw Fail(TravelDocumentFailure.InvalidResponse);
        var sw = BinaryPrimitives.ReadUInt16BigEndian(status);
        if (offset == 0) return ([], sw);
        var item = Element(body);
        if (item.End != offset || item.Tag != (odd ? 0x85 : 0x87)) throw Fail(TravelDocumentFailure.InvalidResponse);
        var ciphertext = body[item.ContentStart..item.End];
        if (!odd)
        {
            if (ciphertext.IsEmpty || ciphertext[0] != 1) throw Fail(TravelDocumentFailure.InvalidResponse);
            ciphertext = ciphertext[1..];
        }
        if (ciphertext.IsEmpty || ciphertext.Length % 8 != 0) throw Fail(TravelDocumentFailure.InvalidResponse);
        var plain = _keys.Decrypt(ciphertext);
        var end = plain.AsSpan().LastIndexOfAnyExcept((byte)0);
        if (end < 0 || plain[end] != 0x80 || end + 1 <= ciphertext.Length - 8) throw Fail(TravelDocumentFailure.InvalidResponse);
        var content = plain.AsSpan(0, end).ToArray();
        CryptographicOperations.ZeroMemory(plain);
        return (content, sw);
    }

    private static DerElement Element(ReadOnlySpan<byte> data)
    {
        try
        {
            return DerElement.At(data, 0);
        }
        catch (IdentityDocumentException)
        {
            throw Fail(TravelDocumentFailure.InvalidResponse);
        }
    }

    private static (int Limit, byte Tag) Rules(BacFile file) => file switch
    {
        BacFile.MachineReadableZone => (1024, 0x61),
        BacFile.Face => (FaceLimit, 0x75),
        BacFile.Handwriting => (FaceLimit, 0x67),
        BacFile.PersonalDetails => (16 * 1024, 0x6B),
        _ => (64 * 1024, 0x77),
    };

    /// <summary>The whole file, or null when the card says, authenticated, that it has no DG11.</summary>
    public byte[]? File(BacFile file) => ReadFile(file, Send);

    internal delegate (byte[] Data, ushort Status) FileCommand(byte ins, int parameters, byte[]? data = null, int? le = null);

    internal static byte[]? ReadFile(BacFile file, FileCommand Send)
    {
        var (selection, sw) = Send(0xA4, 0x020C, [1, (byte)file]);
        if (selection.Length != 0) throw Fail(TravelDocumentFailure.InvalidResponse);
        if (file is BacFile.PersonalDetails or BacFile.Handwriting && sw == 0x6A82) return null;
        if (sw != 0x9000) throw Fail(TravelDocumentFailure.FileUnavailable);
        var (limit, tag) = Rules(file);
        var start = ReadBinary(0, 4, Send);
        if (start[1] == 0x83) start = [.. start, .. ReadBinary(4, 1, Send)];
        int header, size;
        try
        {
            (header, size) = DerElement.Header(start, 0);
        }
        catch (IdentityDocumentException)
        {
            throw Fail(TravelDocumentFailure.InvalidDocument);
        }
        // The length is bounded before anything is allocated for it.
        if (start[0] != tag || size == 0 || header + size < start.Length || header + size > limit)
            throw Fail(TravelDocumentFailure.InvalidDocument);
        var value = new byte[header + size];
        start.CopyTo(value, 0);
        for (var position = start.Length; position < value.Length;)
        {
            var part = ReadBinary(position, Math.Min(216, value.Length - position), Send);
            part.CopyTo(value, position);
            position += part.Length;
            CryptographicOperations.ZeroMemory(part);
        }
        return value;
    }

    /// <summary>ICAO Doc 9303-10 §3.6.6. B0 has 15 offset bits. B1 uses DO54 for the offset and DO53 for the reply.</summary>
    internal byte[] ReadBinary(int offset, int count) => ReadBinary(offset, count, Send);

    private static byte[] ReadBinary(int offset, int count, FileCommand Send)
    {
        if (offset is < 0 or >= FaceLimit || count is < 1 or > 216) throw Fail(TravelDocumentFailure.InvalidInput);
        if (offset < 0x8000)
        {
            var (data, sw) = Send(0xB0, offset, le: count);
            return sw == 0x9000 && data.Length == count ? data : throw Fail(TravelDocumentFailure.InvalidResponse);
        }
        byte[] position = offset >= 0x10000
            ? [(byte)(offset >> 16), (byte)(offset >> 8), (byte)offset]
            : [(byte)(offset >> 8), (byte)offset];
        var (wrapped, status) = Send(0xB1, 0, Tlv(0x54, position), count + (count < 128 ? 2 : 3));
        if (status != 0x9000) throw Fail(TravelDocumentFailure.InvalidResponse);
        var value = Element(wrapped);
        return value.Tag == 0x53 && value.Length == count && value.End == wrapped.Length
            ? wrapped.AsSpan(value.ContentStart, value.Length).ToArray()
            : throw Fail(TravelDocumentFailure.InvalidResponse);
    }
}
