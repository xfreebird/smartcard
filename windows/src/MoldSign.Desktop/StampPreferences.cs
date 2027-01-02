using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>
/// The last choices for the signature's reason and the stamp's look (spec/pdf/visible-signature.md, "Reason, pages,
/// picture"): preferences, not secrets. The reason is also the one written into PDF signatures made in the app
/// without a stamp. The picture of the person's own (an SVG drawing, or a PNG or JPEG logo) is kept as a copy beside
/// the settings, one at a time, so the choice outlives the file it came from and is still there after another style
/// was used for a while. The caller saves <see cref="DesktopPreferences"/> after a change.
/// </summary>
public sealed class StampPreferences(DesktopPreferences preferences, string pictureFile)
{
    /// <summary>An SVG file larger than this is refused before it is read (the core's limit).</summary>
    public const int MaximumPictureBytes = 512 * 1024;
    public const string PictureFileName = "stamp-picture.svg";
    /// <summary>A logo's copy stands beside the drawing's, with this extension.</summary>
    private readonly string _logoFile = Path.ChangeExtension(pictureFile, ".png");

    private const string CoatOfArms = "coat-of-arms";
    private const string None = "none";
    private const string Svg = "svg";
    private const string Raster = "raster";

    /// <summary>Written into every PDF signature made in the app, with or without a stamp.</summary>
    public PdfSignatureReason Reason
    {
        get => PdfSignatureReason.FromStoredValue(preferences.SignatureReason);
        set
        {
            ArgumentNullException.ThrowIfNull(value);
            preferences.SignatureReason = value.StoredValue;
        }
    }

    /// <summary>The SVG file chosen last, when it is still there and can be drawn.</summary>
    public byte[]? PictureFile => ReadPicture(pictureFile);

    /// <summary>The picture of the person's own, whichever style is used now; null when there is none.</summary>
    public PdfStampEmblem? CustomPicture =>
        ReadLogo(_logoFile) is { } png ? PdfStampEmblem.Raster(png)
        : PictureFile is { } svg ? PdfStampEmblem.Svg(svg) : null;

    /// <summary>
    /// The picture a new stamp starts with. A saved file that is gone falls back to the coat of arms. A picture that
    /// cannot be written is not remembered: the last choice stays.
    /// </summary>
    public PdfStampEmblem Emblem
    {
        get => preferences.StampPicture switch
        {
            None => PdfStampEmblem.None,
            Svg or Raster => CustomPicture ?? PdfStampEmblem.CoatOfArms,
            _ => PdfStampEmblem.CoatOfArms,
        };
        set
        {
            ArgumentNullException.ThrowIfNull(value);
            switch (value.Kind)
            {
                case PdfStampEmblemKind.None:
                    preferences.StampPicture = None;
                    break;
                // The kind is kept only with its file, and the other kind's file goes only once the new one is there.
                case PdfStampEmblemKind.Svg:
                    if (WritePicture(pictureFile, value.SvgData.ToArray()) && Remove(_logoFile)) preferences.StampPicture = Svg;
                    break;
                case PdfStampEmblemKind.Raster:
                    if (WritePicture(_logoFile, value.RasterData.ToArray()))
                    {
                        Remove(pictureFile);
                        preferences.StampPicture = Raster;
                    }
                    break;
                default:
                    preferences.StampPicture = CoatOfArms;
                    break;
            }
        }
    }

    /// <summary>
    /// Deletes the picture of the person's own; a stamp that used it goes back to the coat of arms. False when a file
    /// could not be deleted: the choice then stays as it was.
    /// </summary>
    public bool RemoveCustomPicture()
    {
        if (!Remove(_logoFile) || !Remove(pictureFile)) return false;
        if (preferences.StampPicture is Svg or Raster) preferences.StampPicture = CoatOfArms;
        return true;
    }

    public bool ShowsAppName
    {
        get => !preferences.StampHidesAppLine;
        set => preferences.StampHidesAppLine = !value;
    }

    /// <summary>
    /// A new stamp starts from the last choices. For a website's document the reason stays unnamed, which signs
    /// with the standard one unless the person chooses another in the editor.
    /// </summary>
    public PdfStampPlacement NewStamp(bool website = false) =>
        new() { Reason = website ? null : Reason, Emblem = Emblem, ShowsAppName = ShowsAppName };

    /// <summary>Keeps the choices of a stamp the person applied. An unnamed reason leaves the saved one alone.</summary>
    public void Remember(PdfStampPlacement placement)
    {
        ArgumentNullException.ThrowIfNull(placement);
        if (placement.Reason is { } reason) Reason = reason;
        // A card's handwritten signature is never the picture of later stamps, and what is drawn with it says
        // nothing about them either.
        if (placement.IsHandwritten) return;
        ShowsAppName = placement.ShowsAppName;
        // The stamp of a Romanian identity card never has the coat of arms: "no picture" there is not a choice
        // for the stamps of other cards. A picture of the person's own is.
        if (!placement.IsRomanian || placement.Emblem is { Kind: PdfStampEmblemKind.Svg or PdfStampEmblemKind.Raster })
            Emblem = placement.Emblem ?? PdfStampEmblem.CoatOfArms;
    }

    /// <summary>
    /// The SVG file at <paramref name="path"/> as a stamp picture, or null: larger than
    /// <see cref="MaximumPictureBytes"/> (checked before the file is read), unreadable, or not a drawing the stamp
    /// can show (<see cref="PdfStampEmblem.CanUse"/>).
    /// </summary>
    public static byte[]? ReadPicture(string path) =>
        ReadBounded(path, MaximumPictureBytes) is { } svg && PdfStampEmblem.CanUse(svg) ? svg : null;

    /// <summary>
    /// The PNG or JPEG file at <paramref name="path"/>, checked before an image decoder sees it, or null: larger than
    /// <see cref="PdfStampEmblem.MaximumRasterBytes"/>, unreadable, damaged or another kind of file.
    /// </summary>
    public static byte[]? ReadImageFile(string path) =>
        ReadBounded(path, PdfStampEmblem.MaximumRasterBytes) is { } file && PdfStampEmblem.MayDecodeRaster(file) ? file : null;

    private static byte[]? ReadLogo(string path) =>
        ReadBounded(path, MaximumPictureBytes) is { } png && PdfStampEmblem.CanUseRaster(png) ? png : null;

    private static byte[]? ReadBounded(string path, int limit)
    {
        ArgumentNullException.ThrowIfNull(path);
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (stream.Length is 0 || stream.Length > limit) return null;
            var bytes = new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            // A file that grew while it was read is not the file that was measured.
            return stream.ReadByte() == -1 ? bytes : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            return null;
        }
    }

    private static bool WritePicture(string path, byte[] picture)
    {
        try
        {
            var directory = Path.GetDirectoryName(Path.GetFullPath(path))!;
            Directory.CreateDirectory(directory);
            var temporary = Path.Combine(directory, $".stamp-picture-{Guid.NewGuid():N}.tmp");
            try
            {
                File.WriteAllBytes(temporary, picture);
                File.Move(temporary, path, overwrite: true);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    private static bool Remove(string path)
    {
        try { File.Delete(path); return true; }
        catch (DirectoryNotFoundException) { return true; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }
}

/// <summary>The reason picker's four choices: Standard, Approved, Endorsed, or the person's own words.</summary>
public static class SignatureReasonChoice
{
    public const int Standard = 0, Approved = 1, Endorsed = 2, Custom = 3;

    public static int Index(PdfSignatureReason? reason) =>
        reason is null ? Standard
        : reason.CustomText is not null ? Custom
        : reason == PdfSignatureReason.Approved ? Approved
        : reason == PdfSignatureReason.Endorsed ? Endorsed
        : Standard;

    /// <summary>The reason for a choice; <paramref name="ownWords"/> counts for <see cref="Custom"/> only.</summary>
    public static PdfSignatureReason From(int index, string? ownWords) => index switch
    {
        Approved => PdfSignatureReason.Approved,
        Endorsed => PdfSignatureReason.Endorsed,
        Custom => PdfSignatureReason.Custom(Limit(ownWords ?? "")),
        _ => PdfSignatureReason.Standard,
    };

    /// <summary>At most <see cref="PdfSignatureReason.MaximumLength"/> characters as a reader counts them.</summary>
    public static string Limit(string text)
    {
        ArgumentNullException.ThrowIfNull(text);
        var characters = StringInfo.ParseCombiningCharacters(text);
        return characters.Length <= PdfSignatureReason.MaximumLength ? text : text[..characters[PdfSignatureReason.MaximumLength]];
    }
}

public enum StampScope { SelectedPage, AllPages, ChosenPages }

/// <summary>
/// Which pages the stamp editor stamps: the page being edited, all of them, or a list typed like a print dialog
/// takes it ("1, 3, 5-7"). The editor keeps the text as typed; this says whether it can be applied.
/// </summary>
public sealed record StampPageSelection(StampScope Scope = StampScope.SelectedPage, string PagesText = "")
{
    /// <summary>The selection an existing stamp opens with.</summary>
    public static StampPageSelection From(PdfStampPlacement placement)
    {
        ArgumentNullException.ThrowIfNull(placement);
        if (placement.AllPages) return new(StampScope.AllPages);
        return placement.OtherPages is { Count: > 0 }
            ? new(StampScope.ChosenPages, PdfStampPages.Text(placement.StampedPages(0)))
            : new(StampScope.SelectedPage);
    }

    /// <summary>The typed pages, zero-based; null when the text is not a list of pages of this document.</summary>
    public IReadOnlyList<int>? ChosenPages(int pageCount) => PdfStampPages.Parse(PagesText, pageCount);

    /// <summary>False while "Chosen pages" has a text that cannot be used: the editor shows why and does not apply.</summary>
    public bool IsValid(int pageCount) => Scope != StampScope.ChosenPages || ChosenPages(pageCount) is not null;

    /// <summary>Whether page <paramref name="index"/> shows the stamp, <paramref name="page"/> being the one edited.</summary>
    public bool Shows(int index, int page, int pageCount) => Scope switch
    {
        StampScope.AllPages => true,
        StampScope.ChosenPages => ChosenPages(pageCount)?.Contains(index) == true,
        _ => index == page,
    };

    /// <summary>Another scope. "Chosen pages" without a usable list starts from the page being edited.</summary>
    public StampPageSelection Choosing(StampScope scope, int page, int pageCount) =>
        scope == StampScope.ChosenPages && ChosenPages(pageCount) is null
            ? new(scope, (page + 1).ToString(CultureInfo.InvariantCulture))
            : this with { Scope = scope };

    /// <summary>The person works on <paramref name="page"/>: with a list of pages, a page that is not in it joins it.</summary>
    public StampPageSelection Focusing(int page, int pageCount) =>
        Scope == StampScope.ChosenPages && ChosenPages(pageCount) is { } pages && !pages.Contains(page) && page >= 0 && page < pageCount
            ? this with { PagesText = PdfStampPages.Text([.. pages, page]) }
            : this;

    /// <summary>
    /// The placement to sign with, or null when the list cannot be used. With a list the signature field stays on
    /// the page being edited when the list names it, else it goes to the first page of the list. Pages keep the
    /// places of their own; a page that no longer shows the stamp loses its place, and a stamp on one page has one
    /// place, that page's.
    /// </summary>
    public PdfStampPlacement? Apply(PdfStampPlacement placement, int pageCount)
    {
        ArgumentNullException.ThrowIfNull(placement);
        var single = placement with { AllPages = Scope == StampScope.AllPages, OtherPages = null };
        return Scope switch
        {
            StampScope.AllPages => single,
            StampScope.ChosenPages => ChosenPages(pageCount) is { } pages ? single.Selecting(pages, placement.Page) : null,
            _ => single.SharingPlaceOf(placement.Page),
        };
    }
}

/// <summary>
/// What the stamp editor does to a placement while a person works on it (spec/pdf/visible-signature.md, "A place of
/// its own on each page"): which pages show the stamp, where it stands on each of them, and what Apply hands over.
/// The window draws and reports clicks, drags and keys; the decisions are here, so they are tested without a window.
/// </summary>
public sealed class StampEditorModel
{
    /// <summary>How far one press of an arrow key on a corner handle resizes the stamp, as a fraction of the page's width.</summary>
    public const double KeyStep = .02;

    /// <summary>
    /// Opens <paramref name="placement"/>. "Same place on every page" is on for a stamp whose pages have no places of
    /// their own, and off for one that has them.
    /// </summary>
    public StampEditorModel(PdfStampPlacement placement)
    {
        ArgumentNullException.ThrowIfNull(placement);
        Placement = placement;
        Selection = StampPageSelection.From(placement);
        SamePlace = placement.PagePlaces is not { Count: > 0 };
    }

    /// <summary>The stamp as edited so far. Its <c>Page</c> is the page being worked on.</summary>
    public PdfStampPlacement Placement { get; private set; }

    /// <summary>The pages that show the stamp, as the scope controls say it.</summary>
    public StampPageSelection Selection { get; private set; }

    /// <summary>The pages of the document; 0 until it is read.</summary>
    public int PageCount { get; set; }

    private IReadOnlyList<(double Width, double Height)> _pageSizes = [];

    /// <summary>
    /// The document was read: its pages, each with the size it is shown with. From here on the stamp is sized by its
    /// width and keeps its proportions on pages of any shape, on screen and in the signed file alike.
    /// </summary>
    public void SetPages(IReadOnlyList<(double Width, double Height)> sizes)
    {
        ArgumentNullException.ThrowIfNull(sizes);
        _pageSizes = sizes;
        PageCount = sizes.Count;
        Placement = Placement with { PreservesArtworkAspectRatio = true };
    }

    /// <summary>
    /// "Same place on every page". Off: a move, a resize or a click changes the page being worked on and no other.
    /// </summary>
    public bool SamePlace { get; private set; }

    /// <summary>The switch is shown while the stamp is on more than one page: only then it has something to decide.</summary>
    public bool OffersSamePlace => Selection.Scope switch
    {
        StampScope.AllPages => PageCount > 1,
        StampScope.ChosenPages => Selection.ChosenPages(PageCount) is { Count: > 1 },
        _ => false,
    };

    /// <summary>Each page is moved on its own now: the editor says so under the switch.</summary>
    public bool ShowsOwnPlaceHint => OffersSamePlace && !SamePlace;

    /// <summary>False while "Chosen pages" has a text that cannot be used.</summary>
    public bool IsValid => Selection.IsValid(PageCount);

    /// <summary>Whether <paramref name="page"/> shows the stamp.</summary>
    public bool Shows(int page) => Selection.Shows(page, Placement.Page, PageCount);

    /// <summary>Where the stamp is drawn on <paramref name="page"/>: its own place, or the shared one.</summary>
    public PdfStampRect PlaceOn(int page) => Fit(Placement.PlaceOn(page), page);

    // The place as this page shows it; as it is while the pages are not known.
    private PdfStampRect Fit(PdfStampRect place, int page) =>
        page >= 0 && page < _pageSizes.Count ? place.WithArtworkProportions(_pageSizes[page]) : place;

    /// <summary>
    /// The page whose place every page takes when the switch is turned on, zero-based: the page being worked on, or
    /// the first page of the list when that one shows no stamp. The editor names it under the switch, because the
    /// page worked on last can be out of sight.
    /// </summary>
    public int SharedPlaceSource
    {
        get
        {
            var page = Placement.Page;
            if (!Shows(page) && Selection.Scope == StampScope.ChosenPages && Selection.ChosenPages(PageCount) is { Count: > 0 } pages) page = pages[0];
            return page;
        }
    }

    /// <summary>
    /// Another scope: one page, all pages, or a list. A stamp put on one page has one place, the one it has on that
    /// page, with its size; pages chosen again afterwards share it until the switch says otherwise. This is a choice
    /// the person makes, unlike a list that names one page while it is being typed.
    /// </summary>
    public void Choose(StampScope scope)
    {
        Selection = Selection.Choosing(scope, Placement.Page, PageCount);
        if (scope != StampScope.SelectedPage) return;
        Placement = Placement.SharingPlaceOf(Placement.Page);
        SamePlace = true;
    }

    /// <summary>The list of pages as typed.</summary>
    public void TypePages(string text)
    {
        ArgumentNullException.ThrowIfNull(text);
        Selection = Selection with { PagesText = text };
    }

    /// <summary>
    /// <paramref name="page"/> becomes the page being worked on: it carries the signature field, and a list of pages
    /// that does not name it gains it.
    /// </summary>
    public void WorkOn(int page)
    {
        Placement = Placement with { Page = page };
        Selection = Selection.Focusing(page, PageCount);
    }

    /// <summary>
    /// A click or a drag on <paramref name="page"/>: the middle of the stamp goes to (<paramref name="x"/>,
    /// <paramref name="y"/>), fractions of the page from its top-left, and the stamp stays inside the page.
    /// </summary>
    public void MoveTo(int page, double x, double y)
    {
        // One page shows the stamp: a click elsewhere takes that stamp along, with the size it has.
        var held = Fit(Placement.PlaceOn(Selection.Scope == StampScope.SelectedPage ? Placement.Page : page), page);
        Put(held.Moved(x - held.Width / 2, y - held.Height / 2), page);
    }

    /// <summary>
    /// A corner handle of the stamp on <paramref name="page"/> dragged by (<paramref name="dx"/>, <paramref name="dy"/>)
    /// since the drag began, <paramref name="from"/> being the place the stamp had then.
    /// </summary>
    public void Resize(int page, PdfStampRect from, int corner, double dx, double dy) => Put(from.Resized(corner, dx, dy), page);

    /// <summary>
    /// An arrow key on a corner handle of the stamp on <paramref name="page"/>: one step larger or smaller.
    /// With one place for every page the field stays on the page it is on, as it always did; with places of their
    /// own the handle's page is the one worked on, and the only one resized.
    /// </summary>
    public void ResizeByKey(int page, int corner, bool larger)
    {
        var dx = (larger ? KeyStep : -KeyStep) * (corner % 2 == 1 ? 1 : -1);
        if (SamePlace) Placement = Placement with { Place = PlaceOn(page).Resized(corner, dx, 0) };
        else Put(PlaceOn(page).Resized(corner, dx, 0), page);
    }

    /// <summary>
    /// The switch. On: every page takes the place of the page being worked on (the first page that shows the stamp
    /// when that one does not). Off: the pages stay where they are until one of them is moved.
    /// </summary>
    public void SetSamePlace(bool same)
    {
        if (same) Placement = Placement.SharingPlaceOf(SharedPlaceSource);
        SamePlace = same;
    }

    /// <summary>The reason on the stamp; null leaves it to the signing call.</summary>
    public void SetReason(PdfSignatureReason? reason) => Placement = Placement with { Reason = reason };

    /// <summary>The picture on the stamp.</summary>
    public void SetEmblem(PdfStampEmblem emblem)
    {
        ArgumentNullException.ThrowIfNull(emblem);
        Placement = Placement.WithPicture(emblem);
    }

    /// <summary>
    /// The picture is the handwritten signature from a Romanian identity card, which <paramref name="ink"/> carries
    /// for that card: one more picture, drawn alone. The stamp stays where it is, on its pages.
    /// </summary>
    public void SetHandwriting(PdfStampPlacement ink)
    {
        ArgumentNullException.ThrowIfNull(ink);
        Placement = Placement.WithHandwritingOf(ink);
    }

    /// <summary>The line that names the app.</summary>
    public void SetShowsAppName(bool shows) => Placement = Placement with { ShowsAppName = shows };

    /// <summary>The stamp is made on these bytes and signs no other document.</summary>
    public void BindTo(byte[] document) => Placement = Placement.BoundTo(document);

    /// <summary>What Apply hands over: the stamp on its pages, each where it stands; null while the list cannot be used.</summary>
    public PdfStampPlacement? Apply() => Selection.Apply(Placement, PageCount);

    // The stamp of a page put somewhere: that page alone when pages have places of their own, else every page.
    private void Put(PdfStampRect place, int page)
    {
        WorkOn(page);
        Placement = SamePlace ? Placement with { Place = place } : Placement.Placing(place, page);
    }
}

/// <summary>
/// One document's stamp given to every PDF of the queue ("Apply to all queued PDFs"). The document the stamp was
/// made on keeps it as it is, bound to its bytes. Every other document gets it fitted to its own pages
/// (<see cref="PdfStampPlacement.Fitted"/>): pages it does not have are left out and a stamp left without a page
/// goes to its last page, so a shorter file is still signed and stamped.
/// </summary>
public static class QueuedStamp
{
    /// <summary>A file larger than the signer accepts is not read to count its pages.</summary>
    public const long MaximumDocumentBytes = 64L * 1024 * 1024;

    /// <summary>
    /// The stamp for another document of the queue, <paramref name="document"/> being its bytes. When the pages
    /// cannot be counted (no bytes, a file that is not a PDF the signer reads) the stamp is kept as it is, only
    /// no longer bound to the first document: signing then says what is wrong with the file.
    /// </summary>
    public static PdfStampPlacement For(PdfStampPlacement stamp, byte[]? document)
    {
        ArgumentNullException.ThrowIfNull(stamp);
        var pages = document is null ? null : PdfStampDocument.PageSizes(document)?.Count;
        return pages is > 0 ? stamp.Fitted(pages.Value) : stamp with { DocumentSHA256 = null };
    }

    /// <summary>The same for the file at <paramref name="path"/>. A file that cannot be read keeps the stamp as it is.</summary>
    public static PdfStampPlacement ForFile(PdfStampPlacement stamp, string path)
    {
        ArgumentNullException.ThrowIfNull(stamp);
        return For(stamp, Read(path));
    }

    /// <summary>
    /// What each PDF of the queue gets: nothing when the stamp was turned off, the stamp itself for the document
    /// it was made on, the fitted one for every other file.
    /// </summary>
    public static IReadOnlyDictionary<string, PdfStampPlacement?> ForQueue(PdfStampPlacement? stamp, string madeOn,
        IEnumerable<string> queuedPdfs)
    {
        ArgumentNullException.ThrowIfNull(queuedPdfs);
        var stamps = new Dictionary<string, PdfStampPlacement?>(StringComparer.Ordinal);
        foreach (var path in queuedPdfs)
            stamps[path] = stamp is null ? null : string.Equals(path, madeOn, StringComparison.Ordinal) ? stamp : ForFile(stamp, path);
        return stamps;
    }

    private static byte[]? Read(string path)
    {
        try
        {
            using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (input.Length > MaximumDocumentBytes) return null;
            var bytes = new byte[checked((int)input.Length)];
            input.ReadExactly(bytes);
            return bytes;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException
            or NotSupportedException or System.Security.SecurityException)
        {
            return null;
        }
    }
}

/// <summary>String-table keys of what went wrong and of what to do next.</summary>
public sealed record PdfFailureKeys(string Title, string Recovery);

/// <summary>The app's own wording for a PDF the signer refused (<see cref="PdfSigningFailure"/>).</summary>
public static class PdfFailureMessages
{
    /// <summary>Null for every other error: those keep the wording they had.</summary>
    public static PdfFailureKeys? For(Exception? error) => error is CardException { Kind: CardErrorKind.Format } format
        ? format.Message switch
        {
            PdfSigningFailure.Encrypted => new("Error_PdfEncrypted", "Error_PdfEncryptedRecovery"),
            PdfSigningFailure.Damaged => new("Error_PdfDamaged", "Error_PdfDamagedRecovery"),
            PdfSigningFailure.Emblem => new("Error_StampPicture", "Error_StampPictureRecovery"),
            _ => null,
        }
        : null;

    /// <summary>The two sentences as one text, through the app's string table.</summary>
    public static string? Text(Exception? error, Func<string, string> localized)
    {
        ArgumentNullException.ThrowIfNull(localized);
        return For(error) is { } keys ? $"{localized(keys.Title)}. {localized(keys.Recovery)}" : null;
    }
}
