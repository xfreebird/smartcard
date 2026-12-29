using System.Formats.Asn1;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Xml;

namespace MoldSign.Core;

/// <summary>Accept document bytes and an exact certificate selector. Reject paths and ignore any submitted PIN.</summary>
internal sealed record BridgePayload(byte[] Data, LegacySigningOptions Options, byte[]? Certificate,
    string? CertificateId, string? CertificateSha256 = null, string XadesAlgorithm = "SHA-256")
{
    internal bool HasPinField { get; init; }
    internal bool CanonicalMpassJson { get; init; }
    internal string WireContentType { get; init; } = "";
    internal string WirePackaging { get; init; } = "";
    internal string WireFormat { get; init; } = "";
    internal string WireAlgorithm { get; init; } = "";
    private const int BodyLimit = 64 * 1024 * 1024;
    private const string Policy = "1.2.498.3.32.1.1";

    internal LegacyCertificate Select(IReadOnlyList<LegacyCertificate> cards, bool allowMpassSac = false)
    {
        // Every supplied selector must agree. The vendor's SHA-1 ID can only confirm
        // an already unique choice, never resolve a duplicate or select on its own.
        if (Certificate is null && CertificateSha256 is null) throw Invalid();
        var matches = cards.Where(card =>
            (Certificate is null || card.MatchesDer(Certificate)) &&
            (CertificateSha256 is null || card.Sha256.Equals(CertificateSha256, StringComparison.OrdinalIgnoreCase)))
            .Take(2).ToArray();
        if (matches.Length != 1 || (CertificateId != null &&
            !matches[0].Details.Sha1.Equals(CertificateId, StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Select an available signing certificate.");
        if (matches[0].Family is not (null or TokenFamily.EPass2003) && XadesAlgorithm != "SHA-256" &&
            !(allowMpassSac && matches[0].Family == TokenFamily.IdPrime && !matches[0].UsesSignaturePin))
            throw new InvalidDataException("This token requires SHA-256.");
        return matches[0];
    }

    internal static BridgePayload Parse(byte[] body, string contentType)
    {
        if (body.Length is 0 or > BodyLimit) throw Invalid();
        var xml = contentType.Split(';')[0].Trim().ToLowerInvariant() switch
        {
            "application/json" or "text/json" => false,
            "application/xml" or "text/xml" => true,
            _ => throw Invalid()
        };
        try
        {
            using var input = new MemoryStream(body, writable: false);
            using XmlReader reader = xml
                ? XmlReader.Create(input, new XmlReaderSettings
                {
                    DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = BodyLimit
                })
                : JsonReaderWriterFactory.CreateJsonReader(input, Encoding.UTF8, new XmlDictionaryReaderQuotas
                {
                    MaxDepth = 4, MaxStringContentLength = BodyLimit, MaxNameTableCharCount = 4096
                }, null);
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var hasPinField = false;
            ReadFields(reader, xml, fields, ref hasPinField, certificate: false);
            if (reader.MoveToContent() != XmlNodeType.None) throw Invalid();
            fields.TryGetValue("contentType", out var type);
            var selector = CreateSelector(fields, string.Equals(type, "Pdf", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(type, "application/pdf", StringComparison.OrdinalIgnoreCase));
            if (!fields.TryGetValue("data", out var document)) throw Invalid();
            var data = Convert.FromBase64String(document);
            if (data.Length == 0) throw Invalid();
            return selector with { Data = data, HasPinField = hasPinField,
                CanonicalMpassJson = !xml && contentType.Split(';')[0].Trim().Equals("application/json", StringComparison.OrdinalIgnoreCase) };
        }
        catch (Exception e) when (e is XmlException or SerializationException or FormatException or
                                  ArgumentException or InvalidOperationException)
        {
            // XML and JSON parser messages can quote the original request.
            throw Invalid();
        }
    }

    // Both wire formats validate selectors and algorithms here. Only Parse accepts document bytes.
    internal static BridgePayload CreateSelector(Dictionary<string, string> fields, bool pdf)
    {
        string Field(string key, string fallback) => fields.TryGetValue(key, out var value) ? value : fallback;
        byte[]? certificate = null;
        if (fields.TryGetValue("certificateBase64", out var encoded))
        {
            if (encoded.Length is 0 or > 24576) throw Invalid();
            try { certificate = Convert.FromBase64String(encoded); }
            catch (FormatException) { throw Invalid(); }
            if (certificate.Length is 0 or > LegacyCardDetails.MaximumCertificateBytes) throw Invalid();
        }
        fields.TryGetValue("certificateSha256", out var sha256);
        fields.TryGetValue("certificateId", out var id);
        if (certificate is null && sha256 is null) throw Invalid();
        if (sha256 != null && (sha256.Length != 64 || !sha256.All(Uri.IsHexDigit))) throw Invalid();
        if (id != null && (id.Length != 40 || !id.All(Uri.IsHexDigit))) throw Invalid();

        var options = SigningOptions(pdf, Field("signFormat", ""), Field("signatureType", "Embedded"));
        // Only an explicit XAdES request can opt into SHA-1. The portal also
        // sends this XML default for PDFs, which always use SHA-256.
        var algorithm = Field("algorithm", "SHA-256").ToUpperInvariant() switch
        {
            "SHA-256" or "SHA256" => "SHA-256",
            "SHA-1" or "SHA1" => pdf ? "SHA-256" : "SHA-1",
            _ => throw Invalid()
        };
        return new BridgePayload([], options, certificate, id, sha256, algorithm)
        {
            WireContentType = Field("contentType", ""), WirePackaging = Field("signatureType", ""),
            WireFormat = Field("signFormat", ""), WireAlgorithm = Field("algorithm", "")
        };
    }

    internal static bool IsMetadata(string key) => key is "label" or "providerid" or "policy" or
        "certificatename" or "subjectdn" or "issuerdn" or "authority" or "trusted" or "verified" or "privatekeypresent";

    // CLR 4's JSON reader exposes JSON as an XML stream. Restrict both encodings
    // to scalar fields and a single nested certificate object. No recursive tree load.
    private static void ReadFields(XmlReader reader, bool xml, Dictionary<string, string> fields, ref bool hasPinField, bool certificate)
    {
        if (reader.MoveToContent() != XmlNodeType.Element || reader.IsEmptyElement ||
            (!xml && reader.GetAttribute("type") != "object")) throw Invalid();
        reader.ReadStartElement();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (reader.MoveToContent() == XmlNodeType.Element)
        {
            var name = reader.LocalName;
            if (name.Length > 64 || !seen.Add(name) || seen.Count > 48) throw Invalid();
            if (!certificate && name.Equals("certificate", StringComparison.OrdinalIgnoreCase))
            {
                // A portal may leave its initially null object beside a flat selector.
                if (xml ? reader.IsEmptyElement : reader.GetAttribute("type") == "null") reader.Skip();
                else ReadFields(reader, xml, fields, ref hasPinField, certificate: true);
                continue;
            }
            var key = name.ToLowerInvariant();
            if (key is "pin" or "requester" or "signaturereference" || IsMetadata(key))
            {
                if (key == "pin") hasPinField = true;
                // Skip untrusted metadata, including any web-page PIN, without retaining the value.
                if (reader.IsEmptyElement) reader.Read();
                else
                {
                    reader.ReadStartElement();
                    while (reader.NodeType is XmlNodeType.Text or XmlNodeType.CDATA or XmlNodeType.Whitespace)
                        reader.Read();
                    reader.ReadEndElement();
                }
                continue;
            }
            if (key is not ("certificatebase64" or "certificatesha256" or "certificateid") &&
                (certificate || key is not ("data" or "contenttype" or "algorithm" or "signformat" or "signaturetype")))
                throw Invalid();
            // A flat selector and one nested under certificate cannot both supply the same field.
            if (fields.ContainsKey(key) || (!xml && reader.GetAttribute("type") != "string")) throw Invalid();
            var value = reader.ReadElementContentAsString();
            if (key is not ("data" or "certificatebase64") && value.Length > 64) throw Invalid();
            fields.Add(key, value);
        }
        reader.ReadEndElement();
    }

    private static LegacySigningOptions SigningOptions(bool pdf, string format, string packaging)
    {
        if (pdf)
        {
            if (format.Length > 0 && !format.Equals("PAdES-T", StringComparison.OrdinalIgnoreCase)) throw Invalid();
            return new LegacySigningOptions();
        }
        var kind = format.ToUpperInvariant() switch
        {
            "XADES-BES" => LegacySignatureFormat.XadesBes,
            "" or "XADES-T" => LegacySignatureFormat.XadesT,
            "XADES-C" => LegacySignatureFormat.XadesC,
            _ => throw Invalid()
        };
        var mode = packaging.ToLowerInvariant() switch
        {
            "embedded" or "enveloping" => XadesPackaging.Enveloping,
            "detached" => XadesPackaging.Detached,
            _ => throw Invalid()
        };
        return new LegacySigningOptions(kind, mode);
    }

    private static InvalidDataException Invalid() => new("Invalid signing request.");

    [DataContract]
    private sealed class CertificateList
    {
        [DataMember(Name = "certificateModel")] public CertificateModel[] Certificates = [];
    }

    [DataContract]
    private sealed class CertificateModel
    {
        [DataMember(Name = "certificateId")] public string Id = "";
        [DataMember(Name = "label")] public string Label = "";
        [DataMember(Name = "providerId")] public string Provider = "";
        [DataMember(Name = "policy")] public string PolicyId = Policy;
        [DataMember(Name = "certificateName")] public string Name = "";
        [DataMember(Name = "subjectDN")] public string Subject = "";
        [DataMember(Name = "issuerDN")] public string Issuer = "";
        [DataMember(Name = "authority")] public bool Authority = false;
        [DataMember(Name = "trusted")] public bool Trusted = true;
        [DataMember(Name = "verified")] public int Verified = 0;
        [DataMember(Name = "privateKeyPresent")] public bool PrivateKeyPresent = true;
        [DataMember(Name = "certificateBase64")] public string Der = "";
    }

    internal static byte[] ListCertificates(IReadOnlyList<LegacyCertificate> cards)
    {
        var entries = cards.Select((card, index) =>
        {
            var der = card.CopyDer();
            using var certificate = SigningAsn.Certificate(der);
            var label = card.Family is null ? card.Holder :
                $"{card.Holder} · {card.NotBefore:yyyy-MM-dd} – {card.NotAfter:yyyy-MM-dd} · SHA-256 {card.Sha256.Substring(0, 16)}";
            return new CertificateModel
            {
                Id = card.Details.Sha1.ToLowerInvariant(), Label = label, Provider = $"PKCS11-{index}",
                Name = $"{label} ({card.Organization ?? "null"}) ({Policy})", Subject = BrowserDN(certificate.SubjectName),
                Issuer = BrowserDN(certificate.IssuerName), Der = Convert.ToBase64String(der)
            };
        }).ToArray();
        using var output = new MemoryStream();
        new DataContractJsonSerializer(typeof(CertificateList)).WriteObject(output, new CertificateList { Certificates = entries });
        return output.ToArray();
    }

    // BridgeHost.BrowserDN. Portal parsing splits on commas without trimming spaces.
    private static string BrowserDN(X500DistinguishedName name)
    {
        var sequence = new AsnReader(name.RawData, AsnEncodingRules.DER).ReadSequence();
        var attributes = new List<string>();
        while (sequence.HasData)
        {
            var set = sequence.ReadSetOf();
            while (set.HasData)
            {
                var attribute = set.ReadSequence();
                var oid = attribute.ReadObjectIdentifier();
                var key = oid switch
                {
                    "2.5.4.3" => "CN", "2.5.4.4" => "SN", "2.5.4.42" => "GN",
                    "2.5.4.6" => "C", "2.5.4.7" => "L", "2.5.4.8" => "ST",
                    "2.5.4.10" => "O", "2.5.4.11" => "OU", "2.5.4.5" => "SERIALNUMBER",
                    _ => oid,
                };
                var value = attribute.ReadCharacterString((UniversalTagNumber)attribute.PeekTag().TagValue);
                attributes.Add($"{key}={value}");
            }
        }
        attributes.Reverse();
        return string.Join(",", attributes);
    }
}
