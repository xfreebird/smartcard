using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.App.Controls;

/// <summary>A QR code as a bitmap: black modules on white with the quiet zone, whatever the app theme (cameras need the contrast).</summary>
internal static class QrCodeImage
{
    /// <summary>Null when the text does not fit a code.</summary>
    /// <param name="modulePixels">Large enough that the picture is scaled down, never up, on a 200 % display.</param>
    public static WriteableBitmap? Create(string text, int modulePixels = 10)
    {
        if (QrCode.Create(text) is not { } code) return null;
        var side = (code.Size + 2 * QrCode.QuietZone) * modulePixels;
        var pixels = new byte[side * side * 4];
        Array.Fill(pixels, (byte)0xFF);
        for (var y = 0; y < code.Size; y++)
        {
            for (var x = 0; x < code.Size; x++)
            {
                if (!code[x, y]) continue;
                var left = (x + QrCode.QuietZone) * modulePixels;
                var top = (y + QrCode.QuietZone) * modulePixels;
                for (var row = top; row < top + modulePixels; row++)
                {
                    // BGRA: black, opaque.
                    var span = pixels.AsSpan((row * side + left) * 4, modulePixels * 4);
                    for (var index = 0; index < span.Length; index += 4)
                    {
                        span[index] = span[index + 1] = span[index + 2] = 0;
                    }
                }
            }
        }
        var bitmap = new WriteableBitmap(side, side);
        using (var stream = bitmap.PixelBuffer.AsStream())
        {
            stream.Write(pixels, 0, pixels.Length);
        }
        bitmap.Invalidate();
        return bitmap;
    }
}
