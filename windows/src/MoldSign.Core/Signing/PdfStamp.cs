using System.Globalization;
using System.Security.Cryptography;
using System.Text;
#if NETFRAMEWORK
using HashCode = MoldSign.Core.StampHashCode;
#endif

namespace MoldSign.Core;

/// <summary>Closed, trusted stamp language; arbitrary wording cannot enter the PDF appearance.</summary>
public enum PdfStampLanguage { Ro, En, Ru }

public static class PdfStampText
{
    public static PdfStampLanguage CurrentLanguage => FromLocale(CultureInfo.CurrentUICulture.Name);
    public static PdfStampLanguage FromLocale(string? identifier) => identifier?.Split('-', '_')[0].ToLowerInvariant() switch
    {
        "en" => PdfStampLanguage.En,
        "ru" => PdfStampLanguage.Ru,
        _ => PdfStampLanguage.Ro
    };

    /// <summary>
    /// The stamp's lines, top to bottom. The last one names the app and is left out when <paramref name="showsAppName"/> is false.
    /// For a Romanian identity card the two lines about Moldova are left out (<paramref name="romanian"/>).
    /// </summary>
    public static string[] Lines(this PdfStampLanguage language, string holder, DateTimeOffset date,
                                 string reason = PdfSignatureReason.StandardText, bool showsAppName = true, bool romanian = false)
    {
        var timestamp = date.ToString("yyyy.MM.dd HH:mm:ss zzz", CultureInfo.InvariantCulture);
        string[] lines = language switch
        {
            PdfStampLanguage.En => [$"Digitally signed by {holder}", $"Date: {timestamp}", $"Reason: {reason}", "Location: Moldova", "EUROPEAN MOLDOVA", "Signed with eSemnBun"],
            PdfStampLanguage.Ru => [$"Подписано электронной подписью: {holder}", $"Дата: {timestamp}", $"Причина: {reason}", "Место: Молдова", "ЕВРОПЕЙСКАЯ МОЛДОВА", "Подписано с eSemnBun"],
            _ => [$"Semnat digital de {holder}", $"Data: {timestamp}", $"Motiv: {reason}", "Locație: Moldova", "MOLDOVA EUROPEANĂ", "Semnat cu eSemnBun"]
        };
        if (romanian) lines = [lines[0], lines[1], lines[2], lines[5]];
        return showsAppName ? lines : lines.AsSpan(0, lines.Length - 1).ToArray();
    }
}

/// <summary>
/// Why the document is signed: written to the signature (/Reason) and shown on the stamp.
/// <see cref="Standard"/> is the text every signature had before; the other presets are the ones the owner asked for.
/// </summary>
public sealed record PdfSignatureReason
{
    private enum Preset { Standard, Approved, Endorsed, Custom, RomanianStandard }

    public const string StandardText = "MoldSign Signature";
    public const int MaximumLength = 80;

    private readonly Preset _preset;
    private readonly string _text;

    private PdfSignatureReason(Preset preset, string text) => (_preset, _text) = (preset, text);

    public static PdfSignatureReason Standard { get; } = new(Preset.Standard, "");
    public static PdfSignatureReason Approved { get; } = new(Preset.Approved, "");
    public static PdfSignatureReason Endorsed { get; } = new(Preset.Endorsed, "");
    public static PdfSignatureReason Custom(string text) => new(Preset.Custom, text ?? "");
    public static IReadOnlyList<PdfSignatureReason> Presets { get; } = [Standard, Approved, Endorsed];

    /// <summary>The text as the user typed it; null for a preset.</summary>
    public string? CustomText => _preset == Preset.Custom ? _text : null;

    /// <summary>
    /// The reason for the card that signs. The standard one names the Moldovan service; for a Romanian identity
    /// card it is "Electronic signature" in the stamp's language. Every other reason stays as it is.
    /// </summary>
    public PdfSignatureReason ForCard(bool romanian) => romanian && _preset == Preset.Standard ? s_romanianStandard : this;

    private static readonly PdfSignatureReason s_romanianStandard = new(Preset.RomanianStandard, "");

    /// <summary>The text in the stamp's language: one line of at most 80 characters. An empty custom reason is the standard one.</summary>
    public string Text(PdfStampLanguage language)
    {
        switch (_preset)
        {
            case Preset.Approved:
                return language switch { PdfStampLanguage.En => "Approved", PdfStampLanguage.Ru => "Утверждено", _ => "Aprobat" };
            case Preset.Endorsed:
                return language switch { PdfStampLanguage.En => "Endorsed", PdfStampLanguage.Ru => "Согласовано", _ => "Avizat" };
            case Preset.RomanianStandard:
                return language switch { PdfStampLanguage.En => "Electronic signature", PdfStampLanguage.Ru => "Электронная подпись", _ => "Semnătură electronică" };
            case Preset.Custom:
                var line = SvgEmblem.TrimSpaces(string.Join(" ",
                    _text.Split(['\n', '\r', '\v', '\f', '\u0085', '\u2028', '\u2029'], StringSplitOptions.RemoveEmptyEntries)));
                if (line.Length == 0) return StandardText;
                // Whole characters as a reader sees them, so a letter is never cut from its accent.
                var characters = StringInfo.ParseCombiningCharacters(line);
                return characters.Length <= MaximumLength ? line : line[..characters[MaximumLength]];
            default:
                return StandardText;
        }
    }

    /// <summary>For preferences: "standard", "approved", "endorsed" or "custom:&lt;text&gt;".</summary>
    public string StoredValue => _preset switch
    {
        Preset.Approved => "approved",
        Preset.Endorsed => "endorsed",
        Preset.Custom => "custom:" + _text,
        _ => "standard",
    };

    public static PdfSignatureReason FromStoredValue(string? storedValue) => storedValue switch
    {
        "approved" => Approved,
        "endorsed" => Endorsed,
        not null when storedValue.StartsWith("custom:", StringComparison.Ordinal) => Custom(storedValue[7..]),
        _ => Standard,
    };

    public bool Equals(PdfSignatureReason? other) => other is not null && _preset == other._preset && _text == other._text;
    public override int GetHashCode() => HashCode.Combine(_preset, _text);
    public override string ToString() => StoredValue;
}

public enum PdfStampEmblemKind
{
    /// <summary>The coat of arms of the Republic of Moldova.</summary>
    CoatOfArms,
    None,
    /// <summary>An SVG file chosen by the user (plain shapes and paths).</summary>
    Svg,
    /// <summary>A PNG or JPEG logo chosen by the user, kept as the PNG of <see cref="PdfStampEmblem.EncodeRaster"/>.</summary>
    Raster,
}

/// <summary>The picture on the right side of the stamp.</summary>
public sealed class PdfStampEmblem : IEquatable<PdfStampEmblem>
{
    /// <summary>A PNG or JPEG file larger than this is refused before it is read.</summary>
    public const int MaximumRasterBytes = 4 * 1024 * 1024;
    /// <summary>A logo is kept with at most this many pixels on either side.</summary>
    public const int MaximumRasterSide = RasterEmblem.MaximumSide;

    private readonly byte[]? _data;

    private PdfStampEmblem(PdfStampEmblemKind kind, byte[]? data) => (Kind, _data) = (kind, data);

    public static PdfStampEmblem CoatOfArms { get; } = new(PdfStampEmblemKind.CoatOfArms, null);
    public static PdfStampEmblem None { get; } = new(PdfStampEmblemKind.None, null);

    /// <summary>An SVG file as the picture. Check it with <see cref="CanUse"/> first: signing fails with <see cref="PdfSigningFailure.Emblem"/> otherwise.</summary>
    public static PdfStampEmblem Svg(byte[] svg)
    {
        ArgumentNullException.ThrowIfNull(svg);
        return new(PdfStampEmblemKind.Svg, (byte[])svg.Clone());
    }

    /// <summary>A logo as the PNG of <see cref="EncodeRaster"/>. Signing fails with <see cref="PdfSigningFailure.Emblem"/> for any other data.</summary>
    public static PdfStampEmblem Raster(byte[] png)
    {
        ArgumentNullException.ThrowIfNull(png);
        return new(PdfStampEmblemKind.Raster, (byte[])png.Clone());
    }

    /// <summary>
    /// The metadata-free PNG of a logo, from the straight (not premultiplied) sRGB pixels a decoder gave: red, green,
    /// blue, opacity, at most <see cref="MaximumRasterSide"/> on either side. Null when they are not that.
    /// </summary>
    public static byte[]? EncodeRaster(int width, int height, ReadOnlySpan<byte> rgba) => RasterEmblem.Encode(width, height, rgba);

    /// <summary>True for a PNG that <see cref="EncodeRaster"/> wrote.</summary>
    public static bool CanUseRaster(byte[] png)
    {
        ArgumentNullException.ThrowIfNull(png);
        return RasterEmblem.Decode(png) is not null;
    }

    /// <summary>
    /// Whether a chosen file may be given to the image decoder: a complete still PNG, or a JPEG with its start and
    /// end, within <see cref="MaximumRasterBytes"/>. The caller still bounds the size in pixels.
    /// </summary>
    public static bool MayDecodeRaster(ReadOnlySpan<byte> file) => file.Length <= MaximumRasterBytes &&
        (RasterEmblem.IsCompletePng(file) ||
         file.Length > 4 && file.StartsWith((ReadOnlySpan<byte>)[0xff, 0xd8, 0xff]) && file.EndsWith((ReadOnlySpan<byte>)[0xff, 0xd9]));

    public PdfStampEmblemKind Kind { get; }

    /// <summary>The SVG file; empty for the other kinds.</summary>
    public ReadOnlyMemory<byte> SvgData => SvgBytes;

    /// <summary>The PNG of a logo; empty for the other kinds.</summary>
    public ReadOnlyMemory<byte> RasterData => RasterBytes;

    internal bool IsNone => Kind == PdfStampEmblemKind.None;
    internal byte[]? SvgBytes => Kind == PdfStampEmblemKind.Svg ? _data : null;
    internal byte[]? RasterBytes => Kind == PdfStampEmblemKind.Raster ? _data : null;

    /// <summary>True when <paramref name="svg"/> can be drawn on the stamp. Apps check a file with this before they keep it.</summary>
    public static bool CanUse(byte[] svg)
    {
        ArgumentNullException.ThrowIfNull(svg);
        try
        {
            SvgEmblem.Convert(svg);
            return true;
        }
        catch (CardException error) when (error.Kind == CardErrorKind.Format) { return false; }
    }

    public bool Equals(PdfStampEmblem? other) => other is not null && Kind == other.Kind && _data.AsSpan().SequenceEqual(other._data);
    public override bool Equals(object? obj) => Equals(obj as PdfStampEmblem);
    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(Kind);
        hash.AddBytes(_data);
        return hash.ToHashCode();
    }
}

/// <summary>
/// Pages chosen as text, the way a print dialog takes them: "1, 3, 5-7". Page numbers start at 1 here and
/// at 0 in <see cref="PdfStampPlacement"/>.
/// </summary>
public static class PdfStampPages
{
    /// <summary>Sorted, without repeats; null when the text names no page, a page outside the document or is not a list.</summary>
    public static IReadOnlyList<int>? Parse(string text, int pageCount)
    {
        ArgumentNullException.ThrowIfNull(text);
        var parts = text.Split([',', ';'], StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0 || pageCount <= 0) return null;
        var pages = new SortedSet<int>();
        foreach (var part in parts)
        {
            var bounds = SvgEmblem.TrimSpaces(part).Split('-', '–').Select(SvgEmblem.TrimSpaces).ToArray();
            if (bounds.Length is < 1 or > 2 || bounds.Any(bound => bound.Length == 0 || bound.Any(digit => digit is < '0' or > '9')) ||
                !long.TryParse(bounds[0], NumberStyles.None, CultureInfo.InvariantCulture, out var first) ||
                !long.TryParse(bounds[^1], NumberStyles.None, CultureInfo.InvariantCulture, out var last) ||
                first < 1 || last < first || last > pageCount) return null;
            for (var page = (int)first; page <= (int)last; page++) pages.Add(page - 1);
        }
        return [.. pages];
    }

    public static string Text(IEnumerable<int> pages)
    {
        ArgumentNullException.ThrowIfNull(pages);
        var parts = new List<string>();
        int? start = null;
        var previous = 0;
        static string Range(int first, int last) => first == last
            ? (first + 1).ToString(CultureInfo.InvariantCulture)
            : string.Create(CultureInfo.InvariantCulture, $"{first + 1}-{last + 1}");
        foreach (var page in new SortedSet<int>(pages))
        {
            if (start is not null && page == previous + 1) { previous = page; continue; }
            if (start is { } first) parts.Add(Range(first, previous));
            start = page;
            previous = page;
        }
        if (start is { } open) parts.Add(Range(open, previous));
        return string.Join(", ", parts);
    }
}

/// <summary>Where a stamp stands on a page: fractions of the displayed CropBox, measured from its top-left.</summary>
public readonly record struct PdfStampRect(double X, double Y, double Width, double Height)
{
    /// <summary>Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions.</summary>
    public PdfStampRect Resized(int corner, double dx, double dy)
    {
        if (corner is < 0 or > 3 || !double.IsFinite(dx) || !double.IsFinite(dy) || !(Width > 0) || !(Height > 0)) return this;
        var right = corner % 2 == 1; var bottom = corner >= 2; var ratio = Height / Width;
        var horizontal = right ? dx : -dx; var vertical = (bottom ? dy : -dy) / ratio;
        var delta = Math.Abs(horizontal) >= Math.Abs(vertical) ? horizontal : vertical;
        var limit = Math.Min(right ? 1-X : X+Width, (bottom ? 1-Y : Y+Height) / ratio);
        var w = Math.Min(limit, Math.Max(Math.Min(.1,limit),Width+delta)); var h = w*ratio;
        return new(right ? X : X+Width-w, bottom ? Y : Y+Height-h, w, h);
    }

    /// <summary>The same size with its top-left corner at (<paramref name="x"/>, <paramref name="y"/>), kept inside the page.</summary>
    public PdfStampRect Moved(double x, double y)
    {
        if (!double.IsFinite(x) || !double.IsFinite(y)) return this;
        return this with { X = StampPdf.Min(StampPdf.Max(0, x), StampPdf.Max(0, 1 - Width)), Y = StampPdf.Min(StampPdf.Max(0, y), StampPdf.Max(0, 1 - Height)) };
    }

    /// <summary>
    /// The place whose height follows from its width on a page of this displayed size (rotation applied), so the
    /// stamp keeps its proportions: a height given as a fraction of one page says nothing about another shape of
    /// page. The width is kept, also near an edge, where the stamp moves just far enough to fit; only a stamp that
    /// would be taller than the page is made narrower.
    /// </summary>
    public PdfStampRect WithArtworkProportions((double Width, double Height) displayedSize)
    {
        if (!FitsThePage || !(displayedSize.Width > 0) || !(displayedSize.Height > 0)) return this;
        var height = PdfStampDocument.HeightForWidth(Width, displayedSize);
        if (!double.IsFinite(height) || !(height > 0)) return this;
        var width = height > 1 ? Width / height : Width;
        return (this with { Width = width, Height = StampPdf.Min(1, height) }).Moved(X, Y);
    }

    internal bool FitsThePage =>
        double.IsFinite(X) && double.IsFinite(Y) && double.IsFinite(Width) && double.IsFinite(Height) &&
        X >= 0 && Y >= 0 && Width > 0 && Height > 0 && X + Width <= 1.000001 && Y + Height <= 1.000001;
}

/// <summary>
/// Fractions of the displayed CropBox from top-left; pages are zero-based. Null means invisible signing.
/// <c>Page</c> carries the signature field. <c>AllPages</c>, or else <c>OtherPages</c>, name the pages that show a copy.
/// <c>Reason</c> null: the reason the signing call was given. <c>Emblem</c> null: the coat of arms.
/// <c>ShowsAppName</c>: the line "Signed with eSemnBun" at the bottom of the stamp.
/// The copies stand where the field's stamp stands (<c>X</c>, <c>Y</c>, <c>Width</c>, <c>Height</c>), except on the
/// pages that <c>PagePlaces</c> gives a place of their own (zero-based page: its place). Null and empty are the
/// same: one place for every stamped page.
/// </summary>
public sealed record PdfStampPlacement(int Page = 0, bool AllPages = false, double X = .06, double Y = .72,
                                       double Width = .40, double Height = .113, string? DocumentSHA256 = null, PdfStampLanguage? Language = null,
                                       IReadOnlyList<int>? OtherPages = null, PdfSignatureReason? Reason = null,
                                       PdfStampEmblem? Emblem = null, bool ShowsAppName = true,
                                       IReadOnlyDictionary<int, PdfStampRect>? PagePlaces = null)
{
    internal byte[]? HandwritingCertificate { get; init; }
    /// <summary>The picture is the handwritten signature read from a Romanian identity card, drawn alone for that card.</summary>
    public bool IsHandwritten => HandwritingCertificate != null;

    /// <summary>
    /// Drawn for a Romanian identity card: a navy rule beside the text, no Moldovan place or motto, and never the
    /// Moldovan coat of arms. An editor sets it to show the stamp as it will be; the signer sets it from the card
    /// that signs, whatever it was given.
    /// </summary>
    public bool IsRomanian { get; init; }

    /// <summary>This stamp with a picture of its own. A card's handwritten signature goes, with what binds it to that card.</summary>
    public PdfStampPlacement WithPicture(PdfStampEmblem emblem) => this with { Emblem = emblem, HandwritingCertificate = null };

    /// <summary>
    /// This stamp showing the handwritten signature that <paramref name="ink"/> carries, drawn alone and bound to the
    /// same card. The place, the pages and the reason stay; a placement without such a signature changes nothing.
    /// </summary>
    public PdfStampPlacement WithHandwritingOf(PdfStampPlacement ink) => ink is { IsHandwritten: true }
        ? this with { Emblem = ink.Emblem, ShowsAppName = false, HandwritingCertificate = ink.HandwritingCertificate } : this;

    public bool CanApplyTo(byte[] document) => StampPdf.CanApply(this, document);

    /// <summary>
    /// This placement, kept for a batch of documents, for another document of it; null when the person must be asked
    /// again. A stamp on all pages fits any document: the copy keeps the field on its page when the document has that
    /// page, else moves it to the last one, and leaves out the places of pages the document does not have. A stamp on
    /// chosen pages is reused only for a document that has them all. This placement is not changed, so a longer
    /// document after a shorter one has every place again.
    /// </summary>
    public PdfStampPlacement? ReusedFor(byte[] document) => IsHandwritten ? null : StampPdf.Reusable(this, document);

    /// <summary>
    /// The stamp is sized by its width and keeps its proportions on every page, as the editors place it. Off by
    /// default: a caller that gives both dimensions gets exactly those.
    /// </summary>
    public bool PreservesArtworkAspectRatio { get; init; }

    /// <summary>The place shared by every page that has none of its own.</summary>
    public PdfStampRect Place
    {
        get => new(X, Y, Width, Height);
        init => (X, Y, Width, Height) = (value.X, value.Y, value.Width, value.Height);
    }

    /// <summary>Where the stamp stands on <paramref name="page"/>.</summary>
    public PdfStampRect PlaceOn(int page) => PagePlaces is { } places && places.TryGetValue(page, out var own) ? own : Place;

    /// <summary>The same on a page shown with this size (<see cref="PdfStampDocument.PageSizes"/>): what is drawn there.</summary>
    public PdfStampRect PlaceOn(int page, (double Width, double Height) displayedSize) =>
        PreservesArtworkAspectRatio ? PlaceOn(page).WithArtworkProportions(displayedSize) : PlaceOn(page);

    /// <summary>The stamp of <paramref name="page"/> put at <paramref name="rect"/>. Every other page keeps its place.</summary>
    public PdfStampPlacement Placing(PdfStampRect rect, int page)
    {
        var places = PagePlaces?.ToDictionary(entry => entry.Key, entry => entry.Value) ?? [];
        places[page] = rect;
        return this with { PagePlaces = places };
    }

    /// <summary>One place for every page again: the one <paramref name="page"/> has now.</summary>
    public PdfStampPlacement SharingPlaceOf(int page) => this with { Place = PlaceOn(page), PagePlaces = null };

    /// <summary>
    /// Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions.
    /// Resizes the shared place; <see cref="PdfStampRect.Resized"/> does the same for a page's own.
    /// </summary>
    public PdfStampPlacement Resized(int corner, double dx, double dy) => this with { Place = Place.Resized(corner, dx, dy) };

    /// <summary>The pages that show the stamp, <c>Page</c> first.</summary>
    public IReadOnlyList<int> StampedPages(int pageCount)
    {
        var others = new SortedSet<int>(AllPages ? Enumerable.Range(0, Math.Max(pageCount, 0)) : OtherPages ?? []);
        others.Remove(Page);
        return [Page, .. others];
    }

    /// <summary>
    /// Chooses <paramref name="pages"/> (zero-based). The field goes to <paramref name="preferred"/> when it is among them, else to the first.
    /// A page that is not chosen loses its own place, and a stamp on one page has one place: that page's.
    /// </summary>
    public PdfStampPlacement Selecting(IEnumerable<int> pages, int? preferred = null)
    {
        ArgumentNullException.ThrowIfNull(pages);
        var chosen = new SortedSet<int>(pages.Where(page => page >= 0));
        if (chosen.Count == 0) return this;
        var page = preferred is { } wanted && chosen.Contains(wanted) ? wanted : chosen.Min;
        var places = PlacesOf(chosen.Contains);
        var single = chosen.Count == 1;
        chosen.Remove(page);
        var selected = this with { AllPages = false, Page = page, OtherPages = [.. chosen], PagePlaces = places };
        return single ? selected.SharingPlaceOf(page) : selected;
    }

    /// <summary>
    /// A stamp made on one document, for another one with <paramref name="pageCount"/> pages (the same stamp on
    /// every queued file): pages the other document does not have are left out, and a stamp left without a page
    /// goes to its last. The result is not bound to the bytes of the document the stamp was made on.
    /// Pages keep their own places; the places of pages the other document does not have go with them, and
    /// a stamp moved to the last page stands where it stood on the page it was made on.
    /// </summary>
    public PdfStampPlacement Fitted(int pageCount)
    {
        var free = this with { DocumentSHA256 = null };
        if (pageCount <= 0) return free;
        if (AllPages) return free with { Page = Math.Min(Math.Max(Page, 0), pageCount - 1), PagePlaces = PlacesOf(page => page >= 0 && page < pageCount) };
        var pages = StampedPages(pageCount).Where(page => page >= 0 && page < pageCount).ToList();
        if (pages.Count == 0) return free.SharingPlaceOf(Page) with { Page = pageCount - 1, OtherPages = [] };
        return free.Selecting(pages, Page);
    }

    /// <summary>The places of the pages that <paramref name="kept"/> names; null when none is left.</summary>
    private Dictionary<int, PdfStampRect>? PlacesOf(Func<int, bool> kept)
    {
        if (PagePlaces is null) return null;
        var places = PagePlaces.Where(entry => kept(entry.Key)).ToDictionary(entry => entry.Key, entry => entry.Value);
        return places.Count == 0 ? null : places;
    }

    /// <summary>
    /// The stamp alone as a one-page PDF (240 x 96 points), for an editor's preview: the reason, the picture and
    /// the lines exactly as a signed document shows them. Fails as signing would: <see cref="PdfSigningFailure.Emblem"/>
    /// for a picture that cannot be drawn, and when the font has no glyph for a character of <paramref name="holder"/>.
    /// </summary>
    public byte[] Preview(string holder, DateTimeOffset? date = null)
    {
        ArgumentNullException.ThrowIfNull(holder);
        return StampPdf.Preview(this, holder, date ?? DateTimeOffset.Now);
    }

    /// <summary>The same placement, valid only for these bytes: signing refuses a document that changed after the preview.</summary>
    public PdfStampPlacement BoundTo(byte[] document)
    {
        ArgumentNullException.ThrowIfNull(document);
        return this with { DocumentSHA256 = Convert.ToHexString(SHA256.HashData(document)) };
    }

    internal PdfStampEmblem EffectiveEmblem => Emblem is { Kind: not PdfStampEmblemKind.CoatOfArms } own ? own
        : IsRomanian ? PdfStampEmblem.None : PdfStampEmblem.CoatOfArms;

    internal void Validate(byte[] document)
    {
        if (DocumentSHA256 is { } expected && !string.Equals(expected, Convert.ToHexString(SHA256.HashData(document)), StringComparison.OrdinalIgnoreCase))
            throw new CardException(CardErrorKind.Format, "The PDF changed after stamp placement. Open the preview again");
    }

    /// <summary>
    /// The shared place and every page's own must fit a page. A place of a page that shows no stamp is not used,
    /// yet one that does not fit, or names a page before the first, refuses the placement.
    /// </summary>
    internal void Validate()
    {
        if (Page < 0 || (OtherPages ?? []).Any(page => page < 0) || !Place.FitsThePage ||
            (PagePlaces is { } places && places.Any(entry => entry.Key < 0 || !entry.Value.FitsThePage)))
            throw new CardException(CardErrorKind.Format, "The signature stamp must fit inside the page");
    }

    // The place and the size as one value. They are part of what a placement is, so they are compared and hashed
    // as they are, never within a tolerance: two placements a hair apart stamp differently, a tolerance would make
    // "equal" depend on the order of comparison, and the hash could not follow it.
    private (double X, double Y, double Width, double Height) Geometry => (X, Y, Width, Height);

    // The pages' own places count by what they hold, compared as the shared place is: the same pages with the same
    // places, whatever the order they were given in. No places and an empty map are the same.
    private bool HasThePlacesOf(PdfStampPlacement other)
    {
        var (own, theirs) = (PagePlaces, other.PagePlaces);
        if ((own?.Count ?? 0) != (theirs?.Count ?? 0)) return false;
        return own is null || theirs is null || own.All(entry => theirs.TryGetValue(entry.Key, out var place) && entry.Value.Equals(place));
    }

    // Two placements that stamp the same way are equal: a list of pages by its numbers, no emblem named as the coat of arms.
    public bool Equals(PdfStampPlacement? other) =>
        other is not null && Page == other.Page && AllPages == other.AllPages && Geometry.Equals(other.Geometry) &&
        DocumentSHA256 == other.DocumentSHA256 && Language == other.Language &&
        (OtherPages ?? []).SequenceEqual(other.OtherPages ?? []) && Equals(Reason, other.Reason) &&
        EffectiveEmblem.Equals(other.EffectiveEmblem) && ShowsAppName == other.ShowsAppName &&
        IsRomanian == other.IsRomanian && IsHandwritten == other.IsHandwritten &&
        PreservesArtworkAspectRatio == other.PreservesArtworkAspectRatio && HasThePlacesOf(other);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(Page); hash.Add(AllPages); hash.Add(Geometry);
        hash.Add(DocumentSHA256); hash.Add(Language); hash.Add(Reason); hash.Add(EffectiveEmblem); hash.Add(ShowsAppName); hash.Add(PreservesArtworkAspectRatio);
        hash.Add(IsRomanian); hash.Add(IsHandwritten);
        foreach (var page in OtherPages ?? []) hash.Add(page);
        // The pages' own places in any order: their hashes are joined by a sum, which does not depend on it.
        var places = 0;
        if (PagePlaces is { } own)
            foreach (var entry in own) places = unchecked(places + HashCode.Combine(entry.Key, entry.Value));
        hash.Add(places);
        return hash.ToHashCode();
    }
}

/// <summary>What a visible stamp needs to know about a document before it is signed.</summary>
public static class PdfStampDocument
{
    /// <summary>
    /// Width and height of each page as a viewer shows it (crop box, rotation applied), in points.
    /// Null when the document cannot receive a stamp.
    /// </summary>
    public static IReadOnlyList<(double Width, double Height)>? PageSizes(byte[] data) =>
        StampPdf.Read(data, (document, catalog) => StampPdf.Pages(document, catalog).Select(page => page.DisplayedSize).ToArray());

    /// <summary>The stamp is drawn 240 units wide and 96 high: the height, as a fraction of the page, for <paramref name="width"/>.</summary>
    public static double HeightForWidth(double width, (double Width, double Height) page) => width * page.Width / page.Height * 96 / 240;
}

/// <summary>
/// Page geometry and the stamp's objects, read through <see cref="PdfStructure"/>: pages kept in object streams,
/// inherited boxes and indirect arrays are all supported. Encryption, rotations that are not a multiple
/// of 90 degrees and user units fail closed. Port of Swift <c>StampPDF</c>: the three cores write the same stamp.
/// </summary>
internal static class StampPdf
{
    internal sealed record Page(long Number, PdfDict Dict, double[] Box, int Rotation)
    {
        /// <summary>Width and height as a viewer shows the page.</summary>
        internal (double Width, double Height) DisplayedSize
        {
            get
            {
                double width = Box[2] - Box[0], height = Box[3] - Box[1];
                return Rotation % 180 == 0 ? (width, height) : (height, width);
            }
        }
    }

    internal static CardException Fail() => new(CardErrorKind.Format, "This PDF cannot be stamped safely (unsupported page structure)");

    // Swift's `min` and `max`, which keep the first of two zeros of different sign.
    internal static double Max(double first, double second) => second >= first ? second : first;
    internal static double Min(double first, double second) => second < first ? second : first;

    internal static List<Page> Pages(PdfStructure document, PdfDict catalog)
    {
        if (document.IsEncrypted || catalog["/Pages"]?.RefValue is not { } root) throw Fail();
        var visited = new HashSet<long>();
        var result = new List<Page>();
        double[] Rectangle(PdfValue? value)
        {
            if (document.Resolve(value)?.ArrayValue is not { Count: 4 } items) throw Fail();
            var numbers = items.Select(item => document.Resolve(item)?.DoubleValue).OfType<double>().ToArray();
            if (numbers.Length != 4 || !numbers.All(number => double.IsFinite(number))) throw Fail();
            // Some writers give the corners in another order.
            double[] box = [Min(numbers[0], numbers[2]), Min(numbers[1], numbers[3]), Max(numbers[0], numbers[2]), Max(numbers[1], numbers[3])];
            if (!(box[2] > box[0]) || !(box[3] > box[1])) throw Fail();
            return box;
        }
        // The list is passed rather than captured, so analyzers see that Walk fills it.
        void Walk(long number, Dictionary<string, PdfValue> inherited, int depth, List<Page> pages)
        {
            if (depth >= 100 || !visited.Add(number) || pages.Count >= 100_000 || document.Object(number).DictValue is not { } dict) throw Fail();
            DocumentRegex.CheckBudget();
            var properties = new Dictionary<string, PdfValue>(inherited);
            foreach (var key in (ReadOnlySpan<string>)["/MediaBox", "/CropBox", "/Rotate", "/UserUnit"])
                if (dict[key] is { } value) properties[key] = value;
            var type = dict["/Type"]?.NameValue;
            if (type == "/Pages" || (type is null && dict["/Kids"] is not null))
            {
                if (document.Resolve(dict["/Kids"])?.ArrayValue is not { } kids) throw Fail();
                foreach (var kid in kids)
                {
                    if (kid.RefValue is not { } child) throw Fail();
                    Walk(child.Number, properties, depth + 1, pages);
                }
                return;
            }
            if ((type is not null && type != "/Page") ||
                (properties.GetValueOrDefault("/CropBox") ?? properties.GetValueOrDefault("/MediaBox")) is not { } box) throw Fail();
            var numbers = Rectangle(box);
            if (properties.TryGetValue("/MediaBox", out var media))
            {
                var bounds = Rectangle(media);
                numbers = [Max(numbers[0], bounds[0]), Max(numbers[1], bounds[1]), Min(numbers[2], bounds[2]), Min(numbers[3], bounds[3])];
            }
            var rotation = document.Resolve(properties.GetValueOrDefault("/Rotate")) is { } turned ? turned.IntValue ?? -1 : 0;
            // Only the default unit (1/72 inch) is placed: no /UserUnit, or the number 1 however the file writes it.
            // Anything else there (another scale, a value that is not a number) refuses the page.
            var defaultUnit = document.Resolve(properties.GetValueOrDefault("/UserUnit")) is not { } scaled ||
                              (scaled.DoubleValue is { } unit && SvgEmblem.IsWhole(unit, 1));
            if (!(numbers[2] > numbers[0]) || !(numbers[3] > numbers[1]) || rotation % 90 != 0 || !defaultUnit) throw Fail();
            pages.Add(new Page(number, dict, numbers, (int)((rotation % 360 + 360) % 360)));
        }
        Walk(root.Number, [], 0, result);
        if (result.Count == 0) throw Fail();
        return result;
    }

    /// <summary>What <paramref name="read"/> finds in the document, or null when it cannot be read or stamped.</summary>
    internal static T? Read<T>(byte[] data, Func<PdfStructure, PdfDict, T> read) where T : class
    {
        ArgumentNullException.ThrowIfNull(data);
        try
        {
            using var processing = DocumentRegex.BeginProcessing();
            DocumentRegex.CheckLength(data.Length);
            var document = new PdfStructure(data);
            return read(document, document.Catalog());
        }
        catch (CardException error) when (error.Kind == CardErrorKind.Format) { return null; }
    }

    /// <summary>Number of pages, or null when the document cannot be stamped.</summary>
    internal static int? PageCount(byte[] data) => Read(data, Pages)?.Count;

    internal static bool CanApply(PdfStampPlacement placement, byte[] data) =>
        PageCount(data) is { } count && placement.StampedPages(count).All(page => page >= 0 && page < count);

    internal static PdfStampPlacement? Reusable(PdfStampPlacement placement, byte[] data)
    {
        if (PageCount(data) is not { } count) return null;
        var candidate = placement.AllPages && placement.Page >= 0 && count > 0 ? placement.Fitted(count) : placement;
        return candidate.StampedPages(count).All(page => page >= 0 && page < count) ? candidate : null;
    }

    internal static byte[] Resource(string file)
    {
        using var source = typeof(StampPdf).Assembly.GetManifestResourceStream("MoldSign.Core.PDFStamp." + file)
            ?? throw new CardException(CardErrorKind.Format, "The signature font is missing");
        using var data = new MemoryStream();
        source.CopyTo(data);
        return data.ToArray();
    }

    /// <summary>Code point → glyph and its advance, for the embedded font.</summary>
    private static readonly Lazy<Dictionary<int, (int Glyph, int Advance)>> s_metrics = new(() =>
    {
        var metrics = new Dictionary<int, (int, int)>();
        // A checkout on Windows may give the file CRLF line ends: both characters end a row.
        foreach (var row in Encoding.UTF8.GetString(Resource("metrics.txt")).Split(['\n', '\r'], StringSplitOptions.RemoveEmptyEntries))
        {
            var values = row.Split(' ', StringSplitOptions.RemoveEmptyEntries)
                .Select(value => int.TryParse(value, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var number) ? number : (int?)null)
                .OfType<int>().ToArray();
            if (values.Length == 3) metrics[values[0]] = (values[1], values[2]);
        }
        return metrics;
    });

    private static string Num(double n) => n.ToString("F5", CultureInfo.InvariantCulture);

    internal static string Stream(byte[] bytes, string extra = "", string filter = "/ASCIIHexDecode")
    {
        var hex = Convert.ToHexString(bytes) + ">";
        return string.Create(CultureInfo.InvariantCulture, $"<< /Length {hex.Length} /Filter {filter} {extra} >>\nstream\n{hex}\nendstream");
    }

    // Baseline (units from the stamp's bottom edge) of each of the six stamp text lines.
    private static readonly int[] s_lineBaselines = [82, 67, 52, 37, 16, 2];
    // A Romanian identity card's stamp has four lines: who, when, why, and the app's line.
    private static readonly int[] s_romanianBaselines = [75, 54, 33, 12];

    /// <summary>The stamp is drawn in a box of 240 x 96 units. With an emblem the text keeps to the left of it.</summary>
    private static readonly (double X, double Y, double Width, double Height) s_emblemArea = (174.0, 12.0, 64.0, 82.0);

    /// <summary>The picture centred in its area. A form has its own units; an image is painted on a unit square.</summary>
    private static string DrawEmblem(double width, double height, bool unitSquare)
    {
        var area = s_emblemArea;
        var scale = Min(area.Width / width, area.Height / height);
        double x = area.X + (area.Width - width * scale) / 2, y = area.Y + (area.Height - height * scale) / 2;
        double across = unitSquare ? width * scale : scale, up = unitSquare ? height * scale : scale;
        return $"q {Num(across)} 0 0 {Num(up)} {Num(x)} {Num(y)} cm /E Do Q\n";
    }

    /// <summary>
    /// The stamp's drawing (240 x 96): its content stream, the resources it names, and the objects behind
    /// them (font, emblem). <paramref name="allocate"/> hands out object numbers.
    /// </summary>
    internal static (string Content, string Resources, List<(long Number, string Body)> Chunks) Artwork(
        PdfStampPlacement placement, string reason, string holder, DateTimeOffset date, Func<long> allocate)
    {
        var invariant = CultureInfo.InvariantCulture;
        if (placement.IsHandwritten)
        {
            var bytes = placement.EffectiveEmblem.RasterBytes ?? throw Fail();
            var image = RasterEmblem.Decode(bytes) ?? throw Fail();
            var number = allocate();
            var scale = Math.Min(240.0 / image.Width, 96.0 / image.Height);
            var w = scale * image.Width;
            var h = scale * image.Height;
            var drawing = $"q {Num(w)} 0 0 {Num(h)} {Num((240 - w) / 2)} {Num((96 - h) / 2)} cm /E Do Q";
            return (drawing, $"/XObject << /E {number} 0 R >>", image.Objects(number, allocate, handwriting: true));
        }
        var emblem = SvgEmblem.FormFor(placement.EffectiveEmblem);
        var metrics = s_metrics.Value;
        var romanian = placement.IsRomanian;
        var lines = (placement.Language ?? PdfStampText.CurrentLanguage).Lines(holder, date, reason, placement.ShowsAppName, romanian);
        // Widths in thousandths of a unit at size 1: the room each line has.
        var room = placement.EffectiveEmblem.IsNone ? (Line: 228000.0, Boxed: 164000.0, Box: 174.0) : (Line: 168000.0, Boxed: 158000.0, Box: 168.0);
        var used = new SortedDictionary<int, (int Scalar, int Advance)>();
        // A Romanian card's stamp has a navy rule at its left edge in place of the box around the motto.
        var content = new StringBuilder(romanian ? "q 0.08 0.21 0.44 rg 0 0 3 96 re f 0 g\n" : $"q 0.65 G 0.5 w 0.5 10 {Num(room.Box)} 21 re S 0 g\n");
        for (var index = 0; index < lines.Length; index++)
        {
            var width = 0;
            var hex = new StringBuilder();
            foreach (var rune in lines[index].EnumerateRunes())
            {
                if (!metrics.TryGetValue(rune.Value, out var glyph))
                    throw new CardException(CardErrorKind.Format, "The signature font cannot display a character in the signer name");
                used[glyph.Glyph] = (rune.Value, glyph.Advance);
                hex.Append(glyph.Glyph.ToString("X4", invariant));
                width += glyph.Advance;
            }
            var size = Min(index == 5 ? 7.0 : 13.0, (index == 4 ? room.Boxed : room.Line) / Math.Max(width, 1));
            var x = romanian ? 9 : index == 4 ? 5 : 0;
            var y = romanian ? s_romanianBaselines[index] : s_lineBaselines[index];
            content.Append(invariant, $"BT /F {Num(size)} Tf 1 0 0 1 {x} {y} Tm <{hex}> Tj ET\n");
        }
        var b = allocate();
        for (var index = 0; index < 4; index++) allocate();
        var resources = string.Create(invariant, $"/Font << /F {b} 0 R >>");
        var chunks = new List<(long Number, string Body)>();
        if (emblem is not null)
        {
            var picture = allocate();
            content.Append(DrawEmblem(emblem.Width, emblem.Height, unitSquare: false));
            resources += string.Create(invariant, $" /XObject << /E {picture} 0 R >>");
            chunks.Add((picture, string.Create(invariant,
                $"<< /Type /XObject /Subtype /Form /BBox [0 0 {Num(emblem.Width)} {Num(emblem.Height)}] /Length {Encoding.UTF8.GetByteCount(emblem.Content)} >>\nstream\n{emblem.Content}\nendstream")));
        }
        else if (placement.EffectiveEmblem.RasterBytes is { } png)
        {
            var image = RasterEmblem.Decode(png) ?? throw SvgEmblem.Failure();
            var picture = allocate();
            content.Append(DrawEmblem(image.Width, image.Height, unitSquare: true));
            resources += string.Create(invariant, $" /XObject << /E {picture} 0 R >>");
            chunks.AddRange(image.Objects(picture, allocate));
        }
        content.Append('Q');
        var mappings = used.Select(entry =>
            $"<{entry.Key.ToString("X4", invariant)}> <{string.Concat(char.ConvertFromUtf32(entry.Value.Scalar).Select(unit => ((int)unit).ToString("X4", invariant)))}>").ToArray();
        var sections = string.Concat(mappings.Chunk(100).Select(group =>
            string.Create(invariant, $"{group.Length} beginbfchar\n") + string.Join("\n", group) + "\nendbfchar\n"));
        var cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /StampUnicode def /CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange\n" + sections + "endcmap CMapName currentdict /CMap defineresource pop end end";
        var font = Resource("LiberationSerif-Regular.ttf");
        var widths = string.Join(" ", used.Select(entry => string.Create(invariant, $"{entry.Key} [{entry.Value.Advance}]")));
        // Descendant and descriptor are direct dictionaries; only binary font/cmap streams need references.
        var descriptor = string.Create(invariant, $"<< /Type /FontDescriptor /FontName /LiberationSerif-Regular /Flags 34 /FontBBox [-1000 -1000 2000 2000] /ItalicAngle 0 /Ascent 891 /Descent -216 /CapHeight 655 /StemV 80 /FontFile2 {b + 1} 0 R >>");
        var descendant = string.Create(invariant, $"<< /Type /Font /Subtype /CIDFontType2 /BaseFont /LiberationSerif-Regular /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /CIDToGIDMap /Identity /W [{widths}] /FontDescriptor {b + 4} 0 R >>");
        chunks.InsertRange(0,
        [
            (b, string.Create(invariant, $"<< /Type /Font /Subtype /Type0 /BaseFont /LiberationSerif-Regular /Encoding /Identity-H /DescendantFonts [{b + 3} 0 R] /ToUnicode {b + 2} 0 R >>")),
            (b + 1, Stream(font, string.Create(invariant, $"/Length1 {font.Length}"))), (b + 2, Stream(Encoding.UTF8.GetBytes(cmap))),
            (b + 3, descendant), (b + 4, descriptor),
        ]);
        return (content.ToString(), resources, chunks);
    }

    /// <summary>
    /// The stamp alone as a one-page PDF of 240 x 96 points, drawn by the code that draws it in a signed
    /// document: what an editor shows while the person chooses the reason, the picture and the lines.
    /// </summary>
    internal static byte[] Preview(PdfStampPlacement placement, string holder, DateTimeOffset date)
    {
        var invariant = CultureInfo.InvariantCulture;
        long next = 5;
        var reason = (placement.Reason ?? PdfSignatureReason.Standard).ForCard(placement.IsRomanian)
            .Text(placement.Language ?? PdfStampText.CurrentLanguage);
        var art = Artwork(placement, reason, holder, date, () => next++);
        List<(long Number, string Body)> objects =
        [
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            (3, $"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 96] /Resources << {art.Resources} >> /Contents 4 0 R >>"),
            (4, Stream(Encoding.UTF8.GetBytes(art.Content))),
            .. art.Chunks,
        ];
        objects.Sort((first, second) => first.Number.CompareTo(second.Number));
        // Everything written here is ASCII: the font, the character map and the drawing are hexadecimal streams.
        var output = new StringBuilder("%PDF-1.7\n");
        var offsets = new List<int>();
        foreach (var (number, body) in objects)
        {
            offsets.Add(output.Length);
            output.Append(invariant, $"{number} 0 obj\n{body}\nendobj\n");
        }
        var table = output.Length;
        output.Append(invariant, $"xref\n0 {objects.Count + 1}\n0000000000 65535 f \n");
        foreach (var offset in offsets) output.Append(invariant, $"{offset:D10} 00000 n \n");
        output.Append(invariant, $"trailer\n<< /Size {objects.Count + 1} /Root 1 0 R >>\nstartxref\n{table}\n%%EOF\n");
        return Encoding.ASCII.GetBytes(output.ToString());
    }

    /// <summary>
    /// One signature widget on <c>placement.Page</c>. The other chosen pages carry stamp annotations with GoTo
    /// links to it. Returns the field object and the further objects, in the order they are written.
    /// </summary>
    internal static (string Field, List<(long Number, string Body)> Chunks) Appearance(
        PdfStructure document, PdfDict catalog, PdfIncrement update, long field, long signature, string name,
        PdfStampPlacement placement, string reason, string holder, DateTimeOffset date)
    {
        var invariant = CultureInfo.InvariantCulture;
        placement.Validate();
        if (catalog["/Perms"] is not null) throw new CardException(CardErrorKind.Format, "A certified PDF cannot receive additional stamps");
        var pages = Pages(document, catalog);
        var chosen = placement.StampedPages(pages.Count);
        if (!chosen.All(page => page >= 0 && page < pages.Count)) throw Fail();
        var primary = pages[placement.Page];

        var (content, resources, chunks) = Artwork(placement, reason, holder, date, update.Allocate);
        var kids = new List<long>();
        var destination = "";
        var appearance = Encoding.UTF8.GetBytes(content);
        foreach (var index in chosen)
        {
            // Each page's stamp stands at that page's own place, or at the shared one.
            var page = pages[index];
            var place = placement.PlaceOn(index, page.DisplayedSize);
            long widget = update.Allocate(), ap = update.Allocate();
            var isPrimary = page.Number == primary.Number;
            if (isPrimary) kids.Add(widget);
            var box = page.Box;
            double w = box[2] - box[0], h = box[3] - box[1];
            (double X, double Y) Point(double u, double v) => page.Rotation switch
            {
                90 => (box[0] + v * w, box[1] + u * h),
                180 => (box[0] + (1 - u) * w, box[1] + v * h),
                270 => (box[0] + (1 - v) * w, box[1] + (1 - u) * h),
                _ => (box[0] + u * w, box[1] + (1 - v) * h),
            };
            var a = Point(place.X, place.Y);
            var z = Point(place.X + place.Width, place.Y + place.Height);
            var rect = string.Join(" ", new[] { Min(a.X, z.X), Min(a.Y, z.Y), Max(a.X, z.X), Max(a.Y, z.Y) }.Select(Num));
            var matrix = page.Rotation switch { 90 => "0 1 -1 0 96 0", 180 => "-1 0 0 -1 240 96", 270 => "0 -1 1 0 0 240", _ => "1 0 0 1 0 0" };
            var pageRef = string.Create(invariant, $"{page.Number} {document.Generation(page.Number)} R");
            var added = new List<long> { widget };
            if (isPrimary)
            {
                destination = $"[{pageRef} /FitR {rect}]";
                chunks.Add((widget, string.Create(invariant, $"<< /Type /Annot /Subtype /Widget /Parent {field} 0 R /P {pageRef} /Rect [{rect}] /F 4 /AP << /N {ap} 0 R >> >>")));
            }
            else
            {
                chunks.Add((widget, string.Create(invariant, $"<< /Type /Annot /Subtype /Stamp /P {pageRef} /Rect [{rect}] /F 4 /AP << /N {ap} 0 R >> >>")));
                var link = update.Allocate();
                added.Add(link);
                chunks.Add((link, $"<< /Type /Annot /Subtype /Link /P {pageRef} /Rect [{rect}] /Border [0 0 0] /Dest {destination} >>"));
            }
            chunks.Add((ap, Stream(appearance, $"/Type /XObject /Subtype /Form /BBox [0 0 240 96] /Matrix [{matrix}] /Resources << {resources} >>")));
            var annotations = document.Resolve(page.Dict["/Annots"]) switch
            {
                null or { IsNull: true } => [],
                { ArrayValue: { } items } => items,
                _ => throw Fail(),
            };
            chunks.Add((page.Number, page.Dict.With("/Annots", PdfValue.Array([.. annotations, .. added.Select(number => PdfValue.Ref(number, 0))])).Serialized));
        }
        var fieldBody = string.Create(invariant, $"<< /FT /Sig /T ({name}) /V {signature} 0 R /Kids [") +
            string.Join(" ", kids.Select(kid => string.Create(invariant, $"{kid} 0 R"))) + "] >>";
        return (fieldBody, chunks);
    }
}
