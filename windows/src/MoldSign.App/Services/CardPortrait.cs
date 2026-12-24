using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.Core;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Services;

/// <summary>
/// The photo of a card's chip as a picture. The core has checked its framing and size; decoding happens here, in memory.
/// Windows has no JPEG 2000 codec for pictures, but its PDF renderer reads that format
/// (<see cref="PortraitPage"/>).
/// </summary>
internal static partial class CardPortrait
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
}
