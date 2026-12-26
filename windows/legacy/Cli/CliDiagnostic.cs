using System.Globalization;
using System.Text.Json;

namespace MoldSign.Cli;

/// <summary>Schema-1 JSON Lines with closed command/progress fields, never argv, reader names or secrets.</summary>
internal sealed class CliDiagnostic : IDisposable
{
    private FileStream? _stream;
    private const int Limit = 1 << 20;

    internal CliDiagnostic(string path)
    {
        var full = Path.GetFullPath(path);
        if (File.Exists(full))
        {
            var prior = CliFiles.Read(full, Limit);
            if (prior.Length != 0)
            {
                try
                {
                    var end = Array.IndexOf(prior, (byte)'\n');
                    if (end < 0) throw new IOException();
                    using var first = JsonDocument.Parse(prior.AsMemory(0, end));
                    if (first.RootElement.GetProperty("e").GetString() is not ("log.start" or "log.trimmed")) throw new IOException();
                }
                catch (Exception error) when (error is JsonException or KeyNotFoundException or InvalidOperationException)
                { throw new IOException("Not a schema-1 diagnostic file."); }
            }
        }
        _stream = new FileStream(full, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
        _stream.Position = _stream.Length;
        Write("log.start", writer =>
        {
            writer.WriteNumber("schema", 1); writer.WriteString("app", "esemnbun-cli");
            writer.WriteString("version", typeof(CliDiagnostic).Assembly.GetName().Version?.ToString() ?? "unknown");
            var os = Environment.OSVersion.Version;
            writer.WriteString("platform", "Windows-" + os.Major + "." + os.Minor + "." + os.Build);
            writer.WriteString("language", "en");
        });
    }

    internal void Command(string command) => Write("cli.command", writer => writer.WriteString("command", Code(command)));
    internal void Step(MoldSign.Core.SigningStep step) => Write("cli.step", writer => writer.WriteString("step", Code(step.ToString().ToLowerInvariant())));
    internal void Exit(int code) => Write("cli.exit", writer => writer.WriteNumber("code", code));

    private static string Code(string code) => code.Length is > 0 and <= 64 &&
        code.All(c => c is >= 'a' and <= 'z' or >= 'A' and <= 'Z' or >= '0' and <= '9' or '.' or '_' or ':' or '+' or '-') ? code : "invalid";

    private static byte[] Line(string name, Action<Utf8JsonWriter>? fields = null)
    {
        using var buffer = new MemoryStream();
        using (var writer = new Utf8JsonWriter(buffer))
        {
            writer.WriteStartObject();
            writer.WriteString("t", DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture));
            writer.WriteString("e", name); fields?.Invoke(writer); writer.WriteEndObject();
        }
        buffer.WriteByte((byte)'\n');
        return buffer.ToArray();
    }

    private void Write(string name, Action<Utf8JsonWriter> fields)
    {
        if (_stream == null) return;
        var line = Line(name, fields);
        try
        {
            if (_stream.Length + line.Length > Limit)
            {
                var remaining = new byte[(int)(_stream.Length - _stream.Length / 2)];
                _stream.Position = _stream.Length / 2;
                var count = 0;
                while (count < remaining.Length)
                {
                    var read = _stream.Read(remaining, count, remaining.Length - count);
                    if (read == 0) break;
                    count += read;
                }
                var boundary = Array.IndexOf(remaining, (byte)'\n', 0, count);
                _stream.SetLength(0); _stream.Position = 0;
                var marker = Line("log.trimmed"); _stream.Write(marker, 0, marker.Length);
                if (boundary >= 0) _stream.Write(remaining, boundary + 1, count - boundary - 1);
            }
            _stream.Write(line, 0, line.Length);
            _stream.Flush();
        }
        catch (IOException) { Dispose(); }
    }

    public void Dispose()
    {
        try { _stream?.Dispose(); }
        catch (IOException) { }
        finally { _stream = null; }
    }
}
