using MoldSign.Core;
using MoldSign.Desktop.Identity;
using Windows.Data.Pdf;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace MoldSign.App.Services;

internal static partial class CardPortrait
{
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
            var wrapped = document.PortraitIsJpeg2000 ? PortraitPage.Of(document) : null;
            if (document.PortraitIsJpeg2000 && wrapped is null) return null;
            using var picture = wrapped is not null ? await RenderAsync(wrapped, document.PortraitSize) : await StreamAsync(document.Portrait.ToArray());
            var decoder = await BitmapDecoder.CreateAsync(document.PortraitIsJpeg2000 ? BitmapDecoder.PngDecoderId : BitmapDecoder.JpegDecoderId, picture);
            if (decoder.FrameCount != 1 || decoder.PixelWidth is 0 or > 4096 || decoder.PixelHeight is 0 or > 4096
                || (long)decoder.PixelWidth * decoder.PixelHeight > 8_000_000) return null;
            // The PDF renderer can scale the requested size by the display DPI.
            // Restore the chip's original pixel dimensions for both preview and export.
            var transform = new BitmapTransform();
            if (wrapped is not null)
            {
                var (width, height) = document.PortraitSize;
                transform.ScaledWidth = (uint)width;
                transform.ScaledHeight = (uint)height;
            }
            return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
                ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
        }
        catch (Exception error)
        {
            // The type only: a decoder's message could quote what it was given.
            System.Diagnostics.Debug.WriteLine($"portrait: {error.GetType().Name}");
            return null;
        }
    }

    internal static async Task<InMemoryRandomAccessStream> StreamAsync(byte[] bytes)
    {
        var stream = new InMemoryRandomAccessStream();
        using var writer = new DataWriter(stream.GetOutputStreamAt(0));
        writer.WriteBytes(bytes);
        await writer.StoreAsync();
        await writer.FlushAsync();
        stream.Seek(0);
        return stream;
    }

    private static async Task<InMemoryRandomAccessStream> RenderAsync(byte[] wrapped, (int Width, int Height) size)
    {
        using var data = await StreamAsync(wrapped);
        var pdf = await PdfDocument.LoadFromStreamAsync(data);
        using var page = pdf.GetPage(0);
        var output = new InMemoryRandomAccessStream();
        await page.RenderToStreamAsync(output, new PdfPageRenderOptions
        {
            DestinationWidth = (uint)size.Width, DestinationHeight = (uint)size.Height, BitmapEncoderId = BitmapEncoder.PngEncoderId,
        });
        output.Seek(0);
        return output;
    }
}
