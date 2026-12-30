using System.Buffers.Binary;
using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

internal enum EPass2003Cipher { Aes128, Tdea }

/// <summary>Exact ATR-bound AES/TDEA transport profiles. See docs/epass2003.md and the shared vectors.</summary>
internal static class EPass2003Crypto
{
    internal static byte[] Mac(ReadOnlySpan<byte> message, ReadOnlySpan<byte> key, ReadOnlySpan<byte> iv)
    {
        if (key.Length != 16 || iv.Length != 16 || message.Length >= 4096) throw Invalid();
        var blocks = AesPrimitives.EncryptCbc(key, iv, Iso9797.Pad(message));
        return blocks.AsSpan(^16..^8).ToArray();
    }

    internal static int BlockSize(EPass2003Cipher cipher) => cipher == EPass2003Cipher.Aes128 ? 16 : 8;

    internal static byte[] Crypt(ReadOnlySpan<byte> data, ReadOnlySpan<byte> key, EPass2003Cipher cipher, bool decrypt = false)
    {
        var block = BlockSize(cipher);
        if (key.Length != 16 || data.Length < block || data.Length > 4096 || data.Length % block != 0) throw Invalid();
        if (cipher == EPass2003Cipher.Aes128)
            return decrypt ? AesPrimitives.DecryptCbc(key, new byte[16], data) : AesPrimitives.EncryptCbc(key, new byte[16], data);
        byte[] expanded = [.. key, .. key[..8]];
        try
        {
#pragma warning disable S5547 // The legacy token transport protocol prescribes TDEA.
            using var engine = TripleDES.Create();
#pragma warning restore S5547
            engine.Key = expanded;
            return decrypt ? engine.DecryptCbc(data, new byte[8], PaddingMode.None)
                : engine.EncryptCbc(data, new byte[8], PaddingMode.None);
        }
        catch (Exception e) when (e is CryptographicException or NotSupportedException) { throw Invalid(); }
        finally { CryptographicOperations.ZeroMemory(expanded); }
    }

    internal static byte[] Cryptogram(ReadOnlySpan<byte> message, ReadOnlySpan<byte> key, EPass2003Cipher cipher)
    {
        var block = BlockSize(cipher);
        var encrypted = Crypt(Iso9797.Pad(message, block), key, cipher);
        return encrypted.AsSpan(encrypted.Length - block, 8).ToArray();
    }

    internal static byte[] Mac(ReadOnlySpan<byte> message, ReadOnlySpan<byte> key, ReadOnlySpan<byte> counter, EPass2003Cipher cipher)
    {
        if (key.Length != 16 || counter.Length != BlockSize(cipher)) throw Invalid();
        if (cipher == EPass2003Cipher.Aes128) return Mac(message, key, counter);
        var blocks = Iso9797.Pad(message, 8);
        for (var i = 0; i < 8; i++) blocks[i] ^= counter[i];
        var last = blocks.AsSpan(blocks.Length - 8, 8).ToArray();
        if (blocks.Length > 8)
        {
            var firstKey = key[..8].ToArray();
            try
            {
#pragma warning disable S5547 // ISO 9797-1 algorithm 3 uses single DES before its final TDEA block.
                using var chain = DES.Create();
#pragma warning restore S5547
                chain.Key = firstKey;
                var prior = chain.EncryptCbc(blocks.AsSpan(0, blocks.Length - 8), new byte[8], PaddingMode.None);
                for (var i = 0; i < 8; i++) last[i] ^= prior[prior.Length - 8 + i];
            }
            catch (Exception e) when (e is CryptographicException or NotSupportedException) { throw Invalid(); }
            finally { CryptographicOperations.ZeroMemory(firstKey); }
        }
        return Crypt(last, key, cipher);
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

    /// <summary>
    /// The 24-byte material the holder-change write (INS E5) carries for the new PIN: SHA-1 of the
    /// raw value plus its big-endian byte count. Wipe the result after use.
    /// </summary>
    internal static byte[] PinHash(string pin)
    {
        if (!EPass2003Card.IsValidPin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid ePass2003 PIN format.");
        var bytes = Encoding.ASCII.GetBytes(pin);
        var output = new byte[24];
        try
        {
#pragma warning disable S4790 // The ePass2003 holder-change write prescribes SHA-1 (docs/epass2003.md).
            SHA1.HashData(bytes, output);
#pragma warning restore S4790
            BinaryPrimitives.WriteInt32BigEndian(output.AsSpan(20), bytes.Length);
            return output;
        }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }
}

/// <summary>One transaction. Each command and its reply share a single counter value. Any error ends the session.</summary>
internal sealed class EPass2003Channel : IDisposable
{
    private readonly ICardTransport _transport;
    private readonly byte[] _key;
    private readonly byte[] _counter;
    private readonly EPass2003Cipher _cipher;
    private bool _ready;

    internal EPass2003Channel(ICardTransport transport)
    {
        if (!EPass2003Card.Matches(transport.Atr))
            throw new CardException(CardErrorKind.CardChanged, "The selected ePass2003 is no longer connected.");
        _transport = transport;
        var profile = transport.Transmit([0x00, 0xCA, 0x01, 0x86, 0]);
        _cipher = CipherFor(profile) ?? throw new CardException(CardErrorKind.UnsupportedToken, "Unsupported ePass2003 secure messaging profile.");
        if (EPass2003Card.IsAes(transport.Atr) != (_cipher == EPass2003Cipher.Aes128))
            throw new CardException(CardErrorKind.UnsupportedToken, "Unsupported ePass2003 secure messaging profile.");
        _counter = new byte[EPass2003Crypto.BlockSize(_cipher)];

        var host = RandomNumberGenerator.GetBytes(8);
        var response = transport.Transmit([0x80, 0x50, 0, 0, 8, .. host]);
        var (command, key) = Handshake(host, response, _cipher);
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

    internal static EPass2003Cipher? CipherFor(byte[] profile)
    {
        if (profile.Length < 19 || !profile.AsSpan(3, 2).SequenceEqual(Hex.Decode("8102")) ||
            !profile.AsSpan(7, 10).SequenceEqual(Hex.Decode("82010083020000840101")) || profile is not [.., 0x90, 0]) return null;
        if (profile.Length == 19 && profile.AsSpan(0, 3).SequenceEqual(Hex.Decode("800101"))) return EPass2003Cipher.Aes128;
        if (profile.Length == 37 && profile.AsSpan(0, 3).SequenceEqual(Hex.Decode("800100")) &&
            profile.AsSpan(17, 2).SequenceEqual(Hex.Decode("850A")) &&
            profile.AsSpan(29, 6).SequenceEqual(Hex.Decode("860100870101"))) return EPass2003Cipher.Tdea;
        return null;
    }

    internal static (byte[] Command, byte[] Key) Handshake(byte[] host, byte[] response, EPass2003Cipher cipher = EPass2003Cipher.Aes128)
    {
        if (host.Length != 8 || response.Length != 30 || response is not [.., 0x90, 0]) throw EPass2003Crypto.Invalid();
        var card = response.AsSpan(12, 8);
        // Public transport parameters. Card identity is separately bound to its signing certificate.
        ReadOnlySpan<byte> transportKey = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
        byte[] input = [.. card[4..], .. host.AsSpan(0, 4), .. card[..4], .. host.AsSpan(4)];
        var block = EPass2003Crypto.BlockSize(cipher);
        var key = new byte[16];
        for (var start = 0; start < 16; start += block)
            EPass2003Crypto.Crypt(input.AsSpan(start, block), transportKey, cipher).CopyTo(key, start);
        try
        {
            var expected = EPass2003Crypto.Cryptogram([.. host, .. card], key, cipher);
            if (!CryptographicOperations.FixedTimeEquals(expected, response.AsSpan(20, 8))) throw EPass2003Crypto.Invalid();
            byte[] command = [0x84, 0x82, 3, 0, 16, .. EPass2003Crypto.Cryptogram([.. card, .. host], key, cipher)];
            return ([.. command, .. EPass2003Crypto.Cryptogram(command, key, cipher)], key);
        }
        catch
        {
            CryptographicOperations.ZeroMemory(key);
            throw;
        }
    }

    /// <summary>
    /// Le is absent for external authentication and MSE, zero for SELECT and the RSA operation.
    /// <paramref name="cla"/> is 0x0C for ISO commands; the proprietary key write (INS E5) uses
    /// 0x8C, as captured. Empty data with no Le is the case-1 remaining probe.
    /// </summary>
    internal byte[] Send(byte ins, byte p1, byte p2, byte[]? data = null, ushort? le = null, byte cla = 0x0C)
    {
        if (!_ready) throw EPass2003Crypto.Invalid();
        _ready = false;
        for (var i = _counter.Length - 1; i >= 0; i--)
            if (++_counter[i] != 0) break;
        var command = Wrap([cla, ins, p1, p2], data ?? [], le, _key, _counter, _cipher);
        byte[] plain;
        try
        {
            plain = Unwrap(_transport.Transmit(command), _key, _counter, _cipher);
        }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus)
        {
            // Unwrap verifies the MAC and counter before reporting a card status, so an
            // authenticated refusal (e.g. the probe's 63Cx) leaves the session in sync.
            _ready = true;
            throw;
        }
        _ready = true;
        return plain;
    }

    internal static byte[] Wrap(byte[] header, byte[] data, ushort? le, byte[] key, byte[] counter, EPass2003Cipher cipher = EPass2003Cipher.Aes128)
    {
        // Empty data with no Le is the case-1 remaining probe; it carries only the authenticated header.
        if (header.Length != 4 || key.Length != 16 || counter.Length != EPass2003Crypto.BlockSize(cipher) || data.Length > 256)
            throw EPass2003Crypto.Invalid();
        byte[] objects = [], tail = [];
        if (data.Length != 0)
        {
            var padded = Iso9797.Pad(data, EPass2003Crypto.BlockSize(cipher));
            try
            {
                var encrypted = EPass2003Crypto.Crypt(padded, key, cipher);
                objects = SecureChannel.BuildTlv(0x87, [1, .. encrypted]);
            }
            finally { CryptographicOperations.ZeroMemory(padded); }
        }
        // DO97 encodes the original expected length, independently of the outer APDU format.
        if (le is { } length)
        {
            tail = length > 255 ? [(byte)(length >> 8), (byte)length] : [(byte)length];
            objects = [.. objects, .. SecureChannel.BuildTlv(0x97, tail)];
        }
        var tag = EPass2003Crypto.Mac([.. Iso9797.Pad(header, EPass2003Crypto.BlockSize(cipher)), .. objects], key, counter, cipher);
        objects = [.. objects, 0x8E, 8, .. tag];
        // ISO 7816 requires Lc and outer Le to use the same short/extended format.
        var extended = objects.Length > 255 || le > 255;
        byte[] lc = extended ? [0, (byte)(objects.Length >> 8), (byte)objects.Length] : [(byte)objects.Length];
        if (extended && tail.Length == 1) tail = [0, .. tail];
        return [.. header, .. lc, .. objects, .. tail];
    }

    internal static byte[] Unwrap(byte[] response, byte[] key, byte[] counter, EPass2003Cipher cipher = EPass2003Cipher.Aes128)
    {
        if (response.Length is < 16 or > 2048) throw EPass2003Crypto.Invalid();
        var tail = response.AsSpan(^16);
        if (tail[0] != 0x99 || tail[1] != 2 || tail[4] != 0x8E || tail[5] != 8 ||
            !tail[2..4].SequenceEqual(tail[14..])) throw EPass2003Crypto.Invalid();
        var expected = EPass2003Crypto.Mac(response.AsSpan(..^12), key, counter, cipher);
        if (!CryptographicOperations.FixedTimeEquals(expected, tail[6..14])) throw EPass2003Crypto.Invalid();

        var sw = BinaryPrimitives.ReadUInt16BigEndian(tail[2..]);
        var field = response.AsSpan(..^16);
        if (sw != 0x9000)
            throw new CardException(CardErrorKind.UnexpectedStatus, $"ePass2003 command failed ({sw:X4}).", sw);
        if (field.IsEmpty) return [];
        if (field[0] != 0x87 || !AsnDecoder.TryReadEncodedValue(field, AsnEncodingRules.DER, out _,
                out var start, out var length, out var consumed) || consumed != field.Length ||
            length < EPass2003Crypto.BlockSize(cipher) + 1 || (length - 1) % EPass2003Crypto.BlockSize(cipher) != 0 || field[start] != 1) throw EPass2003Crypto.Invalid();
        var plain = EPass2003Crypto.Crypt(field[(start + 1)..], key, cipher, decrypt: true);
        try
        {
            var end = plain.Length - 1;
            while (end >= 0 && plain[end] == 0) end--;
            if (end < 0 || plain[end] != 0x80 || plain.Length - end > EPass2003Crypto.BlockSize(cipher)) throw EPass2003Crypto.Invalid();
            return plain.AsSpan(0, end).ToArray();
        }
        finally { CryptographicOperations.ZeroMemory(plain); }
    }
}
