using System.Globalization;
using System.Text;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.Core;
using Windows.Data.Pdf;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace MoldSign.App.Services;

/// <summary>
/// The photo of a card's chip as a picture. The core has checked its framing and size; decoding happens here, in memory.
/// Windows has no JPEG 2000 codec for pictures, but its PDF renderer reads that format: such a photo becomes the only
/// thing on a page of its own size.
/// </summary>
internal static class CardPortrait
{
    /// <summary>
    /// For the screen; null when Windows cannot decode it. A <see cref="BitmapImage"/>, because the card face paints it
    /// with a brush: a SoftwareBitmapSource there ends the process.
    /// </summary>
    internal static async Task<ImageSource?> SourceAsync(IdentityDocument document)
    {
        using var png = await EncodeAsync(document);
        if (png is null) return null;
        var source = new BitmapImage();
        await source.SetSourceAsync(png);
        return source;
    }

    /// <summary>For a file: pixels only, without anything else the chip's image carried.</summary>
    internal static async Task<byte[]?> PngAsync(IdentityDocument document)
    {
        using var output = await EncodeAsync(document);
        if (output is null) return null;
        var png = new byte[checked((int)output.Size)];
        using var reader = new DataReader(output.GetInputStreamAt(0));
        await reader.LoadAsync((uint)png.Length);
        reader.ReadBytes(png);
        return png;
    }

    private static async Task<InMemoryRandomAccessStream?> EncodeAsync(IdentityDocument document)
    {
        using var bitmap = await DecodeAsync(document);
        if (bitmap is null) return null;
        var output = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, output);
        encoder.SetSoftwareBitmap(bitmap);
        await encoder.FlushAsync();
        output.Seek(0);
        return output;
    }

    private static async Task<SoftwareBitmap?> DecodeAsync(IdentityDocument document)
    {
        try
        {
            using var picture = document.PortraitIsJpeg2000 ? await RenderAsync(document) : await StreamAsync(document.Portrait.ToArray());
            var decoder = await BitmapDecoder.CreateAsync(document.PortraitIsJpeg2000 ? BitmapDecoder.PngDecoderId : BitmapDecoder.JpegDecoderId, picture);
            if (decoder.FrameCount != 1 || decoder.PixelWidth is 0 or > 4096 || decoder.PixelHeight is 0 or > 4096
                || (long)decoder.PixelWidth * decoder.PixelHeight > 8_000_000) return null;
            return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, new BitmapTransform(),
                ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
        }
        catch (Exception error)
        {
            // The type only: a decoder's message could quote what it was given.
            System.Diagnostics.Debug.WriteLine($"portrait: {error.GetType().Name}");
            return null;
        }
    }

    private static async Task<InMemoryRandomAccessStream> StreamAsync(byte[] bytes)
    {
        var stream = new InMemoryRandomAccessStream();
        using var writer = new DataWriter(stream.GetOutputStreamAt(0));
        writer.WriteBytes(bytes);
        await writer.StoreAsync();
        await writer.FlushAsync();
        stream.Seek(0);
        return stream;
    }

    private static async Task<InMemoryRandomAccessStream> RenderAsync(IdentityDocument document)
    {
        var (width, height) = document.PortraitSize;
        using var data = await StreamAsync(Page(document.Portrait.Span, width, height));
        var pdf = await PdfDocument.LoadFromStreamAsync(data);
        using var page = pdf.GetPage(0);
        var output = new InMemoryRandomAccessStream();
        await page.RenderToStreamAsync(output, new PdfPageRenderOptions
        {
            DestinationWidth = (uint)width, DestinationHeight = (uint)height, BitmapEncoderId = BitmapEncoder.PngEncoderId,
        });
        output.Seek(0);
        return output;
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
