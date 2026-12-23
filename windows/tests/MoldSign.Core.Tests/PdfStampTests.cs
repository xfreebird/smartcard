using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text;
using Xunit;

namespace MoldSign.Core.Tests;

public sealed class PdfStampTests
{
    // Page order deliberately differs from object order; crop/rotation are inherited.
    private static readonly byte[] s_pdf = TestPdf.Build(
    [
        (1, "<< /Type /Pages /Kids [3 0 R 2 0 R] /Count 2 /MediaBox [0 0 600 800] /CropBox [20 30 520 730] /Rotate 90 >>"),
        (2, "<< /Type /Page /Parent 1 0 R /Rotate 0 /Annots [] >>"),
        (3, "<< /Type /Page /Parent 1 0 R /Annots 7 0 R /Private (keep \\(text\\) /Annots [999 0 R]) >>"),
        (7, "[8 0 R]"),
        (8, "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>"),
        (9, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 9);

    private static byte[] FivePages() => TestPdf.Build(
    [
        (1, "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /Count 5 /MediaBox [0 0 600 800] >>"),
        .. Enumerable.Range(10, 5).Select(number => (number, "<< /Type /Page /Parent 1 0 R >>")),
        (20, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 20);

    /// <summary>Runs the stamp code against <paramref name="source"/> the way the signer does; returns the field and the further objects.</summary>
    private static (string Field, List<(long Number, string Body)> Chunks) Stamp(PdfStampPlacement placement, string holder = "Ion Popescu",
        string reason = PdfSignatureReason.StandardText, byte[]? source = null)
    {
        var document = new PdfStructure(source ?? s_pdf);
        var update = new PdfIncrement(document);
        long signature = update.Allocate(), field = update.Allocate();
        return StampPdf.Appearance(document, document.Catalog(), update, field, signature, "Signature1", placement, reason, holder, DateTimeOffset.UnixEpoch);
    }

    private static string Text(IEnumerable<(long Number, string Body)> chunks) =>
        string.Join("\n", chunks.Select(chunk => $"{chunk.Number} 0 obj {chunk.Body}"));

    private static string Drawing(string update) => TestPdf.HexStreams(update).First(stream => stream.StartsWith("q 0.65 G", StringComparison.Ordinal));

    [Fact]
    public void LocalizedStampsRenderEveryLanguageAndPreserveItOnResize()
    {
        Assert.Equal(PdfStampLanguage.Ru, PdfStampText.FromLocale("ru-RU"));
        Assert.Equal(PdfStampLanguage.En, PdfStampText.FromLocale("en_US"));
        Assert.Equal(PdfStampLanguage.Ro, PdfStampText.FromLocale("fr-FR"));
        foreach (var language in Enum.GetValues<PdfStampLanguage>())
        {
            var placement = new PdfStampPlacement(Language: language);
            Assert.Equal(language, placement.Resized(3, .1, 0).BoundTo([]).Language);
            var lines = language.Lines("Ștefan Иванов", DateTimeOffset.UnixEpoch);
            Assert.Equal(6, lines.Length);
            Assert.Contains("Ștefan Иванов", lines[0]);
            Assert.Contains("MoldSign Signature", lines[2]);
            // Rendering all languages and every preset reason exercises the embedded font's glyph coverage.
            foreach (var reason in PdfSignatureReason.Presets)
                Assert.Contains("/ToUnicode", Text(Stamp(placement, "Ștefan Țurcanu Иванов", reason.Text(language)).Chunks));
        }
        Assert.Equal("Semnat cu eSemnBun", PdfStampLanguage.Ro.Lines("Ion", DateTimeOffset.UnixEpoch)[^1]);
        Assert.Equal("Signed with eSemnBun", PdfStampLanguage.En.Lines("Ion", DateTimeOffset.UnixEpoch)[^1]);
        Assert.Equal("Подписано с eSemnBun", PdfStampLanguage.Ru.Lines("Ion", DateTimeOffset.UnixEpoch)[^1]);
        Assert.Throws<CardException>(() => Stamp(new PdfStampPlacement(), holder: "名前"));
    }

    [Fact]
    public void ReasonPresetsCustomTextAndStoredForm()
    {
        Assert.Equal("MoldSign Signature", PdfSignatureReason.Standard.Text(PdfStampLanguage.Ro));
        Assert.Equal("Aprobat", PdfSignatureReason.Approved.Text(PdfStampLanguage.Ro));
        Assert.Equal("Avizat", PdfSignatureReason.Endorsed.Text(PdfStampLanguage.Ro));
        Assert.Equal("Approved", PdfSignatureReason.Approved.Text(PdfStampLanguage.En));
        Assert.Equal("Согласовано", PdfSignatureReason.Endorsed.Text(PdfStampLanguage.Ru));
        Assert.Equal("Verificat juridic", PdfSignatureReason.Custom("  Verificat\njuridic ").Text(PdfStampLanguage.En));
        Assert.Equal("a b", PdfSignatureReason.Custom("\ta\r\n\u2028b\u00A0").Text(PdfStampLanguage.En));
        Assert.Equal("MoldSign Signature", PdfSignatureReason.Custom("   ").Text(PdfStampLanguage.Ro));
        Assert.Equal(PdfSignatureReason.MaximumLength, PdfSignatureReason.Custom(new string('a', 200)).Text(PdfStampLanguage.Ro).Length);
        // Eighty characters as a reader counts them: a letter keeps its combining accent, a flag both its halves.
        var accented = string.Concat(Enumerable.Repeat("a\u0301", 100));
        Assert.Equal(string.Concat(Enumerable.Repeat("a\u0301", 80)), PdfSignatureReason.Custom(accented).Text(PdfStampLanguage.Ro));
        foreach (var reason in (PdfSignatureReason[])[.. PdfSignatureReason.Presets, PdfSignatureReason.Custom("Verificat: da")])
            Assert.Equal(reason, PdfSignatureReason.FromStoredValue(reason.StoredValue));
        Assert.Equal("custom:Verificat: da", PdfSignatureReason.Custom("Verificat: da").StoredValue);
        Assert.Equal("Verificat: da", PdfSignatureReason.Custom("Verificat: da").CustomText);
        Assert.Null(PdfSignatureReason.Approved.CustomText);
        Assert.Equal(PdfSignatureReason.Standard, PdfSignatureReason.FromStoredValue(null));
        Assert.Equal(PdfSignatureReason.Standard, PdfSignatureReason.FromStoredValue("unknown"));
        Assert.NotEqual(PdfSignatureReason.Approved, PdfSignatureReason.Endorsed);
        Assert.NotEqual(PdfSignatureReason.Custom("a"), PdfSignatureReason.Custom("b"));
        var lines = PdfStampLanguage.Ro.Lines("Ion", DateTimeOffset.UnixEpoch, "Aprobat", showsAppName: false);
        Assert.Equal(5, lines.Length);
        Assert.Equal("Motiv: Aprobat", lines[2]);
        Assert.Equal("MOLDOVA EUROPEANĂ", lines[^1]);
    }

    [Fact]
    public void PageListsParseLikeAPrintDialog()
    {
        Assert.Equal([0, 2, 4, 5, 6], PdfStampPages.Parse("1, 3, 5-7", 9));
        Assert.Equal([0, 2], PdfStampPages.Parse("3;1;1", 3));
        Assert.Equal([1, 2], PdfStampPages.Parse(" 2 – 3 ", 3));
        foreach (var bad in (string[])["", "0", "4", "2-1", "1-", "-2", "a", "1,,x", "1.5", "１", "99999999999999999999"])
            Assert.Null(PdfStampPages.Parse(bad, 3));
        Assert.Equal("1, 3, 5-7", PdfStampPages.Text([6, 0, 2, 4, 5, 2]));
        Assert.Equal("", PdfStampPages.Text([]));
        var placement = new PdfStampPlacement(Page: 4).Selecting([6, 2, 4], preferred: 4);
        Assert.Equal(4, placement.Page);
        Assert.Equal([2, 6], placement.OtherPages);
        Assert.Equal([4, 2, 6], placement.StampedPages(9));
        Assert.Equal(2, new PdfStampPlacement(Page: 4).Selecting([6, 2], preferred: 4).Page);
        Assert.False(new PdfStampPlacement(AllPages: true).Selecting([1]).AllPages);
        Assert.Equal(new PdfStampPlacement(Page: 3), new PdfStampPlacement(Page: 3).Selecting([-1]));
        Assert.Equal([1, 0, 2], new PdfStampPlacement(Page: 1, AllPages: true).StampedPages(3));
        Assert.Equal([0], new PdfStampPlacement().StampedPages(5));
    }

    [Fact]
    public void PlacementsCompareByWhatTheyStamp()
    {
        var svg = "<svg viewBox='0 0 1 1'><rect width='1' height='1'/></svg>"u8.ToArray();
        Assert.Equal(new PdfStampPlacement(X: .1, DocumentSHA256: "AB"), new PdfStampPlacement(X: .1, DocumentSHA256: "AB"));
        Assert.Equal(new PdfStampPlacement(OtherPages: [1, 2]), new PdfStampPlacement(OtherPages: [1, 2]));
        Assert.Equal(new PdfStampPlacement(OtherPages: [1, 2]).GetHashCode(), new PdfStampPlacement(OtherPages: [1, 2]).GetHashCode());
        Assert.NotEqual(new PdfStampPlacement(OtherPages: [1, 2]), new PdfStampPlacement(OtherPages: [1]));
        Assert.Equal(new PdfStampPlacement(), new PdfStampPlacement(OtherPages: [], Emblem: PdfStampEmblem.CoatOfArms));
        Assert.Equal(new PdfStampPlacement(Emblem: PdfStampEmblem.Svg(svg)), new PdfStampPlacement(Emblem: PdfStampEmblem.Svg((byte[])svg.Clone())));
        Assert.NotEqual(new PdfStampPlacement(Emblem: PdfStampEmblem.Svg(svg)), new PdfStampPlacement(Emblem: PdfStampEmblem.None));
        Assert.NotEqual(new PdfStampPlacement(), new PdfStampPlacement(ShowsAppName: false));
        Assert.NotEqual(new PdfStampPlacement(), new PdfStampPlacement(Reason: PdfSignatureReason.Approved));
        Assert.Equal(new PdfStampPlacement(Reason: PdfSignatureReason.Custom("x")), new PdfStampPlacement() with { Reason = PdfSignatureReason.Custom("x") });
        Assert.Equal(PdfStampEmblemKind.Svg, PdfStampEmblem.Svg(svg).Kind);
        Assert.Equal(svg, PdfStampEmblem.Svg(svg).SvgData.ToArray());
    }

    [Fact]
    public void CornerResizeKeepsOppositeCornerAndProportionsInsidePage()
    {
        var start = new PdfStampPlacement(X: .2, Y: .3, Width: .4, Height: .16);
        for (var corner = 0; corner < 4; corner++)
        {
            foreach (var delta in (double[])[-100, -.05, .05, 100])
            {
                var resized = start.Resized(corner, delta, delta);
                resized.Validate();
                Assert.Equal(.4, resized.Height / resized.Width, 6);
                Assert.Equal(corner % 2 == 1 ? start.X : start.X + start.Width, corner % 2 == 1 ? resized.X : resized.X + resized.Width, 6);
                Assert.Equal(corner >= 2 ? start.Y : start.Y + start.Height, corner >= 2 ? resized.Y : resized.Y + resized.Height, 6);
            }
        }
    }

    [Fact]
    public void PageTreeOrderAndInheritedGeometry()
    {
        var document = new PdfStructure(s_pdf);
        var pages = StampPdf.Pages(document, document.Catalog());
        Assert.Equal([3L, 2L], pages.Select(page => page.Number));
        Assert.Equal([90, 0], pages.Select(page => page.Rotation));
        Assert.Equal([20.0, 30.0, 520.0, 730.0], pages[0].Box);
        Assert.Equal(2, StampPdf.PageCount(s_pdf));
        Assert.True(new PdfStampPlacement(Page: 1).CanApplyTo(s_pdf));
        Assert.False(new PdfStampPlacement(Page: 2).CanApplyTo(s_pdf));
        Assert.False(new PdfStampPlacement(Page: 0, OtherPages: [5]).CanApplyTo(s_pdf));
        // Rotation swaps the first page's sides.
        Assert.Equal([700.0, 500.0], PdfStampDocument.PageSizes(s_pdf)!.Select(size => size.Width));
        Assert.Equal([500.0, 700.0], PdfStampDocument.PageSizes(s_pdf)!.Select(size => size.Height));
        Assert.Null(PdfStampDocument.PageSizes("not a pdf"u8.ToArray()));
        Assert.Equal(.3 * 600 / 800 * 96 / 240, PdfStampDocument.HeightForWidth(.3, (600, 800)), 9);
    }

    [Fact]
    public void AllPagesUsesOneWidgetAndLinksBackToIt()
    {
        var (field, chunks) = Stamp(new PdfStampPlacement(AllPages: true, X: .1, Y: .2, Width: .4, Height: .1, Emblem: PdfStampEmblem.None),
            holder: "Ștefan Țurcanu Иванов");
        var update = Text(chunks);
        var drawing = Drawing(update);
        Assert.DoesNotContain(" re f", drawing);   // the stamp must not paint an opaque background
        Assert.Contains("0.5 10 174.00000 21 re S", drawing);
        Assert.Equal(1, TestPdf.Count(update, "/Subtype /Widget"));
        Assert.Equal(1, TestPdf.Count(update, "/Subtype /Stamp"));
        Assert.Contains("/Dest [3 0 R /FitR 120.00000 100.00000 170.00000 380.00000]", update);
        Assert.Contains("/Annots[8 0 R ", update);
        Assert.Contains("/Private(keep \\(text\\) /Annots [999 0 R])", update);
        Assert.Contains("/Matrix [0 1 -1 0 96 0]", update);
        Assert.Contains($"/V {new PdfStructure(s_pdf).NextObjectNumber} 0 R", field);
        Assert.Contains("/T (Signature1)", field);
    }

    [Fact]
    public void SinglePageDoesNotUpdateOtherPages()
    {
        var (field, chunks) = Stamp(new PdfStampPlacement(Page: 1));
        Assert.Contains($"/V {new PdfStructure(s_pdf).NextObjectNumber} 0 R", field);
        Assert.Contains(chunks, chunk => chunk.Number == 2);
        Assert.DoesNotContain(chunks, chunk => chunk.Number == 3);
        Assert.DoesNotContain("/Subtype /Stamp", Text(chunks));
    }

    [Fact]
    public void ChosenPagesGetCopiesAndTheOthersStayUntouched()
    {
        var placement = new PdfStampPlacement().Selecting([4, 1, 3], preferred: 3);
        var chunks = Stamp(placement, source: FivePages()).Chunks;
        var update = Text(chunks);
        Assert.Equal([11L, 13L, 14L], chunks.Select(chunk => chunk.Number).Where(number => number is >= 10 and <= 14).Order());
        Assert.Equal(1, TestPdf.Count(update, "/Subtype /Widget"));
        Assert.Equal(2, TestPdf.Count(update, "/Subtype /Stamp"));
        Assert.Equal(2, TestPdf.Count(update, "/Subtype /Link"));
        Assert.Contains("/Subtype /Widget /Parent", update);
        Assert.Contains("/Dest [13 0 R /FitR", update);   // copies link to the page that carries the signature
    }

    [Fact]
    public void ObjectsAreNumberedInTheOrderEveryCoreUses()
    {
        // Font, font file, character map, descendant font, descriptor, emblem; then widget, appearance and link per page.
        var first = new PdfStructure(FivePages()).NextObjectNumber + 2;
        var chunks = Stamp(new PdfStampPlacement().Selecting([0, 1]), source: FivePages()).Chunks;
        Assert.Equal([first, first + 1, first + 2, first + 3, first + 4, first + 5, first + 6, first + 7, 10, first + 8, first + 10, first + 9, 11],
            chunks.Select(chunk => chunk.Number));
        Assert.Contains("/Subtype /Type0", chunks[0].Body);
        Assert.Contains("/Length1 ", chunks[1].Body);
        Assert.Contains("/Subtype /Form /BBox [0 0 477.00000 600.67859]", chunks[5].Body);
        Assert.Contains("/Subtype /Widget", chunks[6].Body);
        Assert.Contains("/Subtype /Stamp", chunks[9].Body);
        Assert.Contains("/Subtype /Link", chunks[10].Body);
        var plain = Stamp(new PdfStampPlacement(Emblem: PdfStampEmblem.None), source: FivePages()).Chunks;
        Assert.Equal([first, first + 1, first + 2, first + 3, first + 4, first + 5, first + 6, 10], plain.Select(chunk => chunk.Number));
    }

    [Fact]
    public void EmblemAndAppLineAreOptional()
    {
        var plain = Text(Stamp(new PdfStampPlacement(Emblem: PdfStampEmblem.None)).Chunks);
        Assert.DoesNotContain("/XObject << /E", plain);
        Assert.Equal(6, TestPdf.Count(Drawing(plain), " Tj ET"));

        var arms = Text(Stamp(new PdfStampPlacement()).Chunks);
        Assert.Contains("/XObject << /E", arms);
        Assert.Contains("/E Do", Drawing(arms));
        Assert.Contains("0.5 10 168.00000 21 re S", Drawing(arms));   // the outlined label stops before the emblem

        var brief = Text(Stamp(new PdfStampPlacement(Emblem: PdfStampEmblem.None, ShowsAppName: false)).Chunks);
        Assert.Equal(5, TestPdf.Count(Drawing(brief), " Tj ET"));

        var custom = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 20'><rect width='10' height='20' fill='#ff0000'/></svg>"u8.ToArray();
        Assert.True(PdfStampEmblem.CanUse(custom));
        var own = Text(Stamp(new PdfStampPlacement(Emblem: PdfStampEmblem.Svg(custom))).Chunks);
        Assert.Contains("/BBox [0 0 10.00000 20.00000]", own);
        Assert.Contains("1 0 0 rg", own);
        // 82 units high: the picture is scaled to the room beside the text and centred in it.
        Assert.Contains("q 4.10000 0 0 4.10000 185.50000 12.00000 cm /E Do Q", Drawing(own));
        var refused = Assert.Throws<CardException>(() => Stamp(new PdfStampPlacement(Emblem: PdfStampEmblem.Svg("<svg><text>x</text></svg>"u8.ToArray()))));
        Assert.Equal(PdfSigningFailure.Emblem, refused.Message);
    }

    /// <summary>
    /// The place and the size are part of what a placement is and are compared as they are. A tolerance would call
    /// two placements equal that stamp differently, and the hash could not follow it.
    /// </summary>
    [Fact]
    public void PlacementGeometryIsComparedExactly()
    {
        var placed = new PdfStampPlacement(Page: 1, X: .25, Y: .5, Width: .3, Height: .1, OtherPages: [3, 2]);
        // The same numbers: equal both ways, with one hash, whether built again, copied, or given the pages in another list.
        PdfStampPlacement[] same = [new(Page: 1, X: .25, Y: .5, Width: .3, Height: .1, OtherPages: [3, 2]), placed with { },
            placed with { OtherPages = new List<int> { 3, 2 } }, placed with { X = .125 * 2 }];
        foreach (var other in same)
        {
            Assert.True(placed.Equals(other) && other.Equals(placed) && placed == other);
            Assert.Equal(placed.GetHashCode(), other.GetHashCode());
        }
        Assert.True(placed.Equals(placed));
        Assert.True(same[0].Equals(same[1]) && same[1].Equals(same[2]) && same[0].Equals(same[2]));
        // The last digit a number holds, in any of the four, makes another placement.
        PdfStampPlacement[] near = [placed with { X = Math.BitIncrement(.25) }, placed with { X = Math.BitDecrement(.25) },
            placed with { Y = Math.BitIncrement(.5) }, placed with { Y = Math.BitDecrement(.5) },
            placed with { Width = Math.BitIncrement(.3) }, placed with { Width = Math.BitDecrement(.3) },
            placed with { Height = Math.BitIncrement(.1) }, placed with { Height = Math.BitDecrement(.1) },
            placed with { X = .25 + 1e-12 }, placed with { Height = .1 - 1e-12 }];
        foreach (var other in near)
        {
            Assert.False(placed.Equals(other) || other.Equals(placed));
            Assert.True(placed != other);
        }
        // Two placements a digit to either side are not made equal by the one between them.
        Assert.False(near[0].Equals(near[1]));
        // The four numbers are not interchangeable.
        Assert.NotEqual(new PdfStampPlacement(X: .2, Y: .3), new PdfStampPlacement(X: .3, Y: .2));
        Assert.NotEqual(new PdfStampPlacement(Width: .2, Height: .3), new PdfStampPlacement(Width: .3, Height: .2));
        Assert.NotEqual(new PdfStampPlacement(X: .2, Width: .3), new PdfStampPlacement(X: .3, Width: .2));
        // The list of pages counts by what it holds.
        Assert.NotEqual(placed, placed with { OtherPages = [3] });
        Assert.NotEqual(placed, placed with { OtherPages = [3, 4] });
        Assert.NotEqual(placed, placed with { OtherPages = [3, 2, 2] });
        Assert.NotEqual(placed, placed with { OtherPages = null });
        // As a key: the copy is found, the neighbour is another entry.
        var set = new HashSet<PdfStampPlacement> { placed };
        Assert.False(set.Add(placed with { }));
        Assert.False(set.Add(same[0]));
        Assert.True(set.Add(near[0]));
        Assert.True(set.Add(near[1]));
        Assert.Equal(3, set.Count);
        var named = new Dictionary<PdfStampPlacement, string> { [placed] = "first", [near[0]] = "second" };
        Assert.Equal("first", named[same[2]]);
        Assert.Equal("second", named[placed with { X = Math.BitIncrement(.25) }]);
        // A key equals itself and equal keys share a hash also where numbers are odd: not a number, and the two zeros.
        var unset = new PdfStampPlacement(X: double.NaN, Height: double.NaN);
        Assert.True(unset.Equals(unset with { }));
        Assert.Equal(unset.GetHashCode(), (unset with { }).GetHashCode());
        Assert.False(unset.Equals(new PdfStampPlacement(Height: double.NaN)));
        Assert.True(new PdfStampPlacement(X: 0.0, Y: -0.0).Equals(new PdfStampPlacement(X: -0.0, Y: 0.0)));
        Assert.Equal(new PdfStampPlacement(X: 0.0, Y: -0.0).GetHashCode(), new PdfStampPlacement(X: -0.0, Y: 0.0).GetHashCode());
        Assert.False(new PdfStampPlacement(X: double.PositiveInfinity).Equals(new PdfStampPlacement(X: double.NegativeInfinity)));
    }

    /// <summary>
    /// /UserUnit changes the size of a page's unit. Only the default unit is stamped: no entry, or the number 1 however
    /// the file writes it, on the page, inherited, or behind a reference. The stamp then stands where it stands without
    /// the entry. Every other value refuses the page.
    /// </summary>
    [Fact]
    public void OnlyTheDefaultPageUnitIsStamped()
    {
        static byte[] Pdf(string pages, string page) => TestPdf.Build([
            (1, $"<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] {pages} >>"), (3, $"<< /Type /Page /Parent 1 0 R {page} >>"),
            (2, "<< /Type /Catalog /Pages 1 0 R >>"), (5, "1"), (6, "2"), (8, "1.0"), (9, "(1)")], root: 2);
        var placement = new PdfStampPlacement(X: .25, Y: .5, Width: .3, Height: .1);
        string Rectangle(byte[] source)
        {
            var (field, chunks) = Stamp(placement, source: source);
            var all = field + " " + string.Join(" ", chunks.Select(chunk => chunk.Body));
            var start = all.IndexOf("/Rect [", StringComparison.Ordinal);
            Assert.True(start >= 0);
            return all[start..(all.IndexOf(']', start) + 1)];
        }
        const string expected = "/Rect [150.00000 320.00000 330.00000 400.00000]";
        Assert.Equal(expected, Rectangle(Pdf("", "")));
        // The last one has more digits than a number holds: read, it is 1, as in the other cores.
        foreach (var unit in (string[])["1", "1.0", "1.000", "+1", "01", "1.", "+1.0", "5 0 R", "8 0 R", "1.00000000000000000001"])
        {
            Assert.True(expected == Rectangle(Pdf("", $"/UserUnit {unit}")), unit);
            Assert.True(expected == Rectangle(Pdf($"/UserUnit {unit}", "")), $"inherited {unit}");
            Assert.True(placement.CanApplyTo(Pdf("", $"/UserUnit {unit}")), unit);
        }
        // The page's own entry counts, not the one it would inherit.
        Assert.Equal(expected, Rectangle(Pdf("/UserUnit 2", "/UserUnit 1")));
        Assert.Throws<CardException>(() => Rectangle(Pdf("/UserUnit 1", "/UserUnit 2")));
        // Another scale, however close to 1; no scale; values that are no number; a reference to one of those or to nothing.
        foreach (var unit in (string[])["2", "1.5", "72", "0.5", ".5", "0", "0.0", "-0", "-1", "-1.0", "1.0000001", "0.9999999", "1.0.0",
                     "999999999999999999999", "1" + new string('0', 39), "/One", "(1)", "null", "true", "[1]", "<< >>", "6 0 R", "9 0 R", "7 0 R"])
        {
            foreach (var source in (byte[][])[Pdf("", $"/UserUnit {unit}"), Pdf($"/UserUnit {unit}", "")])
            {
                var error = Assert.Throws<CardException>(() => Rectangle(source));
                Assert.True(error.Kind == CardErrorKind.Format && error.Message == StampPdf.Fail().Message, $"{unit}: {error.Message}");
                Assert.False(placement.CanApplyTo(source), unit);
            }
        }
        // Not a number of a PDF at all: the file is refused before the page is looked at.
        foreach (var unit in (string[])["1e0", "1E0", "--1"])
            Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => Rectangle(Pdf("", $"/UserUnit {unit}"))).Kind);
    }

    [Fact]
    public void InvalidPlacementsAndUnsupportedTreesFail()
    {
        foreach (var placement in (PdfStampPlacement[])[new(Page: 8), new(Page: 3), new(X: double.NaN), new(X: double.NegativeInfinity), new(X: .9),
                     new(X: .9, Width: .4), new(OtherPages: [9]), new(OtherPages: [-1]), new(Page: -1), new(Width: 0)])
            Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => Stamp(placement)).Kind);
        var loop = TestPdf.Build([(1, "<< /Type /Pages /Kids [1 0 R] >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2);
        Assert.Null(StampPdf.PageCount(loop));
        Assert.False(new PdfStampPlacement().CanApplyTo(loop));
        var certified = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
            (3, "<< /Type /Page /Parent 1 0 R >>"), (2, "<< /Type /Catalog /Pages 1 0 R /Perms << >> >>")], root: 2);
        Assert.Contains("certified", Assert.Throws<CardException>(() => Stamp(new PdfStampPlacement(), source: certified)).Message);
        foreach (var page in (string[])["/Rotate 45", "/UserUnit 2", "/MediaBox [0 0 0 800]", "/MediaBox [0 0 600]", "/Annots 5", "/Type /Font"])
        {
            var odd = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
                (3, $"<< /Parent 1 0 R {page} >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2);
            Assert.Throws<CardException>(() => Stamp(new PdfStampPlacement(), source: odd));
        }
    }

    /// <summary>The editor's preview is the stamp itself: one page of 240 x 96 drawn by the signing code.</summary>
    [Fact]
    public void ThePreviewIsAOnePagePdfOfTheStamp()
    {
        var placement = new PdfStampPlacement(Language: PdfStampLanguage.Ro, Reason: PdfSignatureReason.Approved);
        var withArms = placement.Preview("ION EXEMPLU", DateTimeOffset.FromUnixTimeSeconds(1_800_000_000));
        Assert.Equal(1, StampPdf.PageCount(withArms));
        var document = new PdfStructure(withArms);
        Assert.False(document.Rebuilt);
        Assert.Equal([0.0, 0.0, 240.0, 96.0], StampPdf.Pages(document, document.Catalog())[0].Box);
        // Catalog, page tree, page and drawing; then the font's five objects and the picture, in the order the signer uses.
        Assert.Equal(Enumerable.Range(0, 11).Select(number => (long)number), document.Locations.Keys.Order());
        foreach (var (number, location) in document.Locations.Where(entry => entry.Key > 0))
            Assert.Equal(number, new PdfParser(document.Bytes, (int)location.First).IndirectObject()?.Number);
        var text = Encoding.Latin1.GetString(withArms);
        Assert.Contains("/MediaBox [0 0 240 96] /Resources << /Font << /F 5 0 R >> /XObject << /E 10 0 R >> >> /Contents 4 0 R", text);
        Assert.Equal(["Semnat digital de ION EXEMPLU", "Data: 2027.01.15", "Motiv: Aprobat", "Locație: Moldova", "MOLDOVA EUROPEANĂ", "Semnat cu eSemnBun"],
            TestPdf.StampText(text).Split('\n').Select(line => line.StartsWith("Data: ", StringComparison.Ordinal) ? line[..16] : line));
        Assert.All(withArms, value => Assert.InRange(value, (byte)0x0A, (byte)0x7E));

        var plain = (placement with { Emblem = PdfStampEmblem.None, ShowsAppName = false }).Preview("ION EXEMPLU");
        Assert.DoesNotContain("/XObject << /E", Encoding.Latin1.GetString(plain));
        Assert.Equal(5, TestPdf.StampText(Encoding.Latin1.GetString(plain)).Split('\n').Length);
        Assert.True(plain.Length < withArms.Length);
        // The call's own reason is the standard one; a preview fails the way signing would.
        Assert.Contains("Motiv: MoldSign Signature", TestPdf.StampText(Encoding.Latin1.GetString(new PdfStampPlacement(Language: PdfStampLanguage.Ro).Preview("ION"))));
        var refused = Assert.Throws<CardException>(() => (placement with { Emblem = PdfStampEmblem.Svg("<svg><text>no</text></svg>"u8.ToArray()) }).Preview("ION EXEMPLU"));
        Assert.Equal(PdfSigningFailure.Emblem, refused.Message);
        Assert.Throws<CardException>(() => placement.Preview("名前"));
        if (Environment.GetEnvironmentVariable("MSIGN_PDF_CORPUS_OUT") is { Length: > 0 } folder)
        {
            // Beside the corpus files, not among them: scripts/pdf-corpus-verify.py expects a signature in each of those.
            Directory.CreateDirectory(Path.Combine(folder, "preview"));
            File.WriteAllBytes(Path.Combine(folder, "preview", "stamp-preview.pdf"), withArms);
        }
    }

    [Fact]
    public void DocumentBindingRejectsChangedBytes()
    {
        var data = "original"u8.ToArray();
        var placement = new PdfStampPlacement().BoundTo(data);
        Assert.Equal(Convert.ToHexString(SHA256.HashData(data)), placement.DocumentSHA256);
        placement.Validate(data);
        Assert.Throws<CardException>(() => placement.Validate("changed"u8.ToArray()));
        Assert.Equal(Encoding.UTF8.GetBytes("original"), data);
    }

    /// <summary>The same stamp on every queued file: a shorter document keeps the pages it has.</summary>
    [Fact]
    public void AStampMadeOnOneDocumentFitsAnother()
    {
        var made = new PdfStampPlacement(Page: 4, DocumentSHA256: "ab").Selecting([4, 5, 6], 4);
        var wide = made.Fitted(10);
        Assert.Equal([4, 5, 6], wide.StampedPages(10));
        Assert.Null(wide.DocumentSHA256);
        Assert.Equal([4, 5], made.Fitted(6).StampedPages(6));
        // None of its pages exists: the last page takes the stamp.
        var two = made.Fitted(2);
        Assert.Equal(1, two.Page);
        Assert.Empty(two.OtherPages ?? []);
        Assert.False(two.AllPages);
        // All pages stays all pages; the field moves onto a page that exists.
        var all = new PdfStampPlacement(Page: 7, AllPages: true).Fitted(3);
        Assert.Equal(2, all.Page);
        Assert.True(all.AllPages);
        Assert.Equal([2, 0, 1], all.StampedPages(3));
        // Nothing to count: the stamp is kept, and signing says what is wrong with the file.
        Assert.Equal([4, 5, 6], made.Fitted(0).StampedPages(10));
    }
}

/// <summary>spec/pdf/stamp-vectors.json: what the Swift core recorded and this port must reproduce exactly.</summary>
public sealed class PdfStampVectorTests
{
    private static readonly Lazy<JsonDocument> s_vectors = new(() =>
        JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "pdf", "stamp-vectors.json"))));

    private static JsonElement Vectors(string name) => s_vectors.Value.RootElement.GetProperty(name);

    private static int[]? Pages(JsonElement entry) =>
        entry.TryGetProperty("pages", out var pages) && pages.ValueKind == JsonValueKind.Array
            ? [.. pages.EnumerateArray().Select(page => page.GetInt32())] : null;

    [Fact]
    public void Reasons_and_page_lists()
    {
        var reasons = Vectors("reasons").EnumerateArray().ToList();
        Assert.True(reasons.Count >= 13);
        foreach (var entry in reasons)
        {
            var language = Enum.Parse<PdfStampLanguage>(entry.GetProperty("language").GetString()!, ignoreCase: true);
            var stored = entry.TryGetProperty("reason", out var reason) ? reason.GetString() : null;
            Assert.Equal(entry.GetProperty("text").GetString(), PdfSignatureReason.FromStoredValue(stored).Text(language));
        }
        var lists = Vectors("pageLists").EnumerateArray().ToList();
        Assert.True(lists.Count >= 17);
        foreach (var entry in lists)
        {
            var text = entry.GetProperty("text").GetString()!;
            var parsed = PdfStampPages.Parse(text, entry.GetProperty("pageCount").GetInt32());
            Assert.True(Pages(entry) is { } expected ? parsed is not null && expected.SequenceEqual(parsed) : parsed is null, $"page list \"{text}\"");
        }
        var texts = Vectors("pageTexts").EnumerateArray().ToList();
        Assert.True(texts.Count >= 4);
        foreach (var entry in texts)
            Assert.Equal(entry.GetProperty("text").GetString(), PdfStampPages.Text(Pages(entry) ?? []));
    }

    // The digits must not depend on the user's language: Romanian and Russian write a decimal comma.
    [Theory]
    [InlineData("")]
    [InlineData("ro-RO")]
    [InlineData("ru-RU")]
    [InlineData("ar-SA")]
    public void Emblems_become_the_same_operators_in_every_core(string culture)
    {
        var (previous, previousUi) = (CultureInfo.CurrentCulture, CultureInfo.CurrentUICulture);
        try
        {
            CultureInfo.CurrentCulture = CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(culture);
            var emblems = Vectors("emblems").EnumerateArray().ToList();
            Assert.True(emblems.Count >= 40);
            foreach (var entry in emblems)
            {
                var name = entry.GetProperty("name").GetString()!;
                var svg = Encoding.UTF8.GetBytes(entry.GetProperty("svg").GetString() ?? "");
                if (name == "not-utf8-text") svg = [0x3C, 0x73, 0x76, 0x67, 0xFF, 0xFE, 0x3E];
                if (entry.TryGetProperty("error", out var failing) && failing.ValueKind == JsonValueKind.True)
                {
                    var error = Assert.Throws<CardException>(() => SvgEmblem.Convert(svg));
                    Assert.True(error.Kind == CardErrorKind.Format && error.Message == PdfSigningFailure.Emblem, name);
                    Assert.False(PdfStampEmblem.CanUse(svg), name);
                    continue;
                }
                var form = SvgEmblem.Convert(svg);
                Assert.True(entry.GetProperty("width").GetString() == SvgEmblem.Fmt(form.Width, 6), $"{name}: width {SvgEmblem.Fmt(form.Width, 6)}");
                Assert.True(entry.GetProperty("height").GetString() == SvgEmblem.Fmt(form.Height, 6), $"{name}: height {SvgEmblem.Fmt(form.Height, 6)}");
                Assert.True(entry.GetProperty("content").GetString() == form.Content, $"{name}:\n{form.Content}\nexpected:\n{entry.GetProperty("content").GetString()}");
                Assert.True(PdfStampEmblem.CanUse(svg), name);
            }
            // The bundled coat of arms: too long to list, so its size and digest stand for it.
            var arms = SvgEmblem.FormFor(PdfStampEmblem.CoatOfArms)!;
            var expected = Vectors("coatOfArms");
            var content = Encoding.UTF8.GetBytes(arms.Content);
            Assert.Equal(expected.GetProperty("length").GetInt32(), content.Length);
            Assert.Equal(expected.GetProperty("sha256").GetString(), Convert.ToHexString(SHA256.HashData(content)).ToLowerInvariant());
            Assert.Equal(expected.GetProperty("width").GetString(), SvgEmblem.Fmt(arms.Width, 6));
            Assert.Equal(expected.GetProperty("height").GetString(), SvgEmblem.Fmt(arms.Height, 6));
            // Converted again, not taken from the cache: the same digits in this culture too.
            Assert.Equal(arms.Content, SvgEmblem.Convert(StampPdf.Resource("coat-of-arms.svg")).Content);
            Assert.Null(SvgEmblem.FormFor(PdfStampEmblem.None));
        }
        finally
        {
            CultureInfo.CurrentCulture = previous;
            CultureInfo.CurrentUICulture = previousUi;
        }
    }

    private static string Drawn(string svg) => SvgEmblem.Convert(Encoding.UTF8.GetBytes(svg)).Content;

    /// <summary>
    /// The miter limit is written unless it is 4, the value a drawing has when it names none: 4 however it is
    /// written, and nothing near it. These are the bytes the reader wrote before the comparison was reworded.
    /// </summary>
    [Fact]
    public void The_miter_limit_is_written_unless_it_is_the_default()
    {
        static string Stroked(string limit) =>
            Drawn($"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'><path d='M1 1L9 1L9 9' fill='none' stroke='#000' {limit}/></svg>");
        static string Expected(string written) => $"1 0 0 -1 0 10 cm\nq\n0 0 0 RG 1 w\n{written}1 1 m\n9 1 l\n9 9 l\nS\nQ\n";
        Assert.Equal(Expected(""), Stroked(""));
        // The default, in every spelling of the number 4; the last has more digits than a number holds.
        foreach (var limit in (string[])["4", "4.0", "4.000", "+4", "04", "4.", "4e0", "0.4e1", "400e-2", "4.00000000000000000001", "4 5"])
            Assert.True(Expected("") == Stroked($"stroke-miterlimit='{limit}'"), limit);
        // Any other limit from 1 up is written. 4.0000001 is not the default, though three decimals print it as 4.
        foreach (var (limit, written) in ((string, string)[])[("4.5", "4.5"), ("3.999", "3.999"), ("4.001", "4.001"), ("4.0000001", "4"),
                     ("3.9999999", "4"), ("10", "10"), ("1", "1"), ("1.5", "1.5"), ("5 4", "5"), ("1e1", "10")])
            Assert.True(Expected(written + " M\n") == Stroked($"stroke-miterlimit='{limit}'"), limit);
        // Below 1 or no number: the attribute is ignored, as before.
        foreach (var limit in (string[])["0.5", "0", "-4", "abc", ""])
            Assert.True(Expected("") == Stroked($"stroke-miterlimit='{limit}'"), limit);
        // Too large for a number: not the default either, and printed as every number out of range is. Unchanged here.
        Assert.Equal(Expected("0 M\n"), Stroked("stroke-miterlimit='1e400'"));
        Assert.Equal(Expected("10 M\n"), Drawn("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'>" +
            "<path d='M1 1L9 1L9 9' style='fill:none;stroke:#000;stroke-miterlimit:10'/></svg>"));

        Assert.True(SvgEmblem.IsWhole(4, 4) && SvgEmblem.IsWhole(4.000, 4) && SvgEmblem.IsWhole(1.0, 1) && SvgEmblem.IsWhole(-0.0, 0));
        Assert.True(SvgEmblem.IsWhole(-3, -3) && SvgEmblem.IsWhole(1e15, 1_000_000_000_000_000) && SvgEmblem.IsWhole(-9223372036854775808.0, long.MinValue));
        foreach (var value in (double[])[Math.BitIncrement(4.0), Math.BitDecrement(4.0), 4.0000001, 3.9999999, 4.5, -4, 0, 40, double.NaN,
                     double.PositiveInfinity, double.NegativeInfinity, 1e300, -1e300, 9223372036854775808.0, double.Epsilon])
            Assert.False(SvgEmblem.IsWhole(value, 4), value.ToString("R", CultureInfo.InvariantCulture));
        Assert.False(SvgEmblem.IsWhole(9223372036854775808.0, long.MaxValue));
        Assert.False(SvgEmblem.IsWhole(Math.BitIncrement(1.0), 1) || SvgEmblem.IsWhole(Math.BitDecrement(1.0), 1) || SvgEmblem.IsWhole(double.NaN, 0));
    }

    /// <summary>
    /// An arc without a radius, or one that ends where it starts, is a line (SVG 1.1 appendix F.6.2). "Where it starts"
    /// is the same two numbers: an end a hair away is still an arc. These are the bytes written before the comparison
    /// was reworded.
    /// </summary>
    [Fact]
    public void An_arc_that_goes_nowhere_is_a_line()
    {
        static string Path(string d) =>
            Drawn($"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><path d='{d}' fill='none' stroke='#000'/></svg>");
        static string Expected(string drawn) => $"1 0 0 -1 0 100 cm\nq\n0 0 0 RG 1 w\n{drawn.Replace("|", "\n")}\nS\nQ\n";
        // The end is the start, absolute or relative, and whichever zero it is written as.
        Assert.Equal(Expected("10 10 m|10 10 l"), Path("M10 10A5 5 0 0 1 10 10"));
        Assert.Equal(Expected("10 10 m|10 10 l"), Path("M10 10a5 5 0 0 1 0 0"));
        Assert.Equal(Expected("10 10 m|10 10 l"), Path("M10 10a5 5 30 1 0 -0 0"));
        Assert.Equal(Expected("0 0 m|0 0 l"), Path("M0 0A5 5 0 0 1 -0 0"));
        Assert.Equal(Expected("0 0 m|0 0 l"), Path("M0 0A5 5 0 0 1 0 -0"));
        Assert.Equal(Expected("0 0 m|0 0 l"), Path("M-0 -0A5 5 0 0 1 0 0"));
        // One digit away in either coordinate is an arc, drawn as a curve, however short.
        Assert.Equal(Expected("10 10 m|10 10 10 10 10 10 c"), Path("M10 10A5 5 0 0 1 10 10.000000000000002"));
        Assert.Equal(Expected("10 10 m|10 10 10 10 10 10 c"), Path("M10 10A5 5 0 0 1 10.000000000000002 10"));
        Assert.Equal(Expected("10 10 m|10 10 10 10.001 10 10.001 c"), Path("M10 10A5 5 0 0 1 10 10.001"));
        // No radius: a line to the end. Radii are taken without their sign.
        Assert.Equal(Expected("10 10 m|20 10 l"), Path("M10 10A0 5 0 0 1 20 10"));
        Assert.Equal(Expected("10 10 m|20 10 l"), Path("M10 10A5 0 0 0 1 20 10"));
        Assert.Equal(Expected("10 10 m|10 7.239 12.239 5 15 5 c|17.761 5 20 7.239 20 10 c"), Path("M10 10A-5 -5 0 0 1 20 10"));
        Assert.Equal(Path("M10 10A5 5 0 0 1 20 10"), Path("M10 10A-5 -5 0 0 1 20 10"));
        // A current point past every number: an arc back to that same point is a line, any other arc from it is refused.
        foreach (var d in (string[])["M1e308 0l1e308 0a5 5 0 0 1 0 0", "M1e308 0l1e308 0a5 5 0 0 1 1 0", "M0 1e308l0 1e308a5 5 0 0 1 0 0",
                     "M-1e308 0l-1e308 0a5 5 0 0 1 0 0", "M1e308 1e308l1e308 1e308a5 5 0 0 1 0 0"])
            Assert.True(Expected("0 0 m|0 0 l|0 0 l") == Path(d), d);
        foreach (var d in (string[])["M1e308 0l1e308 0A5 5 0 0 1 10 0", "M1e308 0l1e308 0A5 5 0 0 1 1e308 0", "M10 10A5 5 0 0 1 1e308 1e308"])
        {
            var error = Assert.Throws<CardException>(() => Path(d));
            Assert.True(error.Kind == CardErrorKind.Format && error.Message == PdfSigningFailure.Emblem, d);
        }
    }

    [Fact]
    public void Numbers_are_printed_by_one_rule()
    {
        Assert.Equal("0", SvgEmblem.Fmt(0));
        Assert.Equal("0", SvgEmblem.Fmt(-0.0004));
        Assert.Equal("-0.001", SvgEmblem.Fmt(-0.0005));
        Assert.Equal("1.5", SvgEmblem.Fmt(1.5));
        Assert.Equal("0.123", SvgEmblem.Fmt(0.1234));
        Assert.Equal("0.124", SvgEmblem.Fmt(0.1235001));
        Assert.Equal("2", SvgEmblem.Fmt(1.9996));
        Assert.Equal("-12.05", SvgEmblem.Fmt(-12.05));
        Assert.Equal("600.678589", SvgEmblem.Fmt(600.678589, 6));
        Assert.Equal("0.000001", SvgEmblem.Fmt(0.000001, 6));
        Assert.Equal("999999999.999", SvgEmblem.Fmt(999999999.999));
        Assert.Equal("0", SvgEmblem.Fmt(1e9));
        Assert.Equal("0", SvgEmblem.Fmt(double.NaN));
        Assert.Equal("0", SvgEmblem.Fmt(double.PositiveInfinity));
        Assert.Equal([1.5, 0.5, 10, -5, 1000, 0.25], SvgEmblem.Numbers("1.5.5 10-5,1e3 2.5e-1"));
        Assert.Equal(96, SvgEmblem.Length("1in"));
        Assert.Equal(12, SvgEmblem.Length(" 12 px"));
        Assert.Null(SvgEmblem.Length("50%"));
    }

    [Fact]
    public void Hostile_input_stops_at_the_limits()
    {
        static bool CanUse(string svg) => PdfStampEmblem.CanUse(Encoding.UTF8.GetBytes(svg));
        var deep = string.Concat(Enumerable.Repeat("<g>", 200)) + "<rect width='1' height='1'/>" + string.Concat(Enumerable.Repeat("</g>", 200));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{deep}</svg>"));
        Assert.True(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat("<g>", 60))}<rect width='1' height='1'/>{string.Concat(Enumerable.Repeat("</g>", 60))}</svg>"));
        byte[] large = [.. "<svg viewBox='0 0 1 1'>"u8, .. Enumerable.Repeat((byte)0x20, SvgEmblem.MaximumInput), .. "</svg>"u8];
        Assert.False(PdfStampEmblem.CanUse(large));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat("<rect width='1' height='1'/>", 60_000))}</svg>"));
        // A path longer than the step limit, and one whose output would pass the size limit.
        Assert.True(CanUse($"<svg viewBox='0 0 1 1'><path d='M0 0L1 1{new string('z', 1000)}'/></svg>"));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'><path d='M0 0L1 1{new string('z', 400_001)}'/></svg>"));
        var curves = "<path d='M0 0" + string.Concat(Enumerable.Repeat("a9 9 0 1 1 1 1", 900)) + "'/>";
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat(curves, 30))}</svg>"));
        // An entity declared in the file is never expanded, an external one never fetched.
        Assert.False(CanUse("<!DOCTYPE svg [<!ENTITY e SYSTEM 'file:///etc/passwd'>]><svg viewBox='0 0 1 1'><path d='&e;'/></svg>"));
    }

    /// <summary>The Swift core takes out the first comment and looks again from the start: the same text must be left.</summary>
    [Fact]
    public void Style_sheet_comments_are_removed_as_the_reference_does()
    {
        static string Reference(string css)
        {
            while (true)
            {
                var open = css.IndexOf("/*", StringComparison.Ordinal);
                if (open < 0) return css;
                var close = css.IndexOf("*/", open + 2, StringComparison.Ordinal);
                if (close < 0) return css;
                css = css.Remove(open, close + 2 - open);
            }
        }
        string[] cases =
        [
            "", "a{fill:red}", "/**/", "/*/", "/* a */b{}", "a/* b */c/* d */e", "a/* unclosed", "*/a/*",
            // Text on both sides of a comment forms a new one.
            "//**/* x */b", "a//**/**/*/z", "/*a*//*b*/c", "//**//**/*/", "/ /**/ *", "//**/*/",
        ];
        foreach (var css in cases) Assert.Equal(Reference(css), SvgEmblem.WithoutComments(css));
        var random = new Random(7);
        for (var round = 0; round < 20_000; round++)
        {
            var css = string.Concat(Enumerable.Range(0, random.Next(0, 24)).Select(_ => "/*a "[random.Next(0, 4)]));
            Assert.Equal(Reference(css), SvgEmblem.WithoutComments(css));
        }
        // A sheet of nothing but comments costs its length, not its square.
        var many = string.Concat(Enumerable.Repeat("/**/", 100_000));
        Assert.Equal("", SvgEmblem.WithoutComments(many));
        var joints = "/" + string.Concat(Enumerable.Repeat("/**", 3_000)) + "*/";
        Assert.Equal(Reference(joints), SvgEmblem.WithoutComments(joints));
    }
}
