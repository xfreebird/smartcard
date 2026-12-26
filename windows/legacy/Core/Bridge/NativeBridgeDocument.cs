using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core;

/// <summary>One desktop file in an explicitly granted folder. Parsing performs no file access.</summary>
internal sealed class NativeBridgeDocument
{
    internal const int MaxBodyBytes = 256 * 1024;
    private readonly string _folder;
    internal string InputPath { get; }
    internal string Name { get; }
    internal bool Pdf { get; }
    internal bool XmlResponse { get; }
    internal BridgePayload Selector { get; }

    private NativeBridgeDocument(string folder, string input, string name, bool pdf, bool xml, BridgePayload selector)
    {
        _folder = folder;
        InputPath = input;
        Name = name;
        Pdf = pdf;
        XmlResponse = !pdf && xml;
        Selector = selector;
    }

    internal static NativeBridgeDocument Parse(byte[] body, string contentType, bool pdf, string folder)
    {
        if (body.Length is 0 or > MaxBodyBytes) throw Invalid();
        var xml = contentType.Split(';')[0].Trim().ToLowerInvariant() switch
        {
            "application/json" or "text/json" => false,
            "application/xml" or "text/xml" => true,
            _ => throw Invalid()
        };
        try
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (xml)
            {
                using var stream = new MemoryStream(body, writable: false);
                using var reader = XmlReader.Create(stream, new XmlReaderSettings
                {
                    DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = MaxBodyBytes
                });
                ReadXml(reader, fields, pdf, certificate: false);
                if (reader.MoveToContent() != XmlNodeType.None) throw Invalid();
            }
            else
            {
                using var doc = JsonDocument.Parse(body, new JsonDocumentOptions { MaxDepth = 4 });
                ReadJson(doc.RootElement, fields, pdf, certificate: false);
            }

            if (!fields.TryGetValue(pdf ? "originalFile" : "filesToSign", out var input)) throw Invalid();
            var name = Child(folder, input);
            if (pdf && !AppMcpFolder.IsPdfName(name)) throw Invalid();
            if (fields.TryGetValue(pdf ? "signedFile" : "destinationFile", out var target) && target.Length > 0)
            {
                // Check the requested destination, but never write to a client-supplied path.
                if (Child(folder, target).Equals(name, StringComparison.OrdinalIgnoreCase)) throw Invalid();
            }
            if (!pdf && !fields.ContainsKey("signatureType")) fields.Add("signatureType", "Detached");
            return new NativeBridgeDocument(folder, input, name, pdf, xml, BridgePayload.CreateSelector(fields, pdf));
        }
        catch (Exception e) when (e is JsonException or XmlException or FormatException or
                                  InvalidOperationException or ArgumentException)
        {
            // Never propagate parser messages quoting the client, PIN, certificate or file name.
            throw Invalid();
        }
    }

    // The grant is canonical and pinned by AppMcpFolder. Match its literal prefix
    // before testing the one remaining leaf, never normalizing an untrusted path.
    private static string Child(string folder, string path)
    {
        if (Path.DirectorySeparatorChar == '\\')
        {
            if (folder.Length < 3 || folder[0] is not (>= 'A' and <= 'Z' or >= 'a' and <= 'z') ||
                folder[1] != ':' || folder[2] != '\\' || folder.IndexOf(':', 2) >= 0) throw Invalid();
        }
        else if (!folder.StartsWith("/", StringComparison.Ordinal) || folder.StartsWith("//", StringComparison.Ordinal))
            throw Invalid();
        var separator = Path.DirectorySeparatorChar.ToString();
        var prefix = folder.EndsWith(separator, StringComparison.Ordinal) ? folder : folder + separator;
        if (!path.StartsWith(prefix, StringComparison.Ordinal)) throw Invalid();
        var name = path.Substring(prefix.Length);
        if (!AppMcpFolder.IsDocumentName(name)) throw Invalid();
        return name;
    }

    private static void ReadJson(JsonElement root, Dictionary<string, string> fields, bool pdf, bool certificate)
    {
        if (root.ValueKind != JsonValueKind.Object) throw Invalid();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var property in root.EnumerateObject())
        {
            var key = Field(property.Name, seen, pdf, certificate);
            var value = property.Value;
            if (key == "certificate")
            {
                if (value.ValueKind != JsonValueKind.Null) ReadJson(value, fields, pdf, certificate: true);
                continue;
            }
            if (key == "filestosign")
            {
                if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() != 1) throw Invalid();
                value = value[0];
            }
            if (value.ValueKind is JsonValueKind.Array or JsonValueKind.Object) throw Invalid();
            if (Ignored(key)) continue;
            var text = value.ValueKind switch
            {
                JsonValueKind.String => value.GetString()!,
                JsonValueKind.Null when Optional(key) => "",
                JsonValueKind.True or JsonValueKind.False when key == "eachfileseparately" => value.GetRawText(),
                _ => throw Invalid()
            };
            Add(fields, key, text);
        }
    }

    private static void ReadXml(XmlReader reader, Dictionary<string, string> fields, bool pdf, bool certificate)
    {
        if (reader.MoveToContent() != XmlNodeType.Element) throw Invalid();
        CheckAttributes(reader);
        if (reader.IsEmptyElement) { reader.Read(); return; }
        reader.ReadStartElement();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (reader.MoveToContent() == XmlNodeType.Element)
        {
            var key = Field(reader.LocalName, seen, pdf, certificate);
            if (key == "certificate")
            {
                ReadXml(reader, fields, pdf, certificate: true);
                continue;
            }
            CheckAttributes(reader);
            if (Ignored(key))
            {
                if (reader.IsEmptyElement) { reader.Read(); continue; }
                reader.ReadStartElement();
                while (reader.NodeType is XmlNodeType.Text or XmlNodeType.CDATA or XmlNodeType.Whitespace) reader.Read();
                reader.ReadEndElement();
                continue;
            }
            if (key != "filestosign")
            {
                Add(fields, key, reader.ReadElementContentAsString());
                continue;
            }
            // Jersey encodes its list as <filesToSign><filesToSign>...</filesToSign></filesToSign>.
            if (reader.IsEmptyElement) throw Invalid();
            reader.ReadStartElement();
            if (reader.MoveToContent() == XmlNodeType.Element)
            {
                if (!reader.LocalName.Equals(key, StringComparison.OrdinalIgnoreCase)) throw Invalid();
                CheckAttributes(reader);
                Add(fields, key, reader.ReadElementContentAsString());
            }
            else Add(fields, key, reader.ReadContentAsString());
            reader.ReadEndElement(); // refuses a second item or a mixed list
        }
        reader.ReadEndElement();
    }

    private static void CheckAttributes(XmlReader reader)
    {
        while (reader.MoveToNextAttribute())
            if (reader.NamespaceURI != "http://www.w3.org/2000/xmlns/") throw Invalid();
        reader.MoveToElement();
    }

    private static bool Ignored(string key) => key is "pin" or "requester" || BridgePayload.IsMetadata(key);
    private static bool Optional(string key) => key is "signedfile" or "destinationfile" or "signaturefile" or "signaturereference";

    private static string Field(string name, HashSet<string> seen, bool pdf, bool certificate)
    {
        if (name.Length > 64 || !seen.Add(name)) throw Invalid();
        var key = name.ToLowerInvariant();
        if (key is "certificatebase64" or "certificatesha256" or "certificateid" || BridgePayload.IsMetadata(key))
            return key;
        if (certificate) throw Invalid();
        if (key is "certificate" or "pin" or "requester" or "signformat" or "algorithm") return key;
        if (pdf) return key switch
        {
            "originalfile" or "signedfile" => key,
            "format" => "signformat",
            _ => throw Invalid()
        };
        return key switch
        {
            "filestosign" or "destinationfile" or "signaturefile" or "signaturereference" or "eachfileseparately" => key,
            "signalgorithm" => "algorithm",
            "type" or "signaturetype" => "signaturetype",
            _ => throw Invalid()
        };
    }

    private static void Add(Dictionary<string, string> fields, string key, string value)
    {
        if (fields.ContainsKey(key)) throw Invalid(); // aliases or nested/flat duplicates
        if (key is "signaturefile" or "signaturereference" && value.Length != 0) throw Invalid();
        if (key == "eachfileseparately" && value is not ("true" or "false")) throw Invalid();
        if (key == "signaturetype" && value.Length == 0) throw Invalid();
        fields.Add(key, value);
    }

    internal byte[] Read(AppMcpFolder folder)
    {
        if (folder.Path != _folder) throw Invalid();
        return Pdf ? folder.ReadPdf(Name) : folder.ReadDocument(Name);
    }

    internal byte[] Save(AppMcpFolder folder, byte[] signed, Guid id)
    {
        if (folder.Path != _folder) throw Invalid();
        var path = folder.SaveSignedDocument(signed, Name, id, Pdf);
        if (Pdf) return JsonSerializer.SerializeToUtf8Bytes(new { path });
        if (XmlResponse)
            return Encoding.UTF8.GetBytes(new XElement("XadesSignatureModelContainer",
                new XElement("fileLocation", path), new XElement("signatures")).ToString(SaveOptions.DisableFormatting));
        return JsonSerializer.SerializeToUtf8Bytes(new { fileLocation = path, signatures = Array.Empty<object>() });
    }

    private static InvalidDataException Invalid() => new("Invalid desktop signing request.");
}
