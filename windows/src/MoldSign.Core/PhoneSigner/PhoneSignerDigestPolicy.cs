using System.Security.Cryptography;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// The only inputs a phone hands to the card for a computer: a complete PKCS#1 DigestInfo for SHA-256, or
/// for SHA-1 (the portal still asks for it in XAdES). The computer applies the same rule before it asks.
/// </summary>
public static class PhoneSignerDigestPolicy
{
    private static ReadOnlySpan<byte> Sha1Prefix =>
        [0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14];

    public static HashAlgorithmName? Algorithm(ReadOnlySpan<byte> digestInfo)
    {
        if (digestInfo.Length == DigestInfo.Sha256Prefix.Length + 32 && digestInfo.StartsWith(DigestInfo.Sha256Prefix))
            return HashAlgorithmName.SHA256;
        if (digestInfo.Length == Sha1Prefix.Length + 20 && digestInfo.StartsWith(Sha1Prefix)) return HashAlgorithmName.SHA1;
        return null;
    }

    /// <summary>The bare hash inside an accepted DigestInfo.</summary>
    public static byte[]? Digest(ReadOnlySpan<byte> digestInfo) =>
        Algorithm(digestInfo) is { } algorithm ? digestInfo[^(algorithm == HashAlgorithmName.SHA1 ? 20 : 32)..].ToArray() : null;

    /// <summary>True when <paramref name="signature"/> is the certificate key's PKCS#1 v1.5 signature over <paramref name="digestInfo"/>.</summary>
    public static bool Verify(byte[] signature, byte[] digestInfo, byte[] certificateDer)
    {
        if (Algorithm(digestInfo) is not { } algorithm || Digest(digestInfo) is not { } digest) return false;
        try
        {
            using var certificate = SigningAsn.Certificate(certificateDer);
            using var rsa = System.Security.Cryptography.X509Certificates.RSACertificateExtensions.GetRSAPublicKey(certificate);
            return rsa is not null && rsa.VerifyHash(digest, signature, algorithm, RSASignaturePadding.Pkcs1);
        }
        catch (CryptographicException)
        {
            return false;
        }
    }
}
