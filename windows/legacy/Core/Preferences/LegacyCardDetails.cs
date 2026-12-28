using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>
/// Display-only information from a single public signing certificate. The dates refer to
/// the certificate. No portrait, travel document, reader, signing capability or PIN is retained.
/// </summary>
public sealed class LegacyCardDetails
{
    internal const int MaximumCertificateBytes = 16 * 1024;
    private readonly byte[] _der;

    public static LegacyCardDetails FromDer(byte[] der)
    {
        ArgumentNullException.ThrowIfNull(der);
        if (der.Length is 0 or > MaximumCertificateBytes) throw Invalid();
        return new LegacyCardDetails((byte[])der.Clone());
    }

    private LegacyCardDetails(byte[] der)
    {
        if (!AsnDecoder.TryReadEncodedValue(der, AsnEncodingRules.DER, out var tag, out _, out _, out var length)
            || tag != Asn1Tag.Sequence || length != der.Length) throw Invalid();
        using var cert = SigningAsn.Certificate(der);
        if (!cert.RawDataMemory.Span.SequenceEqual(der)) throw Invalid();
        _der = der;
        Organization = CertificateOrganization.Read(cert.SubjectName);
        Holder = cert.GetNameInfo(X509NameType.SimpleName, false);
        (Surname, GivenNames) = NameParts(cert.SubjectName, Holder);
        Subject = cert.Subject;
        Issuer = cert.Issuer;
        IssuerName = cert.GetNameInfo(X509NameType.SimpleName, true);
        SerialNumber = cert.SerialNumber;
        Sha1 = cert.Thumbprint;
        Sha256 = Hex.Encode(SHA256.HashData(der));
        NotBefore = cert.NotBefore;
        NotAfter = cert.NotAfter;
    }

    public string Holder { get; }
    public string? Organization { get; }
    public string? OrganizationName => CertificateOrganization.Display(Organization);
    public string SigningHolder => string.Join(" · ", new[] { Holder, OrganizationName }.Where(x => !string.IsNullOrEmpty(x)));
    public string Surname { get; }
    public string GivenNames { get; }
    public string Subject { get; }
    public string Issuer { get; }
    public string IssuerName { get; }
    public string SerialNumber { get; }
    /// <summary>For comparison with the Windows certificate viewer only.</summary>
    public string Sha1 { get; }
    public string Sha256 { get; }
    public DateTime NotBefore { get; }
    public DateTime NotAfter { get; }
    public bool IsExpired => DateTime.UtcNow > NotAfter.ToUniversalTime();
    public bool IsNotYetValid => DateTime.UtcNow < NotBefore.ToUniversalTime();
    public byte[] ExportDer() => (byte[])_der.Clone();

    // Match CertificateSummary.NameParts. Read actual single-valued RDNs, since a
    // comma or an apparent attribute inside the displayed holder name is just text.
    private static (string Surname, string GivenNames) NameParts(X500DistinguishedName subject, string holder)
    {
        try
        {
            string? surname = null, given = null;
            var name = new AsnReader(subject.RawData, AsnEncodingRules.DER).ReadSequence();
            while (name.HasData)
            {
                var set = name.ReadSetOf();
                var pair = set.ReadSequence();
                if (set.HasData) continue;
                var oid = pair.ReadObjectIdentifier();
                if (oid is not ("2.5.4.4" or "2.5.4.42")) continue;
                var tag = pair.PeekTag();
                if (tag.TagClass != TagClass.Universal) continue;
                var value = pair.ReadCharacterString((UniversalTagNumber)tag.TagValue).Trim();
                pair.ThrowIfNotEmpty();
                if (oid == "2.5.4.4") surname ??= value;
                else given ??= value;
            }
            if (!string.IsNullOrEmpty(surname) || !string.IsNullOrEmpty(given))
                return (surname ?? "", given ?? "");
        }
        catch (Exception error) when (error is AsnContentException or ArgumentException)
        {
            // Unsupported optional name encoding. The certificate still has its display name.
        }
        holder = holder.Trim();
        var space = holder.IndexOf(' ');
        return space < 0 ? (holder, "") : (holder.Substring(0, space), holder.Substring(space + 1).Trim());
    }

    private static CryptographicException Invalid() => new("Expected one DER signing certificate.");
}
