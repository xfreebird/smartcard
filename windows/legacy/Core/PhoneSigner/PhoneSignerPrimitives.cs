using System.Security.Cryptography;
using Org.BouncyCastle.Asn1.Pkcs;
using Org.BouncyCastle.Asn1.X9;
using Org.BouncyCastle.Crypto.Agreement;
using Org.BouncyCastle.Crypto.Digests;
using Org.BouncyCastle.Crypto.Engines;
using Org.BouncyCastle.Crypto.Generators;
using Org.BouncyCastle.Crypto.Modes;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Math;
using Org.BouncyCastle.Pkcs;
using Org.BouncyCastle.Security;
using Org.BouncyCastle.Utilities;
using Point = Org.BouncyCastle.Math.EC.ECPoint;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// The legacy CLR cannot export raw ECDH or use compressed public keys. Use the
/// existing Bouncy Castle dependency on both targets so the vector host exercises
/// the exact same provider as the desktop executable.
/// </summary>
public sealed class PhoneSignerEcKey : IDisposable
{
    private ECPrivateKeyParameters? _private;
    private ECPrivateKeyParameters Key => _private ?? throw new ObjectDisposedException(nameof(PhoneSignerEcKey));
    private static readonly Org.BouncyCastle.Asn1.DerObjectIdentifier Curve = X9ObjectIdentifiers.Prime256v1;

    private PhoneSignerEcKey(ECPrivateKeyParameters key)
    {
        _private = key;
        PublicPoint = key.Parameters.G.Multiply(key.D).Normalize().GetEncoded(true);
    }

    public byte[] PublicPoint { get; }

    public static PhoneSignerEcKey Create()
    {
        var generator = new ECKeyPairGenerator();
        generator.Init(new ECKeyGenerationParameters(Curve, new SecureRandom()));
        return new PhoneSignerEcKey((ECPrivateKeyParameters)generator.GenerateKeyPair().Private);
    }

    public static PhoneSignerEcKey Import(ReadOnlySpan<byte> pkcs8)
    {
        var bytes = pkcs8.ToArray();
        try
        {
            var info = PrivateKeyInfo.GetInstance(bytes);
            if (!X9ObjectIdentifiers.IdECPublicKey.Equals(info.PrivateKeyAlgorithm.Algorithm)
                || !Curve.Equals(info.PrivateKeyAlgorithm.Parameters)
                || PrivateKeyFactory.CreateKey(info) is not ECPrivateKeyParameters key)
                throw new CryptographicException("Expected a P-256 identity key.");
            return new PhoneSignerEcKey(key);
        }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }

    public byte[] Export() => PrivateKeyInfoFactory.CreatePrivateKeyInfo(Key).GetDerEncoded();

    internal static PhoneSignerEcKey FromScalar(byte[] scalar, byte[] publicPoint)
    {
        var key = new PhoneSignerEcKey(new ECPrivateKeyParameters("EC", new BigInteger(1, scalar), Curve));
        if (!key.PublicPoint.AsSpan().SequenceEqual(publicPoint))
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        return key;
    }

    public byte[] Agree(ReadOnlySpan<byte> peerPoint)
    {
        var point = PhoneSignerPrimitives.Decode(peerPoint)
            ?? throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.Malformed);
        var agreement = new ECDHBasicAgreement();
        agreement.Init(Key);
        var secret = agreement.CalculateAgreement(new ECPublicKeyParameters("EC", point, Curve));
        return BigIntegers.AsUnsignedByteArray(32, secret);
    }

    public void Dispose() => _private = null;
}

public static class PhoneSignerPrimitives
{
    private static readonly X9ECParameters Curve = ECNamedCurveTable.GetByOid(X9ObjectIdentifiers.Prime256v1);

    internal static Point? Decode(ReadOnlySpan<byte> compressed)
    {
        if (compressed.Length != 33 || compressed[0] is not (2 or 3)) return null;
        try
        {
            var point = Curve.Curve.DecodePoint(compressed.ToArray()).Normalize();
            return !point.IsInfinity && point.IsValid() && compressed.SequenceEqual(point.GetEncoded(true)) ? point : null;
        }
        catch (Exception ex) when (ex is ArgumentException or ArithmeticException or InvalidOperationException) { return null; }
    }

    public static bool IsPoint(ReadOnlySpan<byte> compressed) => Decode(compressed) != null;

    internal static (byte[] X, byte[] Y)? Decompress(ReadOnlySpan<byte> compressed) =>
        Decode(compressed) is { } point ? (point.AffineXCoord.GetEncoded(), point.AffineYCoord.GetEncoded()) : null;

    internal static byte[] Compress(byte[] x, byte[] y) =>
        Curve.Curve.ValidatePoint(new BigInteger(1, x), new BigInteger(1, y)).GetEncoded(true);

    public static byte[] Sha256(ReadOnlySpan<byte> data) => SHA256.HashData(data);

    public static byte[] Hkdf(ReadOnlySpan<byte> material, ReadOnlySpan<byte> salt, ReadOnlySpan<byte> info, int count)
    {
        var input = material.ToArray();
        try
        {
            var kdf = new HkdfBytesGenerator(new Sha256Digest());
            kdf.Init(new HkdfParameters(input, salt.ToArray(), info.ToArray()));
            var output = new byte[count];
            kdf.GenerateBytes(output, 0, count);
            return output;
        }
        finally { CryptographicOperations.ZeroMemory(input); }
    }

    public static byte[] Hmac(ReadOnlySpan<byte> key, ReadOnlySpan<byte> data)
    {
        var material = key.ToArray();
        try
        {
            using var mac = new HMACSHA256(material);
            return mac.ComputeHash(data.ToArray());
        }
        finally { CryptographicOperations.ZeroMemory(material); }
    }

    public static byte[] Seal(ReadOnlySpan<byte> plaintext, ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce,
        ReadOnlySpan<byte> associatedData) => Transform(true, plaintext, key, nonce, associatedData);

    public static byte[] Open(ReadOnlySpan<byte> sealedBytes, ReadOnlySpan<byte> key, ReadOnlySpan<byte> nonce,
        ReadOnlySpan<byte> associatedData) => Transform(false, sealedBytes, key, nonce, associatedData);

    private static byte[] Transform(bool seal, ReadOnlySpan<byte> data, ReadOnlySpan<byte> key,
        ReadOnlySpan<byte> nonce, ReadOnlySpan<byte> aad)
    {
        if (key.Length != 32 || nonce.Length != 12 || (!seal && data.Length < 16))
            throw new PhoneSignerHandshakeException(seal ? PhoneSignerHandshakeFailure.Malformed
                : PhoneSignerHandshakeFailure.AuthenticationFailed);
        var material = key.ToArray();
        var input = data.ToArray();
        var output = new byte[seal ? data.Length + 16 : data.Length - 16];
        try
        {
            var cipher = new GcmBlockCipher(new AesEngine());
            cipher.Init(seal, new AeadParameters(new KeyParameter(material), 128, nonce.ToArray(), aad.ToArray()));
            var offset = cipher.ProcessBytes(input, 0, input.Length, output, 0);
            if (offset + cipher.DoFinal(output, offset) != output.Length) throw new CryptographicException();
            return output;
        }
        catch (Exception error)
        {
            CryptographicOperations.ZeroMemory(output);
            throw new PhoneSignerHandshakeException(PhoneSignerHandshakeFailure.AuthenticationFailed, error);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(material);
            CryptographicOperations.ZeroMemory(input);
        }
    }

    public static byte[] Random(int count) => RandomNumberGenerator.GetBytes(count);

    internal static byte[] Concat(params byte[][] parts)
    {
        var output = new byte[parts.Sum(p => p.Length)];
        int offset = 0;
        foreach (var part in parts)
        {
            part.CopyTo(output, offset);
            offset += part.Length;
        }
        return output;
    }
}
