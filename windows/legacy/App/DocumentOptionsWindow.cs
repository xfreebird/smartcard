using System.Collections.ObjectModel;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Edits one queued item. No changes escape the dialog until Apply.</summary>
internal sealed class DocumentOptionsWindow : Window
{
    private readonly string _path;
    private readonly byte[]? _snapshot;
    private readonly Func<string?>? _pickPicture;
    private readonly LegacySignatureFormat[] _formats;
    private readonly ComboBox _format = Ui.Selector(Get("file_signing_type"));
    private readonly ComboBox _packaging = Ui.Selector(Get("SignPackaging.Header"));
    private readonly ComboBox _reason = Ui.Selector(Get("Reason_Setting"));
    private readonly TextBox _custom = Ui.Field(Get("Reason_CustomField"));
    private readonly CheckBox _visible = Check("Stamp_Visible");
    private readonly ComboBox _scope = Ui.Selector(Get("Stamp_Scope"));
    private readonly TextBox _pages = Ui.Field(Get("Stamp_PagesField"));
    private readonly CheckBox _shared = Check("Stamp_SamePlace");
    private readonly TextBlock _shareHint = Ui.Text("", 12, Ui.Muted);
    private readonly ComboBox _language = Ui.Selector(Get("SettingsLanguage.Header"));
    private readonly ComboBox _picture = Ui.Selector(Get("Stamp_Picture"));
    private readonly CheckBox _appName = Check("Stamp_AppLine");
    private readonly Button _choose, _apply, _reset;
    private readonly StackPanel _pdf = new(), _stampPanel = new(), _xml = new();
    private readonly StackPanel _list = new();
    private readonly Grid _body = new();
    private readonly Border _canvas = Ui.Card(Ui.Text(Get("card_preview") + "…", 14, Ui.Muted));
    private readonly TextBlock _notice = Ui.Text("", 13, Ui.Danger);
    private readonly TextBlock _xmlHint = Ui.Text("", 13, Ui.Muted);
    private readonly DateTimeOffset _sampleTime = DateTimeOffset.Now;

    private LegacySigningOptions? _result;
    private PdfStampPlacement _draft;
    private PdfStampEmblem? _customEmblem;
    private PdfPreview? _preview;
    private IReadOnlyList<(double Width, double Height)>? _sizes;
    private bool _started, _captureFailed, _stale, _closed, _choosing;
    private int _revision;
    private bool _sampleReady, _sampleFailed;

    internal static LegacySigningOptions? Edit(Window owner, string path, LegacySigningOptions current, AppPreferences prefs,
        Func<string?>? pickPicture = null)
    {
        var dialog = new DocumentOptionsWindow(owner, path, current, prefs, pickPicture: pickPicture);
        return dialog.ShowDialog() == true ? dialog._result : null;
    }

    // A client only supplies the basename. Review the job's frozen bytes even if the source
    // has since moved. A request for a PDF can never be turned into an XML signature here.
    internal static LegacySigningOptions? EditSnapshot(Window owner, string name, byte[] snapshot,
        LegacySigningOptions current, AppPreferences prefs, CancellationToken cancellation, string? website = null)
    {
        if (cancellation.IsCancellationRequested) return null;
        var dialog = new DocumentOptionsWindow(owner, name, current, prefs, snapshot);
        if (website != null)
        {
            // The person is looking at the browser: say who asks, and come in front of it.
            dialog.Title = Get("Stamp_Title") + (website.Length == 0 ? "" : " · " + website);
            ForegroundWindow.Present(dialog);
        }
        using var stop = cancellation.Register(() => dialog.Dispatcher.BeginInvoke(new Action(() =>
        {
            if (dialog.IsVisible) dialog.DialogResult = false;
        })));
        if (cancellation.IsCancellationRequested)
        {
            // Cancellation during construction must also release the unshown owned window.
            dialog.Close();
            return null;
        }
        return dialog.ShowDialog() == true && !cancellation.IsCancellationRequested ? dialog._result : null;
    }

    private DocumentOptionsWindow(Window owner, string path, LegacySigningOptions current, AppPreferences prefs,
        byte[]? snapshot = null, Func<string?>? pickPicture = null)
    {
        _pickPicture = pickPicture;
        _path = path;
        _snapshot = snapshot;
        Owner = owner;
        Title = Get("file_options");
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ShowInTaskbar = false;
        Background = Ui.Canvas;
        Foreground = Ui.Ink;
        FontFamily = new FontFamily("Segoe UI");
        FontSize = 14;
        var area = SystemParameters.WorkArea;
        bool pdf = string.Equals(Path.GetExtension(path), ".pdf", StringComparison.OrdinalIgnoreCase);
        Width = Math.Min(pdf ? 960 : 530, area.Width);
        Height = Math.Min(pdf ? 742 : 450, area.Height);
        MinWidth = Math.Min(410, Width);
        MinHeight = Math.Min(420, Height);

        _formats = snapshot != null ? [LegacySignatureFormat.PadesT] :
            Enum.GetValues(typeof(LegacySignatureFormat)).Cast<LegacySignatureFormat>()
            .Where(f => pdf || f != LegacySignatureFormat.PadesT).ToArray();
        _format.ItemsSource = _formats.Select(f => f switch
        {
            LegacySignatureFormat.PadesT => "PAdES-T · " + Get("format_pdf_time"),
            LegacySignatureFormat.XadesBes => "XAdES-BES · " + Get("format_xml"),
            LegacySignatureFormat.XadesT => "XAdES-T · " + Get("format_xml_time"),
            _ => "XAdES-C · " + Get("format_xml_data")
        }).ToArray();
        _format.SelectedIndex = Array.IndexOf(_formats, current.Format);
        if (_format.SelectedIndex < 0) throw new ArgumentException(nameof(current));
        _packaging.ItemsSource = new[] { Get("Packaging_Detached"), Get("Packaging_Enveloping") };
        _packaging.SelectedIndex = current.Packaging == XadesPackaging.Enveloping ? 1 : 0;
        _draft = (current.Stamp ?? new PdfStampPlacement(
            Language: PdfStampText.FromLocale(prefs.StampLanguage),
            Emblem: prefs.StampEmblem == "none" ? PdfStampEmblem.None : PdfStampEmblem.CoatOfArms,
            ShowsAppName: prefs.ShowAppName)) with { PreservesArtworkAspectRatio = true };
        var reason = _draft.Reason ?? current.Reason ?? PdfSignatureReason.Standard;
        _reason.ItemsSource = new[] { Get("Reason_Standard"), Get("Reason_Approved"), Get("Reason_Endorsed"), Get("Reason_Custom") };
        _reason.SelectedIndex = reason.StoredValue switch { "approved" => 1, "endorsed" => 2, "standard" => 0, _ => 3 };
        _custom.MaxLength = PdfSignatureReason.MaximumLength;
        _custom.Text = reason.CustomText ?? "";
        // For a PDF the queue action is explicitly Add stamp or Edit stamp.
        _visible.IsChecked = current.Format == LegacySignatureFormat.PadesT || prefs.VisibleStamp;
        _scope.ItemsSource = new[] { Get("Stamp_SelectedPage"), Get("Stamp_AllPages"), Get("Stamp_ChosenPages") };
        _scope.SelectedIndex = _draft.AllPages ? 1 : _draft.OtherPages is { Count: > 0 } ? 2 : 0;
        _pages.MaxLength = 512;
        _pages.Text = _draft.AllPages ? "" : PdfStampPages.Text(_draft.StampedPages(0));
        _shared.IsChecked = _draft.PagePlaces is not { Count: > 0 };
        _language.ItemsSource = new[] { "Română", "English", "Русский" };
        _language.SelectedIndex = (int)(_draft.Language ?? PdfStampText.FromLocale(prefs.StampLanguage));
        _picture.ItemsSource = new[] { Get("Stamp_PictureArms"), Get("Stamp_PictureNone"), Get("Stamp_PictureFile") };
        _picture.SelectedIndex = _draft.Emblem?.Kind switch
        {
            PdfStampEmblemKind.None => 1, PdfStampEmblemKind.Raster or PdfStampEmblemKind.Svg => 2, _ => 0
        };
        if (_picture.SelectedIndex == 2) _customEmblem = _draft.Emblem;
        _appName.IsChecked = _draft.ShowsAppName;
        _choose = Ui.Button(Get("Stamp_PictureChoose"), async () => await ChoosePictureAsync());
        _reset = Ui.Button(T("Așază din nou", "Place again", "Разместить заново"), async () => await ResetPlacementAsync());
        _apply = Ui.Button(Get("Stamp_Save"), Apply, primary: true);
        _apply.IsDefault = true;
        Content = Layout();
        _format.SelectionChanged += async (_, _) => await ShowFormatAsync();
        _packaging.SelectionChanged += (_, _) => UpdatePackaging();
        _visible.Click += async (_, _) => await UpdateArtworkAsync();
        _scope.SelectionChanged += (_, _) =>
        {
            if (_scope.SelectedIndex == 0)
            {
                _draft = _draft.SharingPlaceOf(Page);
                _shared.IsChecked = true;
            }
            Refresh();
        };
        _shared.Click += (_, _) =>
        {
            if (_shared.IsChecked == true) _draft = _draft.SharingPlaceOf(FieldPage(Chosen()));
            Refresh();
        };
        _pages.TextChanged += (_, _) => Refresh();
        _reason.SelectionChanged += async (_, _) => await UpdateArtworkAsync();
        _custom.TextChanged += async (_, _) => await UpdateArtworkAsync();
        _language.SelectionChanged += async (_, _) => await UpdateArtworkAsync();
        _picture.SelectionChanged += async (_, _) => await UpdateArtworkAsync();
        _appName.Click += async (_, _) => await UpdateArtworkAsync();
        SizeChanged += (_, _) => ArrangePanels();
        Loaded += async (_, _) => await ShowFormatAsync();
        Closed += (_, _) => { _closed = true; _revision++; };
        UpdatePackaging();
        Refresh();
    }

    private static CheckBox Check(string key)
    {
        var box = new CheckBox
        {
            Content = Ui.Text(Get(key)), Foreground = Ui.Ink,
            VerticalContentAlignment = VerticalAlignment.Center, Padding = new Thickness(5, 0, 0, 0)
        };
        AutomationProperties.SetName(box, Get(key));
        return box;
    }

    private FrameworkElement Layout()
    {
        var root = new DockPanel { Margin = new Thickness(18) };
        var name = Ui.Text("", 17, bold: true);
        name.TextWrapping = TextWrapping.NoWrap;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.Text = CardDetailsView.Display(Path.GetFileName(_path));
        name.Margin = new Thickness(0, 0, 0, 14);
        DockPanel.SetDock(name, Dock.Top);
        root.Children.Add(name);

        var cancel = Ui.Button(Get("Action_Cancel"), () => DialogResult = false);
        cancel.IsCancel = true;
        _apply.Margin = new Thickness(10, 0, 0, 0);
        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 10, 0, 0), Children = { cancel, _apply }
        };
        _notice.Margin = new Thickness(0, 8, 0, 0);
        var footer = new StackPanel { Children = { _notice, actions } };
        DockPanel.SetDock(footer, Dock.Bottom);
        root.Children.Add(footer);

        static void Field(StackPanel panel, string label, Control control)
        {
            var text = Ui.Text(Get(label), 13, Ui.Muted);
            text.Margin = new Thickness(0, panel.Children.Count == 0 ? 0 : 12, 0, 4);
            panel.Children.Add(text);
            panel.Children.Add(control);
        }
        var settings = new StackPanel { Margin = new Thickness(2, 2, 10, 8) };
        Field(settings, "file_signing_type", _format);
        settings.Children.Add(_pdf);
        settings.Children.Add(_xml);
        _pdf.Margin = _xml.Margin = new Thickness(0, 14, 0, 0);
        Field(_xml, "SignPackaging.Header", _packaging);
        _xmlHint.Margin = new Thickness(0, 8, 0, 0);
        _xml.Children.Add(_xmlHint);
        Field(_pdf, "Reason_Setting", _reason);
        _pdf.Children.Add(_custom);
        _pdf.Children.Add(_visible);
        _pdf.Children.Add(_stampPanel);
        _stampPanel.Children.Add(_reset);
        Field(_stampPanel, "Stamp_Scope", _scope);
        Field(_list, "Stamp_PagesField", _pages);
        _list.Children.Add(Ui.Text(Get("Stamp_PagesHint"), 12, Ui.Muted));
        _stampPanel.Children.Add(_list);
        _stampPanel.Children.Add(_shared);
        _stampPanel.Children.Add(_shareHint);
        Field(_stampPanel, "SettingsLanguage.Header", _language);
        Field(_stampPanel, "Stamp_Picture", _picture);
        _stampPanel.Children.Add(_choose);
        _stampPanel.Children.Add(_appName);
        var hint = Ui.Text(Get("Stamp_MoveHint"), 12, Ui.Muted);
        _stampPanel.Children.Add(hint);
        foreach (FrameworkElement item in new FrameworkElement[] { _custom, _reset, _list, _shared, _visible, _appName, _choose, hint })
            item.Margin = new Thickness(0, 12, 0, 0);
        _shareHint.Margin = new Thickness(0, 5, 0, 0);
        var scroll = new ScrollViewer
        {
            Content = settings, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        _body.ColumnDefinitions.Add(new ColumnDefinition());
        _body.ColumnDefinitions.Add(new ColumnDefinition());
        _body.RowDefinitions.Add(new RowDefinition());
        _body.RowDefinitions.Add(new RowDefinition());
        _body.Children.Add(Ui.Card(scroll));
        _canvas.Padding = new Thickness(8);
        _body.Children.Add(_canvas);
        root.Children.Add(_body);
        foreach (var pair in new (FrameworkElement Element, string Id)[]
        {
            (_format, "DocumentFormat"), (_packaging, "DocumentPackaging"), (_reason, "DocumentReason"),
            (_custom, "DocumentCustomReason"), (_visible, "StampVisible"), (_scope, "StampScope"),
            (_pages, "StampPages"), (_shared, "StampSamePlace"), (_language, "StampLanguage"),
            (_picture, "StampPicture"), (_appName, "StampShowsAppName"), (_apply, "DocumentApply"),
            (cancel, "DocumentCancel"), (_notice, "DocumentNotice")
        }) AutomationProperties.SetAutomationId(pair.Element, pair.Id);
        return root;
    }

    private LegacySignatureFormat SelectedFormat => _formats[_format.SelectedIndex];
    private bool IsPdf => SelectedFormat == LegacySignatureFormat.PadesT;
    private bool HasStamp => IsPdf && _visible.IsChecked == true;
    private int Page => _preview?.PageIndex ?? 0;

    private void ArrangePanels()
    {
        bool narrow = ActualWidth < 720;
        var star = new GridLength(1, GridUnitType.Star);
        var zero = new GridLength(0);
        _body.ColumnDefinitions[0].Width = !IsPdf || narrow ? star : new GridLength(340);
        _body.ColumnDefinitions[1].Width = !IsPdf || narrow ? zero : star;
        _body.RowDefinitions[1].Height = IsPdf && narrow ? star : zero;
        _body.MaxWidth = IsPdf ? double.PositiveInfinity : 500;
        Grid.SetRow(_canvas, narrow ? 1 : 0);
        Grid.SetColumn(_canvas, narrow ? 0 : 1);
        _canvas.Margin = narrow ? new Thickness(0, 12, 0, 0) : new Thickness(12, 0, 0, 0);
    }

    private void UpdatePackaging() => _xmlHint.Text = _packaging.SelectedIndex == 1
        ? T("Documentul este inclus în semnătura XML.", "The XML signature includes the document.",
            "Документ будет включён в подпись XML.")
        : T("Păstrează originalul împreună cu semnătura XML.", "Keep the original together with the XML signature.",
            "Храните оригинал вместе с подписью XML.");

    private async Task ShowFormatAsync()
    {
        ArrangePanels();
        Refresh();
        if (!IsPdf || _started) { await UpdateArtworkAsync(); return; }
        _started = true;
        try
        {
            // Both renderers receive this one bounded, immutable capture. Signing
            // checks the resulting digest against what it subsequently reads.
            var initial = _draft;
            var capture = await Task.Run(() =>
            {
                if (_snapshot == null) RequireLocalFile(_path);
                var bytes = _snapshot ?? LegacyVerification.ReadFile(_path);
                return (Bytes: bytes, Sizes: PdfStampDocument.PageSizes(bytes), Hash: initial.BoundTo(bytes).DocumentSHA256);
            });
            if (_closed) return;
            _sizes = capture.Sizes;
            _stale = initial.DocumentSHA256 is string hash &&
                !string.Equals(hash, capture.Hash, StringComparison.OrdinalIgnoreCase);
            if (_sizes is { Count: > 0 } && (initial.Page < 0 || initial.Page >= _sizes.Count ||
                initial.OtherPages?.Any(p => p < 0 || p >= _sizes.Count) == true)) _stale = true;
            _draft = _draft with { DocumentSHA256 = capture.Hash };
            _preview = new PdfPreview(capture.Bytes) { PageIndex = _stale ? 0 : initial.Page };
            AutomationProperties.SetAutomationId(_preview, "DocumentPreview");
            _preview.StateChanged += async (_, _) =>
            {
                if (_preview.IsReady && !_sampleReady) await UpdateArtworkAsync();
                else Refresh();
            };
            _preview.StampChanged += (_, _) =>
            {
                if (_preview.Stamp is not Rect r) return;
                var place = new PdfStampRect(r.X, r.Y, r.Width, r.Height);
                _draft = _shared.IsChecked == true ? _draft with { Place = place, PagePlaces = null } :
                    _draft.Placing(place, Page);
                if (_shared.IsChecked == false)
                    _shareHint.Text = TextCatalog.Format("Stamp_SamePlaceSource", Page + 1);
            };
            _canvas.Child = _preview;
        }
        catch (Exception)
        {
            _captureFailed = true;
            _canvas.Child = Ui.Text(Get("Stamp_Unavailable"), 14, Ui.Danger);
        }
        Refresh();
    }

    private async Task ResetPlacementAsync()
    {
        _draft = new PdfStampPlacement(Page: Page, DocumentSHA256: _draft.DocumentSHA256)
        { PreservesArtworkAspectRatio = true };
        _stale = false;
        _scope.SelectedIndex = 0;
        _shared.IsChecked = true;
        _pages.Text = PdfStampPages.Text(new[] { Page });
        await UpdateArtworkAsync();
    }

    private PdfSignatureReason SelectedReason => _reason.SelectedIndex switch
    {
        1 => PdfSignatureReason.Approved,
        2 => PdfSignatureReason.Endorsed,
        3 => PdfSignatureReason.Custom(_custom.Text),
        _ => PdfSignatureReason.Standard
    };

    private PdfStampEmblem? SelectedPicture => _picture.SelectedIndex switch
    {
        0 => PdfStampEmblem.CoatOfArms, 1 => PdfStampEmblem.None, _ => _customEmblem
    };

    private PdfStampPlacement Artwork() => _draft with
    {
        Reason = SelectedReason, Emblem = SelectedPicture, ShowsAppName = _appName.IsChecked == true,
        Language = (PdfStampLanguage)_language.SelectedIndex
    };

    // Render the same artwork stream used for the signed PDF, with a sample
    // name. Changing position or page doesn't require a new artwork render.
    private async Task UpdateArtworkAsync()
    {
        int revision = ++_revision;
        _sampleReady = _sampleFailed = false;
        Refresh();
        if (!HasStamp || _stale || !GeometryMatches() || SelectedPicture == null || _choosing) return;
        var placement = Artwork();
        var sample = Get("stamp_sample_signer");
        try
        {
            await Task.Delay(250);
            if (revision != _revision || _closed) return;
            var rendered = await Task.Run(() => PdfRenderer.Render(placement.Preview(sample, _sampleTime), 0));
            if (revision != _revision || _closed) return;
            _preview!.StampContent = new Image
            {
                Source = rendered.Image, Width = 240, Height = 96,
                Stretch = Stretch.Fill, ToolTip = Get("stamp_sample")
            };
            _sampleReady = true;
        }
        catch (Exception)
        {
            if (revision != _revision || _closed) return;
            _sampleFailed = true;
        }
        Refresh();
    }

    private bool GeometryMatches()
    {
        if (_preview?.IsReady != true || _sizes == null || _preview.PageCount != _sizes.Count) return false;
        var size = _sizes[Page];
        // A differently interpreted CropBox or rotation would misplace the signature.
        return Math.Abs(size.Width - _preview.PageWidth) < .05 &&
               Math.Abs(size.Height - _preview.PageHeight) < .05;
    }

    private IReadOnlyList<int>? Chosen() => _scope.SelectedIndex == 2 && _sizes != null
        ? PdfStampPages.Parse(_pages.Text, _sizes.Count) : null;

    private int FieldPage(IReadOnlyList<int>? pages) =>
        pages is { Count: > 0 } && !pages.Contains(Page) ? pages[0] : Page;

    private void Refresh()
    {
        if (_closed) return;
        static Visibility Show(bool value) => value ? Visibility.Visible : Visibility.Collapsed;
        _pdf.Visibility = _canvas.Visibility = Show(IsPdf);
        _xml.Visibility = Show(!IsPdf);
        _custom.Visibility = Show(_reason.SelectedIndex == 3);
        _stampPanel.Visibility = Show(HasStamp);
        _reset.Visibility = Show(_stale);
        _choose.Visibility = Show(_picture.SelectedIndex == 2);
        _list.Visibility = Show(_scope.SelectedIndex == 2);
        var chosen = Chosen();
        bool multiple = _scope.SelectedIndex == 1 ? _sizes?.Count > 1 : chosen?.Count > 1;
        _shared.Visibility = Show(multiple);
        _shareHint.Visibility = Show(multiple && _shared.IsChecked == false);
        _shareHint.Text = TextCatalog.Format("Stamp_SamePlaceSource", FieldPage(chosen) + 1);

        string message = "";
        bool ready = !HasStamp;
        if (HasStamp)
        {
            if (_captureFailed || _preview is { IsLoading: false, IsReady: false, IsLoaded: true })
                message = Get("Stamp_Unavailable") + " " + T(
                    "Dezactivează ștampila pentru a aplica celelalte opțiuni.",
                    "Turn off the stamp to apply the other options.",
                    "Отключите штамп, чтобы применить остальные настройки.");
            else if (_stale)
                message = T("Fișierul s-a schimbat. Așază din nou ștampila.",
                    "The file changed. Place the stamp again.", "Файл изменился. Разместите штамп заново.");
            else if (_preview?.IsReady != true || _choosing) { /* still loading */ }
            else if (!GeometryMatches()) message = Get("Error_PdfDamaged");
            else if (_scope.SelectedIndex == 2 && chosen == null)
                message = TextCatalog.Format("Stamp_PagesInvalid", _sizes!.Count);
            else if (SelectedPicture == null) message = Get("Stamp_PictureInvalid");
            else if (_sampleFailed)
                message = T("Ștampila nu poate fi afișată. Verifică motivul și imaginea.",
                    "The stamp could not be displayed. Check the reason and picture.",
                    "Не удалось отобразить штамп. Проверьте причину и изображение.");
            else ready = _sampleReady;
        }
        if (_preview != null)
        {
            Rect? overlay = null;
            if (HasStamp && ready && (chosen == null || chosen.Contains(Page)))
            {
                var place = _draft.PlaceOn(Page, _sizes![Page]);
                overlay = new Rect(place.X, place.Y, place.Width, place.Height);
            }
            _preview.Stamp = overlay;
        }
        _apply.IsEnabled = ready;
        _notice.Foreground = message.Length == 0 ? Ui.Muted : Ui.Danger;
        if (HasStamp && message.Length == 0)
        {
            if (!ready) message = Get("card_preview") + "…";
            else if (chosen != null && !chosen.Contains(Page))
                message = T("Pagina curentă nu este în lista aleasă.", "The current page is outside your selection.",
                    "Текущая страница не входит в выбранный список.");
            else message = Get("stamp_sample") + " · " + Get("stamp_sample_signer");
        }
        _notice.Text = message;
        _notice.Visibility = Show(message.Length > 0);
    }

    private void Apply()
    {
        Refresh();
        if (!_apply.IsEnabled) return;
        PdfStampPlacement? stamp = null;
        if (HasStamp)
        {
            var artwork = Artwork();
            stamp = _scope.SelectedIndex switch
            {
                1 => artwork with { Page = Page, AllPages = true, OtherPages = null },
                2 => artwork.Selecting(Chosen()!, Page),
                _ => artwork.Selecting(new[] { Page }, Page)
            };
            // Never let mutable editor collections escape into a pending signing operation.
            stamp = stamp with
            {
                OtherPages = stamp.OtherPages is { } pages ? Array.AsReadOnly(pages.ToArray()) : null,
                PagePlaces = stamp.PagePlaces is { } map
                    ? new ReadOnlyDictionary<int, PdfStampRect>(map.ToDictionary(p => p.Key, p => p.Value)) : null
            };
        }
        _result = new LegacySigningOptions(SelectedFormat,
            _packaging.SelectedIndex == 1 ? XadesPackaging.Enveloping : XadesPackaging.Detached,
            stamp, IsPdf ? SelectedReason : null);
        DialogResult = true;
    }

    private async Task ChoosePictureAsync()
    {
        var picker = new OpenFileDialog
        {
            Title = Get("Stamp_PictureChoose"), CheckFileExists = true, Multiselect = false,
            Filter = "SVG, PNG, JPEG|*.svg;*.png;*.jpg;*.jpeg", DereferenceLinks = false
        };
        var path = _pickPicture != null ? _pickPicture() : picker.ShowDialog(this) == true ? picker.FileName : null;
        if (path == null) return;
        _choosing = true;
        _choose.IsEnabled = false;
        _customEmblem = null;
        await UpdateArtworkAsync();
        try { _customEmblem = await Task.Run(() => ReadPicture(path)); }
        catch (Exception) { _customEmblem = null; }
        if (_closed) return;
        _choose.IsEnabled = true;
        _choosing = false;
        await UpdateArtworkAsync();
    }

    private static void RequireLocalFile(string path)
    {
        if (path.Length < 4 || path[1] != ':' || path[2] != '\\' || path.IndexOf(':', 2) >= 0 ||
            new DriveInfo(path.Substring(0, 3)).DriveType is DriveType.Network or DriveType.Unknown)
            throw new IOException();
        for (string? check = Path.GetFullPath(path); check != null; check = Path.GetDirectoryName(check))
            if ((File.GetAttributes(check) & FileAttributes.ReparsePoint) != 0)
                throw new IOException();
    }

    private static PdfStampEmblem? ReadPicture(string path)
    {
        RequireLocalFile(path);
        var extension = Path.GetExtension(path).ToLowerInvariant();
        if (extension is not (".svg" or ".png" or ".jpg" or ".jpeg")) return null;
        int limit = extension == ".svg" ? 512 * 1024 : PdfStampEmblem.MaximumRasterBytes;
        // Keep the length check and the bounded read on the same, read-locked file.
        using var locked = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (locked.Length <= 0 || locked.Length > limit) return null;
        var data = LegacyVerification.ReadFile(path);
        if (data.Length > limit) return null;
        if (extension == ".svg") return PdfStampEmblem.CanUse(data) ? PdfStampEmblem.Svg(data) : null;
        if (!PdfStampEmblem.MayDecodeRaster(data)) return null;

        using var stream = new MemoryStream(data, writable: false);
        // Explicit built-in codecs. Delay pixel allocation until dimensions are known.
        const BitmapCreateOptions flags = BitmapCreateOptions.DelayCreation | BitmapCreateOptions.IgnoreImageCache;
        BitmapDecoder decoder = extension == ".png"
            ? new PngBitmapDecoder(stream, flags, BitmapCacheOption.None)
            : new JpegBitmapDecoder(stream, flags, BitmapCacheOption.None);
        if (decoder.Frames.Count != 1) return null;
        var frame = decoder.Frames[0];
        int width = frame.PixelWidth, height = frame.PixelHeight;
        if (width is < 1 or > 8192 || height is < 1 or > 8192 || (long)width * height > 16_000_000)
            return null;

        var scale = Math.Min(1, (double)PdfStampEmblem.MaximumRasterSide / Math.Max(width, height));
        var transform = new TransformGroup();
        transform.Children.Add(new ScaleTransform(Math.Max(1, Math.Round(width * scale)) / width,
            Math.Max(1, Math.Round(height * scale)) / height));
        if (decoder is JpegBitmapDecoder && frame.Metadata is BitmapMetadata meta &&
            meta.GetQuery("/app1/ifd/{ushort=274}") is ushort orientation)
        {
            if (orientation is 2 or 4 or 5 or 7) transform.Children.Add(new ScaleTransform(-1, 1));
            double angle = orientation switch { 3 or 4 => 180, 5 or 8 => 270, 6 or 7 => 90, _ => 0 };
            if (angle != 0) transform.Children.Add(new RotateTransform(angle));
        }
        var resized = new TransformedBitmap(frame, transform);
        var rgba = new FormatConvertedBitmap(resized, PixelFormats.Bgra32, null, 0);
        int stride = checked(rgba.PixelWidth * 4);
        var pixels = new byte[checked(stride * rgba.PixelHeight)];
        rgba.CopyPixels(pixels, stride, 0);
        for (int i = 0; i < pixels.Length; i += 4)
            (pixels[i], pixels[i + 2]) = (pixels[i + 2], pixels[i]);
        var encoded = PdfStampEmblem.EncodeRaster(rgba.PixelWidth, rgba.PixelHeight, pixels);
        return encoded != null ? PdfStampEmblem.Raster(encoded) : null;
    }
}
