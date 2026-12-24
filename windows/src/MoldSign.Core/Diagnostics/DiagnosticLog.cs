using System.Globalization;
using System.Net.Http;
using System.Text;

namespace MoldSign.Core;

/// <summary>
/// What one field of a diagnostic event may hold (spec/diagnostics.md §1). There is no free text: a name, a path
/// or a document cannot be written by mistake, because nothing here takes a sentence.
/// </summary>
public readonly struct DiagnosticValue
{
    internal enum ValueKind { Number, Flag, Bytes, Code }

    internal ValueKind Kind { get; }
    internal long Number { get; }
    internal byte[]? Bytes { get; }
    internal string? Text { get; }

    private DiagnosticValue(ValueKind kind, long number = 0, byte[]? bytes = null, string? text = null)
    {
        Kind = kind;
        Number = number;
        Bytes = bytes;
        Text = text;
    }

    public static DiagnosticValue Int(long value) => new(ValueKind.Number, value);
    public static DiagnosticValue Bool(bool value) => new(ValueKind.Flag, value ? 1 : 0);

    /// <summary>Card bytes that say nothing about a person: an ATR, a status word, an application id. At most 64.</summary>
    public static DiagnosticValue Hex(ReadOnlySpan<byte> value) => new(ValueKind.Bytes, bytes: value.ToArray());

    /// <summary>A word from the program itself: letters, digits and <c>._:+-</c>, at most 64. Anything else is <c>invalid</c>.</summary>
    public static DiagnosticValue Code(string value) => new(ValueKind.Code, text: value);
}

/// <summary>
/// The log a person turns on in Settings to send to the developer (spec/diagnostics.md §1). Port of the Swift
/// <c>DiagnosticLog</c>; <c>spec/diagnostics/vectors.json</c> holds what both must write.
/// <para>
/// Off by default. It records what the app did and how the card or the network answered: the kind of each card
/// command with its status word, sizes, timings, error codes. It never receives a PIN, a key, a certificate, a
/// holder's name, a document, a file name or a web address. Nothing is sent anywhere: the file stays on the
/// computer until its owner shares it.
/// </para>
/// </summary>
public sealed partial class DiagnosticLog
{
    public static DiagnosticLog Shared { get; } = new();
    public const int Schema = 1;

    /// <summary>The file never grows past this: the oldest half goes first.</summary>
    public const int SizeLimit = 1 << 20;

    private readonly object _lock = new();
    private string? _path;
    private FileStream? _stream;
    private long _size;

    /// <summary>Tests fix the time.</summary>
    internal Func<DateTimeOffset> Now { get; set; } = () => DateTimeOffset.UtcNow;

    public bool IsEnabled { get { lock (_lock) return _stream is not null; } }
    public string? File { get { lock (_lock) return _path; } }

    /// <summary>Starts writing to <paramref name="file"/> (continuing what is there) with one <c>log.start</c> line.</summary>
    public bool Start(string file, string app, string version, string platform, string language)
    {
        lock (_lock)
        {
            CloseLocked();
            try
            {
                var folder = Path.GetDirectoryName(Path.GetFullPath(file));
                if (!string.IsNullOrEmpty(folder)) Directory.CreateDirectory(folder);
                _stream = new FileStream(file, FileMode.Append, FileAccess.Write, FileShare.Read);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException or ArgumentException)
            {
                _stream = null;
                return false;
            }
            _size = _stream.Length;
            _path = file;
            WriteLocked("log.start", [("schema", DiagnosticValue.Int(Schema)), ("app", DiagnosticValue.Code(app)),
                ("version", DiagnosticValue.Code(version)), ("platform", DiagnosticValue.Code(platform)),
                ("language", DiagnosticValue.Code(language))]);
            return true;
        }
    }

    public void Stop()
    {
        lock (_lock) CloseLocked();
    }

    /// <summary>Stops and removes the file.</summary>
    public void Delete(string file)
    {
        lock (_lock)
        {
            if (_path is not null && string.Equals(Path.GetFullPath(_path), Path.GetFullPath(file), StringComparison.OrdinalIgnoreCase))
                CloseLocked();
            try { System.IO.File.Delete(file); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    public void Record(string @event, params (string Key, DiagnosticValue Value)[] fields)
    {
        lock (_lock)
        {
            if (_stream is not null) WriteLocked(@event, fields);
        }
    }

    /// <summary>An error as its code, never as its description (descriptions carry paths and names).</summary>
    public void Record(string @event, Exception error) => Record(@event, ("error", DiagnosticValue.Code(CodeFor(error))));

    // MARK: - Rules

    private static bool IsWord(int c) => c is >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A or >= 0x61 and <= 0x7A;

    /// <summary>A word that is safe to write, or <c>invalid</c>.</summary>
    public static string Clean(string code)
    {
        ArgumentNullException.ThrowIfNull(code);
        var bytes = Encoding.UTF8.GetBytes(code);
        if (bytes.Length is 0 or > 64) return "invalid";
        foreach (var b in bytes)
        {
            if (!(IsWord(b) || b is 0x2E or 0x5F or 0x3A or 0x2B or 0x2D)) return "invalid";
        }
        return code;
    }

    /// <summary>
    /// A reader's product name as a code: every other character becomes <c>-</c>. Product names come from the
    /// reader's driver, not from the person.
    /// </summary>
    public static string ReaderCode(string name)
    {
        ArgumentNullException.ThrowIfNull(name);
        var result = new StringBuilder();
        var taken = 0;
        foreach (var rune in name.EnumerateRunes())
        {
            if (taken++ >= 48) break;
            var value = rune.Value;
            result.Append(IsWord(value) || value is 0x2E or 0x5F ? (char)value : '-');
        }
        return result.Length == 0 ? "unknown" : ReaderSerial().Replace(result.ToString(), "redacted");
    }

    // Some PC/SC names include a serial number alongside the reader model.
    [System.Text.RegularExpressions.GeneratedRegex("(?i)(?:serial|s-n|sn)[-_.]+[a-z0-9_.-]+|[a-f0-9]{8,}",
        System.Text.RegularExpressions.RegexOptions.CultureInvariant, 100)]
    private static partial System.Text.RegularExpressions.Regex ReaderSerial();

    /// <summary>The code of an error: its kind and, for a card, the status word.</summary>
    public static string CodeFor(Exception error)
    {
        ArgumentNullException.ThrowIfNull(error);
        if (error is CardException card)
        {
            return card.Kind switch
            {
                CardErrorKind.NoReader => "card.no-reader",
                CardErrorKind.NoCard => "card.no-card",
                CardErrorKind.CardNotResponding => "card.not-responding",
                CardErrorKind.WrongPin => "card.wrong-pin." + (card.RemainingAttempts is { } left ? left.ToString(CultureInfo.InvariantCulture) : "unknown"),
                CardErrorKind.PinBlocked => "card.pin-blocked",
                CardErrorKind.CardChanged => "card.changed",
                CardErrorKind.SmOutOfSync => card.StatusWord is { } sw ? "card.sw." + StatusHex(sw) : "card.mac",
                CardErrorKind.CardStateStuck or CardErrorKind.UnexpectedStatus =>
                    card.StatusWord is { } sw ? "card.sw." + StatusHex(sw) : "card.status",
                CardErrorKind.UnexpectedResponse => "card.protocol",
                CardErrorKind.InvalidPinFormat => "card.pin-format",
                CardErrorKind.Network => card.InnerException is HttpRequestException { StatusCode: { } status }
                    ? "net.http." + ((int)status).ToString(CultureInfo.InvariantCulture) : "net.transport",
                CardErrorKind.Cancelled => "cancelled",
                CardErrorKind.UnsupportedToken => "card.unsupported-token",
                CardErrorKind.Format => card.Message switch
                {
                    PdfSigningFailure.Encrypted => "pdf.encrypted",
                    PdfSigningFailure.Damaged => "pdf.damaged",
                    PdfSigningFailure.Emblem => "pdf.emblem",
                    _ => "sign.failed",
                },
                _ => "card.other",
            };
        }
        var name = error.GetType().Name;
        var kept = new StringBuilder("other.");
        foreach (var c in name)
        {
            if (kept.Length >= 46) break;
            if (IsWord(c)) kept.Append(c);
        }
        return Clean(kept.ToString());
    }

    internal static string StatusHex(int status) => (status & 0xFFFF).ToString("X4", CultureInfo.InvariantCulture);

    /// <summary>One line of the file, without the time (the form the cross-platform vectors compare).</summary>
    internal static string Line(string @event, IEnumerable<(string Key, DiagnosticValue Value)> fields)
    {
        var line = new StringBuilder("\"e\":\"").Append(Clean(@event)).Append('"');
        foreach (var (key, value) in fields)
        {
            line.Append(",\"").Append(Clean(key)).Append("\":");
            switch (value.Kind)
            {
                case DiagnosticValue.ValueKind.Number:
                    line.Append(value.Number.ToString(CultureInfo.InvariantCulture));
                    break;
                case DiagnosticValue.ValueKind.Flag:
                    line.Append(value.Number != 0 ? "true" : "false");
                    break;
                case DiagnosticValue.ValueKind.Bytes:
                    var bytes = value.Bytes ?? [];
                    if (key == "atr") bytes = TokenRecognizer.DiagnosticAtr(bytes);
                    line.Append('"').Append(Hex.Encode(bytes.AsSpan(0, Math.Min(64, bytes.Length)))).Append('"');
                    break;
                default:
                    line.Append('"').Append(Clean(value.Text ?? "")).Append('"');
                    break;
            }
        }
        return line.ToString();
    }

    /// <summary>UTC, to the millisecond: <c>2026-12-22T19:58:48.337Z</c>.</summary>
    internal static string Stamp(long unixMilliseconds)
    {
        static long FloorDiv(long a, long b) => (a - (((a % b) + b) % b)) / b;
        static long FloorMod(long a, long b) => ((a % b) + b) % b;
        var millis = FloorMod(unixMilliseconds, 1000);
        var seconds = FloorDiv(unixMilliseconds, 1000);
        var second = FloorMod(seconds, 60); seconds = FloorDiv(seconds, 60);
        var minute = FloorMod(seconds, 60); seconds = FloorDiv(seconds, 60);
        var hour = FloorMod(seconds, 24);
        // Days since 1970-01-01 to a civil date (proleptic Gregorian).
        var days = FloorDiv(seconds, 24) + 719_468;
        var era = FloorDiv(days, 146_097);
        var dayOfEra = days - era * 146_097;
        var yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
        var dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        var shifted = (5 * dayOfYear + 2) / 153;
        var day = dayOfYear - (153 * shifted + 2) / 5 + 1;
        var month = shifted < 10 ? shifted + 3 : shifted - 9;
        var year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0);
        return string.Create(CultureInfo.InvariantCulture,
            $"{year:D4}-{month:D2}-{day:D2}T{hour:D2}:{minute:D2}:{second:D2}.{millis:D3}Z");
    }

    // MARK: - File

    private void WriteLocked(string @event, IEnumerable<(string Key, DiagnosticValue Value)> fields)
    {
        if (_stream is null) return;
        var data = Encoding.UTF8.GetBytes("{\"t\":\"" + Stamp(Now().ToUnixTimeMilliseconds()) + "\"," + Line(@event, fields) + "}\n");
        try
        {
            _stream.Write(data);
            _stream.Flush();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ObjectDisposedException)
        {
            CloseLocked();
            return;
        }
        _size += data.Length;
        if (_size > SizeLimit) TrimLocked();
    }

    /// <summary>Keeps the newest half, from the start of a line.</summary>
    private void TrimLocked()
    {
        if (_path is not { } path) return;
        try
        {
            _stream?.Dispose();
            _stream = null;
            var all = System.IO.File.ReadAllBytes(path);
            var tail = all.AsSpan(Math.Max(0, all.Length - SizeLimit / 2));
            var newline = tail.IndexOf((byte)0x0A);
            if (newline >= 0) tail = tail[(newline + 1)..];
            var head = Encoding.UTF8.GetBytes("{\"t\":\"" + Stamp(Now().ToUnixTimeMilliseconds()) + "\",\"e\":\"log.trimmed\"}\n");
            var temporary = path + ".tmp";
            using (var output = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                output.Write(head);
                output.Write(tail);
            }
            System.IO.File.Move(temporary, path, overwrite: true);
            _stream = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.Read);
            _size = _stream.Length;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            CloseLocked();
        }
    }

    private void CloseLocked()
    {
        try { _stream?.Dispose(); }
        catch (IOException) { }
        _stream = null;
        _path = null;
        _size = 0;
    }
}
