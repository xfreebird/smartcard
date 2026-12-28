namespace MoldSign.Core;

// The shared desktop controller only consumes these public fields of a certificate.
// This wrapper keeps the same shape while using the legacy strict DER decoder.
public sealed class CertificateSummary
{
    private readonly LegacyCardDetails _details;
    private CertificateSummary(LegacyCardDetails details) => _details = details;
    public static CertificateSummary FromDer(byte[] der) => new(LegacyCardDetails.FromDer(der));
    public string? Organization => _details.Organization;
    public string? OrganizationName => _details.OrganizationName;
    public string CommonName => _details.Holder;
    public string Subject => _details.Subject;
    public string Issuer => _details.Issuer;
    public string IssuerName => _details.IssuerName;
    public string Surname => _details.Surname;
    public string GivenName => _details.GivenNames;
    public DateTimeOffset NotBefore => _details.NotBefore;
    public DateTimeOffset NotAfter => _details.NotAfter;
    public string SerialNumber => _details.SerialNumber;
    public string Sha1 => _details.Sha1;
    public string Sha256 => _details.Sha256;
    public byte[] Der => _details.ExportDer();
}

public enum StatusLight { Idle, Reader, Ready, Busy, Error }

internal static class SavedCards
{
    // No local identity copies are imported by the phone signer. Require the
    // matching personal number even for a caller that supplies a local source.
    internal static bool MatchesLocalHolder(IdentityDocument document, byte[] certificate) =>
        document.MatchesSigningCertificate(certificate);

    // SHA-1 is used solely for removing the matching historical display entry.
    internal static string? CertificateId(byte[] der)
    {
        try { return LegacyCardDetails.FromDer(der).Sha1; }
        catch (System.Security.Cryptography.CryptographicException) { return null; }
    }
}
