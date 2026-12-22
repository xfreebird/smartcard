using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>
/// The last choices for the signature's reason and the stamp's look (spec/pdf/visible-signature.md, "Reason, pages,
/// picture"): preferences, not secrets. The reason is also the one written into PDF signatures made in the app
/// without a stamp. The SVG file chosen as the picture is kept as a copy beside the settings, so the choice
/// outlives the file it came from. The caller saves <see cref="DesktopPreferences"/> after a change.
/// </summary>
public sealed class StampPreferences(DesktopPreferences preferences, string pictureFile)
{
    /// <summary>An SVG file larger than this is refused before it is read (the core's limit).</summary>
    public const int MaximumPictureBytes = 512 * 1024;
    public const string PictureFileName = "stamp-picture.svg";

    private const string CoatOfArms = "coat-of-arms";
    private const string None = "none";
    private const string Svg = "svg";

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

    /// <summary>The picture a new stamp starts with. A saved file that is gone falls back to the coat of arms.</summary>
    public PdfStampEmblem Emblem => preferences.StampPicture switch
    {
        None => PdfStampEmblem.None,
        Svg => PictureFile is { } svg ? PdfStampEmblem.Svg(svg) : PdfStampEmblem.CoatOfArms,
        _ => PdfStampEmblem.CoatOfArms,
    };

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
        ShowsAppName = placement.ShowsAppName;
        var emblem = placement.Emblem ?? PdfStampEmblem.CoatOfArms;
        switch (emblem.Kind)
        {
            case PdfStampEmblemKind.None:
                preferences.StampPicture = None;
                break;
            case PdfStampEmblemKind.Svg:
                // The kind is kept only with its file: a copy that cannot be written leaves the last choice.
                if (WritePicture(emblem.SvgData.ToArray())) preferences.StampPicture = Svg;
                break;
            default:
                preferences.StampPicture = CoatOfArms;
                break;
        }
    }

    /// <summary>
    /// The SVG file at <paramref name="path"/> as a stamp picture, or null: larger than
    /// <see cref="MaximumPictureBytes"/> (checked before the file is read), unreadable, or not a drawing the stamp
    /// can show (<see cref="PdfStampEmblem.CanUse"/>).
    /// </summary>
    public static byte[]? ReadPicture(string path)
    {
        ArgumentNullException.ThrowIfNull(path);
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (stream.Length is 0 or > MaximumPictureBytes) return null;
            var bytes = new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            // A file that grew while it was read is not the file that was measured.
            return stream.ReadByte() == -1 && PdfStampEmblem.CanUse(bytes) ? bytes : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            return null;
        }
    }

    private bool WritePicture(byte[] svg)
    {
        try
        {
            var directory = Path.GetDirectoryName(Path.GetFullPath(pictureFile))!;
            Directory.CreateDirectory(directory);
            var temporary = Path.Combine(directory, $".stamp-picture-{Guid.NewGuid():N}.tmp");
            try
            {
                File.WriteAllBytes(temporary, svg);
                File.Move(temporary, pictureFile, overwrite: true);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
            return true;
        }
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
    /// the page being edited when the list names it, else it goes to the first page of the list.
    /// </summary>
    public PdfStampPlacement? Apply(PdfStampPlacement placement, int pageCount)
    {
        ArgumentNullException.ThrowIfNull(placement);
        var single = placement with { AllPages = Scope == StampScope.AllPages, OtherPages = null };
        if (Scope != StampScope.ChosenPages) return single;
        return ChosenPages(pageCount) is { } pages ? single.Selecting(pages, placement.Page) : null;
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
