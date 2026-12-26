using System.Globalization;
using System.Text;

namespace MoldSign.Core;

internal enum PdfKind { Null, Bool, Number, String, Name, Array, Dict, Ref }

/// <summary>
/// One PDF object as written in the file (ISO 32000-1 §7.3). Numbers, strings and names keep their source
/// bytes, so a dictionary that is written again says exactly what it said before; only the entries the
/// signer changes are new. Port of Swift <c>PDFValue</c>.
/// </summary>
internal sealed class PdfValue
{
    public static readonly PdfValue Null = new(PdfKind.Null);
    private static readonly PdfValue s_true = new(PdfKind.Bool) { _flag = true };
    private static readonly PdfValue s_false = new(PdfKind.Bool);

    private string? _text;
    private byte[]? _raw;
    private bool _flag;
    private IReadOnlyList<PdfValue>? _items;
    private PdfDict? _dict;
    private long _number;
    private long _generation;

    private PdfValue(PdfKind kind) => Kind = kind;

    public PdfKind Kind { get; }

    public static PdfValue Bool(bool value) => value ? s_true : s_false;
    /// <summary>The number's source text ("12", "-0.5", "612.00").</summary>
    public static PdfValue Number(string text) => new(PdfKind.Number) { _text = text };
    public static PdfValue Number(long value) => Number(value.ToString(CultureInfo.InvariantCulture));
    /// <summary>The string's source bytes with its delimiters: <c>(…)</c> or <c>&lt;…&gt;</c>.</summary>
    public static PdfValue String(byte[] raw) => new(PdfKind.String) { _raw = raw };
    /// <summary>The name's source text with the leading slash and any <c>#xx</c> escapes, one character per byte.</summary>
    public static PdfValue Name(string raw) => new(PdfKind.Name) { _text = raw };
    public static PdfValue Array(IReadOnlyList<PdfValue> items) => new(PdfKind.Array) { _items = items };
    public static PdfValue Dict(PdfDict dict) => new(PdfKind.Dict) { _dict = dict };
    public static PdfValue Ref(long number, long generation) => new(PdfKind.Ref) { _number = number, _generation = generation };

    public bool IsNull => Kind == PdfKind.Null;

    public long? IntValue => Kind == PdfKind.Number ? PdfParser.Integer(_text!) : null;

    public double? DoubleValue
    {
        get
        {
            if (Kind != PdfKind.Number) return null;
            if (double.TryParse(_text, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var value))
                return value;
            return PdfParser.Integer(_text!) is { } whole ? whole : null;
        }
    }

    /// <summary>The name without escapes, with its slash ("/Type").</summary>
    public string? NameValue => Kind == PdfKind.Name ? PdfDict.DecodedName(_text!) : null;

    public PdfDict? DictValue => _dict;

    public IReadOnlyList<PdfValue>? ArrayValue => _items;

    public (long Number, long Generation)? RefValue => Kind == PdfKind.Ref ? (_number, _generation) : null;

    /// <summary>The characters of a string object: literal or hexadecimal, PDFDocEncoding (read as Latin-1) or UTF-16BE.</summary>
    public string? TextValue
    {
        get
        {
            if (Kind != PdfKind.String || StringBytes(_raw!) is not { } bytes) return null;
            if (bytes.Length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF)
            {
                var units = new char[(bytes.Length - 2) / 2];
                for (var index = 0; index < units.Length; index++)
                    units[index] = (char)(bytes[2 + index * 2] << 8 | bytes[3 + index * 2]);
                return new string(units);
            }
            return Encoding.Latin1.GetString(bytes);
        }
    }

    private static byte[]? StringBytes(byte[] raw)
    {
        if (raw.Length < 2) return null;
        if (raw[0] == (byte)'<')
        {
            var digits = new List<byte>(raw.Length);
            for (var index = 1; index < raw.Length - 1; index++)
            {
                if (PdfParser.IsSpace(raw[index])) continue;
                if (PdfParser.HexValue(raw[index]) is not { } value) return null;
                digits.Add(value);
            }
            if (digits.Count % 2 == 1) digits.Add(0);
            var packed = new byte[digits.Count / 2];
            for (var index = 0; index < packed.Length; index++) packed[index] = (byte)(digits[index * 2] << 4 | digits[index * 2 + 1]);
            return packed;
        }
        var result = new List<byte>(raw.Length);
        var at = 1;
        var end = raw.Length - 1;
        while (at < end)
        {
            var current = raw[at++];
            if (current != (byte)'\\' || at >= end)
            {
                // A bare end of line inside a literal string is one line feed.
                if (current == 0x0D)
                {
                    if (at < end && raw[at] == 0x0A) at++;
                    result.Add(0x0A);
                }
                else result.Add(current);
                continue;
            }
            var escaped = raw[at++];
            switch (escaped)
            {
                case (byte)'n': result.Add(0x0A); break;
                case (byte)'r': result.Add(0x0D); break;
                case (byte)'t': result.Add(0x09); break;
                case (byte)'b': result.Add(0x08); break;
                case (byte)'f': result.Add(0x0C); break;
                case 0x0D: if (at < end && raw[at] == 0x0A) at++; break;   // line continuation
                case 0x0A: break;
                case >= (byte)'0' and <= (byte)'7':
                    var value = escaped - (byte)'0';
                    var count = 1;
                    while (count < 3 && at < end && raw[at] is >= (byte)'0' and <= (byte)'7')
                    {
                        value = value << 3 | (raw[at] - (byte)'0');
                        at++;
                        count++;
                    }
                    result.Add(unchecked((byte)value));
                    break;
                default: result.Add(escaped); break;
            }
        }
        return [.. result];
    }

    /// <summary>The object in PDF syntax, with only the white space the syntax needs.</summary>
    public void Write(List<byte> output)
    {
        void Token(string text)
        {
            // Two regular tokens need white space between them; a delimiter separates by itself.
            if (output.Count > 0 && text.Length > 0)
            {
                var last = output[^1];
                if (!PdfParser.IsSpace(last) && !PdfParser.IsDelimiter(last) && !PdfParser.IsDelimiter((byte)text[0])) output.Add(0x20);
            }
            foreach (var character in text) output.Add((byte)character);
        }
        switch (Kind)
        {
            case PdfKind.Null: Token("null"); break;
            case PdfKind.Bool: Token(_flag ? "true" : "false"); break;
            case PdfKind.Number: Token(_text!); break;
            case PdfKind.String: output.AddRange(_raw!); break;
            // A name goes back as the bytes it was read from, also when they are not ASCII.
            case PdfKind.Name: AddLatin1(output, _text!); break;
            case PdfKind.Ref: Token(string.Create(CultureInfo.InvariantCulture, $"{_number} {_generation} R")); break;
            case PdfKind.Array:
                output.Add((byte)'[');
                foreach (var item in _items!) item.Write(output);
                output.Add((byte)']');
                break;
            case PdfKind.Dict:
                output.Add((byte)'<'); output.Add((byte)'<');
                foreach (var (key, value) in _dict!.Entries)
                {
                    AddLatin1(output, key);
                    value.Write(output);
                }
                output.Add((byte)'>'); output.Add((byte)'>');
                break;
        }
    }

    private static void AddLatin1(List<byte> output, string text)
    {
        foreach (var character in text) output.Add(unchecked((byte)character));
    }

    /// <summary>The object as text, one character per byte.</summary>
    public string Serialized
    {
        get
        {
            var output = new List<byte>();
            Write(output);
#if NETFRAMEWORK
            return Encoding.Latin1.GetString(output.ToArray());
#else
            return PdfParser.Latin1(System.Runtime.InteropServices.CollectionsMarshal.AsSpan(output));
#endif
        }
    }

    /// <summary>A string for text the signer writes itself: a literal for ASCII, UTF-16BE in hex for anything else.</summary>
    public static PdfValue TextString(string value)
    {
        var raw = new List<byte>(value.Length + 8);
        if (value.Any(character => character >= 0x80))
        {
            raw.AddRange("<FEFF"u8);
            foreach (var unit in value)
                foreach (var shift in (ReadOnlySpan<int>)[12, 8, 4, 0]) raw.Add((byte)"0123456789ABCDEF"[unit >> shift & 0xF]);
            raw.Add((byte)'>');
            return String([.. raw]);
        }
        raw.Add((byte)'(');
        foreach (var character in value)
        {
            switch (character)
            {
                case '(' or ')' or '\\': raw.Add((byte)'\\'); raw.Add((byte)character); break;
                case '\r': raw.AddRange("\\r"u8); break;
                case '\n': raw.AddRange("\\n"u8); break;
                default: raw.Add((byte)character); break;
            }
        }
        raw.Add((byte)')');
        return String([.. raw]);
    }
}

/// <summary>
/// A dictionary with its entries in source order. Keys are compared without <c>#xx</c> escapes; the last of
/// two equal keys counts, as it does for the readers that accept such a file. Never changed in place:
/// <see cref="With"/> gives a copy, so an object read from the file stays what the file says.
/// </summary>
internal sealed class PdfDict
{
    public static readonly PdfDict Empty = new([]);

    public PdfDict(IReadOnlyList<(string Key, PdfValue Value)> entries) => Entries = entries;

    public IReadOnlyList<(string Key, PdfValue Value)> Entries { get; }

    public static string DecodedName(string raw)
    {
        if (!raw.Contains('#')) return raw;
        var bytes = Encoding.UTF8.GetBytes(raw);
        var decoded = new List<byte>(bytes.Length);
        var index = 0;
        while (index < bytes.Length)
        {
            if (bytes[index] == (byte)'#' && index + 2 < bytes.Length &&
                PdfParser.HexValue(bytes[index + 1]) is { } high && PdfParser.HexValue(bytes[index + 2]) is { } low)
            {
                decoded.Add((byte)(high << 4 | low));
                index += 3;
            }
            else decoded.Add(bytes[index++]);
        }
        return Encoding.UTF8.GetString([.. decoded]);
    }

    public PdfValue? this[string key]
    {
        get
        {
            for (var index = Entries.Count - 1; index >= 0; index--)
                if (DecodedName(Entries[index].Key) == key) return Entries[index].Value;
            return null;
        }
    }

    /// <summary>A copy with <paramref name="key"/> set, or removed when <paramref name="value"/> is null.</summary>
    public PdfDict With(string key, PdfValue? value)
    {
        var kept = new List<(string, PdfValue)>(Entries.Count + 1);
        var placed = value is null;
        foreach (var entry in Entries)
        {
            if (DecodedName(entry.Key) != key) kept.Add(entry);
            // The first of several equal keys keeps its place and its spelling; the others go.
            else if (!placed) { kept.Add((entry.Key, value!)); placed = true; }
        }
        if (!placed) kept.Add((key, value!));
        return new PdfDict(kept);
    }

    public string Serialized => PdfValue.Dict(this).Serialized;
}

/// <summary>
/// Reads PDF objects from bytes. <see cref="Position"/> moves past what was read. A method that cannot read
/// what it was asked for returns null instead of throwing: a damaged file is scanned object by object, and a
/// thrown exception for each failure would make that scan slow.
/// </summary>
internal sealed class PdfParser(byte[] bytes, int position = 0)
{
    private const int MaximumDepth = 200;

    public byte[] Bytes { get; } = bytes;
    public int Position { get; set; } = position;

    /// <summary>Bytes as text, one character per byte.</summary>
    public static string Latin1(ReadOnlySpan<byte> bytes) => Encoding.Latin1.GetString(bytes);

    public static bool IsSpace(byte value) => value is 0x20 or 0x0A or 0x0D or 0x09 or 0x0C or 0x00;

    public static bool IsDelimiter(byte value) =>
        value is (byte)'(' or (byte)')' or (byte)'<' or (byte)'>' or (byte)'[' or (byte)']' or (byte)'{' or (byte)'}' or (byte)'/' or (byte)'%';

    public static byte? HexValue(byte value) => value switch
    {
        >= (byte)'0' and <= (byte)'9' => (byte)(value - '0'),
        >= (byte)'a' and <= (byte)'f' => (byte)(value - 'a' + 10),
        >= (byte)'A' and <= (byte)'F' => (byte)(value - 'A' + 10),
        _ => null,
    };

    /// <summary>A whole number with an optional sign, as Swift's <c>Int(_:)</c> reads it; null for anything else.</summary>
    public static long? Integer(string text) =>
        long.TryParse(text, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var value) ? value : null;

    /// <summary>White space and comments.</summary>
    public void SkipSpace()
    {
        while (Position < Bytes.Length)
        {
            var current = Bytes[Position];
            if (IsSpace(current)) Position++;
            else if (current == (byte)'%')
                while (Position < Bytes.Length && Bytes[Position] != 0x0A && Bytes[Position] != 0x0D) Position++;
            else return;
        }
    }

    /// <summary>The characters up to the next white space or delimiter.</summary>
    public string RegularToken()
    {
        var start = Position;
        while (Position < Bytes.Length && !IsSpace(Bytes[Position]) && !IsDelimiter(Bytes[Position])) Position++;
        return Latin1(Bytes.AsSpan(start, Position - start));
    }

    /// <summary>True, and past it, when the next token is exactly <paramref name="keyword"/>.</summary>
    public bool Take(ReadOnlySpan<byte> keyword)
    {
        var save = Position;
        SkipSpace();
        if (Position + keyword.Length > Bytes.Length || !Bytes.AsSpan(Position, keyword.Length).SequenceEqual(keyword))
        {
            Position = save;
            return false;
        }
        var after = Position + keyword.Length;
        if (after < Bytes.Length && !IsSpace(Bytes[after]) && !IsDelimiter(Bytes[after]))
        {
            Position = save;
            return false;
        }
        Position = after;
        return true;
    }

    public long? UnsignedInteger()
    {
        SkipSpace();
        var save = Position;
        var token = RegularToken();
        if (token.Length == 0 || token.Any(character => character is < '0' or > '9') || Integer(token) is not { } value)
        {
            Position = save;
            return null;
        }
        return value;
    }

    private static bool IsNumber(string token)
    {
        var digits = 0;
        for (var index = 0; index < token.Length; index++)
        {
            switch (token[index])
            {
                case >= '0' and <= '9': digits++; break;
                case '+' or '-': if (index != 0) return false; break;
                case '.': break;
                default: return false;
            }
        }
        return digits > 0;
    }

    public PdfValue? Value(int depth = 0)
    {
        if (depth >= MaximumDepth) return null;
        SkipSpace();
        if (Position >= Bytes.Length) return null;
        switch (Bytes[Position])
        {
            case (byte)'<':
                if (Position + 1 < Bytes.Length && Bytes[Position + 1] == (byte)'<')
                {
                    Position += 2;
                    var entries = new List<(string, PdfValue)>();
                    while (true)
                    {
                        SkipSpace();
                        if (Position >= Bytes.Length) return null;
                        if (Bytes[Position] == (byte)'>')
                        {
                            if (Position + 1 >= Bytes.Length || Bytes[Position + 1] != (byte)'>') return null;
                            Position += 2;
                            return PdfValue.Dict(new PdfDict(entries));
                        }
                        if (Bytes[Position] != (byte)'/') return null;
                        Position++;
                        var key = "/" + RegularToken();
                        if (Value(depth + 1) is not { } entry) return null;
                        entries.Add((key, entry));
                    }
                }
                var hexStart = Position++;
                while (Position < Bytes.Length && Bytes[Position] != (byte)'>')
                {
                    if (HexValue(Bytes[Position]) is null && !IsSpace(Bytes[Position])) return null;
                    Position++;
                }
                if (Position >= Bytes.Length) return null;
                Position++;
                return PdfValue.String(Bytes.AsSpan(hexStart, Position - hexStart).ToArray());
            case (byte)'(':
                var start = Position;
                var open = 0;
                while (Position < Bytes.Length)
                {
                    var current = Bytes[Position++];
                    if (current == (byte)'\\') Position++;
                    else if (current == (byte)'(') open++;
                    else if (current == (byte)')' && --open == 0)
                        return PdfValue.String(Bytes.AsSpan(start, Math.Min(Position, Bytes.Length) - start).ToArray());
                }
                return null;
            case (byte)'/':
                Position++;
                return PdfValue.Name("/" + RegularToken());
            case (byte)'[':
                Position++;
                var items = new List<PdfValue>();
                while (true)
                {
                    SkipSpace();
                    if (Position >= Bytes.Length) return null;
                    if (Bytes[Position] == (byte)']')
                    {
                        Position++;
                        return PdfValue.Array(items);
                    }
                    if (Value(depth + 1) is not { } item) return null;
                    items.Add(item);
                }
            default:
                var token = RegularToken();
                switch (token)
                {
                    case "": return null;
                    case "true": return PdfValue.Bool(true);
                    case "false": return PdfValue.Bool(false);
                    case "null": return PdfValue.Null;
                }
                if (!IsNumber(token)) return null;
                // "12 0 R" is a reference; "12 0" followed by anything else is two numbers.
                if (Integer(token) is { } number && number >= 0 && token[0] != '+')
                {
                    var save = Position;
                    if (UnsignedInteger() is { } generation && Take("R"u8)) return PdfValue.Ref(number, generation);
                    Position = save;
                }
                return PdfValue.Number(token);
        }
    }

    /// <summary>
    /// <c>N G obj</c> and the object after it. <c>Stream</c> is the offset of the first byte of stream data when
    /// the object is a stream; the caller finds its end from /Length.
    /// </summary>
    public (long Number, long Generation, PdfValue Value, int? Stream)? IndirectObject()
    {
        if (UnsignedInteger() is not { } number || UnsignedInteger() is not { } generation || !Take("obj"u8)) return null;
        if (Value() is not { } value) return null;
        var save = Position;
        if (!Take("stream"u8))
        {
            Position = save;
            return (number, generation, value, null);
        }
        // The keyword is followed by CR LF or LF; the data starts right after it.
        if (Position < Bytes.Length && Bytes[Position] == 0x0D) Position++;
        if (Position < Bytes.Length && Bytes[Position] == 0x0A) Position++;
        return (number, generation, value, Position);
    }
}
