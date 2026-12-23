using MoldSign.Core;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace MoldSign.Imaging;

/// <summary>Shared by WinUI and the Windows CLI. Only normalized sRGB pixels reach the stamp.</summary>
internal static class StampRasterDecoder
{
    private const uint MaximumSide = 8192;
    private const ulong MaximumPixels = 16_000_000;

    internal static async Task<PdfStampEmblem?> DecodeAsync(byte[] file)
    {
        if (!PdfStampEmblem.MayDecodeRaster(file)) return null;
        try
        {
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream.GetOutputStreamAt(0)))
            {
                writer.WriteBytes(file);
                await writer.StoreAsync();
                await writer.FlushAsync();
            }
            stream.Seek(0);
            // The two built-in codecs by name: a codec installed by another program never sees the file.
            var decoder = await BitmapDecoder.CreateAsync(file[0] == 0x89 ? BitmapDecoder.PngDecoderId : BitmapDecoder.JpegDecoderId, stream);
            uint width = decoder.PixelWidth, height = decoder.PixelHeight;
            if (decoder.FrameCount != 1 || width is 0 or > MaximumSide || height is 0 or > MaximumSide ||
                (ulong)width * height > MaximumPixels) return null;
            // The transform is applied before the rotation of the photo, so it takes the sides as they are stored.
            var scale = Math.Min(1.0, (double)PdfStampEmblem.MaximumRasterSide / Math.Max(width, height));
            var transform = new BitmapTransform
            {
                ScaledWidth = Math.Max(1, (uint)Math.Round(width * scale)), ScaledHeight = Math.Max(1, (uint)Math.Round(height * scale)),
                InterpolationMode = BitmapInterpolationMode.Fant,
            };
            var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Rgba8, BitmapAlphaMode.Straight, transform,
                ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
            var turned = decoder.OrientedPixelWidth != width;
            var (across, down) = turned ? (transform.ScaledHeight, transform.ScaledWidth) : (transform.ScaledWidth, transform.ScaledHeight);
            return PdfStampEmblem.EncodeRaster((int)across, (int)down, pixels.DetachPixelData()) is { } png ? PdfStampEmblem.Raster(png) : null;
        }
        // The codecs report a damaged file with whatever HRESULT they met.
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or ArgumentException or InvalidOperationException
            or OutOfMemoryException or NotSupportedException or IOException)
        {
            return null;
        }
    }
}
