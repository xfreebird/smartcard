using System.Buffers.Binary;
using System.IO.Compression;

namespace MoldSign.Core;

/// <summary>
/// A PNG or JPEG logo on the stamp, port of Swift <c>RasterEmblem</c>. The image decoder belongs to the app
/// (Windows Imaging): it hands over a bounded, oriented sRGB bitmap, and what is kept in preferences and drawn in
/// the PDF is the PNG written here from those pixels. The PDF writer accepts no other PNG, so no file a person
/// chose, and nothing it carries besides its pixels, ever reaches a signed document.
/// </summary>
internal sealed class RasterEmblem
{
    internal const int MaximumSide = 300;
    /// <summary>Uncompressed size bounds the PNG too: 300 x 300 pixels of four bytes are 360 000.</summary>
    internal const int MaximumPng = 512 * 1024;
    private const int MaximumChunks = 4096;
    private static ReadOnlySpan<byte> Signature => [137, 80, 78, 71, 13, 10, 26, 10];

    private readonly byte[] _rgba;
    internal int Width { get; }
    internal int Height { get; }

    private RasterEmblem(int width, int height, byte[] rgba) => (Width, Height, _rgba) = (width, height, rgba);

    /// <summary>The PNG for straight (not premultiplied) RGBA pixels; null for a size the stamp does not take.</summary>
    internal static byte[]? Encode(int width, int height, ReadOnlySpan<byte> rgba)
    {
        if (width is < 1 or > MaximumSide || height is < 1 or > MaximumSide || rgba.Length != width * height * 4) return null;
        var rows = new byte[height * (width * 4 + 1)];
        for (var row = 0; row < height; row++) rgba.Slice(row * width * 4, width * 4).CopyTo(rows.AsSpan(row * (width * 4 + 1) + 1));
        var header = new byte[13];
        BinaryPrimitives.WriteInt32BigEndian(header, width);
        BinaryPrimitives.WriteInt32BigEndian(header.AsSpan(4), height);
        (header[8], header[9]) = (8, 6);
        using var png = new MemoryStream();
        png.Write(Signature);
        WriteChunk(png, "IHDR"u8, header);
        WriteChunk(png, "IDAT"u8, Compress(rows));
        WriteChunk(png, "IEND"u8, []);
        return png.Length <= MaximumPng ? png.ToArray() : null;
    }

    /// <summary>The picture in a PNG that <see cref="Encode"/> wrote; null for anything else.</summary>
    internal static RasterEmblem? Decode(ReadOnlySpan<byte> png)
    {
        if (png.Length > MaximumPng || !IsCompletePng(png)) return null;
        int width = 0, height = 0;
        using var data = new MemoryStream();
        for (var rest = png[8..]; rest.Length > 0;)
        {
            var length = BinaryPrimitives.ReadInt32BigEndian(rest);
            var kind = rest.Slice(4, 4);
            var body = rest.Slice(8, length);
            if (kind.SequenceEqual("IHDR"u8))
            {
                width = BinaryPrimitives.ReadInt32BigEndian(body);
                height = BinaryPrimitives.ReadInt32BigEndian(body[4..]);
                if (width is < 1 or > MaximumSide || height is < 1 or > MaximumSide ||
                    !body[8..].SequenceEqual((ReadOnlySpan<byte>)[8, 6, 0, 0, 0])) return null;
            }
            else if (kind.SequenceEqual("IDAT"u8)) data.Write(body);
            else if (!kind.SequenceEqual("IEND"u8)) return null;
            rest = rest[(length + 12)..];
        }
        var stride = width * 4 + 1;
        var rows = new byte[height * stride];
        try
        {
            data.Position = 0;
            using var inflater = new ZLibStream(data, CompressionMode.Decompress);
            inflater.ReadExactly(rows);
            if (inflater.ReadByte() != -1) return null;
#if LEGACY
            // LegacyInflater consumes raw DEFLATE and does not verify the zlib trailer.
            if (!StampCompression.ValidTrailer(data, rows)) return null;
#endif
        }
        catch (Exception error) when (error is InvalidDataException or EndOfStreamException) { return null; }
        var rgba = new byte[width * height * 4];
        for (var row = 0; row < height; row++)
        {
            if (rows[row * stride] != 0) return null;
            rows.AsSpan(row * stride + 1, width * 4).CopyTo(rgba.AsSpan(row * width * 4));
        }
        return new(width, height, rgba);
    }

    /// <summary>
    /// Chunk bounds and checksums of a still PNG, checked before a decoder sees the file: nothing after the end,
    /// no missing pixels, no animation.
    /// </summary>
    internal static bool IsCompletePng(ReadOnlySpan<byte> png)
    {
        if (!png.StartsWith(Signature)) return false;
        var rest = png[8..];
        var hasPixels = false;
        for (var index = 0; index < MaximumChunks; index++)
        {
            if (rest.Length < 12) return false;
            var length = BinaryPrimitives.ReadInt32BigEndian(rest);
            if (length < 0 || length > rest.Length - 12) return false;
            var kind = rest.Slice(4, 4);
            if (Checksum(rest.Slice(4, length + 4)) != BinaryPrimitives.ReadUInt32BigEndian(rest[(length + 8)..]) ||
                (index == 0) != kind.SequenceEqual("IHDR"u8)) return false;
            if (index == 0 && length != 13) return false;
            if (kind.SequenceEqual("IDAT"u8)) hasPixels |= length > 0;
            if (kind.SequenceEqual("acTL"u8) || kind.SequenceEqual("fcTL"u8) || kind.SequenceEqual("fdAT"u8)) return false;
            if (kind.SequenceEqual("IEND"u8)) return length == 0 && rest.Length == 12 && hasPixels;
            rest = rest[(length + 12)..];
        }
        return false;
    }

    /// <summary>
    /// The image objects of the PDF. A PDF image has no opacity of its own: it goes into a gray mask beside the
    /// colours, so the page shows through clear pixels.
    /// </summary>
    internal List<(long Number, string Body)> Objects(long number, Func<long> allocate, bool handwriting = false)
    {
        var rgb = new byte[Width * Height * 3];
        var alpha = new byte[Width * Height];
        for (var pixel = 0; pixel < alpha.Length; pixel++)
        {
            if (handwriting)
            {
                var i = pixel * 4;
                alpha[pixel] = (byte)(255 - (_rgba[i] * 54 + _rgba[i + 1] * 183 + _rgba[i + 2] * 19) / 256);
                rgb[pixel * 3] = 18;
                rgb[pixel * 3 + 1] = 38;
                rgb[pixel * 3 + 2] = 73;
                continue;
            }
            alpha[pixel] = _rgba[pixel * 4 + 3];
            if (alpha[pixel] > 0) _rgba.AsSpan(pixel * 4, 3).CopyTo(rgb.AsSpan(pixel * 3));
        }
        string Image(byte[] samples, string colorSpace, string mask = "") => StampPdf.Stream(Compress(samples),
            $"/Type /XObject /Subtype /Image /Width {Width} /Height {Height} /BitsPerComponent 8 /ColorSpace /{colorSpace}{mask}",
            "[/ASCIIHexDecode /FlateDecode]");
        if (!alpha.AsSpan().ContainsAnyExcept((byte)255)) return [(number, Image(rgb, "DeviceRGB"))];
        var opacity = allocate();
        return [(number, Image(rgb, "DeviceRGB", $" /SMask {opacity} 0 R")), (opacity, Image(alpha, "DeviceGray"))];
    }

    private static byte[] Compress(byte[] data)
    {
        using var output = new MemoryStream();
#if LEGACY
        StampCompression.Write(output, data);
#else
        using (var deflater = new ZLibStream(output, CompressionLevel.Optimal, leaveOpen: true)) deflater.Write(data);
#endif
        return output.ToArray();
    }

    private static void WriteChunk(MemoryStream png, ReadOnlySpan<byte> kind, ReadOnlySpan<byte> body)
    {
        Span<byte> number = stackalloc byte[4];
        BinaryPrimitives.WriteInt32BigEndian(number, body.Length);
        png.Write(number);
        png.Write(kind);
        png.Write(body);
        BinaryPrimitives.WriteUInt32BigEndian(number, Checksum(body, Checksum(kind)));
        png.Write(number);
    }

    /// <summary>The CRC-32 of a PNG chunk, continued from <paramref name="previous"/>.</summary>
    private static uint Checksum(ReadOnlySpan<byte> data, uint previous = 0)
    {
        var crc = ~previous;
        foreach (var value in data)
        {
            crc ^= value;
            for (var bit = 0; bit < 8; bit++) crc = (crc & 1) != 0 ? crc >> 1 ^ 0xEDB88320 : crc >> 1;
        }
        return ~crc;
    }
}
