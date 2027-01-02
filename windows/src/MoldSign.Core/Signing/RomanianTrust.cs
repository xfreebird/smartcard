#if !LEGACY
using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>
/// The two authorities that issue the certificates of the Romanian CEI, as published by the Ministry of Internal
/// Affairs (docs/18 lists where they come from and their digests). The files are the Swift core's: one copy for
/// every port. They say who issued a certificate. Revocation, the time of signing and qualified status are
/// separate questions. Port of the Swift <c>RomanianTrust</c>.
/// </summary>
internal static class RomanianTrust
{
    internal const string EcdsaSha384Oid = "1.2.840.10045.4.3.3";

    internal static byte[] Subordinate { get; } = Load("sub");
    internal static byte[] Root { get; } = Load("root");

    // The subordinate authority is the root's, and the root signs itself: checked once, never taken on trust.
    private static readonly Lazy<bool> s_chainHolds = new(() => Verifies(Subordinate, Root) && Verifies(Root, Root));

    private static byte[] Load(string name)
    {
        using var stream = typeof(RomanianTrust).Assembly.GetManifestResourceStream($"MoldSign.Core.Signing.Certificates.RO-CEI-{name}.der")
            ?? throw new InvalidOperationException("Missing public CA certificate");
        using var buffer = new MemoryStream();
        stream.CopyTo(buffer);
        return buffer.ToArray();
    }

    /// <summary>The issuer's name, and its P-384 signature over the certificate (ecdsa-with-SHA384 only).</summary>
    internal static bool Verifies(byte[] certificate, byte[] issuer)
    {
        if (certificate.Length > 4096) return false;
        try
        {
            var reader = new AsnReader(certificate, AsnEncodingRules.DER);
            var outer = reader.ReadSequence();
            reader.ThrowIfNotEmpty();
            var signed = outer.ReadEncodedValue();
            var algorithm = outer.ReadSequence();
            var signature = outer.ReadBitString(out var unusedBits);
            outer.ThrowIfNotEmpty();
            // The algorithm as these authorities write it: the identifier alone, with no parameters.
            if (algorithm.ReadObjectIdentifier() != EcdsaSha384Oid || algorithm.HasData || unusedBits != 0) return false;
            using var subject = X509CertificateLoader.LoadCertificate(certificate);
            using var authority = X509CertificateLoader.LoadCertificate(issuer);
            if (subject.IssuerName.RawData.Length == 0 ||
                !subject.IssuerName.RawData.AsSpan().SequenceEqual(authority.SubjectName.RawData) ||
                !RomanianCEIProfile.Issued(authority)) return false;
            using var key = authority.GetECDsaPublicKey();
            return key is not null && key.VerifyData(signed.Span, signature, HashAlgorithmName.SHA384, DSASignatureFormat.Rfc3279DerSequence);
        }
        catch (Exception error) when (error is AsnContentException or CryptographicException) { return false; }
    }

    /// <summary>Issued by the CEI subordinate authority, which the CEI root issued.</summary>
    internal static bool IsTrusted(byte[] leaf) => s_chainHolds.Value && Verifies(leaf, Subordinate);

    /// <summary>The certificates a signature carries next to its signer: the two authorities, when they issued it.</summary>
    internal static IReadOnlyList<byte[]> IssuersOf(byte[] leaf) => IsTrusted(leaf) ? [Subordinate, Root] : [];
}
#endif
