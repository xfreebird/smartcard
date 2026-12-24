using System.Buffers.Binary;
using System.Globalization;
using System.Text;
using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>
/// A JPEG 2000 portrait as the only thing on a PDF page of its own size: Windows has no codec for such a picture, but
/// its PDF renderer reads one.
/// </summary>
public static class PortraitPage
{
    /// <summary>
    /// Null for a layout the renderer gets wrong without an error, so that the app says there is no photo instead of
    /// showing a blank or miscoloured one: with an alpha channel it draws white or takes alpha for blue, and it takes YCC for RGB.
    /// </summary>
    public static byte[]? Of(IdentityDocument document)
    {
        ArgumentNullException.ThrowIfNull(document);
        if (!document.PortraitIsJpeg2000 || !IsDrawn(document.Portrait)) return null;
        var (width, height) = document.PortraitSize;
        return Page(document.Portrait.Span, width, height);
    }

    /// <summary>Grey, RGB or a palette. The core has checked the boxes and the codestream's header.</summary>
    private static bool IsDrawn(ReadOnlyMemory<byte> image)
    {
        const int signature = 12, colour = 0x636F6C72, header = 0x6A703268, codestream = 0x6A703263; // colr, jp2h, jp2c
        if (image.Span is not [0xFF, 0x4F, ..])
        {
            var rest = image[signature..];
            image = default;
            while (Next(ref rest, out var type, out var box))
            {
                if (type == codestream) image = box;
                if (type != header) continue;
                while (Next(ref box, out var kind, out var content))
                    if (kind == colour && content.Span is [1, _, _, 0, 0, 0, 18, ..]) return false; // enumerated sYCC
            }
        }
        // SOC, SIZ, its length and profile, eight sizes; then the number of channels.
        return image.Length > 42 && BinaryPrimitives.ReadUInt16BigEndian(image.Span[40..]) is 1 or 3;
    }

    private static bool Next(ref ReadOnlyMemory<byte> rest, out uint type, out ReadOnlyMemory<byte> box)
    {
        (type, box) = (0, default);
        if (rest.Length < 8) return false;
        var size = BinaryPrimitives.ReadUInt32BigEndian(rest.Span);
        type = BinaryPrimitives.ReadUInt32BigEndian(rest.Span[4..]);
        var end = size == 0 ? rest.Length : size is >= 8 && size <= rest.Length ? (int)size : 0;
        if (end == 0) return false;
        box = rest[8..end];
        rest = rest[end..];
        return true;
    }

    private static byte[] Page(ReadOnlySpan<byte> image, int width, int height)
    {
        using var output = new MemoryStream();
        var offsets = new List<long>();
        void Text(string text) => output.Write(Encoding.ASCII.GetBytes(text));
        void Object(string text) { offsets.Add(output.Position); Text($"{offsets.Count} 0 obj\n{text}\nendobj\n"); }
        Text("%PDF-1.5\n");
        Object("<</Type/Catalog/Pages 2 0 R>>");
        Object("<</Type/Pages/Kids[3 0 R]/Count 1>>");
        Object($"<</Type/Page/Parent 2 0 R/MediaBox[0 0 {width} {height}]/Resources<</XObject<</P 5 0 R>>>>/Contents 4 0 R>>");
        var draw = $"q {width} 0 0 {height} 0 0 cm /P Do Q";
        Object($"<</Length {draw.Length}>>stream\n{draw}\nendstream");
        offsets.Add(output.Position);
        // No /ColorSpace: it would override the picture's own, and a palette would come out grey.
        Text($"5 0 obj\n<</Type/XObject/Subtype/Image/Width {width}/Height {height}/Filter/JPXDecode/Length {image.Length}>>stream\n");
        output.Write(image);
        Text("\nendstream\nendobj\n");
        var table = output.Position;
        Text("xref\n0 6\n0000000000 65535 f \n");
        foreach (var offset in offsets) Text(offset.ToString("0000000000", CultureInfo.InvariantCulture) + " 00000 n \n");
        Text($"trailer<</Size 6/Root 1 0 R>>\nstartxref\n{table}\n%%EOF\n");
        return output.ToArray();
    }
}
