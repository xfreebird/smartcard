using System.Globalization;
using System.Text;

namespace MoldSign.Core;

internal sealed record BridgeRequest(string Method, string Path, Dictionary<string, string> Headers, int BodyLength, bool HasQuery = false,
    string? Batch = null);

internal sealed class BridgeSizeException : Exception
{
    internal BridgeSizeException() : base("Request body too large.") { }
}

/// <summary>One HTTP/1.1 request per loopback connection. Only fixed-length bodies are accepted.</summary>
internal static class BridgeWire
{
    internal const int MaxBodyBytes = 64 * 1024 * 1024;
    private const int MaxHeaderBytes = 32 * 1024;
    private const int MaxLineBytes = 8192;
    private const int MaxFields = 100;

    private static InvalidDataException Invalid() => new("Invalid HTTP message.");

    private static bool Token(string text) => text.Length > 0 && text.All(c =>
        c is >= 'a' and <= 'z' or >= 'A' and <= 'Z' or >= '0' and <= '9' ||
        "!#$%&'*+-.^_`|~".IndexOf(c) >= 0);

    internal static BridgeRequest ReadHead(Stream stream)
    {
        // A StreamReader can consume the first bytes of the document. Read just
        // through the empty CRLF line, leaving the very same stream for the body.
        int budget = MaxHeaderBytes;
        var buffer = new char[MaxLineBytes];
        int Next()
        {
            if (--budget < 0) throw Invalid();
            return stream.ReadByte();
        }
        string Line()
        {
            int count = 0;
            while (true)
            {
                int c = Next();
                if (c == '\r')
                {
                    if (Next() != '\n') throw Invalid();
                    return new string(buffer, 0, count);
                }
                if (c is < 32 or > 126 || count == buffer.Length) throw Invalid();
                buffer[count++] = (char)c;
            }
        }

        var parts = Line().Split(' ');
        if (parts.Length != 3 || parts[2] != "HTTP/1.1" || !Token(parts[0])) throw Invalid();
        var target = parts[1];
        if (!target.StartsWith("/", StringComparison.Ordinal) || target.StartsWith("//", StringComparison.Ordinal) ||
            target.IndexOf('\\') >= 0 || target.IndexOf('#') >= 0) throw Invalid();
        // keep_pin_session and use_pin_session cannot authorize a new document.
        // Every job receives its own approval and fresh phone batch identifier.
        var query = target.IndexOf('?');
        var path = query < 0 ? target : target.Substring(0, query);

        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        while (true)
        {
            var line = Line();
            if (line.Length == 0) break;
            int colon = line.IndexOf(':');
            if (colon <= 0 || headers.Count >= MaxFields) throw Invalid();
            var name = line.Substring(0, colon);
            if (!Token(name) || headers.ContainsKey(name)) throw Invalid();
            headers.Add(name, line.Substring(colon + 1).Trim(' '));
        }

        if (headers.ContainsKey("Transfer-Encoding") || headers.ContainsKey("Content-Encoding") ||
            headers.ContainsKey("Upgrade") || (headers.TryGetValue("Expect", out var expectation) &&
                (parts[0] != "POST" || !expectation.Equals("100-continue", StringComparison.OrdinalIgnoreCase))))
            throw Invalid();
        int length = 0;
        if (headers.TryGetValue("Content-Length", out var value))
        {
            if (value.Length == 0 || value.Any(c => c is < '0' or > '9')) throw Invalid();
            if (!int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out length) ||
                length > MaxBodyBytes) throw new BridgeSizeException();
        }
        else if (parts[0] == "POST") throw Invalid();
        if (parts[0] != "POST" && length != 0) throw Invalid();

        // The portal names the first request of a batch in the later ones. Anything but a job id is ignored.
        var batch = query < 0 ? null : target.Substring(query + 1).Split('&')
            .Where(item => item.StartsWith("use_pin_session=", StringComparison.Ordinal))
            .Select(item => Guid.TryParseExact(item.Substring(16), "D", out var id) ? id.ToString("D") : null).FirstOrDefault();
        return new BridgeRequest(parts[0], path, headers, length, query >= 0, batch);
    }

    internal static void Write(Stream stream, int status, Dictionary<string, string> headers, byte[]? body = null,
        bool signedFile = false, string media = "application/json")
    {
        if (media is not ("application/json" or "application/xml" or "text/plain")) throw Invalid();
        const string prefix = "{\"base64File\":\"", suffix = "\"}";
        var length = body?.Length ?? 0;
        if (signedFile) length = checked(prefix.Length + (length + 2) / 3 * 4 + suffix.Length);
        var reason = status switch
        {
            200 => "OK", 201 => "Created", 204 => "No Content",
            400 => "Bad Request", 403 => "Forbidden", 404 => "Not Found", 405 => "Method Not Allowed",
            408 => "Request Timeout", 409 => "Conflict", 413 => "Payload Too Large",
            415 => "Unsupported Media Type", 429 => "Too Many Requests",
            500 => "Internal Server Error", 501 => "Not Implemented", 503 => "Service Unavailable",
            _ => "Error"
        };
        var head = new StringBuilder("HTTP/1.1 ").Append(status.ToString(CultureInfo.InvariantCulture))
            .Append(' ').Append(reason).Append("\r\nConnection: close\r\nCache-Control: no-store\r\n")
            .Append("X-Content-Type-Options: nosniff\r\n");
        if (status != 204)
        {
            head.Append("Content-Type: ").Append(media).Append("; charset=utf-8\r\nContent-Length: ")
                .Append(length.ToString(CultureInfo.InvariantCulture)).Append("\r\n");
        }
        foreach (var pair in headers)
        {
            if (!Token(pair.Key) || pair.Value.Any(c => c is < ' ' or > '~') ||
                pair.Key.ToLowerInvariant() is "connection" or "cache-control" or "content-length" or
                    "content-type" or "transfer-encoding") throw Invalid();
            head.Append(pair.Key).Append(": ").Append(pair.Value).Append("\r\n");
        }
        var bytes = Encoding.ASCII.GetBytes(head.Append("\r\n").ToString());
        stream.Write(bytes, 0, bytes.Length);
        if (signedFile && body != null)
        {
            // Avoid allocating another whole signed document as a UTF-16 base64 string on x86.
            stream.Write(Encoding.ASCII.GetBytes(prefix), 0, prefix.Length);
            Org.BouncyCastle.Utilities.Encoders.Base64.Encode(body, stream);
            stream.Write(Encoding.ASCII.GetBytes(suffix), 0, suffix.Length);
        }
        else if (status != 204 && body != null) stream.Write(body, 0, body.Length);
        stream.Flush();
    }
}
