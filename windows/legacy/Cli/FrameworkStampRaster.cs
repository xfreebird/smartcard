#if NETFRAMEWORK
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>The built-in Windows PNG/JPEG codecs, with the same bounds as the desktop stamp picker.</summary>
internal static class FrameworkStampRaster
{
    internal static PdfStampEmblem? Decode(byte[] data)
    {
        if (!PdfStampEmblem.MayDecodeRaster(data)) return null;
        try
        {
            using var stream = new MemoryStream(data, writable: false);
            const BitmapCreateOptions flags = BitmapCreateOptions.DelayCreation | BitmapCreateOptions.IgnoreImageCache;
            BitmapDecoder decoder = data[0] == 0x89
                ? new PngBitmapDecoder(stream, flags, BitmapCacheOption.None)
                : new JpegBitmapDecoder(stream, flags, BitmapCacheOption.None);
            if (decoder.Frames.Count != 1) return null;
            var frame = decoder.Frames[0];
            int width = frame.PixelWidth, height = frame.PixelHeight;
            if (width is < 1 or > 8192 || height is < 1 or > 8192 || (long)width * height > 16_000_000)
                return null;
            var scale = Math.Min(1, (double)PdfStampEmblem.MaximumRasterSide / Math.Max(width, height));
            var transform = new TransformGroup();
            transform.Children.Add(new ScaleTransform(Math.Max(1, Math.Round(width * scale)) / width,
                Math.Max(1, Math.Round(height * scale)) / height));
            if (decoder is JpegBitmapDecoder && frame.Metadata is BitmapMetadata metadata &&
                metadata.GetQuery("/app1/ifd/{ushort=274}") is ushort orientation)
            {
                if (orientation is 2 or 4 or 5 or 7) transform.Children.Add(new ScaleTransform(-1, 1));
                double angle = orientation switch { 3 or 4 => 180, 5 or 8 => 270, 6 or 7 => 90, _ => 0 };
                if (angle != 0) transform.Children.Add(new RotateTransform(angle));
            }
            var rgba = new FormatConvertedBitmap(new TransformedBitmap(frame, transform), PixelFormats.Bgra32, null, 0);
            int stride = checked(rgba.PixelWidth * 4);
            var pixels = new byte[checked(stride * rgba.PixelHeight)];
            rgba.CopyPixels(pixels, stride, 0);
            for (var i = 0; i < pixels.Length; i += 4)
                (pixels[i], pixels[i + 2]) = (pixels[i + 2], pixels[i]);
            var png = PdfStampEmblem.EncodeRaster(rgba.PixelWidth, rgba.PixelHeight, pixels);
            return png != null ? PdfStampEmblem.Raster(png) : null;
        }
        catch (Exception error) when (error is ArgumentException or IOException or InvalidOperationException or
            NotSupportedException or OverflowException or System.Runtime.InteropServices.COMException)
        { return null; }
    }
}
#endif
