using System.Globalization;
using System.IO.Compression;
using System.Numerics;
using System.Text;

namespace MoldSign.Core;

/// <summary>
/// Why a PDF cannot be signed: the message of the <see cref="CardException"/> of kind
/// <see cref="CardErrorKind.Format"/> the signer throws. Apps compare with these to show their own wording.
/// The texts are the same in the Swift and Kotlin cores.
/// </summary>
public static class PdfSigningFailure
{
    /// <summary>
    /// The file has an /Encrypt entry: a password, or restrictions on printing and editing. The vendor suite
    /// refuses these too. A signature written without encrypting its own objects would break the file.
    /// </summary>
    public const string Encrypted = "The PDF is protected with a password or restrictions and cannot be signed";
    public const string Damaged = "The PDF is damaged or has a structure that is not supported";
    /// <summary>The picture chosen for the stamp is not an SVG file the stamp can draw (see <see cref="SvgEmblem"/>).</summary>
    public const string Emblem = "The stamp picture is not a supported SVG file";
}

internal enum PdfLocationKind { Free, Offset, Compressed }

/// <summary>Where one object is: free (next free number), at an offset (with its generation), or in an object stream (with its index there).</summary>
internal readonly record struct PdfLocation(PdfLocationKind Kind, long First, long Second)
{
    public static PdfLocation Free(long next) => new(PdfLocationKind.Free, next, 0);
    public static PdfLocation Offset(long offset, long generation) => new(PdfLocationKind.Offset, offset, generation);
    public static PdfLocation Compressed(long stream, long index) => new(PdfLocationKind.Compressed, stream, index);
}

/// <summary>
/// Where the objects of a PDF are (ISO 32000-1 §7.5): classic cross-reference tables, cross-reference
/// streams, object streams, hybrid files, incremental updates and linearized files, whose last trailer in
/// the file is not the one that names the catalog. Objects are read on request.
///
/// A file whose cross-reference data cannot be followed is read once from start to end instead, as viewers
/// do, and counts as <see cref="Rebuilt"/>. Port of Swift <c>PDFStructure</c>.
/// </summary>
internal sealed class PdfStructure
{
    private const int MaximumInflatedBytes = 128 << 20;

    /// <summary>
    /// No file has more objects than this. A larger number in a table, a size or an object's header is not
    /// believed, and no object of an update gets a larger one: a reader, this one included, would not find it.
    /// </summary>
    public const long ObjectNumberLimit = int.MaxValue;

    /// <summary>
    /// How many objects a file of this size is believed to list, and how many bytes its object streams may unpack
    /// to in all. A few kilobytes of compressed zeros can otherwise claim millions of table entries or gigabytes
    /// of objects. Past either limit the table is not believed (the file is then read by scanning it) or the file
    /// is refused as damaged. The Swift and Kotlin readers have the same limits.
    /// </summary>
    public long EntryLimit => Math.Min(8_388_608L, 65_536L + Bytes.Length);
    public long UnpackedLimit => 8L * 1_048_576 + 64L * Bytes.Length;
    private long _unpacked;
    private static readonly string[] s_trailerKeys = ["/Root", "/Info", "/ID", "/Encrypt"];

    private Dictionary<long, PdfLocation> _locations = [];
    private readonly Dictionary<long, (byte[] Data, List<(long Number, long Offset)> Index)> _objectStreams = [];
    private readonly Dictionary<long, PdfValue> _cache = [];

    /// <summary>The file from its <c>%PDF-</c> header on.</summary>
    public byte[] Bytes { get; }
    /// <summary>
    /// Bytes before <c>%PDF-</c>. Readers count every offset from the header, so <see cref="Bytes"/> starts there
    /// and the offsets of an update are written the same way. Zero in an ordinary file.
    /// </summary>
    public int Origin { get; }
    public IReadOnlyDictionary<long, PdfLocation> Locations => _locations;
    /// <summary>The newest value of each trailer entry along the chain of cross-reference sections.</summary>
    public PdfDict Trailer { get; private set; } = PdfDict.Empty;
    /// <summary>The number after the file's last <c>startxref</c>: what <c>/Prev</c> of an update names.</summary>
    public long? LastXRefOffset { get; }
    /// <summary>The newest cross-reference section is a stream, so an update is written as one too.</summary>
    public bool UsesXRefStream { get; private set; }
    public bool Rebuilt { get; private set; }
    public long NextObjectNumber { get; private set; } = 1;

    public static CardException Damaged() => new(CardErrorKind.Format, PdfSigningFailure.Damaged);

    private static bool IsDamage(Exception error) =>
        error is CardException { Kind: CardErrorKind.Format } && error.Message == PdfSigningFailure.Damaged;

    public PdfStructure(byte[] data)
    {
        ArgumentNullException.ThrowIfNull(data);
        var header = Find("%PDF-"u8, data, 0, Math.Min(data.Length, 1024));
        if (header < 0) throw Damaged();
        Origin = header;
        Bytes = header == 0 ? data : data.AsSpan(header).ToArray();
        var keyword = Bytes.AsSpan().LastIndexOf("startxref"u8);
        if (keyword >= 0) LastXRefOffset = new PdfParser(Bytes, keyword + 9).UnsignedInteger();
        try
        {
            if (LastXRefOffset is not { } first) throw Damaged();
            LoadChain(first);
            // An encrypted file is refused by the signer; its objects cannot be read here.
            if (!IsEncrypted) Catalog();
        }
        catch (Exception error) when (IsDamage(error))
        {
            Rebuild();
            if (!IsEncrypted) Catalog();
        }
    }

    public bool IsEncrypted => Trailer["/Encrypt"] is not null;

    public (long Number, long Generation) Root() => Trailer["/Root"]?.RefValue ?? throw Damaged();

    public PdfDict Catalog()
    {
        if (Object(Root().Number).DictValue is not { } catalog || catalog["/Pages"] is null) throw Damaged();
        return catalog;
    }

    public long Generation(long number) =>
        _locations.TryGetValue(number, out var location) && location.Kind == PdfLocationKind.Offset ? location.Second : 0;

    // MARK: - Objects

    /// <summary>The object, or null (the PDF null object) when the file does not define it (§7.3.10).</summary>
    public PdfValue Object(long number, int depth = 0)
    {
        if (_cache.TryGetValue(number, out var cached)) return cached;
        if (depth >= 32) throw Damaged();
        var value = PdfValue.Null;
        if (_locations.TryGetValue(number, out var location))
        {
            switch (location.Kind)
            {
                case PdfLocationKind.Offset:
                    if (location.First < 0 || location.First >= Bytes.Length) throw Damaged();
                    if (new PdfParser(Bytes, (int)location.First).IndirectObject() is not { } found || found.Number != number) throw Damaged();
                    value = found.Value;
                    break;
                case PdfLocationKind.Compressed:
                    var container = ObjectStream(location.First, depth + 1);
                    var members = container.Index;
                    var at = location.Second >= 0 && location.Second < members.Count && members[(int)location.Second].Number == number
                        ? (int)location.Second : members.FindIndex(member => member.Number == number);
                    if (at < 0 || members[at].Offset >= container.Data.Length) throw Damaged();
                    value = new PdfParser(container.Data, (int)members[at].Offset).Value() ?? throw Damaged();
                    break;
            }
        }
        _cache[number] = value;
        return value;
    }

    /// <summary>Follows references until an object that is not one.</summary>
    public PdfValue? Resolve(PdfValue? value, int depth = 0)
    {
        if (value?.RefValue is not { } reference) return value;
        if (depth >= 16) throw Damaged();
        return Resolve(Object(reference.Number, depth + 1), depth + 1);
    }

    private (byte[] Data, List<(long Number, long Offset)> Index) ObjectStream(long number, int depth)
    {
        if (_objectStreams.TryGetValue(number, out var known)) return known;
        if (!_locations.TryGetValue(number, out var location) || location.Kind != PdfLocationKind.Offset ||
            location.First < 0 || location.First >= Bytes.Length) throw Damaged();
        if (new PdfParser(Bytes, (int)location.First).IndirectObject() is not { } found || found.Number != number ||
            found.Value.DictValue is not { } dict || found.Stream is not { } start ||
            dict["/N"]?.IntValue is not { } count || dict["/First"]?.IntValue is not { } first ||
            count < 0 || count > 1_000_000 || first < 0) throw Damaged();
        var data = DecodedStream(dict, start, depth);
        if (first > data.Length || data.Length > UnpackedLimit - _unpacked) throw Damaged();
        _unpacked += data.Length;
        var header = new PdfParser(data);
        var index = new List<(long, long)>((int)Math.Min(count, 4096));
        for (long member = 0; member < count; member++)
        {
            if (header.UnsignedInteger() is not { } memberNumber || header.UnsignedInteger() is not { } relative ||
                memberNumber > ObjectNumberLimit || relative > data.Length) throw Damaged();
            index.Add((memberNumber, first + relative));
        }
        var stream = (data, index);
        _objectStreams[number] = stream;
        return stream;
    }

    // MARK: - Streams

    private byte[] RawStream(PdfDict dict, int start, int depth)
    {
        if (start > Bytes.Length) throw Damaged();
        long? length = null;
        var declared = dict["/Length"];
        if (declared?.Kind == PdfKind.Number) length = declared.IntValue;
        else if (declared?.RefValue is { } reference)
        {
            try { length = Object(reference.Number, depth + 1).IntValue; }
            catch (Exception error) when (IsDamage(error)) { length = null; }
        }
        if (length is { } known && known >= 0 && known <= Bytes.Length - start)
        {
            var end = start + (int)known;
            if (new PdfParser(Bytes, end).Take("endstream"u8)) return Bytes.AsSpan(start, end - start).ToArray();
        }
        // /Length is missing or wrong: the data ends before the next "endstream".
        var stop = Find("endstream"u8, Bytes, start, Bytes.Length);
        if (stop < 0) throw Damaged();
        if (stop > start && Bytes[stop - 1] == 0x0A) stop--;
        if (stop > start && Bytes[stop - 1] == 0x0D) stop--;
        return Bytes.AsSpan(start, stop - start).ToArray();
    }

    private byte[] DecodedStream(PdfDict dict, int start, int depth)
    {
        var data = RawStream(dict, start, depth);
        var filters = new List<string>();
        // The depth goes along: a stream whose filter is an object kept in that same stream must end, not recurse.
        var filter = Resolve(dict["/Filter"], depth);
        if (filter?.Kind == PdfKind.Name) filters.Add(filter.NameValue ?? "");
        else if (filter?.ArrayValue is { } names) filters.AddRange(names.Select(name => name.NameValue).OfType<string>());
        var parameters = new List<PdfDict?>();
        var declared = Resolve(dict["/DecodeParms"], depth);
        if (declared?.DictValue is { } single) parameters.Add(single);
        else if (declared?.ArrayValue is { } list) parameters.AddRange(list.Select(item => Resolve(item, depth)?.DictValue));
        for (var position = 0; position < filters.Count; position++)
        {
            switch (filters[position])
            {
                case "/FlateDecode" or "/Fl":
                    data = WithoutPredictor(Inflate(data), position < parameters.Count ? parameters[position] : null);
                    break;
                case "/ASCIIHexDecode" or "/AHx":
                    var digits = new List<byte>(data.Length);
                    foreach (var value in data)
                    {
                        if (value == (byte)'>') break;
                        if (PdfParser.HexValue(value) is { } digit) digits.Add(digit);
                    }
                    if (digits.Count % 2 == 1) digits.Add(0);
                    data = new byte[digits.Count / 2];
                    for (var index = 0; index < data.Length; index++) data[index] = (byte)(digits[index * 2] << 4 | digits[index * 2 + 1]);
                    break;
                default:
                    throw Damaged();
            }
        }
        return data;
    }

    /// <summary>
    /// A zlib stream (RFC 1950) with a bound on the output against decompression bombs. Only the structure is
    /// inflated, never page content. As in the Swift core, a wrong Adler-32 trailer does not refuse the data.
    /// </summary>
    internal static byte[] Inflate(byte[] input, int limit = MaximumInflatedBytes)
    {
        if (input.Length < 2 || (input[0] & 0x0F) != 8 || (input[0] << 8 | input[1]) % 31 != 0 || (input[1] & 0x20) != 0) throw Damaged();
        try
        {
            using var zlib = new ZLibStream(new MemoryStream(input, writable: false), CompressionMode.Decompress);
            return ReadBounded(zlib, limit);
        }
        catch (InvalidDataException)
        {
            // The checksum, or the data. Raw deflate tells which: it reads the same data and no checksum.
            try
            {
                using var deflate = new DeflateStream(new MemoryStream(input, 2, input.Length - 2, writable: false), CompressionMode.Decompress);
                return ReadBounded(deflate, limit);
            }
            catch (InvalidDataException) { throw Damaged(); }
        }
    }

    private static byte[] ReadBounded(Stream source, int limit)
    {
        using var output = new MemoryStream();
        var buffer = new byte[81920];
        while (true)
        {
            var read = source.Read(buffer, 0, buffer.Length);
            if (read == 0) return output.ToArray();
            if (output.Length + read > limit) throw Damaged();
            output.Write(buffer, 0, read);
        }
    }

    /// <summary>PNG predictors (10–15), the ones cross-reference and object streams use.</summary>
    private static byte[] WithoutPredictor(byte[] data, PdfDict? parameters)
    {
        var predictor = parameters?["/Predictor"]?.IntValue ?? 1;
        if (predictor == 1) return data;
        var colors = parameters?["/Colors"]?.IntValue ?? 1;
        var bits = parameters?["/BitsPerComponent"]?.IntValue ?? 8;
        var columns = parameters?["/Columns"]?.IntValue ?? 1;
        if (predictor < 10 || colors <= 0 || bits <= 0 || columns <= 0) throw Damaged();
        // Sizes from the file: computed without a number range, so a huge one is only a row that holds nothing.
        var sample = (BigInteger)colors * bits;
        var wide = (sample * columns + 7) / 8;
        if (wide > data.Length) return [];
        var row = (int)wide;
        var pixel = (int)BigInteger.Max(1, BigInteger.Min(sample / 8, int.MaxValue));
        var output = new byte[data.Length / (row + 1) * row];
        var written = 0;
        var previous = new byte[row];
        var current = new byte[row];
        var position = 0;
        while (position + 1 + row <= data.Length)
        {
            var kind = data[position];
            data.AsSpan(position + 1, row).CopyTo(current);
            switch (kind)
            {
                case 0:
                    break;
                case 1:
                    for (var index = pixel; index < row; index++) current[index] = unchecked((byte)(current[index] + current[index - pixel]));
                    break;
                case 2:
                    for (var index = 0; index < row; index++) current[index] = unchecked((byte)(current[index] + previous[index]));
                    break;
                case 3:
                    for (var index = 0; index < row; index++)
                    {
                        var left = index >= pixel ? current[index - pixel] : 0;
                        current[index] = unchecked((byte)(current[index] + (left + previous[index]) / 2));
                    }
                    break;
                case 4:
                    for (var index = 0; index < row; index++)
                    {
                        int left = index >= pixel ? current[index - pixel] : 0;
                        int up = previous[index];
                        int corner = index >= pixel ? previous[index - pixel] : 0;
                        var estimate = left + up - corner;
                        int toLeft = Math.Abs(estimate - left), toUp = Math.Abs(estimate - up), toCorner = Math.Abs(estimate - corner);
                        var chosen = toLeft <= toUp && toLeft <= toCorner ? left : toUp <= toCorner ? up : corner;
                        current[index] = unchecked((byte)(current[index] + chosen));
                    }
                    break;
                default:
                    throw Damaged();
            }
            current.AsSpan().CopyTo(output.AsSpan(written));
            written += row;
            (previous, current) = (current, previous);
            position += 1 + row;
        }
        return output;
    }

    // MARK: - Cross-reference chain

    private sealed record Section(Dictionary<long, PdfLocation> Entries, PdfDict Trailer, bool IsStream);

    private void LoadChain(long first)
    {
        var pending = new Queue<long>([first]);
        var seen = new HashSet<long>();
        var newest = true;
        long? largestSize = null;
        while (pending.Count > 0)
        {
            var offset = pending.Dequeue();
            if (!seen.Add(offset)) continue;
            if (seen.Count > 4096) throw Damaged();
            DocumentRegex.CheckBudget();
            var section = ReadSection(offset);
            if (newest) { UsesXRefStream = section.IsStream; newest = false; }
            // Hybrid file: the stream named by /XRefStm supplies what this table lists as free.
            if (!section.IsStream && section.Trailer["/XRefStm"]?.IntValue is { } hybrid && seen.Add(hybrid))
            {
                foreach (var (number, location) in ReadSection(hybrid).Entries)
                {
                    if (section.Entries.TryGetValue(number, out var listed) && listed.Kind == PdfLocationKind.Offset) continue;
                    if (location.Kind == PdfLocationKind.Free) continue;
                    section.Entries[number] = location;
                }
            }
            foreach (var (number, location) in section.Entries) _locations.TryAdd(number, location);
            if (_locations.Count > EntryLimit) throw Damaged();
            foreach (var (rawKey, value) in section.Trailer.Entries)
            {
                var key = PdfDict.DecodedName(rawKey);
                if (key == "/Size" && value.IntValue is { } size && size <= ObjectNumberLimit) largestSize = Math.Max(largestSize ?? size, size);
                if (s_trailerKeys.Contains(key) && Trailer[key] is null) Trailer = Trailer.With(key, value);
            }
            if (section.Trailer["/Prev"]?.IntValue is { } previous) pending.Enqueue(previous);
        }
        NextObjectNumber = Math.Max(largestSize ?? 1, HighestNumber() + 1);
    }

    private long HighestNumber() => _locations.Count == 0 ? 0 : Math.Min(_locations.Keys.Max(), long.MaxValue - 1);

    private Section ReadSection(long offset)
    {
        if (offset < 0 || offset >= Bytes.Length) throw Damaged();
        var parser = new PdfParser(Bytes, (int)offset);
        var entries = new Dictionary<long, PdfLocation>();
        if (parser.Take("xref"u8))
        {
            while (!parser.Take("trailer"u8))
            {
                if (parser.UnsignedInteger() is not { } start || parser.UnsignedInteger() is not { } count || count > 8_388_608 ||
                    start > ObjectNumberLimit) throw Damaged();
                for (long index = 0; index < count; index++)
                {
                    if (parser.UnsignedInteger() is not { } position || parser.UnsignedInteger() is not { } generation) throw Damaged();
                    bool free;
                    if (parser.Take("n"u8)) free = false; else if (parser.Take("f"u8)) free = true; else throw Damaged();
                    // Some writers number the first subsection from 1 although it starts with the free head.
                    if (index == 0 && start == 1 && free && generation == 65535) start = 0;
                    if (start > long.MaxValue - index) throw Damaged();
                    entries.TryAdd(start + index, free || position == 0 ? PdfLocation.Free(position) : PdfLocation.Offset(position, generation));
                }
            }
            return new Section(entries, parser.Value()?.DictValue ?? throw Damaged(), false);
        }
        if (parser.IndirectObject() is not { } found || found.Value.DictValue is not { } dict || found.Stream is not { } data ||
            dict["/Type"]?.NameValue != "/XRef" || dict["/W"]?.ArrayValue is not { } declared) throw Damaged();
        var widths = declared.Select(item => item.IntValue).OfType<long>().ToArray();
        if (widths.Length != 3 || widths.Any(width => width is < 0 or > 8) || widths[1] <= 0) throw Damaged();
        var rows = DecodedStream(dict, data, 0);
        var size = dict["/Size"]?.IntValue ?? 0;
        var ranges = dict["/Index"]?.ArrayValue?.Select(item => item.IntValue).OfType<long>().ToArray() ?? [0, size];
        if (ranges.Length % 2 != 0) throw Damaged();
        var rowWidth = (int)(widths[0] + widths[1] + widths[2]);
        if (rows.Length / rowWidth > EntryLimit) throw Damaged();
        var at = 0;
        long Field(long length)
        {
            long value = 0;
            for (var index = 0; index < length; index++) value = value << 8 | rows[at++];
            return value;
        }
        for (var pair = 0; pair < ranges.Length; pair += 2)
        {
            long firstNumber = ranges[pair], count = ranges[pair + 1];
            if (firstNumber < 0 || count < 0 || firstNumber > ObjectNumberLimit || count > ObjectNumberLimit) throw Damaged();
            for (long index = 0; index < count; index++)
            {
                if (at + rowWidth > rows.Length) break;
                var kind = widths[0] == 0 ? 1 : Field(widths[0]);
                var second = Field(widths[1]);
                var third = Field(widths[2]);
                if (firstNumber > long.MaxValue - index) throw Damaged();
                var number = firstNumber + index;
                if (entries.ContainsKey(number)) continue;
                switch (kind)
                {
                    case 0: entries[number] = PdfLocation.Free(second); break;
                    case 1: entries[number] = second == 0 ? PdfLocation.Free(0) : PdfLocation.Offset(second, third); break;
                    case 2: entries[number] = PdfLocation.Compressed(second, third); break;
                    // An unknown type is a reference to the null object.
                }
            }
        }
        return new Section(entries, dict, true);
    }

    // MARK: - Reading the whole file when the cross-reference data is unusable

    // Locate the two number tokens immediately before "obj" without scanning a
    // whole binary stream as text. The caller decides which generations to inspect.
    internal static (int Offset, int NumberLength, int GenerationStart, int GenerationLength)?
        ObjectHeader(byte[] bytes, int at, bool verification = false)
    {
        static bool Digit(byte value) => value is >= (byte)'0' and <= (byte)'9';
        // The verifier must also see malformed candidates previously found by
        // (?<!\d)\d+\s+0\s+obj\b. The cross-reference repair stays strict.
        bool Space(byte value) => PdfParser.IsSpace(value) || verification && value is 0x0B or 0x85 or 0xA0;
        var after = at + 3;
        if (after < bytes.Length && !PdfParser.IsSpace(bytes[after]) && !PdfParser.IsDelimiter(bytes[after]) &&
            (!verification || char.IsLetterOrDigit((char)bytes[after]) || bytes[after] == (byte)'_')) return null;
        var cursor = at - 1;
        if (cursor < 0 || !Space(bytes[cursor])) return null;
        while (cursor >= 0 && Space(bytes[cursor])) cursor--;
        var generationEnd = cursor;
        while (cursor >= 0 && Digit(bytes[cursor])) cursor--;
        if (cursor >= generationEnd || cursor < 0 || !Space(bytes[cursor])) return null;
        var generationStart = cursor + 1;
        while (cursor >= 0 && Space(bytes[cursor])) cursor--;
        var numberEnd = cursor;
        while (cursor >= 0 && Digit(bytes[cursor])) cursor--;
        if (cursor >= numberEnd || !verification && cursor >= 0 &&
            !PdfParser.IsSpace(bytes[cursor]) && !PdfParser.IsDelimiter(bytes[cursor])) return null;
        return (cursor + 1, numberEnd - cursor, generationStart, generationEnd - generationStart + 1);
    }

    private void Rebuild()
    {
        _locations = [];
        Trailer = PdfDict.Empty;
        _cache.Clear();
        _objectStreams.Clear();
        _unpacked = 0;
        Rebuilt = true;
        UsesXRefStream = false;

        var found = new List<(long Number, long Generation, int Offset)>();
        var index = 0;
        while (Find("obj"u8, Bytes, index, Bytes.Length) is var at and >= 0)
        {
            index = at + 3;
            if (ObjectHeader(Bytes, at) is not { } header) continue;
            if (PdfParser.Integer(PdfParser.Latin1(Bytes.AsSpan(header.Offset, header.NumberLength))) is not { } number ||
                PdfParser.Integer(PdfParser.Latin1(Bytes.AsSpan(header.GenerationStart, header.GenerationLength))) is not { } generation) continue;
            if (number > ObjectNumberLimit) continue;
            found.Add((number, generation, header.Offset));
        }
        // Text inside a stream can look like an object header: skip what lies inside stream data.
        var outside = new List<(long Number, long Generation, int Offset)>();
        var dataEnd = 0;
        foreach (var candidate in found)
        {
            if (candidate.Offset < dataEnd) continue;
            DocumentRegex.CheckBudget();
            outside.Add(candidate);
            if (new PdfParser(Bytes, candidate.Offset).IndirectObject() is not { Stream: { } start } parsed) continue;
            var declared = parsed.Value.DictValue?["/Length"];
            if (declared?.Kind == PdfKind.Number && declared.IntValue is { } length && length >= 0 && length <= Bytes.Length - start &&
                new PdfParser(Bytes, start + (int)length).Take("endstream"u8))
            {
                dataEnd = start + (int)length;
                continue;
            }
            var stop = Find("endstream"u8, Bytes, start, Bytes.Length);
            dataEnd = stop < 0 ? start : stop;
        }
        found = outside;
        if (found.Count == 0) throw Damaged();
        // Later in the file is newer.
        foreach (var item in found) _locations[item.Number] = PdfLocation.Offset(item.Offset, item.Generation);

        var trailers = new List<(int Offset, PdfDict Dict)>();
        var search = 0;
        while (Find("trailer"u8, Bytes, search, Bytes.Length) is var at and >= 0)
        {
            DocumentRegex.CheckBudget();
            search = at + 7;
            if (new PdfParser(Bytes, search).Value()?.DictValue is { } dict) trailers.Add((at, dict));
        }
        var compressed = new Dictionary<long, (long Stream, int Index, int Offset)>();
        foreach (var item in found)
        {
            if (!_locations.TryGetValue(item.Number, out var location) || location.Kind != PdfLocationKind.Offset || location.First != item.Offset) continue;
            DocumentRegex.CheckBudget();
            if (new PdfParser(Bytes, item.Offset).IndirectObject() is not { Stream: not null } parsed || parsed.Value.DictValue is not { } dict) continue;
            switch (dict["/Type"]?.NameValue)
            {
                case "/XRef":
                    trailers.Add((item.Offset, dict));
                    break;
                case "/ObjStm":
                    List<(long Number, long Offset)> members;
                    try { members = ObjectStream(item.Number, 0).Index; }
                    catch (Exception error) when (IsDamage(error)) { continue; }
                    for (var position = 0; position < members.Count; position++)
                    {
                        var member = members[position].Number;
                        if (compressed.TryGetValue(member, out var known) && known.Offset > item.Offset) continue;
                        compressed[member] = (item.Number, position, item.Offset);
                        if (compressed.Count > EntryLimit) throw Damaged();
                    }
                    break;
            }
        }
        foreach (var (number, member) in compressed)
        {
            if (_locations.TryGetValue(number, out var location) && location.Kind == PdfLocationKind.Offset && location.First > member.Offset) continue;
            _locations[number] = PdfLocation.Compressed(member.Stream, member.Index);
            UsesXRefStream = true;
        }
        // Later in the file is newer; a stable order keeps that for equal offsets too.
        foreach (var candidate in trailers.OrderBy(trailer => trailer.Offset))
            foreach (var key in s_trailerKeys)
                if (candidate.Dict[key] is { } value) Trailer = Trailer.With(key, value);
        NextObjectNumber = HighestNumber() + 1;
    }

    // MARK: - Byte search

    /// <summary>The first place of <paramref name="pattern"/> that lies wholly inside [from, to), or -1.</summary>
    public static int Find(ReadOnlySpan<byte> pattern, byte[] bytes, int from, int to)
    {
        if (pattern.IsEmpty || from < 0) return -1;
        var end = Math.Min(to, bytes.Length);
        if (from > end - pattern.Length) return -1;
        var found = bytes.AsSpan(from, end - from).IndexOf(pattern);
        return found < 0 ? -1 : from + found;
    }
}

/// <summary>
/// The objects one signature adds to a PDF, and the cross-reference section that makes them part of it.
/// The original bytes stay as they are; everything is appended (§7.5.6). Port of Swift <c>PDFIncrement</c>.
/// </summary>
internal sealed class PdfIncrement(PdfStructure document)
{
    private readonly List<(long Number, long Generation, byte[] Bytes)> _objects = [];

    public long Next { get; private set; } = document.NextObjectNumber;

    public long Allocate() => Next <= PdfStructure.ObjectNumberLimit ? Next++ : throw PdfStructure.Damaged();

    /// <summary><paramref name="body"/> is what stands between <c>obj</c> and <c>endobj</c>. An object number that exists keeps its generation.</summary>
    public void Put(long number, string body)
    {
        var generation = document.Generation(number);
        _objects.Add((number, generation, Latin1(string.Create(CultureInfo.InvariantCulture, $"{number} {generation} obj\n{body}\nendobj\n"))));
    }

    // Bodies are Latin-1 text: one character per byte, as the values copied from the file were read.
    private static byte[] Latin1(string text)
    {
        var bytes = new byte[text.Length];
        for (var index = 0; index < text.Length; index++) bytes[index] = unchecked((byte)text[index]);
        return bytes;
    }

    /// <summary>Offset, from the start of the appended bytes, of the first occurrence of <paramref name="marker"/> inside object <paramref name="number"/>.</summary>
    public int? Position(string marker, long number)
    {
        var offset = 1;
        foreach (var item in _objects)
        {
            if (item.Number == number)
            {
                var found = PdfStructure.Find(Encoding.ASCII.GetBytes(marker), item.Bytes, 0, item.Bytes.Length);
                return found < 0 ? null : offset + found;
            }
            offset += item.Bytes.Length;
        }
        return null;
    }

    /// <summary>
    /// Everything to append after the original file, which ends at <paramref name="appendOffset"/> counted from
    /// its <c>%PDF-</c> header.
    /// </summary>
    public byte[] Finish(long appendOffset)
    {
        var output = new MemoryStream();
        output.WriteByte(0x0A);
        var offsets = new Dictionary<long, (long Offset, long Generation)>();
        foreach (var item in _objects)
        {
            offsets[item.Number] = (appendOffset + output.Length, item.Generation);
            output.Write(item.Bytes);
        }
        var root = document.Root();
        var tail = new StringBuilder(string.Create(CultureInfo.InvariantCulture, $"/Root {root.Number} {root.Generation} R"));
        if (!document.Rebuilt && document.LastXRefOffset is { } previous) tail.Append(CultureInfo.InvariantCulture, $" /Prev {previous}");
        if (document.Trailer["/Info"] is { Kind: PdfKind.Ref } info) tail.Append(" /Info ").Append(info.Serialized);
        if (document.Trailer["/ID"]?.ArrayValue is { Count: 2 } id) tail.Append(" /ID ").Append(PdfValue.Array(id).Serialized);

        // A rebuilt file gets a section that lists every object, so the result has sound cross-references.
        var listed = new SortedDictionary<long, PdfLocation>();
        if (document.Rebuilt)
            foreach (var (number, location) in document.Locations)
                if (number > 0 && location.Kind != PdfLocationKind.Free) listed[number] = location;
        foreach (var (number, entry) in offsets) listed[number] = PdfLocation.Offset(entry.Offset, entry.Generation);
        var numbers = listed.Keys.ToList();

        var start = appendOffset + output.Length;
        if (start >= uint.MaxValue) throw PdfStructure.Damaged();
        if (document.UsesXRefStream)
        {
            var stream = Allocate();
            listed[stream] = PdfLocation.Offset(start, 0);
            numbers.Add(stream);
            var rows = new MemoryStream();
            var index = new List<string>();
            (long First, long Count)? run = null;
            foreach (var number in numbers)
            {
                if (run is { } open && open.First + open.Count == number) run = (open.First, open.Count + 1);
                else
                {
                    if (run is { } closed) index.Add(string.Create(CultureInfo.InvariantCulture, $"{closed.First} {closed.Count}"));
                    run = (number, 1);
                }
                var location = listed[number];
                if (location.Kind == PdfLocationKind.Free) rows.Write([0, 0, 0, 0, 0, 0xFF, 0xFF]);
                else
                    rows.Write([(byte)(location.Kind == PdfLocationKind.Offset ? 1 : 2),
                        (byte)(location.First >> 24 & 0xFF), (byte)(location.First >> 16 & 0xFF), (byte)(location.First >> 8 & 0xFF), (byte)(location.First & 0xFF),
                        (byte)(location.Second >> 8 & 0xFF), (byte)(location.Second & 0xFF)]);
            }
            if (run is { } last) index.Add(string.Create(CultureInfo.InvariantCulture, $"{last.First} {last.Count}"));
            // The trailer entries copied from the file (/ID as a literal string) may hold bytes outside ASCII.
            output.Write(Latin1(string.Create(CultureInfo.InvariantCulture,
                $"{stream} 0 obj\n<</Type/XRef /Size {Next} {tail} /W[1 4 2] /Index[{string.Join(" ", index)}] /Length {rows.Length}>>\nstream\n")));
            rows.WriteTo(output);
            output.Write(Latin1(string.Create(CultureInfo.InvariantCulture, $"\nendstream\nendobj\nstartxref\n{start}\n%%EOF\n")));
        }
        else
        {
            long free = 0;
            if (!document.Rebuilt && document.Locations.TryGetValue(0, out var head) && head.Kind == PdfLocationKind.Free) free = head.First;
            var table = new StringBuilder();
            table.Append(CultureInfo.InvariantCulture, $"xref\n0 1\n{free:D10} 65535 f \n");
            foreach (var number in numbers)
            {
                var location = listed[number];
                if (location.Kind != PdfLocationKind.Offset) continue;
                table.Append(CultureInfo.InvariantCulture, $"{number} 1\n{location.First:D10} {location.Second:D5} n \n");
            }
            table.Append(CultureInfo.InvariantCulture, $"trailer\n<</Size {Next} {tail}>>\nstartxref\n{start}\n%%EOF\n");
            output.Write(Latin1(table.ToString()));
        }
        return output.ToArray();
    }
}
