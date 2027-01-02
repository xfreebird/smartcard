using System.Globalization;
using System.ComponentModel;
using Microsoft.UI.Xaml;
using MoldSign.Core;
using MoldSign.App.Services;

namespace MoldSign.App.Views;

/// <summary>
/// FileRow (docs/10 §3): name, size and the format picker. PDFs offer PAdES-T (default), XAdES-BES, XAdES-T and
/// XAdES-C (detached XAdES over the PDF bytes → &lt;name&gt;-semnat.xml); other files offer the XAdES levels.
/// </summary>
public sealed class FileRow(string path) : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    internal string SignatureVersion = "";
    private IReadOnlyList<VerificationReport>? _reports;
    /// <summary>The signatures already in the PDF; null while unread or unreadable.</summary>
    internal IReadOnlyList<VerificationReport>? Reports
    {
        get => _reports;
        set { _reports = value; ShowsAllSignatures = false; PropertyChanged?.Invoke(this, new(nameof(Reports))); }
    }
    private byte[]? _signer;
    /// <summary>The certificate that would sign now.</summary>
    internal byte[]? Signer
    {
        get => _signer;
        set
        {
            if (ReferenceEquals(_signer, value) || _signer is not null && value is not null && _signer.AsSpan().SequenceEqual(value)) return;
            _signer = value;
            PropertyChanged?.Invoke(this, new(nameof(Signer)));
        }
    }
    internal bool ShowsAllSignatures { get; set; }
    private string _error = "";
    public string Error
    {
        get => _error;
        set { _error = value; PropertyChanged?.Invoke(this, new(nameof(Error))); PropertyChanged?.Invoke(this, new(nameof(ErrorVisibility))); PropertyChanged?.Invoke(this, new(nameof(OfflineHelpVisibility))); }
    }
    public Visibility ErrorVisibility => string.IsNullOrEmpty(Error) ? Visibility.Collapsed : Visibility.Visible;
    /// <summary>The timestamp did not come: the row explains why a PDF needs it and what works without internet.</summary>
    public Visibility OfflineHelpVisibility => Error == AppState.ErrorText(CardErrorKind.Network) ? Visibility.Visible : Visibility.Collapsed;
    public string OfflineHelpLabel => Loc.Get("offline_help_action");
    public string RetryLabel => Loc.Get("File_Retry");
    private List<SignatureFormat> _formats = [.. SignatureFormats.Allowed(path)];
    private bool _romanian;
    /// <summary>What the person chose, while the card in the reader cannot make it: it comes back with a card that can.</summary>
    private SignatureFormat? _asked;

    /// <summary>
    /// The card that would sign now decides what this document can be signed as (spec/country-profiles.md, "One flow,
    /// adjusted by the card"): a Romanian identity card has the PDF signature and plain XAdES only, so XAdES with
    /// time or with validation data, also as the automatic choice for a file that is not a PDF, becomes plain
    /// XAdES; and a stamp of a card's handwritten signature goes when another card takes its place.
    /// Nothing else of the row changes, and no card (null) changes nothing but the signer.
    /// </summary>
    internal void AdjustFor(CertificateSummary? card)
    {
        Signer = card?.Der;
        if (card is null) return;
        var wanted = _asked ?? Format;
        var adjusted = new SigningDocumentJob(Path, wanted, Stamp).For(card);
        if (!ReferenceEquals(adjusted.Stamp, Stamp)) Stamp = adjusted.Stamp;
        _asked = adjusted.Format == wanted ? null : wanted;
        if (_romanian == card.IsRomanianCEI && adjusted.Format == Format) return;
        _romanian = card.IsRomanianCEI;
        _formats = [.. SignatureFormats.Allowed(Path, _romanian)];
        Format = adjusted.Format;
        foreach (var name in (string[])[nameof(FormatLabels), nameof(FormatIndex), nameof(StampVisibility), nameof(OptionsSummary), nameof(TypeLabel), nameof(StampSummary)])
            PropertyChanged?.Invoke(this, new(name));
    }

    private PdfStampPlacement? _stamp;
    public PdfStampPlacement? Stamp { get => _stamp; set { _stamp = value; PropertyChanged?.Invoke(this, new(nameof(StampLabel))); PropertyChanged?.Invoke(this, new(nameof(OptionsSummary))); PropertyChanged?.Invoke(this, new(nameof(TypeLabel))); PropertyChanged?.Invoke(this, new(nameof(StampSummary))); } }
    public Visibility StampVisibility => Format == SignatureFormat.PadesT ? Visibility.Visible : Visibility.Collapsed;
    public string StampLabel => Loc.Get(Stamp is null ? "Stamp_Add" : "Stamp_Edit");
    private static string HumanLabel(SignatureFormat format) => Loc.Get(format switch {
        SignatureFormat.PadesT => "format_pdf", SignatureFormat.XadesBes => "format_xml",
        SignatureFormat.XadesT => "format_xml_time", _ => "format_xml_data"
    });
    public string TypeLabel => HumanLabel(Format);
    public string StampSummary => Stamp is null ? Loc.Get("file_stamp_off") : Stamp.IsHandwritten ? Loc.Get("ro_handwriting") : Stamp.AllPages ? Loc.Get("file_stamp_all")
        : Stamp.OtherPages is { Count: > 0 } ? Loc.Format("File_StampPages", PdfStampPages.Text(Stamp.StampedPages(0)))
        : $"{Loc.Get("file_stamp_page")} {Stamp.Page+1}";
    public string OptionsLabel => Loc.Get("file_options");
    public string OptionsSummary => HumanLabel(Format) + (Format != SignatureFormat.PadesT ? "" : " · " + StampSummary);
    public string Path { get; } = path;

    public string Name => System.IO.Path.GetFileName(Path);

    public SignatureFormat Format { get; set; } = SignatureFormats.Default(path);

    public List<string> FormatLabels => [.. _formats.Select(HumanLabel)];

    /// <summary>Two-way with the row's ComboBox.</summary>
    public int FormatIndex
    {
        get => _formats.IndexOf(Format);
        set
        {
            if (value >= 0 && value < _formats.Count) { Format = _formats[value]; _asked = null; }
            PropertyChanged?.Invoke(this, new(nameof(StampVisibility)));
            PropertyChanged?.Invoke(this, new(nameof(OptionsSummary))); PropertyChanged?.Invoke(this, new(nameof(TypeLabel))); PropertyChanged?.Invoke(this, new(nameof(StampSummary)));
        }
    }

    public string SizeText
    {
        get
        {
            try
            {
                var bytes = new FileInfo(Path).Length;
                return bytes < 1024 * 1024
                    ? Loc.Format("File_SizeKB", Math.Max(1, bytes / 1024))
                    : Loc.Format("File_SizeMB", (bytes / (1024.0 * 1024)).ToString("0.#", CultureInfo.CurrentCulture));
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                return "";
            }
        }
    }
}
