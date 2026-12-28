using System.Formats.Asn1;
using System.Security.Cryptography.X509Certificates;
using System.Text.RegularExpressions;

namespace MoldSign.Core;

/// <summary>Public subject organization, with a separate display label. Never used to select a key.</summary>
public static class CertificateOrganization
{
    public static string? Read(X500DistinguishedName subject)
    {
        try
        {
            string? result = null;
            var name = new AsnReader(subject.RawData, AsnEncodingRules.DER).ReadSequence();
            while (name.HasData)
            {
                var set = name.ReadSetOf();
                while (set.HasData)
                {
                    var pair = set.ReadSequence();
                    var oid = pair.ReadObjectIdentifier();
                    if (oid != "2.5.4.10") continue;
                    var tag = pair.PeekTag();
                    if (tag.TagClass != TagClass.Universal) continue;
                    var value = pair.ReadCharacterString((UniversalTagNumber)tag.TagValue).Trim();
                    pair.ThrowIfNotEmpty();
                    if (value.Length != 0) result = value;
                }
            }
            return result;
        }
        catch (Exception error) when (error is AsnContentException or ArgumentException) { return null; }
    }

    public static string? Display(string? organization) => organization is null ? null :
        Regex.Replace(organization, @"\s+[0-9]{13}$", "", RegexOptions.None, TimeSpan.FromMilliseconds(100));
}
