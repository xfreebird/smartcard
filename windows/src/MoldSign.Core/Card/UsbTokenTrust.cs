using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>A read-only selection and a single, certificate-bound signing attempt.</summary>
internal interface IUsbSigningToken
{
    TokenFamily Family { get; }
    IReadOnlyList<byte[]> Certificates { get; }
#if !NETFRAMEWORK
    bool UsesSignaturePin(byte[] der) => false;
#endif
    byte[] Sign(byte[] digestInfo, string pin, byte[] expectedCertificate, Action ensureEnabled);
}

internal sealed class UsbTokenTrust(byte[] issuerDer, byte[] rootDer)
{
    private readonly byte[] _issuer = (byte[])issuerDer.Clone();
    private readonly byte[] _root = (byte[])rootDer.Clone();

    /// <summary>Offline chain and validity check against the pinned MDQSign path. No online revocation claim.</summary>
    internal bool IsEligible(byte[] certificate)
    {
        try
        {
            using var root = SigningAsn.Certificate(_root);
            using var issuer = SigningAsn.Certificate(_issuer);
            using var leaf = SigningAsn.Certificate(certificate);
#if !LEGACY
            using var chain = new X509Chain();
            chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
            chain.ChainPolicy.CustomTrustStore.Add(root);
            chain.ChainPolicy.ExtraStore.Add(issuer);
            chain.ChainPolicy.DisableCertificateDownloads = true;
            chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
#endif
            var now = DateTime.UtcNow;
            if (now < leaf.NotBefore.ToUniversalTime() || now > leaf.NotAfter.ToUniversalTime() ||
                leaf.Extensions.OfType<X509BasicConstraintsExtension>().Any(x => x.CertificateAuthority))
                return false;
#if LEGACY
            if (PinnedPath.Validate(certificate, _issuer, _root)) return true;
#else
            if (chain.Build(leaf) && chain.ChainElements.Count == 3 &&
                chain.ChainElements[1].Certificate.RawDataMemory.Span.SequenceEqual(_issuer) &&
                chain.ChainElements[2].Certificate.RawDataMemory.Span.SequenceEqual(_root)) return true;
#endif
            // A foreign credential can coexist with ours. A failed check for our own issuer is fatal.
            if (!leaf.IssuerName.RawData.AsSpan().SequenceEqual(issuer.SubjectName.RawData)) return false;
        }
        catch (CryptographicException) { /* Do not expose certificate details. */ }
        throw InvalidIdentity();
    }

    private static CardException InvalidIdentity() =>
        new(CardErrorKind.UnexpectedResponse, "Invalid MDQSign USB token certificate.");

    /// <summary>Only signing-capable RSA leaf keys supported by IDPrime and installed clients.</summary>
    internal static int SignatureSize(byte[] der, int expectedBits = 0)
    {
        try
        {
            using var certificate = SigningAsn.Certificate(der);
            if (!certificate.RawDataMemory.Span.SequenceEqual(der)) throw InvalidIdentity();
            if (certificate.Version != 3 || certificate.PublicKey.Oid.Value != "1.2.840.113549.1.1.1" ||
                !certificate.Extensions.OfType<X509KeyUsageExtension>().Any(u =>
                    (u.KeyUsages & (X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.NonRepudiation)) != 0))
                return 0;
            using var key = certificate.GetRSAPublicKey();
            if (key is null || key.KeySize is not (2048 or 3072 or 4096) ||
                key.ExportParameters(false).Exponent is not [1, 0, 1]) return 0;
            if (expectedBits != 0 && key.KeySize != expectedBits) throw InvalidIdentity();
            return key.KeySize / 8;
        }
        catch (Exception error) when (error is CryptographicException or ArgumentException) { throw InvalidIdentity(); }
    }

    internal static void ValidateDigestInfo(byte[] digestInfo, bool sha256Only = false)
    {
        var algorithm = PhoneSignerDigestPolicy.Algorithm(digestInfo);
        if (sha256Only && algorithm != HashAlgorithmName.SHA256)
            throw new CardException(CardErrorKind.Format, "This token requires a SHA-256 DigestInfo.");
        if (algorithm is null)
            throw new CardException(CardErrorKind.Format, "Expected a SHA-256 or SHA-1 DigestInfo.");
    }
}
