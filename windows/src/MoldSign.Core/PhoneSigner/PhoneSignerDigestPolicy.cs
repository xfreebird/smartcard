using System.Security.Cryptography;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// Complete DigestInfo envelopes on the paired link. RSA tokens and CEI have separate allow-lists.
/// </summary>
public static class PhoneSignerDigestPolicy
{
    private static ReadOnlySpan<byte> Sha1Prefix =>
        [0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14];

#if !LEGACY
    private static ReadOnlySpan<byte> Sha384Prefix =>
        [0x30, 0x41, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02, 0x05, 0x00, 0x04, 0x30];

    internal static bool IsCeiRequest(ReadOnlySpan<byte> info) =>
        info.Length == Sha384Prefix.Length + 48 && info.StartsWith(Sha384Prefix);

    internal static byte[] CeiRequest(byte[] digest) => digest.Length == 48
        ? [.. Sha384Prefix, .. digest] : throw new PhoneSignerException(PhoneSignerFailureCode.InvalidRequest);
#endif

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

    /// <summary>True when <paramref name="signature"/> is the certificate key's signature for <paramref name="digestInfo"/>.</summary>
    public static bool Verify(byte[] signature, byte[] digestInfo, byte[] certificateDer)
    {
#if !LEGACY
        if (IsCeiRequest(digestInfo))
        {
            try
            {
                using var cert = SigningAsn.Certificate(certificateDer);
                if (!RomanianCEIProfile.Issued(cert)) return false;
                using var key = System.Security.Cryptography.X509Certificates.ECDsaCertificateExtensions.GetECDsaPublicKey(cert);
                return key is not null && key.VerifyHash(digestInfo.AsSpan(Sha384Prefix.Length), signature,
                    DSASignatureFormat.Rfc3279DerSequence);
            }
            catch (CryptographicException) { return false; }
        }
#endif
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
