using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>Visible PAdES stamp options. Parse and validate every placement before connecting to the card.</summary>
internal static class StampCommand
{
    internal static PdfSignatureReason Reason(string? text) => text?.ToLowerInvariant() switch
    {
        null or "standard" => PdfSignatureReason.Standard,
        "approved" => PdfSignatureReason.Approved,
        "endorsed" => PdfSignatureReason.Endorsed,
        _ => PdfSignatureReason.Custom(text),
    };

    internal static PdfStampPlacement Parse(CliOptions options, byte[] pdf)
    {
        var sizes = PdfStampDocument.PageSizes(pdf);
        if (sizes is not { Count: > 0 }) throw new UsageException("This PDF cannot receive a visible stamp.");
        var language = options.StampLanguage?.ToLowerInvariant() switch
        {
            null => PdfStampText.CurrentLanguage,
            "ro" => PdfStampLanguage.Ro,
            "en" => PdfStampLanguage.En,
            "ru" => PdfStampLanguage.Ru,
            _ => throw new UsageException("Use --stamp-language ro, en or ru."),
        };
        var stamp = new PdfStampPlacement(Language: language, ShowsAppName: !options.StampNoAppName)
        {
            PreservesArtworkAspectRatio = true,
        };
        stamp = options.Stamp?.ToLowerInvariant() switch
        {
            "all" => stamp with { AllPages = true },
            "last" => stamp with { Page = sizes.Count - 1 },
            _ => stamp.Selecting(PdfStampPages.Parse(options.Stamp ?? "", sizes.Count) ??
                throw new UsageException($"Use --stamp all, last or a page list such as 1,3,5-7 (PDF has {sizes.Count} pages).")),
        };

        PdfStampRect Rectangle(string text, int page)
        {
            static double Fraction(string value) => double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture,
                out var fraction) && double.IsFinite(fraction) && fraction is >= 0 and <= 1
                ? fraction : throw new UsageException("Use fractions between 0 and 1 for stamp placement.");
            var parts = text.Split(',');
            if (parts.Length is < 2 or > 3) throw new UsageException("Use x,y or x,y,width from the top left.");
            var x = Fraction(parts[0]);
            var y = Fraction(parts[1]);
            var width = parts.Length == 3 ? Fraction(parts[2]) : stamp.Width;
            var height = PdfStampDocument.HeightForWidth(width, sizes[page]);
            if (width <= 0 || !(height > 0) || x + width > 1.000001 || y + height > 1.000001)
                throw new UsageException("The stamp must fit inside the page.");
            return new PdfStampRect(x, y, width, height);
        }

        if (options.StampAt is { } position) stamp = stamp with { Place = Rectangle(position, stamp.Page) };
        else
        {
            var page = sizes[stamp.Page];
            var height = PdfStampDocument.HeightForWidth(stamp.Width, page);
            var rect = stamp.Place.WithArtworkProportions(page);
            // Retain a small bottom margin on slides when the default portrait position would overflow.
            if (stamp.Y + height > 1)
            {
                var room = 1 - rect.Height;
                rect = rect with { Y = room - Math.Min(stamp.X * page.Width / page.Height, room / 2) };
            }
            stamp = stamp with { Place = rect };
        }
        var selected = stamp.StampedPages(sizes.Count).ToHashSet();
        foreach (var entry in options.StampAtPage)
        {
            var delimiter = entry.IndexOf(',');
            if (delimiter < 1 || !int.TryParse(entry.AsSpan(0, delimiter), NumberStyles.None, CultureInfo.InvariantCulture, out var page) ||
                page < 1 || !selected.Remove(page - 1))
                throw new UsageException("Use --stamp-at-page page,x,y[,width] once per page selected by --stamp.");
            stamp = stamp.Placing(Rectangle(entry[(delimiter + 1)..], page - 1), page - 1);
        }

        var emblem = options.StampEmblem?.ToLowerInvariant() switch
        {
            null or "coat-of-arms" => PdfStampEmblem.CoatOfArms,
            "none" => PdfStampEmblem.None,
            _ => LoadEmblem(options.StampEmblem),
        };
        return (stamp with { Emblem = emblem }).BoundTo(pdf);
    }

    private static PdfStampEmblem LoadEmblem(string path)
    {
        var bytes = VerificationCommand.ReadFile(path, PdfStampEmblem.MaximumRasterBytes);
        if (PdfStampEmblem.MayDecodeRaster(bytes))
        {
#if WINDOWS
            if (Task.Run(() => MoldSign.Imaging.StampRasterDecoder.DecodeAsync(bytes)).GetAwaiter().GetResult() is { } image)
                return image;
#else
            // Portable test hosts can only read the normalized PNG format used by the PDF writer.
            if (PdfStampEmblem.CanUseRaster(bytes)) return PdfStampEmblem.Raster(bytes);
#endif
        }
        else if (bytes.Length <= 512 * 1024 && PdfStampEmblem.CanUse(bytes)) return PdfStampEmblem.Svg(bytes);
        throw new UsageException("Use a PNG, JPEG, simple SVG, coat-of-arms or none.");
    }
}
