using System.Security.Cryptography;
using System.Text;
using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// The made-up details behind the demo's fictional cards, with a drawn portrait. Nothing is read, unlocked or stored:
/// the document exists only while the demo shows it. Its numbers cannot belong to anyone (IDNP 0…, document E0000000n).
/// </summary>
public static class DemoIdentity
{
    private const string ExpiryDate = "350101";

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
        var (sex, birth, place) = person == 1 ? ("M", "19900614", "CHIȘINĂU") : ("F", "19870322", "BĂLȚI");
        string[] fields = [$"E0000000{person}", certificate.Surname ?? "", certificate.GivenName ?? "", "MDA", "MDA", sex, birth[2..], ExpiryDate,
            place, "", $"000000000000{person}", certificate.CommonName, birth];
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
