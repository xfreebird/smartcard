#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Globalization;
using System.Text;

namespace MoldSign.Desktop.Mcp;

/// <summary>A refused request, by the HTTP status it is answered with.</summary>
public sealed class AppMcpHttpException(int status) : Exception("HTTP " + status.ToString(CultureInfo.InvariantCulture))
{
    public int Status { get; } = status;
}

public sealed record AppMcpHttpRequest(string Bearer, byte[] Body, string? Version);

/// <summary>A single POST with a Content-Length. It never shares the browser bridge's origin policy, authentication
/// fallbacks, cookies or routing.</summary>
public sealed class AppMcpHttp(int port)
{
    private const int MaximumHead = 16 * 1024, MaximumBody = 64 * 1024;
    private readonly string _host = $"127.0.0.1:{port}";
    private readonly List<byte> _buffer = [];
    private (string Bearer, string? Version, int Length)? _head;

    /// <summary>The request once its last byte has come, else null. Throws <see cref="AppMcpHttpException"/>.</summary>
    public AppMcpHttpRequest? Append(ReadOnlySpan<byte> chunk)
    {
        // Only the three bytes where a split CRLFCRLF could begin are looked at again.
        var start = Math.Max(0, _buffer.Count - 3);
        _buffer.AddRange(chunk);
        if (_head is null)
        {
#if NETFRAMEWORK
            // A client can split the header one byte at a time. Copy it only once.
            for (; start + 3 < _buffer.Count; start++)
                if (_buffer[start] == '\r' && _buffer[start + 1] == '\n' &&
                    _buffer[start + 2] == '\r' && _buffer[start + 3] == '\n') break;
            if (start + 3 >= _buffer.Count)
                return _buffer.Count >= MaximumHead ? throw new AppMcpHttpException(431) : null;
            var end = start;
            var bytes = _buffer.ToArray().AsSpan();
#else
            var bytes = System.Runtime.InteropServices.CollectionsMarshal.AsSpan(_buffer);
            var end = bytes[start..].IndexOf("\r\n\r\n"u8);
            if (end < 0) return _buffer.Count >= MaximumHead ? throw new AppMcpHttpException(431) : null;
            end += start;
#endif
            if (end + 4 > MaximumHead) throw new AppMcpHttpException(431);
            _head = ParseHead(bytes[..end]);
            _buffer.RemoveRange(0, end + 4);
        }
        var head = _head.Value;
        if (_buffer.Count > head.Length) throw new AppMcpHttpException(400);
        return _buffer.Count == head.Length ? new AppMcpHttpRequest(head.Bearer, [.. _buffer], head.Version) : null;
    }

    private (string, string?, int) ParseHead(ReadOnlySpan<byte> bytes)
    {
        if (bytes.ContainsAnyInRange((byte)128, (byte)255)) throw new AppMcpHttpException(400);
        var lines = Encoding.ASCII.GetString(bytes).Split("\r\n");
        var request = lines[0].Split(' ');
        if (request.Length != 3 || request[2] != "HTTP/1.1") throw new AppMcpHttpException(400);
        var fields = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var line in lines.Skip(1))
        {
            var colon = line.IndexOf(':', StringComparison.Ordinal);
            if (colon < 1 || !line.AsSpan(0, colon).ToString().All(c => char.IsAsciiLetterOrDigit(c) || "!#$%&'*+-.^_`|~".Contains(c, StringComparison.Ordinal)) ||
                line.Any(c => c != '\t' && c is < ' ' or > '~')) throw new AppMcpHttpException(400);
            var name = line[..colon].ToLowerInvariant();
            switch (name)
            {
                // Only browsers send it, for any page.
                case "origin": throw new AppMcpHttpException(403);
                case "transfer-encoding" or "content-encoding": throw new AppMcpHttpException(400);
                case "host" or "authorization" or "content-length" or "content-type" or "mcp-protocol-version":
                    if (!fields.TryAdd(name, line[(colon + 1)..].Trim(' ', '\t'))) throw new AppMcpHttpException(400);
                    break;
            }
        }
        if (fields.GetValueOrDefault("host") != _host) throw new AppMcpHttpException(403);
        if (request[1] != "/mcp") throw new AppMcpHttpException(404);
        if (request[0] != "POST") throw new AppMcpHttpException(405);
        var authorization = fields.GetValueOrDefault("authorization", "").Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (authorization.Length != 2 || !authorization[0].Equals("bearer", StringComparison.OrdinalIgnoreCase) ||
            !authorization[1].All(c => char.IsAsciiLetterOrDigit(c) || "-._~+/=".Contains(c, StringComparison.Ordinal))) throw new AppMcpHttpException(401);
        if (!fields.GetValueOrDefault("content-type", "").Split(';')[0].Trim(' ', '\t').Equals("application/json", StringComparison.OrdinalIgnoreCase))
            throw new AppMcpHttpException(415);
        var raw = fields.GetValueOrDefault("content-length", "");
        if (!raw.All(char.IsAsciiDigit) || !long.TryParse(raw, NumberStyles.None, CultureInfo.InvariantCulture, out var length) || length < 1)
            throw new AppMcpHttpException(400);
        if (length > MaximumBody) throw new AppMcpHttpException(413);
        return (authorization[1], fields.GetValueOrDefault("mcp-protocol-version"), (int)length);
    }

    public static byte[] Response(AppMcpReply reply)
    {
        var reason = reply.Status switch
        {
            200 => "OK", 202 => "Accepted", 400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
            405 => "Method Not Allowed", 413 => "Content Too Large", 415 => "Unsupported Media Type",
            431 => "Request Header Fields Too Large", _ => null,
        };
        var payload = reply.Status == 202 ? null : reply.Body;
        var head = new StringBuilder("HTTP/1.1 ")
            .Append(reason is null ? "500 Internal Server Error" : string.Create(CultureInfo.InvariantCulture, $"{reply.Status} {reason}"))
            .Append("\r\nConnection: close\r\nCache-Control: no-store\r\n");
        if (reply.Status == 401) head.Append("WWW-Authenticate: Bearer\r\n");
        if (reply.Status == 405) head.Append("Allow: POST\r\n");
        if (payload is not null) head.Append("Content-Type: application/json\r\n");
        head.Append(CultureInfo.InvariantCulture, $"Content-Length: {payload?.Length ?? 0}\r\n\r\n");
        return [.. Encoding.ASCII.GetBytes(head.ToString()), .. payload ?? []];
    }
}
