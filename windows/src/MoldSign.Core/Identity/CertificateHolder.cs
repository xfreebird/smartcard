using System.Text;

namespace MoldSign.Core;

/// <summary>Consistency checks between a signing certificate and the holder named by a document.</summary>
public static class CertificateHolder
{
    /// <summary>
    /// The holder identifier in the certificate's subject (serialNumber, 2.5.4.5), distinct from the certificate's own
    /// serial number. Null unless the subject is complete and names exactly one. Never inferred from a rendered name:
    /// a comma in a common name can resemble another attribute.
    /// </summary>
    public static string? SubjectSerialNumber(ReadOnlyMemory<byte> certificateDer)
    {
        try
        {
            var tbs = new DerReader(certificateDer).Only(0x30).Child(0x30);
            if (tbs.Tag == 0xA0) tbs.Read(0xA0);
            tbs.Read(0x02);                                     // certificate serial number
            for (var i = 0; i < 3; i++) tbs.Read(0x30);         // signature algorithm, issuer, validity
            var subject = tbs.Child(0x30);
            string? found = null;
            while (!subject.Done)
            {
                var set = subject.Child(0x31);
                if (set.Done) return null;
                while (!set.Done)
                {
                    var pair = set.Child(0x30);
                    var oid = pair.Read(0x06).Span;
                    if (oid.IsEmpty || pair.Done) return null;
                    var tag = (byte)pair.Tag;
                    var value = pair.OnlyValue(tag).Span;
                    if (!oid.SequenceEqual((ReadOnlySpan<byte>)[0x55, 4, 5])) continue;
                    if (found is not null || Text(tag, value) is not { Length: > 0 } text) return null;
                    if (text.Any(c => c is < ' ' or > '~')) return null;
                    found = text;
                }
            }
            return found;
        }
        catch (Exception e) when (e is IdentityDocumentException or ArgumentException)
        {
            return null;
        }
    }

    /// <summary>A Moldovan personal number (IDNP): thirteen ASCII digits.</summary>
    public static bool IsPersonalNumber(string? value) => value is { Length: 13 } && value.All(char.IsAsciiDigit);

    private static string? Text(byte tag, ReadOnlySpan<byte> value) => tag switch
    {
        0x0C or 0x13 or 0x16 => new UTF8Encoding(false, true).GetString(value),
        0x1E => new UnicodeEncoding(bigEndian: true, byteOrderMark: false, throwOnInvalidBytes: true).GetString(value),
        0x1C => new UTF32Encoding(bigEndian: true, byteOrderMark: false, throwOnInvalidCharacters: true).GetString(value),
        _ => null,
    };
}
