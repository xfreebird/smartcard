using System.Globalization;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

/// <summary>
/// Contents of ICAO Doc 9303 data groups. Parsing checks the encoding, not issuer authenticity.
/// Dates retain the century information supplied by the document (YYMMDD in DG1, YYYYMMDD in DG11).
/// Personal data: keep it out of logs. <see cref="ToString"/> says nothing about the holder.
/// </summary>
public sealed class IdentityDocument
{
    public string DocumentNumber { get; }
    public string Surname { get; }
    public string GivenNames { get; }
    public string Nationality { get; }
    public string IssuingState { get; }
    /// <summary><c>M</c>, <c>F</c> or <c>&lt;</c> (not stated).</summary>
    public string Sex { get; }
    public string BirthDate { get; }
    public string ExpiryDate { get; }
    /// <summary>
    /// The chip's own image bytes, JPEG or JPEG 2000 (<see cref="PortraitIsJpeg2000"/>), never re-encoded.
    /// Framing and dimensions are checked; the pixel data is not.
    /// </summary>
    public ReadOnlyMemory<byte> Portrait { get; }
    public string? BirthPlace { get; }
    public string? Address { get; }
    public string? PersonalNumber { get; }
    public string? FullName { get; }
    public string? FullBirthDate { get; }

    /// <summary>Pixels, as the image states them; checked when the document was made.</summary>
    public (int Width, int Height) PortraitSize
    {
        get
        {
            var (width, height) = new Reader(Portrait).ImageSize(PortraitIsJpeg2000 ? 1 : 0);
            return ((int)width, (int)height);
        }
    }

    public bool PortraitIsJpeg2000 => !Portrait.Span.StartsWith((ReadOnlySpan<byte>)[0xFF, 0xD8]);

    public override string ToString() => "IdentityDocument(<redacted>)";

    private const int PortraitLimit = 256 * 1024;
    private const int PreviewLimit = PortraitLimit + 1024;
    private static readonly UTF8Encoding s_utf8 = new(false, true);

    /// <exception cref="IdentityDocumentException">The data groups are damaged, inconsistent or too large.</exception>
    public IdentityDocument(ReadOnlyMemory<byte> dg1, ReadOnlyMemory<byte> dg2, byte[]? dg11)
    {
        if (dg1.Length > 128 || dg2.Length > PortraitLimit || dg11?.Length > 16_384) throw Invalid();
        var bytes = new Reader(dg1).Only(0x61).Only(0x5F1F).Data.Span;

        // Part 5 §4.2.2. The three 30-character TD1 lines are contiguous on the chip.
        if (bytes.Length != 90 || !All(bytes, b => IsAlpha(b) || IsDigit(b)) || bytes[0] is not (65 or 67 or 73)
            || !IsAlpha(bytes[1]) || !All(bytes[2..5], IsAlpha) || !All(bytes[45..48], IsAlpha)
            || bytes[37] is not (70 or 77 or 60) || !All(bytes[60..], IsAlpha)) throw Invalid();
        IssuingState = Words(Ascii(bytes[2..5]));
        Nationality = Words(Ascii(bytes[45..48]));
        Sex = Ascii(bytes[37..38]);
        BirthDate = Ascii(bytes[30..36]);
        ExpiryDate = Ascii(bytes[38..44]);
        var names = Ascii(bytes[60..90]).Split(["<<"], StringSplitOptions.None);
        Surname = Words(names[0]);
        GivenNames = Words(string.Join("<", names.Skip(1)));
        if (Surname.Length == 0 || IssuingState.Length == 0 || Nationality.Length == 0
            || !ValidDate(BirthDate) || !ValidDate(ExpiryDate)) throw Invalid();

        // Part 5 §4.2.4. A long number moves its check digit to the end of the continuation.
        byte[] number = bytes[5..14].ToArray();
        var digit = bytes[14];
        if (digit == 60)
        {
            var end = 15 + bytes[15..30].IndexOf((byte)60);
            if (end < 17) throw Invalid();
            number = [.. number, .. bytes[15..(end - 1)]];
            digit = bytes[end - 1];
        }
        DocumentNumber = Words(Ascii(number));
        byte[] composite = [.. bytes[5..37], .. bytes[38..45], .. bytes[48..59]];
        if (DocumentNumber.Length == 0 || Check(number) != digit || Check(bytes[30..36]) != bytes[36]
            || Check(bytes[38..44]) != bytes[44] || Check(composite) != bytes[59]) throw Invalid();

        Portrait = ReadPortrait(dg2).ToArray();
        var details = dg11 is not null ? ReadDetails(dg11) : [];
        FullName = details.GetValueOrDefault(0x5F0E);
        PersonalNumber = details.GetValueOrDefault(0x5F10);
        BirthPlace = details.GetValueOrDefault(0x5F11);
        Address = details.GetValueOrDefault(0x5F42);
        FullBirthDate = details.GetValueOrDefault(0x5F2B);
        if (FullBirthDate is not null && !FullBirthDate.EndsWith(BirthDate, StringComparison.Ordinal)) throw Invalid();
    }

    internal static byte[] ReadHandwriting(byte[] dg7)
    {
        if (dg7.Length > PortraitLimit) throw Invalid();
        var group = new Reader(dg7).Only(0x67);
        if (!group.Element(2).Data.Span.SequenceEqual((ReadOnlySpan<byte>)[1])) throw Invalid();
        var image = group.Element(0x5F43);
        if (!group.Data.IsEmpty) throw Invalid();
        image.ImageSize(0);
        return image.Data.ToArray();
    }

    internal static void ValidateHandwriting(byte[] data)
    {
        if (data.Length > PortraitLimit) throw Invalid();
        new Reader(data).ImageSize(0);
    }

    private static IdentityDocumentException Invalid() => new();

    private static bool IsDigit(byte b) => b is >= 48 and <= 57;
    private static bool IsAlpha(byte b) => b is 60 or (>= 65 and <= 90);
    private static string Ascii(ReadOnlySpan<byte> bytes) => Encoding.ASCII.GetString(bytes);

    private static bool All(ReadOnlySpan<byte> bytes, Func<byte, bool> test)
    {
        foreach (var b in bytes) if (!test(b)) return false;
        return true;
    }

    private static string Words(string text, string separator = " ") =>
        string.Join(separator, text.Split('<').Select(word => word.Trim()).Where(word => word.Length > 0));

    /// <summary>ICAO Doc 9303 check digit over MRZ characters.</summary>
    internal static byte Check(ReadOnlySpan<byte> bytes)
    {
        ReadOnlySpan<int> weights = [7, 3, 1];
        var sum = 0;
        for (var i = 0; i < bytes.Length; i++)
        {
            int c = bytes[i];
            sum += (c == 60 ? 0 : c - (c >= 65 ? 55 : 48)) * weights[i % 3];
        }
        return (byte)(48 + sum % 10);
    }

    private static bool ValidDate(string date)
    {
        if (date.Length is not (6 or 8) || !date.All(char.IsAsciiDigit)) return false;
        int year = int.Parse(date[..^4], CultureInfo.InvariantCulture), month = int.Parse(date[^4..^2], CultureInfo.InvariantCulture),
            day = int.Parse(date[^2..], CultureInfo.InvariantCulture);
        if (month is < 1 or > 12 || (date.Length == 8 && year == 0)) return false;
        var leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
        ReadOnlySpan<int> days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        return day >= 1 && day <= days[month - 1];
    }

    private static string Utf8(ReadOnlySpan<byte> bytes)
    {
        string text;
        try
        {
            text = s_utf8.GetString(bytes);
        }
        catch (DecoderFallbackException)
        {
            throw Invalid();
        }
        foreach (var rune in text.EnumerateRunes())
            if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format) throw Invalid();
        return text;
    }

    // Part 10, tables 71–72. Read only display fields. Other elements can be binary.
    private static Dictionary<int, string> ReadDetails(ReadOnlyMemory<byte> dg11)
    {
        var group = new Reader(dg11).Only(0x6B);
        var tags = new HashSet<int>();
        List<int>? listed = null;
        var result = new Dictionary<int, string>();
        while (group.Data.Length > 0)
        {
            var tag = group.Tag();
            var value = group.Value();
            if (tags.Count >= 24 || !tags.Add(tag)) throw Invalid();
            if (tag == 0x5C)
            {
                if (tags.Count != 1 || value.Data.Length > 48) throw Invalid();
                listed = [];
                while (value.Data.Length > 0) listed.Add(value.Tag());
            }
            else if (tag == 0x5F2B)
            {
                // Legacy documents also use four packed decimal bytes.
                var date = value.Data.Length switch
                {
                    4 => Convert.ToHexString(value.Data.Span),
                    8 => Ascii(value.Data.Span),
                    _ => "",
                };
                if (!ValidDate(date)) throw Invalid();
                result[tag] = date;
            }
            else if (tag is 0x5F0E or 0x5F10 or 0x5F11 or 0x5F42)
            {
                if (value.Data.Length > 99) throw Invalid();
                var formatted = Words(Utf8(value.Data.Span), tag is 0x5F11 or 0x5F42 ? ", " : " ");
                if (formatted.Length > 0) result[tag] = formatted;
            }
        }
        if (listed is not null)
        {
            tags.Remove(0x5C);
            if (listed.Count != tags.Count || !tags.SetEquals(listed)) throw Invalid();
        }
        return result;
    }

    // Part 10 §4.7.2.1. Follow each CBEFF template, without searching unrelated bytes for an image marker.
    private static ReadOnlyMemory<byte> ReadPortrait(ReadOnlyMemory<byte> dg2)
    {
        var group = new Reader(dg2).Only(0x75).Only(0x7F61);
        var count = group.Element(0x02).Data;
        if (count.Length != 1 || count.Span[0] is < 1 or > 9) throw Invalid();
        ReadOnlyMemory<byte>? portrait = null;
        for (var instance = 0; instance < count.Span[0]; instance++)
        {
            var template = group.Element(0x7F60);
            var header = template.Element(0xA1);
            var fields = new Dictionary<int, byte[]>();
            while (header.Data.Length > 0)
            {
                var tag = header.Tag();
                var bytes = header.Value().Data;
                if (tag is < 0x80 or > 0x88 || bytes.Length > 8 || !fields.TryAdd(tag, bytes.ToArray())) throw Invalid();
            }
            if (fields.TryGetValue(0x81, out var type)
                && (type.Length is < 1 or > 3 || type[^1] != 2 || type.AsSpan(0, type.Length - 1).ContainsAnyExcept((byte)0))) throw Invalid();
            if (!fields.GetValueOrDefault(0x87, []).AsSpan().SequenceEqual((ReadOnlySpan<byte>)[1, 1])
                || !fields.GetValueOrDefault(0x88, []).AsSpan().SequenceEqual((ReadOnlySpan<byte>)[0, 8])
                || template.Tag() is not (0x5F2E or 0x7F2E)) throw Invalid();
            var record = template.Value();
            if (template.Data.Length > 0) throw Invalid();
            var image = record.Face();
            portrait ??= image;
        }
        return group.Data.Length == 0 && portrait is { } found ? found : throw Invalid();
    }

    /// <summary>A bounded, forward-only cursor. Each nested reader can see only its enclosing value.</summary>
    private struct Reader(ReadOnlyMemory<byte> data)
    {
        public ReadOnlyMemory<byte> Data { get; private set; } = data;

        public ReadOnlyMemory<byte> Take(long count)
        {
            if (count < 0 || count > Data.Length) throw Invalid();
            var part = Data[..(int)count];
            Data = Data[(int)count..];
            return part;
        }

        public long Int(int count)
        {
            long value = 0;
            foreach (var b in Take(count).Span) value = value << 8 | b;
            return value;
        }

        public int Tag()
        {
            var first = (int)Int(1);
            if (first is 0 or 0xFF) throw Invalid();
            if ((first & 31) != 31) return first;
            var second = (int)Int(1);
            return second is >= 1 and <= 127 ? first << 8 | second : throw Invalid();
        }

        public Reader Value()
        {
            var length = Int(1);
            if (length >= 128)
            {
                var width = (int)length - 128;
                if (width is < 1 or > 3 || (Data.Length > 0 && Data.Span[0] == 0)) throw Invalid();
                length = Int(width);
                if (length < 128) throw Invalid();
            }
            return new Reader(Take(length));
        }

        public Reader Element(int expected) => Tag() == expected ? Value() : throw Invalid();

        public readonly Reader Only(int expected)
        {
            var copy = this;
            var item = copy.Element(expected);
            return copy.Data.Length == 0 ? item : throw Invalid();
        }

        // ISO/IEC 19794-5:2005 §§5.4–5.8. Lengths include the record or image's own length field.
        public readonly ReadOnlyMemory<byte> Face()
        {
            var record = this;
            if (!record.Take(4).Span.SequenceEqual("FAC\0"u8) || !record.Take(4).Span.SequenceEqual("010\0"u8)
                || record.Int(4) != Data.Length) throw Invalid();
            var count = record.Int(2);
            if (count is < 1 or > 9) throw Invalid();
            ReadOnlyMemory<byte>? first = null;
            for (var i = 0; i < count; i++)
            {
                var length = record.Int(4);
                var face = new Reader(record.Take(length - 4));
                var features = face.Int(2);
                face.Take(14 + 8 * features);
                long kind = face.Int(1), format = face.Int(1);
                long width = face.Int(2), height = face.Int(2);
                face.Take(6);
                if (kind > 2 || face.ImageSize(format) != (width, height)) throw Invalid();
                first ??= face.Data;
            }
            return record.Data.Length == 0 && first is { } image ? image : throw Invalid();
        }

        private static (long, long) Bounded(long width, long height) =>
            width is >= 1 and <= 4096 && height is >= 1 and <= 4096 ? (width, height) : throw Invalid();

        /// <summary>
        /// Checks the encoded dimensions before compressed data reaches an image decoder.
        /// This checks framing, not the entropy-coded pixel data.
        /// </summary>
        public readonly (long Width, long Height) ImageSize(long format)
        {
            var image = this;
            (long, long)? dimensions = null;
            if (format == 0)
            {
                if (image.Int(2) != 0xFFD8 || !Data.Span.EndsWith((ReadOnlySpan<byte>)[0xFF, 0xD9])) throw Invalid();
                for (var i = 0; i < 128; i++)
                {
                    var marker = image.Int(2);
                    if (marker is <= 0xFF00 or >= 0xFFFF) throw Invalid();
                    var size = image.Int(2);
                    var segment = new Reader(image.Take(size - 2));
                    if (marker is >= 0xFFC0 and <= 0xFFC2)
                    {
                        if (dimensions is not null || segment.Int(1) != 8) throw Invalid();
                        var height = segment.Int(2);
                        dimensions = Bounded(segment.Int(2), height);
                        var parts = segment.Int(1);
                        if (parts is < 1 or > 4 || segment.Data.Length != 3 * parts) throw Invalid();
                    }
                    else if (marker == 0xFFDA)
                    {
                        return dimensions is { } found && size >= 8 && image.Data.Length > 2 ? found : throw Invalid();
                    }
                }
                throw Invalid();
            }
            if (format != 1) throw Invalid();
            // JPEG 2000, either a raw codestream or one inside a JP2 box.
            if (!Data.Span.StartsWith((ReadOnlySpan<byte>)[0xFF, 0x4F]))
            {
                if (!image.Take(12).Span.SequenceEqual((ReadOnlySpan<byte>)[0, 0, 0, 12, 0x6A, 0x50, 32, 32, 13, 10, 0x87, 10])) throw Invalid();
                Reader? stream = null;
                for (var i = 0; i < 64 && image.Data.Length > 0; i++)
                {
                    long size = image.Int(4), type = image.Int(4);
                    var box = new Reader(image.Take(size == 0 ? image.Data.Length : size - 8));
                    if (type == 0x6A703268) // jp2h
                    {
                        if (dimensions is not null || box.Int(4) != 22 || box.Int(4) != 0x69686472 /* ihdr */ || box.Data.Length < 14) throw Invalid();
                        var height = box.Int(4);
                        dimensions = Bounded(box.Int(4), height);
                    }
                    else if (type == 0x6A703263) // jp2c
                    {
                        if (dimensions is null || stream is not null) throw Invalid();
                        stream = box;
                    }
                }
                image = image.Data.Length == 0 && stream is { } codestream ? codestream : throw Invalid();
            }
            if (image.Int(4) != 0xFF4FFF51 || !image.Data.Span.EndsWith((ReadOnlySpan<byte>)[0xFF, 0xD9])) throw Invalid();
            var header = image.Int(2);
            var siz = new Reader(image.Take(header - 2));
            siz.Take(2);
            long x = siz.Int(4), y = siz.Int(4);
            long left = siz.Int(4), top = siz.Int(4);
            var actual = Bounded(x - left, y - top);
            if (dimensions is { } declared && declared != actual) throw Invalid();
            siz.Take(16);
            var channels = siz.Int(2);
            if (channels is < 1 or > 4 || siz.Data.Length != 3 * channels || image.Data.Length <= 2) throw Invalid();
            return actual;
        }
    }

    // MARK: Saved copy

    private static ReadOnlySpan<byte> PreviewHeader => [0x49, 0x44, 0x50, 1]; // IDP, version 1

    /// <summary>
    /// For protected storage on this device, or an approved transfer over an encrypted link: the certificate digest,
    /// 13 length-prefixed UTF-8 fields, the original portrait and a corruption checksum. No raw chip records.
    /// The caller protects the bytes and clears them after use.
    /// </summary>
    public byte[] SavedPreview(ReadOnlySpan<byte> certificateDer)
    {
        if (certificateDer.Length is < 1 or > 4096) throw Invalid();
        string?[] fields = [DocumentNumber, Surname, GivenNames, Nationality, IssuingState, Sex, BirthDate, ExpiryDate,
                            BirthPlace, Address, PersonalNumber, FullName, FullBirthDate];
        // Sized exactly, so no partly filled copy of the holder's data is left behind by a growing buffer.
        var length = 4 + 32 + fields.Sum(field => 1 + s_utf8.GetByteCount(field ?? "")) + Portrait.Length + 32;
        if (length > PreviewLimit) throw Invalid();
        var bytes = new byte[length];
        PreviewHeader.CopyTo(bytes);
        SHA256.HashData(certificateDer, bytes.AsSpan(4));
        var position = 36;
        foreach (var field in fields)
        {
            var count = s_utf8.GetBytes(field ?? "", bytes.AsSpan(position + 1));
            if (count > 255) throw Invalid();
            bytes[position] = (byte)count;
            position += 1 + count;
        }
        Portrait.Span.CopyTo(bytes.AsSpan(position));
        SHA256.HashData(bytes.AsSpan(0, length - 32), bytes.AsSpan(length - 32));
        return bytes;
    }

    /// <summary>
    /// Restores a copy made for the same certificate. This does not authenticate a document or establish that its chip
    /// is currently present.
    /// </summary>
    /// <exception cref="IdentityDocumentException">Damaged, or made for another certificate.</exception>
    public static IdentityDocument FromSavedPreview(ReadOnlyMemory<byte> savedPreview, ReadOnlySpan<byte> certificateDer)
    {
        if (certificateDer.Length is < 1 or > 4096) throw Invalid();
        var (binding, fields) = OpenPreview(savedPreview);
        return binding.AsSpan().SequenceEqual(SHA256.HashData(certificateDer)) ? new IdentityDocument(fields) : throw Invalid();
    }

    /// <summary>
    /// Match the holder before sharing or accepting a saved copy. This is a consistency check, not evidence that the
    /// chip is present or the document is current.
    /// </summary>
    public bool MatchesSigningCertificate(ReadOnlyMemory<byte> certificateDer) =>
        IssuingState == "MDA" && CertificateHolder.IsPersonalNumber(PersonalNumber)
        && CertificateHolder.SubjectSerialNumber(certificateDer) == PersonalNumber;

    /// <summary>
    /// For the Settings viewer, after the person confirmed who they are: a copy opened without its card at hand.
    /// The archived fingerprint is retained, but the copy proves no current card identity.
    /// </summary>
    public sealed class LocalPreview
    {
        private readonly byte[] _binding;

        public IdentityDocument Document { get; }

        /// <param name="authenticatedCopy">A copy taken from this device's own protected storage.</param>
        public LocalPreview(ReadOnlyMemory<byte> authenticatedCopy)
        {
            var (binding, fields) = OpenPreview(authenticatedCopy);
            Document = new IdentityDocument(fields);
            _binding = binding;
        }

        public bool Matches(ReadOnlySpan<byte> certificateDer) =>
            certificateDer.Length is >= 1 and <= 4096 && SHA256.HashData(certificateDer).AsSpan().SequenceEqual(_binding);

        public override string ToString() => "LocalPreview(<redacted>)";
    }

    /// <summary>Framing and corruption checks, separate from the caller's identity check.</summary>
    private static (byte[] Binding, Reader Fields) OpenPreview(ReadOnlyMemory<byte> data)
    {
        if (data.Length is < 68 or > PreviewLimit) throw Invalid();
        var body = data[..^32];
        var reader = new Reader(body);
        if (!reader.Take(4).Span.SequenceEqual(PreviewHeader)
            || !data.Span[^32..].SequenceEqual(SHA256.HashData(body.Span))) throw Invalid();
        var binding = reader.Take(32).ToArray();
        return (binding, reader);
    }

    private IdentityDocument(Reader reader)
    {
        string Text(int limit)
        {
            var count = (int)reader.Int(1);
            return count <= limit ? Utf8(reader.Take(count).Span) : throw Invalid();
        }
        string Mrz(int limit, bool digits = false, bool allowEmpty = false)
        {
            var value = Text(limit);
            if ((value.Length == 0 && !allowEmpty) || value.StartsWith(' ') || value.EndsWith(' ')
                || value.Contains("  ", StringComparison.Ordinal)
                || !value.All(c => c == ' ' || char.IsAsciiLetterUpper(c) || (digits && char.IsAsciiDigit(c)))) throw Invalid();
            return value;
        }
        string? Optional(int limit) => Text(limit) is { Length: > 0 } value ? value : null;

        DocumentNumber = Mrz(22, digits: true);
        Surname = Mrz(30);
        GivenNames = Mrz(28, allowEmpty: true);
        Nationality = Mrz(3);
        IssuingState = Mrz(3);
        Sex = Text(1);
        BirthDate = Text(6);
        ExpiryDate = Text(6);
        if ((GivenNames.Length > 0 && Surname.Length + 2 + GivenNames.Length > 30) || Sex is not ("M" or "F" or "<")
            || !ValidDate(BirthDate) || !ValidDate(ExpiryDate)) throw Invalid();

        // Up to 99 DG11 bytes. Each separator in a place or address expands to ", ".
        BirthPlace = Optional(148);
        Address = Optional(148);
        PersonalNumber = Optional(99);
        FullName = Optional(99);
        FullBirthDate = Optional(8);
        if (FullBirthDate is { } date && (date.Length != 8 || !ValidDate(date) || !date.EndsWith(BirthDate, StringComparison.Ordinal)))
            throw Invalid();
        if (reader.Data.Length > PortraitLimit) throw Invalid();
        reader.ImageSize(reader.Data.Span.StartsWith((ReadOnlySpan<byte>)[0xFF, 0xD8]) ? 0 : 1);
        Portrait = reader.Data.ToArray();
    }
}
