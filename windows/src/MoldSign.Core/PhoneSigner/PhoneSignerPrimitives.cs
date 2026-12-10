using System.Numerics;
using System.Security.Cryptography;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// A P-256 private key used for key agreement only (spec/phone-signer.md §3). Public keys travel as
/// 33-byte compressed points; .NET has no codec for that form, so it is done here.
/// </summary>
public sealed class PhoneSignerEcKey : IDisposable
{
    private readonly ECDiffieHellman _key;

    private PhoneSignerEcKey(ECDiffieHellman key)
    {
        _key = key;
        var q = key.ExportParameters(includePrivateParameters: false).Q;
        PublicPoint = PhoneSignerPrimitives.Compress(q.X!, q.Y!);
    }

    /// <summary>Compressed point, 33 bytes.</summary>
    public byte[] PublicPoint { get; }

    public static PhoneSignerEcKey Create() => new(ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256));

    /// <summary>Reads what <see cref="Export"/> wrote.</summary>
    public static PhoneSignerEcKey Import(ReadOnlySpan<byte> pkcs8)
    {
        var key = ECDiffieHellman.Create();
        try
        {
            key.ImportPkcs8PrivateKey(pkcs8, out var read);
            if (read != pkcs8.Length || key.KeySize != 256) throw new CryptographicException("Not a P-256 key");
            return new PhoneSignerEcKey(key);
        }
        catch
        {
            key.Dispose();
            throw;
        }
    }

    /// <summary>PKCS#8, for the platform's protected storage. Never leaves the device.</summary>
    public byte[] Export() => _key.ExportPkcs8PrivateKey();

    /// <summary>A key from its 32-byte scalar and matching public point: the form of the golden vectors.</summary>
    internal static PhoneSignerEcKey FromScalar(byte[] scalar, byte[] publicPoint)
    {
        var (x, y) = PhoneSignerPrimitives.Decompress(publicPoint)
            ?? throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        return new PhoneSignerEcKey(ECDiffieHellman.Create(new ECParameters
        {
            Curve = ECCurve.NamedCurves.nistP256, D = scalar, Q = new ECPoint { X = x, Y = y },
        }));
    }

    /// <summary>Raw ECDH x coordinate (32 bytes), the form every platform library returns.</summary>
    public byte[] Agree(ReadOnlySpan<byte> peerPoint)
    {
        var (x, y) = PhoneSignerPrimitives.Decompress(peerPoint)
            ?? throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        try
        {
            using var peer = ECDiffieHellman.Create(new ECParameters
            {
                Curve = ECCurve.NamedCurves.nistP256, Q = new ECPoint { X = x, Y = y },
            });
            var secret = _key.DeriveRawSecretAgreement(peer.PublicKey);
            if (secret.Length == 32) return secret;
            var padded = new byte[32];
            secret.CopyTo(padded.AsSpan(32 - secret.Length));
            return padded;
        }
        catch (CryptographicException e)
        {
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.AuthenticationFailed, e);
        }
    }

    public void Dispose() => _key.Dispose();
}

/// <summary>
/// The primitives of the phone-signer link: P-256 points, SHA-256, HKDF-SHA256, HMAC-SHA256, AES-256-GCM.
/// <c>spec/vectors/phone-signer.json</c> holds this port to the same bytes as the Swift reference.
/// </summary>
public static class PhoneSignerPrimitives
{
    private static readonly BigInteger s_p = Unsigned("FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF");
    private static readonly BigInteger s_b = Unsigned("5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B");

    private static BigInteger Unsigned(string hex) => new(Convert.FromHexString(hex), isUnsigned: true, isBigEndian: true);

    /// <summary>True for a compressed point (33 bytes) on the curve.</summary>
    public static bool IsPoint(ReadOnlySpan<byte> compressed) => Decompress(compressed) is not null;

    internal static byte[] Compress(byte[] x, byte[] y)
    {
        var point = new byte[33];
        point[0] = (byte)(0x02 | (y[^1] & 1));
        x.CopyTo(point.AsSpan(33 - x.Length));
        return point;
    }

    /// <summary>
    /// Affine coordinates of a compressed point, or null when it is not on the curve. Only public values
    /// pass through here, so the variable-time arithmetic gives nothing away.
    /// </summary>
    internal static (byte[] X, byte[] Y)? Decompress(ReadOnlySpan<byte> compressed)
    {
        if (compressed.Length != 33 || (compressed[0] != 0x02 && compressed[0] != 0x03)) return null;
        var x = new BigInteger(compressed[1..], isUnsigned: true, isBigEndian: true);
        if (x >= s_p) return null;
        var square = (BigInteger.ModPow(x, 3, s_p) - 3 * x + s_b) % s_p;
        if (square.Sign < 0) square += s_p;
        var y = BigInteger.ModPow(square, (s_p + 1) / 4, s_p);   // p ≡ 3 (mod 4)
        if (y * y % s_p != square) return null;
        if (y.IsEven != (compressed[0] == 0x02)) y = s_p - y;
        return (compressed[1..].ToArray(), Fixed(y));
    }

    private static byte[] Fixed(BigInteger value)
    {
        var bytes = value.ToByteArray(isUnsigned: true, isBigEndian: true);
        if (bytes.Length == 32) return bytes;
        var padded = new byte[32];
        bytes.CopyTo(padded.AsSpan(32 - bytes.Length));
        return padded;
    }

    public static byte[] Sha256(ReadOnlySpan<byte> data) => SHA256.HashData(data);

    /// <summary>HKDF-SHA256 (RFC 5869), extract and expand.</summary>
    public static byte[] Hkdf(ReadOnlySpan<byte> material, ReadOnlySpan<byte> salt, ReadOnlySpan<byte> info, int count)
    {
        var output = new byte[count];
        HKDF.DeriveKey(HashAlgorithmName.SHA256, material, output, salt, info);
        return output;
    }

    public static byte[] Hmac(ReadOnlySpan<byte> key, ReadOnlySpan<byte> data) => HMACSHA256.HashData(key, data);

    /// <summary>AES-256-GCM; returns ciphertext ‖ tag (16 bytes).</summary>
    public static byte[] Seal(ReadOnlySpan<byte> plaintext, ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce,
                              ReadOnlySpan<byte> associatedData)
    {
        if (key.Length != 32 || nonce.Length != 12) throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var output = new byte[plaintext.Length + 16];
        using var gcm = new AesGcm(key, tagSizeInBytes: 16);
        gcm.Encrypt(nonce, plaintext, output.AsSpan(0, plaintext.Length), output.AsSpan(plaintext.Length), associatedData);
        return output;
    }

    /// <summary>Throws <see cref="PhoneSignerHandshakeFailure.AuthenticationFailed"/> when <paramref name="sealedBytes"/> does not open.</summary>
    public static byte[] Open(ReadOnlySpan<byte> sealedBytes, ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce,
                              ReadOnlySpan<byte> associatedData)
    {
        if (key.Length != 32 || nonce.Length != 12 || sealedBytes.Length < 16)
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.AuthenticationFailed);
        var output = new byte[sealedBytes.Length - 16];
        try
        {
            using var gcm = new AesGcm(key, tagSizeInBytes: 16);
            gcm.Decrypt(nonce, sealedBytes[..^16], sealedBytes[^16..], output, associatedData);
        }
        catch (CryptographicException e)
        {
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.AuthenticationFailed, e);
        }
        return output;
    }

    public static byte[] Random(int count) => RandomNumberGenerator.GetBytes(count);

    internal static byte[] Concat(params byte[][] parts)
    {
        var output = new byte[parts.Sum(part => part.Length)];
        var offset = 0;
        foreach (var part in parts)
        {
            part.CopyTo(output, offset);
            offset += part.Length;
        }
        return output;
    }
}
