using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Imaging;

namespace MoldSign.App.Services;

/// <summary>
/// The stamp's own picture from a file: an SVG drawing as it is, a PNG or JPEG photo or logo as a small canonical
/// PNG (spec/pdf/visible-signature.md, "Picture"). The file is measured before it is read, and its framing and
/// dimensions are checked before the image decoder of Windows sees it.
/// </summary>
internal static class StampPictureImport
{
    internal static readonly string[] Extensions = [".svg", ".png", ".jpg", ".jpeg"];

    /// <summary>The picture in <paramref name="path"/>, or null when the stamp cannot use it.</summary>
    internal static async Task<PdfStampEmblem?> ReadAsync(string path)
    {
        if (string.Equals(Path.GetExtension(path), ".svg", StringComparison.OrdinalIgnoreCase))
            return await Task.Run(() => StampPreferences.ReadPicture(path)) is { } svg ? PdfStampEmblem.Svg(svg) : null;
        if (await Task.Run(() => StampPreferences.ReadImageFile(path)) is not { } file) return null;
        return await StampRasterDecoder.DecodeAsync(file);
    }
}
