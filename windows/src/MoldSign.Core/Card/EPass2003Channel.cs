using System.Buffers.Binary;
using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

/// <summary>Cryptographic operations specific to the 17-byte ePass2003 AES profile (docs/epass2003.md).</summary>
internal static class EPass2003Crypto
{
    internal static byte[] Mac(ReadOnlySpan<byte> message, ReadOnlySpan<byte> key, ReadOnlySpan<byte> iv)
    {
        if (key.Length != 16 || iv.Length != 16 || message.Length >= 4096) throw Invalid();
        var blocks = AesPrimitives.EncryptCbc(key, iv, Iso9797.Pad(message));
        return blocks.AsSpan(^16..^8).ToArray();
    }

    internal static CardException Invalid() =>
        new(CardErrorKind.SmOutOfSync, "Malformed or unauthenticated ePass2003 response.");

    /// <summary>The external-key method uses a single eight-byte challenge, never the PIN itself on the wire.</summary>
    internal static byte[] Answer(byte[] challenge, string pin)
    {
        if (challenge.Length != 8) throw Invalid();
        if (!EPass2003Card.IsValidPin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid ePass2003 PIN format.");
        var bytes = Encoding.ASCII.GetBytes(pin);
        var key = new byte[24];
        try
        {
#pragma warning disable S4790, S5547 // ePass2003 reference 1 requires SHA-1 and TDEA (docs/epass2003.md).
            SHA1.HashData(bytes, key);
            BinaryPrimitives.WriteInt32BigEndian(key.AsSpan(20), bytes.Length);
            using var cipher = TripleDES.Create();
#pragma warning restore S4790, S5547
            cipher.Key = key;
            return cipher.EncryptCbc(challenge, new byte[8], PaddingMode.None);
        }
        catch (Exception e) when (e is CryptographicException or NotSupportedException)
        {
            throw new CardException(CardErrorKind.UnexpectedResponse, "ePass2003 challenge response unavailable.");
        }
        finally
        {
            CryptographicOperations.ZeroMemory(bytes);
            CryptographicOperations.ZeroMemory(key);
        }
    }
}

/// <summary>One transaction. Each command and its reply share a single counter value. Any error ends the session.</summary>
internal sealed class EPass2003Channel : IDisposable
{
    private readonly ICardTransport _transport;
    private readonly byte[] _key;
    private readonly byte[] _counter = new byte[16];
    private bool _ready;

    internal EPass2003Channel(ICardTransport transport)
    {
        if (!EPass2003Card.Matches(transport.Atr))
            throw new CardException(CardErrorKind.CardChanged, "The selected ePass2003 is no longer connected.");
        _transport = transport;
        var profile = transport.Transmit([0x00, 0xCA, 0x01, 0x86, 0]);
        if (profile is not [0x80, 1, 1, 0x81, 2, _, _, 0x82, 1, 0, 0x83, 2, 0, 0, 0x84, 1, 1, 0x90, 0])
            throw new CardException(CardErrorKind.UnsupportedToken, "Unsupported ePass2003 secure messaging profile.");

        var host = RandomNumberGenerator.GetBytes(8);
        var response = transport.Transmit([0x80, 0x50, 0, 0, 8, .. host]);
        var (command, key) = Handshake(host, response);
        _key = key;
        try
        {
            if (transport.Transmit(command) is not [0x90, 0]) throw EPass2003Crypto.Invalid();
            command.AsSpan(^8).CopyTo(_counter);
            _ready = true;
        }
        finally
        {
            if (!_ready) Dispose();
        }
    }

    public void Dispose()
    {
        _ready = false;
        CryptographicOperations.ZeroMemory(_key);
        CryptographicOperations.ZeroMemory(_counter);
    }

    internal static (byte[] Command, byte[] Key) Handshake(byte[] host, byte[] response)
    {
        if (host.Length != 8 || response.Length != 30 || response is not [.., 0x90, 0]) throw EPass2003Crypto.Invalid();
        var card = response.AsSpan(12, 8);
        // Public transport parameters. Card identity is separately bound to its signing certificate.
        ReadOnlySpan<byte> transportKey = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
        byte[] input = [.. card[4..], .. host.AsSpan(0, 4), .. card[..4], .. host.AsSpan(4)];
        var iv = new byte[16];
        var key = AesPrimitives.EncryptCbc(transportKey, iv, input);
        try
        {
            var expected = EPass2003Crypto.Mac([.. host, .. card], key, iv);
            if (!CryptographicOperations.FixedTimeEquals(expected, response.AsSpan(20, 8))) throw EPass2003Crypto.Invalid();
            byte[] command = [0x84, 0x82, 3, 0, 16, .. EPass2003Crypto.Mac([.. card, .. host], key, iv)];
            return ([.. command, .. EPass2003Crypto.Mac(command, key, iv)], key);
        }
        catch
        {
            CryptographicOperations.ZeroMemory(key);
            throw;
        }
    }

    internal byte[] Send(byte ins, byte p1, byte p2, byte[]? data = null, ushort? le = null)
    {
        if (!_ready) throw EPass2003Crypto.Invalid();
        _ready = false;
        for (var i = _counter.Length - 1; i >= 0; i--)
            if (++_counter[i] != 0) break;
        var command = Wrap([0x0C, ins, p1, p2], data ?? [], le, _key, _counter);
        var plain = Unwrap(_transport.Transmit(command), _key, _counter);
        _ready = true;
        return plain;
    }

    internal static byte[] Wrap(byte[] header, byte[] data, ushort? le, byte[] key, byte[] counter)
    {
        if (header.Length != 4 || key.Length != 16 || counter.Length != 16 || data.Length > 256 ||
            (data.Length == 0 && le is null)) throw EPass2003Crypto.Invalid();
        byte[] objects = [], tail = [];
        if (data.Length != 0)
        {
            var padded = Iso9797.Pad(data);
            try
            {
                var encrypted = AesPrimitives.EncryptCbc(key, new byte[16], padded);
                objects = SecureChannel.BuildTlv(0x87, [1, .. encrypted]);
            }
            finally { CryptographicOperations.ZeroMemory(padded); }
        }
        // Absent for authentication and MSE, one zero byte for SELECT and the RSA operation.
        if (le is { } length)
        {
            tail = length > 255 ? [(byte)(length >> 8), (byte)length] : [(byte)length];
            objects = [.. objects, .. SecureChannel.BuildTlv(0x97, tail)];
        }
        var tag = EPass2003Crypto.Mac([.. Iso9797.Pad(header), .. objects], key, counter);
        objects = [.. objects, 0x8E, 8, .. tag];
        byte[] lc = objects.Length > 255 ? [0, (byte)(objects.Length >> 8), (byte)objects.Length] : [(byte)objects.Length];
        return [.. header, .. lc, .. objects, .. tail];
    }

    internal static byte[] Unwrap(byte[] response, byte[] key, byte[] counter)
    {
        if (response.Length is < 16 or > 2048) throw EPass2003Crypto.Invalid();
        var tail = response.AsSpan(^16);
        if (tail[0] != 0x99 || tail[1] != 2 || tail[4] != 0x8E || tail[5] != 8 ||
            !tail[2..4].SequenceEqual(tail[14..])) throw EPass2003Crypto.Invalid();
        var expected = EPass2003Crypto.Mac(response.AsSpan(..^12), key, counter);
        if (!CryptographicOperations.FixedTimeEquals(expected, tail[6..14])) throw EPass2003Crypto.Invalid();

        var sw = BinaryPrimitives.ReadUInt16BigEndian(tail[2..]);
        var field = response.AsSpan(..^16);
        if (sw != 0x9000)
            throw new CardException(CardErrorKind.UnexpectedStatus, $"ePass2003 command failed ({sw:X4}).", sw);
        if (field.IsEmpty) return [];
        if (field[0] != 0x87 || !AsnDecoder.TryReadEncodedValue(field, AsnEncodingRules.DER, out _,
                out var start, out var length, out var consumed) || consumed != field.Length ||
            length < 17 || (length - 1) % 16 != 0 || field[start] != 1) throw EPass2003Crypto.Invalid();
        var plain = AesPrimitives.DecryptCbc(key, new byte[16], field[(start + 1)..]);
        try
        {
            var end = plain.Length - 1;
            while (end >= 0 && plain[end] == 0) end--;
            if (end < 0 || plain[end] != 0x80 || plain.Length - end > 16) throw EPass2003Crypto.Invalid();
            return plain.AsSpan(0, end).ToArray();
        }
        finally { CryptographicOperations.ZeroMemory(plain); }
    }
}
