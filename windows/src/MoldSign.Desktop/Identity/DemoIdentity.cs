using System.Security.Cryptography;
using System.Text;
using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// The made-up details behind the demo's fictional cards, with a drawn portrait. Nothing is read, unlocked or stored:
/// the document exists only while the demo shows it. The sample IDNP is deliberately nonnumeric.
/// </summary>
public static class DemoIdentity
{
    private const string ExpiryDate = "350513";

    /// <summary>Shared by the reader, phone preview and simulated signing results. No real DER or vault account.</summary>
    public static CertificateSummary Certificate(string? reader = null)
    {
        var second = reader?.EndsWith('2') == true;
        return new CertificateSummary
        {
            CommonName = second ? "RUSU ANA" : "POPESCU ION",
            Surname = second ? "RUSU" : "POPESCU", GivenName = second ? "ANA" : "ION",
            Subject = "CN=Fictional demonstration card", Issuer = "CN=Demo CA", IssuerName = "DEMO CA",
            NotBefore = new DateTimeOffset(2025, 1, 1, 0, 0, 0, TimeSpan.Zero),
            NotAfter = new DateTimeOffset(2030, 1, 1, 0, 0, 0, TimeSpan.Zero),
            SerialNumber = second ? "02" : "01", Sha1 = new string(second ? '2' : '1', 40), Der = [],
        };
    }

    /// <summary>The fictional document's last day (YYMMDD); null for any other certificate.</summary>
    public static string? ExpiryOf(CertificateSummary certificate) => Person(certificate) is null ? null : ExpiryDate;

    /// <summary>1 or 2: which fictional person a demo certificate names; null for any other certificate.</summary>
    public static int? Person(CertificateSummary certificate) =>
        certificate.Der.Length > 0 ? null : certificate.Sha1.Length == 40 && certificate.Sha1.All(c => c == certificate.Sha1[0])
            ? certificate.Sha1[0] switch { '1' => 1, '2' => 2, _ => null } : null;

    /// <param name="portrait">JPEG of the drawn portrait.</param>
    /// <exception cref="IdentityDocumentException">The portrait is not a JPEG the app accepts.</exception>
    public static IdentityDocument? Document(CertificateSummary certificate, byte[] portrait)
    {
        if (Person(certificate) is not { } person) return null;
        var sex = person == 1 ? "M" : "F";
        const string birth = "19900915";
        string[] fields = [$"EA00000{person}", certificate.Surname ?? "", certificate.GivenName ?? "", "MDA", "MDA", sex, birth[2..], ExpiryDate,
            "Chișinău", $"Strada Exemplu {person}, Chișinău", $"TEST-0{person}", certificate.CommonName, birth];
        // The layout of a saved copy, made for a certificate of one byte: the demo cards have none.
        byte[] binding = [(byte)person];
        using var copy = new MemoryStream();
        copy.Write([0x49, 0x44, 0x50, 1]);
        copy.Write(SHA256.HashData(binding));
        foreach (var field in fields)
        {
            var text = Encoding.UTF8.GetBytes(field);
            copy.WriteByte(checked((byte)text.Length));
            copy.Write(text);
        }
        copy.Write(portrait);
        copy.Write(SHA256.HashData(copy.ToArray()));
        return IdentityDocument.FromSavedPreview(copy.ToArray(), binding);
    }
}
