using System.Text;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>A PNG or JPEG logo on the stamp, and stamps that keep their proportions on pages of different shapes.</summary>
public sealed class StampLogoTests : IDisposable
{
    private static readonly byte[] Drawing = "<svg viewBox='0 0 2 2'><rect width='2' height='1' fill='#0046ae'/></svg>"u8.ToArray();
    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-logo-").FullName;
    private string PictureFile => Path.Combine(_folder, StampPreferences.PictureFileName);
    private string LogoFile => Path.ChangeExtension(PictureFile, ".png");

    public void Dispose() => Directory.Delete(_folder, recursive: true);

    /// <summary>Three stripes: red, half-clear red, clear (or all of them opaque).</summary>
    internal static byte[] Logo(int width = 300, int height = 150, bool opaque = false)
    {
        var pixels = new byte[width * height * 4];
        for (var pixel = 0; pixel < width * height; pixel++)
        {
            pixels[pixel * 4] = 255;
            pixels[pixel * 4 + 3] = (byte)(opaque ? 255 : (pixel % width * 3 / width) switch { 0 => 255, 1 => 128, _ => 0 });
        }
        return PdfStampEmblem.EncodeRaster(width, height, pixels)!;
    }

    private static List<(long Number, string Body)> Stamp(byte[] source, PdfStampPlacement placement)
    {
        var document = new PdfStructure(source);
        var update = new PdfIncrement(document);
        long signature = update.Allocate(), field = update.Allocate();
        return StampPdf.Appearance(document, document.Catalog(), update, field, signature, "Signature1", placement,
            PdfSignatureReason.StandardText, "Ana", DateTimeOffset.UnixEpoch).Chunks;
    }

    [Fact]
    public void A_clear_logo_is_one_image_and_its_mask_shared_by_every_page()
    {
        var placement = new PdfStampPlacement(AllPages: true, Language: PdfStampLanguage.En, Emblem: PdfStampEmblem.Raster(Logo()));
        const string Command = "64.00000 0 0 32.00000 174.00000 37.00000 cm /E Do";
        Assert.Contains(Convert.ToHexString(Encoding.ASCII.GetBytes(Command)), Encoding.ASCII.GetString(placement.Preview("Ana")), StringComparison.Ordinal);

        var chunks = Stamp(TestPdf.Pages(2), placement);
        var images = chunks.Where(chunk => chunk.Body.Contains("/Subtype /Image", StringComparison.Ordinal)).ToArray();
        Assert.Equal(2, images.Length);
        Assert.All(images, image => Assert.Contains("/Width 300 /Height 150", image.Body, StringComparison.Ordinal));
        var mask = Assert.Single(images, image => image.Body.Contains("/DeviceGray", StringComparison.Ordinal));
        var color = Assert.Single(images, image => image.Body.Contains("/DeviceRGB", StringComparison.Ordinal));
        Assert.Contains($"/SMask {mask.Number} 0 R", color.Body, StringComparison.Ordinal);
        var forms = chunks.Where(chunk => chunk.Body.Contains("/Subtype /Form", StringComparison.Ordinal)).ToArray();
        Assert.Equal(2, forms.Length);
        Assert.All(forms, form => Assert.Contains($"/E {color.Number} 0 R", form.Body, StringComparison.Ordinal));
    }

    [Fact]
    public void An_opaque_logo_needs_no_mask_and_is_fitted_by_its_height()
    {
        var text = Encoding.ASCII.GetString(new PdfStampPlacement(Emblem: PdfStampEmblem.Raster(Logo(150, 300, opaque: true))).Preview("Ana"));
        Assert.DoesNotContain("/SMask", text, StringComparison.Ordinal);
        Assert.Contains(Convert.ToHexString("41.00000 0 0 82.00000 185.50000 12.00000 cm /E Do"u8), text, StringComparison.Ordinal);
    }

    [Fact]
    public void Only_the_app_s_own_png_is_drawn()
    {
        var png = Logo();
        Assert.True(PdfStampEmblem.CanUseRaster(png));
        Assert.True(PdfStampEmblem.MayDecodeRaster(png));
        var damaged = (byte[])png.Clone();
        damaged[30] ^= 1;   // the header's checksum
        // A still PNG of another writer: fine for the decoder, never drawn as it is.
        var foreign = Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=");
        Assert.True(PdfStampEmblem.MayDecodeRaster(foreign));
        foreach (var bad in (byte[][])[[], Drawing, "GIF89a"u8.ToArray(), damaged, png[..^1], [.. png, .. png], new byte[PdfStampEmblem.MaximumRasterBytes + 1], [0xff, 0xd8, 0xff, 0xd9]])
        {
            Assert.False(PdfStampEmblem.MayDecodeRaster(bad));
            Refused(bad);
        }
        Refused(foreign);
        Assert.Null(PdfStampEmblem.EncodeRaster(301, 1, new byte[301 * 4]));
        Assert.Null(PdfStampEmblem.EncodeRaster(0, 1, []));
        Assert.Null(PdfStampEmblem.EncodeRaster(2, 2, new byte[15]));

        static void Refused(byte[] data)
        {
            Assert.False(PdfStampEmblem.CanUseRaster(data));
            var error = Assert.Throws<CardException>(() => new PdfStampPlacement(Emblem: PdfStampEmblem.Raster(data)).Preview("Ana"));
            Assert.Equal(PdfSigningFailure.Emblem, error.Message);
        }
    }

    [Fact]
    public void A_drawing_from_an_earlier_version_and_a_logo_share_one_preference()
    {
        File.WriteAllBytes(PictureFile, Drawing);
        var preferences = new DesktopPreferences { StampPicture = "svg" };
        var stamps = new StampPreferences(preferences, PictureFile);
        Assert.Equal(PdfStampEmblem.Svg(Drawing), stamps.Emblem);
        Assert.Equal(PdfStampEmblem.Svg(Drawing), stamps.CustomPicture);

        var logo = PdfStampEmblem.Raster(Logo());
        stamps.Remember(new PdfStampPlacement(Emblem: logo));
        Assert.False(File.Exists(PictureFile));
        Assert.Equal(logo, new StampPreferences(preferences, PictureFile).NewStamp(website: true).Emblem);

        // Another style for a while: the logo is still offered, until it is removed.
        stamps.Emblem = PdfStampEmblem.None;
        Assert.Equal(logo, stamps.CustomPicture);
        Assert.True(stamps.RemoveCustomPicture());
        Assert.Null(stamps.CustomPicture);
        Assert.Equal(PdfStampEmblem.None, stamps.Emblem);
        stamps.Emblem = logo;
        Assert.True(stamps.RemoveCustomPicture());
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamps.Emblem);
        Assert.False(File.Exists(LogoFile));

        stamps.Emblem = logo;
        stamps.Emblem = PdfStampEmblem.Svg(Drawing);
        Assert.Equal(PdfStampEmblem.Svg(Drawing), stamps.CustomPicture);
        Assert.False(File.Exists(LogoFile));
    }

    [Fact]
    public void A_logo_that_cannot_be_kept_leaves_the_last_choice()
    {
        var preferences = new DesktopPreferences { StampPicture = "none" };
        Directory.CreateDirectory(LogoFile);   // no file can take this name
        var stamps = new StampPreferences(preferences, PictureFile) { Emblem = PdfStampEmblem.Raster(Logo()) };
        Assert.Equal(PdfStampEmblem.None, stamps.Emblem);
        Assert.Null(StampPreferences.ReadImageFile(LogoFile));
    }

    [Fact]
    public void The_stamp_keeps_its_proportions_on_each_page_and_fits_at_the_edges()
    {
        var placement = new PdfStampPlacement(AllPages: true, X: .1, Y: .85, Width: .4, Height: .113);
        Assert.Equal(placement.Place, placement.PlaceOn(1, (842, 595)));   // both dimensions given: kept
        placement = placement with { PreservesArtworkAspectRatio = true };
        var portrait = placement.PlaceOn(0, (595, 842));
        var landscape = placement.Fitted(2).PlaceOn(1, (842, 595));
        Assert.Equal((.4, .4), (portrait.Width, landscape.Width));
        Assert.Equal(95.2, portrait.Height * 842, 9);
        Assert.Equal(134.72, landscape.Height * 595, 9);
        Assert.Equal(placement.Y, portrait.Y);
        Assert.Equal(1, landscape.Y + landscape.Height, 9);
        var banner = placement.PlaceOn(2, (4000, 400));
        Assert.Equal(.25, banner.Width, 9);
        Assert.Equal((0.0, 1.0), (banner.Y, banner.Height));
        Assert.NotEqual(placement, placement with { PreservesArtworkAspectRatio = false });
    }

    private static byte[] MixedPages() => TestPdf.Build(
    [
        (1, "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R] /Count 4 /MediaBox [0 0 700 900] >>"),
        (10, "<< /Type /Page /Parent 1 0 R /MediaBox [0 0 600 800] >>"),
        (11, "<< /Type /Page /Parent 1 0 R /MediaBox [0 0 800 600] >>"),
        (12, "<< /Type /Page /Parent 1 0 R /CropBox [10 20 610 820] /Rotate 90 >>"),
        (13, "<< /Type /Page /Parent 1 0 R /CropBox [10 20 610 820] /Rotate 270 >>"),
        (20, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 20);

    [Fact]
    public void Widget_copies_and_links_use_the_same_rectangle_on_mixed_pages()
    {
        var placement = (new PdfStampPlacement(AllPages: true, X: .1, Y: .2, Width: .4, Height: .113) { PreservesArtworkAspectRatio = true })
            .Placing(new(.5, .8, .25, .1), 3);
        var update = string.Join("\n", Stamp(MixedPages(), placement).Select(chunk => chunk.Body));
        const string Widget = "60.00000 544.00000 300.00000 640.00000";
        Assert.Contains($"/P 10 0 R /Rect [{Widget}]", update, StringComparison.Ordinal);
        foreach (var (page, rect) in new[] { (11, "80.00000 352.00000 400.00000 480.00000"),
            (12, "130.00000 100.00000 258.00000 420.00000"), (13, "50.00000 220.00000 130.00000 420.00000") })
        {
            Assert.Contains($"/Subtype /Stamp /P {page} 0 R /Rect [{rect}]", update, StringComparison.Ordinal);
            Assert.Contains($"/Subtype /Link /P {page} 0 R /Rect [{rect}] /Border [0 0 0] /Dest [10 0 R /FitR {Widget}]", update, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void The_editor_works_with_the_place_each_page_shows()
    {
        var model = new StampEditorModel(new PdfStampPlacement(AllPages: true));
        model.SetPages(PdfStampDocument.PageSizes(MixedPages())!);
        Assert.Equal(4, model.PageCount);
        double Ratio(int page) => model.PlaceOn(page).Width / model.PlaceOn(page).Height;
        void InProportion()
        {
            Assert.Equal(2.5, Ratio(0) * 600 / 800, 6);
            Assert.All(Enumerable.Range(1, 3), page => Assert.Equal(2.5, Ratio(page) * 800 / 600, 6));
        }
        InProportion();
        model.MoveTo(1, .5, .5);
        var moved = model.PlaceOn(1);
        Assert.Equal((.5, .5), (Math.Round(moved.X + moved.Width / 2, 9), Math.Round(moved.Y + moved.Height / 2, 9)));
        InProportion();
        model.ResizeByKey(1, 3, larger: true);
        Assert.Equal(moved.Width + StampEditorModel.KeyStep, model.PlaceOn(1).Width, 9);
        InProportion();
        model.SetSamePlace(false);
        var others = model.PlaceOn(0);
        model.Resize(2, model.PlaceOn(2), 3, -.1, 0);
        Assert.Equal(others, model.PlaceOn(0));
        InProportion();
        Assert.True(model.Apply()!.PreservesArtworkAspectRatio);
        // One stamp taken to a page of another shape: its middle goes where the person pressed.
        model.Choose(StampScope.SelectedPage);
        model.MoveTo(0, .5, .5);
        Assert.Equal(.5, model.PlaceOn(0).Y + model.PlaceOn(0).Height / 2, 9);
    }
}
