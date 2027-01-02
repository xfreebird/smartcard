using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.App.Controls;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Desktop.Identity;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Views;

public sealed partial class SignPage : Page
{
    public SignPage()
    {
        InitializeComponent();
        ReaderCards.TokenOptionsFactory = () => !State.IsBusy && !UsePhone && !ShowingSaved
            ? TokenFaceMenu.Create(State.SelectedReader, action => TokenPinActions.Run(this, action)) : null;
        DetachedOption.Content = Loc.Get("Packaging_Detached");
        EnvelopingOption.Content = Loc.Get("Packaging_Enveloping");
        ReaderCards.IdentityOptionsFactory = IdentityMenu;
        SignedResultsTitle.Text = Loc.Get("saved_signed");
        ResultsHint.Text = Loc.Get("results_hint");
        ViewDocuments.Content = Loc.Get("results_documents");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(ClearResults, Loc.Get("results_clear"));
        ToolTipService.SetToolTip(ClearResults, Loc.Get("results_clear"));
        DocumentDrop.FileSelection = new Presentation.DocumentSelectionProvider(App.Current.Services);
        DocumentDrop.FilesChosen += OnFilesChosen;
        ReaderSource.Text = Loc.Get("phone_source_reader");
        PhoneSource.Text = Loc.Get("phone_source_phone");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(SourceBar, Loc.Get("phone_source_label"));
        PhoneCard.ConnectRequested += OnConnectPhone;
        PhoneCard.DetailsRequested += async (_, offer) => await ShowDetailsAsync(CardDetailsTarget.FromPhone(Services, offer));
        PhoneCard.ForgetRequested += (_, phone) => Services.Phone.Forget(phone);
        Files.CollectionChanged += (_, _) =>
        {
            UpdateDocumentsArea();
            UpdateSignButton();
            _ = RefreshSignaturePreviews();
        };
        Loaded += (_, _) =>
        {
            _signaturePreviewsActive = true;
            _signatureTimer ??= DispatcherQueue.CreateTimer();
            _signatureTimer.Interval = TimeSpan.FromSeconds(2);
            _signatureTimer.Tick -= OnSignatureTimer;
            _signatureTimer.Tick += OnSignatureTimer;
            _signatureTimer.Start();
            _ = RefreshSignaturePreviews();
            State.PropertyChanged += OnStateChanged;
            Services.Phone.Changed += UpdateSource;
            Services.DetailsChanged += OnDetailsChanged;
            WindowPrivacy.Changed += SchedulePhoneUnlock;
            State.WalletChanged += OnWalletChanged;
            // Fictional cards have no phone to sign on (PS-15).
            _settingSource = true;
            SourceBar.SelectedItem = UsePhone ? PhoneSource : ReaderSource;
            _settingSource = false;
            UpdateDocumentsArea();
            ReaderPanel.Visibility = Visibility.Collapsed;
            UpdateSource();
            _ = WindowPreview.ShowAsync(this);
            if (PhonePreview.Pairing is { } pairing && !s_pairingPreviewShown)
            {
                s_pairingPreviewShown = true;
                _ = ShowPairingAsync(pairing);
            }
        };
        Unloaded += (_, _) =>
        {
            _signaturePreviewsActive = false;
            _signatureTimer?.Stop();
            State.PropertyChanged -= OnStateChanged;
            Services.Phone.Changed -= UpdateSource;
            Services.DetailsChanged -= OnDetailsChanged;
            WindowPrivacy.Changed -= SchedulePhoneUnlock;
            _autoUnlock?.Cancel();
            State.WalletChanged -= OnWalletChanged;
        };
    }

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _signatureTimer;
    private bool _signaturePreviewsActive, _inspectingSignatures;
    private void OnSignatureTimer(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args) => _ = RefreshSignaturePreviews();

    private async Task RefreshSignaturePreviews()
    {
        if (_signaturePreviewsActive && DemoMode.ExistingSignatures is { } fictional)
            foreach (var row in Files.Where(row => row.Reports is null)) row.Reports = fictional;
        if (_inspectingSignatures || !_signaturePreviewsActive || Services.IsDemo) return;
        _inspectingSignatures = true;
        try
        {
            foreach (var row in Files.ToArray())
            {
                if (!_signaturePreviewsActive) return;
                if (!string.Equals(Path.GetExtension(row.Path), ".pdf", StringComparison.OrdinalIgnoreCase)) continue;
                var version = PdfSignatureInspection.Version(row.Path);
                if (version == row.SignatureVersion) continue;
                row.Reports = null;
                IReadOnlyList<VerificationReport>? reports = null;
                try { reports = await Task.Run(() => PdfSignatureInspection.InspectFile(row.Path)); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or CardException or ArgumentException or System.Security.Cryptography.CryptographicException) { }
                if (!_signaturePreviewsActive || !Files.Contains(row) || version != PdfSignatureInspection.Version(row.Path)) continue;
                row.SignatureVersion = version;
                row.Reports = reports;
            }
        }
        finally { _inspectingSignatures = false; }
    }

    private static bool s_pairingPreviewShown;
    private readonly PhonePanelState? _phonePreview = PhonePreview.Panel;
    private bool _settingSource;
    private bool _pairingOpen;
    private bool _shownBusy;
    private CancellationTokenSource? _autoUnlock;
    private bool _unlockQueued;
    private SignCarousel _carousel = new([], -1);
    private string? _lastSelectedReader;
    private bool ShowingSaved => _carousel.Selected is { Connected: null };

    private static AppServices Services => App.Current.Services;

    /// <summary>"Phone" is chosen: the card is on a paired phone, which asks for the PIN itself.</summary>
    private bool UsePhone => _phonePreview is not null || Services.UsePhone;

    private PhonePanelState PhoneState => _phonePreview ?? PhonePanelState.From(Services.Phone);

    private bool CanSignNow => UsePhone ? _phonePreview is null && PhoneState.CanSign && !State.IsBusy
        : State.CanSign && _carousel.Selected?.CanSignWith(State.SelectedCard) == true;

    private void OnSourceChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs args)
    {
        if (_settingSource || _phonePreview is not null) return;
        Services.SetSigningSource(ReferenceEquals(sender.SelectedItem, PhoneSource));
        UpdateSource();
    }

    private void OnWalletChanged(object? sender, EventArgs args)
    {
        if (!UsePhone) RefreshReaderCards();
    }

    private void OnDetailsChanged()
    {
        if (!State.IsBusy && (InsertedRomanianCard is not { } card || Services.OpenInk(card) is null))
            foreach (var row in Files.Where(row => row.Stamp?.IsHandwritten == true)) row.Stamp = null;
        if (UsePhone) UpdateSource();
        else RefreshReaderCards();
    }

    private void RefreshReaderCards()
    {
        var connected = State.WalletItems.Select(item => item.Card).OfType<WalletCard>().ToArray();
        IEnumerable<CertificateSummary> saved = Services.IsDemo ? DemoMode.SavedFaces : Services.Cards.RegisteredCertificates();
        var choice = _carousel.Choice;
        // Respect a deliberate switch elsewhere (e.g. the tray) while the old card is still inserted.
        if (_carousel.Selected?.Connected is { } old && old.Reader == _lastSelectedReader &&
            old.Reader != State.SelectedReader && connected.Contains(old))
            choice = null;
        _lastSelectedReader = State.SelectedReader;
        _carousel = SignCarousel.Create(connected, saved, State.SelectedReader, choice);
        if (_carousel.Choice is not null && !State.IsBusy &&
            _carousel.Selected?.Connected is { } card && card.Reader != State.SelectedReader)
        {
            Services.SelectCard(card.Reader); // the exact previewed certificate arrived
            return;
        }
        ReaderCards.Wallet = Presentation.CardWalletContentMapper.ForSign(State, _carousel, OnCertificateChosen);
        InsertHint.Text = Loc.Get("HomeCardInsert");
        InsertHint.Visibility = ShowingSaved ? Visibility.Visible : Visibility.Collapsed;
        ReaderStatus.Visibility = ShowingSaved ? Visibility.Collapsed : Visibility.Visible;
        UpdateSignButton();
    }

    private void OnCertificateChosen(WalletCard slot, CertificateSummary certificate)
    {
        if (UsePhone || State.IsBusy || !ReferenceEquals(_carousel.CertificateMenuSlot(State.SelectedCard), slot)) return;
        _carousel = _carousel with { Choice = null }; // follow the token, not the certificate it showed before
        State.SelectCertificate(slot, certificate.Sha256);
        RefreshReaderCards();
    }

    private void OnPageSelected(object? sender, int index)
    {
        if (UsePhone || State.IsBusy || index < 0 || index >= _carousel.Cards.Count) return;
        var page = _carousel.Cards[index];
        _carousel = _carousel with { Index = index, Choice = page.Certificate };
        if (page.Connected is { } card && card.Reader != State.SelectedReader) Services.SelectCard(card.Reader);
        else RefreshReaderCards();
    }

    /// <summary>The photo and details of the card that signs, apart from signing.</summary>
    private MenuFlyout? IdentityMenu()
    {
        if (State.IsBusy) return null;
        var target = UsePhone || ShowingSaved ? null : CardDetailsTarget.Current(Services);
        var selected = UsePhone || ShowingSaved ? null : State.SelectedCard;
        var certificate = selected?.Certificate;
        var menu = new MenuFlyout();
        if (!UsePhone && ShowingSaved && _carousel.Selected?.Certificate is { } saved)
        {
            AddSavedActions(menu, saved);
            return menu;
        }
        // A token has its own menu, on its face.
        if (certificate is null || certificate.IsUsbToken) return null;
        bool Current() => !UsePhone && !ShowingSaved && !State.IsBusy && ReferenceEquals(selected, State.SelectedCard) &&
            State.Certificate is { } live && live.Der.AsSpan().SequenceEqual(certificate.Der) &&
            live.UsesSignaturePin == certificate.UsesSignaturePin;
        var details = new MenuFlyoutItem { Text = target is null ? Loc.Get("cert_label_certificate_details")
            : CardDetailsDialog.ActionLabel(Services, certificate.Sha1) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(details, "SignCardDetails");
        details.Click += async (_, _) =>
        {
            if (!Current()) return;
            if (target is not null) await ShowDetailsAsync(target);
            else await TokenPinActions.ShowCertificateAsync(this, certificate);
        };
        menu.Items.Add(details);
        var pinTarget = CardPinChangeTarget.Capture(selected, UsePhone, Services.IsDemo);
        if (pinTarget is not null)
        {
            var change = new MenuFlyoutItem { Text = Loc.Get("PinChange_Title") };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(change, "SignCardChangePin");
            change.Click += async (_, _) =>
            {
                if (Current() && pinTarget.Matches(State.SelectedCard, UsePhone, Services.IsDemo))
                    await ChangePinDialog.ShowAsync(this, pinTarget);
            };
            menu.Items.Add(change);
            var puk = new MenuFlyoutItem { Text = Loc.Get(TokenPinMenu.NewWithPuk.TextKey), IsEnabled = false };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(puk, "SignCardNewPinPuk");
            menu.Items.Add(puk);
        }
        var reread = new MenuFlyoutItem { Text = Loc.Get("Wallet_Reread") };
        reread.Click += (_, _) => { if (Current()) Services.RereadCards(selected!.Reader); };
        menu.Items.Add(reread);
        return menu;
    }

    /// <summary>A saved card is not in a reader: its photo and details, and its certificate.</summary>
    private void AddSavedActions(MenuFlyout menu, CertificateSummary certificate)
    {
        bool Current() => !UsePhone && !State.IsBusy && ShowingSaved && _carousel.Selected?.Certificate is { } live &&
            live.Sha1 == certificate.Sha1 && live.Der.AsSpan().SequenceEqual(certificate.Der);
        void Add(string key, string id, Func<Task> action)
        {
            var item = new MenuFlyoutItem { Text = Loc.Get(key) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(item, id);
            item.Click += async (_, _) =>
            {
                if (!Current()) return;
                try { await action(); }
                catch (Exception error) { AppLog.Error(error); }
            };
            menu.Items.Add(item);
        }
        // Locked again, by time or by the computer: the same entry says Unlock again. It opens this card's details at once.
        if (Services.IsDemo ? DemoIdentity.Person(certificate) is not null : Services.HasSavedDetails(certificate.Sha1))
            Add(Services.IsSavedFaceOpen(certificate) ? "card_document_view" : "identity_preview_open", "SignCardDetails",
                () => ShowDetailsAsync(new CardDetailsTarget(certificate, Saved: new SavedCard(certificate.Sha1, certificate.Der, HasPin: false, HasDetails: true))));
        Add("cert_label_certificate_details", "SignSavedCertificate", () => TokenPinActions.ShowCertificateAsync(this, certificate));
    }

    private async Task ShowDetailsAsync(CardDetailsTarget? target)
    {
        if (_pairingOpen || State.IsBusy || target is null) return;
        _pairingOpen = true;
        try { await CardDetailsDialog.ShowAsync(this, target); }
        catch (Exception error) { AppLog.Error(error); }
        finally { _pairingOpen = false; }
        UpdateSource();
    }

    private async void OnConnectPhone(object? sender, EventArgs e) => await ShowPairingAsync(null);

    private async Task ShowPairingAsync(PhonePairingView? preview)
    {
        // One ContentDialog at a time per window.
        if (_pairingOpen || (State.IsBusy && preview is null)) return;
        _pairingOpen = true;
        try
        {
            await PhonePairingDialog.ShowAsync(this, Services.Phone, preview);
        }
        catch (Exception error)
        {
            AppLog.Error(error);
        }
        finally
        {
            _pairingOpen = false;
            SchedulePhoneUnlock();
        }
    }

    // Wait until the current UI action has finished. A file-open, tray action or
    // modal dialog takes priority, even if activating this page at the same time.
    private void SchedulePhoneUnlock()
    {
        if (_unlockQueued || _autoUnlock is not null || _phonePreview is not null || !Services.UsePhone ||
            !Services.Phone.Preview.ShouldAutoUnlock || !WindowPrivacy.IsActive || Files.Count != 0) return;
        _unlockQueued = DispatcherQueue.TryEnqueue(TryUnlockPhone);
    }

    private async void TryUnlockPhone()
    {
        _unlockQueued = false;
        if (!IsLoaded || _autoUnlock is not null || _pairingOpen || CardDetailsDialog.IsOpen) return;
        var services = Services;
        var offer = services.PhoneOffer(services.Phone.Certificate);
        if (offer is null || !offer.CanAutoUnlock(services.Phone.Preview, WindowPrivacy.IsActive,
            Files.Count == 0 && services.CanOpenPhoneDetails)) return;
        using var cancellation = new CancellationTokenSource();
        _autoUnlock = cancellation;
        try { await services.OpenSavedPhoneDetailsAsync(offer.Card, cancellation.Token); }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            // Dismissal or an unavailable local copy leaves the manual Unlock action.
            System.Diagnostics.Debug.WriteLine($"Automatic phone details: {error.GetType().Name}");
        }
        finally { _autoUnlock = null; }
    }

    /// <summary>The card carousel or the phone panel, and the status next to the Sign button.</summary>
    private void UpdateSource()
    {
        var phone = UsePhone;
        _shownBusy = State.IsBusy;
        var showReader = ReaderPanel.Visibility == Visibility.Collapsed;
        ReaderPanel.Visibility = phone || !Choosing ? Visibility.Collapsed : Visibility.Visible;
        PhoneCard.Visibility = phone && Choosing ? Visibility.Visible : Visibility.Collapsed;
        SourceBar.Visibility = Services.IsDemo || !Choosing ? Visibility.Collapsed : Visibility.Visible;
        ReaderStatus.Visibility = phone || ShowingSaved ? Visibility.Collapsed : Visibility.Visible;
        PhoneStatus.Visibility = phone && !State.IsBusy ? Visibility.Visible : Visibility.Collapsed;
        SourceBar.IsEnabled = !State.IsBusy;
        if (phone)
        {
            var state = PhoneState;
            PhoneCard.Show(state, _phonePreview is null ? Services.Phone.Phones : [], State.IsBusy,
                _phonePreview is null ? "SignCardDetails" : null);
            SchedulePhoneUnlock();
            PhoneStatus.Label = state.Kind switch
            {
                PhonePanelKind.Intro => Loc.Get("phone_settings_none"),
                PhonePanelKind.Searching => Loc.Format("phone_status_searching", state.Phone),
                PhonePanelKind.ChooseCard => Loc.Get("phone_status_no_card"),
                PhonePanelKind.Connected => Loc.Format("Light_Ready", state.Certificate?.CommonName ?? state.Phone),
                PhonePanelKind.BluetoothOff => Loc.Get("phone_bluetooth_off"),
                PhonePanelKind.BluetoothDenied => Loc.Get("phone_bluetooth_denied"),
                _ => Loc.Get("phone_bluetooth_missing"),
            };
            PhoneStatus.DotBrush = WindowHelpers.ThemeBrush(state.CanSign ? "SuccessBrush" : "WarningBrush");
            PhoneStatus.DotVisibility = state.Kind is PhonePanelKind.Intro or PhonePanelKind.Searching ? Visibility.Collapsed : Visibility.Visible;
        }
        else
        {
            PhoneCard.Clear();
            if (showReader) RefreshReaderCards();
        }
        UpdateSignButton();
    }

    public ObservableCollection<FileRow> Files { get; } = [];

    public AppState State => AppState.Current;

    private void OnStateChanged(object? sender, PropertyChangedEventArgs e)
    {
        // The phone panel is rebuilt only when busy flips, not for every progress step.
        if (_shownBusy != State.IsBusy) UpdateSource();
        else UpdateSignButton();
    }

    private void OnFilesChosen(object? sender, IReadOnlyList<string> paths)
        => QueueFiles(paths);

    public void QueueFiles(IReadOnlyList<string> paths)
    {
        if (App.Current.Services.IsDemo && paths.Any(path => !App.Current.Services.IsDemoDocument(path)))
        {
            Result.Message = Loc.Get("demo_fixture_only"); Result.IsOpen = true; return;
        }
        foreach (var path in paths)
        {
            if (Files.All(f => !string.Equals(f.Path, path, StringComparison.OrdinalIgnoreCase))) Files.Add(new FileRow(path));
        }
    }

    private void OnRemoveClick(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string path && Files.FirstOrDefault(f => f.Path == path) is { } row)
            Files.Remove(row);
    }

    private void OnFileOptionsClick(object sender, RoutedEventArgs e)
    {
        if (State.IsBusy || sender is not FrameworkElement anchor || anchor.Tag is not string path || Files.FirstOrDefault(f => f.Path==path) is not { } row) return;
        var menu=new MenuFlyout();
        menu.Items.Add(new MenuFlyoutItem { Text=Loc.Get("file_signing_type"), IsEnabled=false });
        for (var index=0;index<row.FormatLabels.Count;index++) {
            var selection=index;
            var option=new ToggleMenuFlyoutItem { Text=row.FormatLabels[index], IsChecked=row.FormatIndex==index };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(option, "SignFormat" + index);
            option.Click += (_,_) => row.FormatIndex=selection;
            menu.Items.Add(option);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        if (row.Format==SignatureFormat.PadesT) {
            var stamp=new MenuFlyoutItem { Text=row.StampLabel, Tag=row.Path };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(stamp, "EditStamp");
            stamp.Click += OnStampClick; menu.Items.Add(stamp);
            // A Romanian identity card carries its holder's handwritten signature: one more picture for the stamp.
            if (!Services.IsDemo && InsertedRomanianCard is { } card) {
                var handwriting=new MenuFlyoutItem { Text=Loc.Get("ro_use_handwriting") };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(handwriting, "UseHandwriting");
                handwriting.Click += async (_,_) => await UseHandwritingAsync(row, card);
                menu.Items.Add(handwriting);
            }
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var remove=new MenuFlyoutItem { Text=Loc.Get("file_remove"), Tag=row.Path, Icon=new SymbolIcon(Symbol.Delete) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(remove, "RemoveSigningFile");
        remove.Click += OnRemoveClick; menu.Items.Add(remove);
        menu.ShowAt(anchor);
    }

    private async void OnStampClick(object sender, RoutedEventArgs e)
    {
        if (State.IsBusy || (sender as FrameworkElement)?.Tag is not string path) return;
        if (Files.FirstOrDefault(f => f.Path == path && f.Format == SignatureFormat.PadesT) is not { } row) return;
        await PdfStampEditor.ShowAsync(XamlRoot, row, value => {
            var queue = Files.Where(f => f.Format == SignatureFormat.PadesT).ToArray();
            var stamps = QueuedStamp.ForQueue(value, row.Path, queue.Select(f => f.Path));
            foreach (var queued in queue) queued.Stamp = stamps[queued.Path];
        }, handwriting: await OpenHandwritingAsync());
        if (row.Stamp?.IsHandwritten == true && (InsertedRomanianCard is not { } card || Services.OpenInk(card) is null))
            row.Stamp = null;
    }

    /// <summary>The Romanian identity card in the selected reader, when it is the card that signs now.</summary>
    private CertificateSummary? InsertedRomanianCard =>
        (UsePhone ? (PhoneState.CanSign ? PhoneState.Certificate : null) : ShowingSaved ? null : State.Certificate)
            is { IsRomanianCEI: true, Der.Length: > 0 } card ? card : null;

    /// <summary>
    /// The handwritten signature of the card that signs, as a stamp's picture, while it is open; null otherwise.
    /// The stamp editor offers it beside the other pictures.
    /// </summary>
    private async Task<PdfStampPlacement?> OpenHandwritingAsync()
    {
        if (InsertedRomanianCard is not { } card || Services.OpenInk(card) is not { Handwriting: { } bytes } images) return null;
        try { return await MoldSign.Imaging.StampRasterDecoder.DecodeAsync(bytes) is { } ink ? images.Placement(ink) : null; }
        catch (Exception error) { System.Diagnostics.Debug.WriteLine($"handwriting: {error.GetType().Name}"); return null; }
    }

    /// <summary>
    /// The Custom images action opens the stamp editor with the card's handwritten signature as the picture. What is open
    /// is used; else the saved copy after Windows Hello; else the card's details are opened first, where the number
    /// printed on the card reads the photo and the signature.
    /// </summary>
    private async Task UseHandwritingAsync(FileRow row, CertificateSummary card)
    {
        if (_pairingOpen || State.IsBusy) return;
        using var cancellation = new CancellationTokenSource();
        void Cancel(object sender, RoutedEventArgs args) => cancellation.Cancel();
        Unloaded += Cancel;
        try
        {
            if (await Services.UnlockInkAsync(card, cancellation.Token) is null)
            {
                if (State.SelectedReader is { } reader)
                    await ShowDetailsAsync(new CardDetailsTarget(card, Reader: reader, ReadChip: true));
                return;
            }
            // Still this card, this document and a PDF signature: anything may have changed meanwhile.
            if (InsertedRomanianCard is not { } now || !now.Der.AsSpan().SequenceEqual(card.Der) || State.IsBusy ||
                !Files.Contains(row) || row.Format != SignatureFormat.PadesT) return;
            if (await OpenHandwritingAsync() is not { } ink) return;
            var draft = new FileRow(row.Path) { Stamp = (row.Stamp ?? ink).WithHandwritingOf(ink) };
            draft.AdjustFor(card);
            if (await PdfStampEditor.ShowAsync(XamlRoot, draft, cancellationToken: cancellation.Token, handwriting: ink) &&
                Files.Contains(row) && row.Format == SignatureFormat.PadesT && Services.OpenInk(card) is not null)
            {
                row.Stamp = draft.Stamp;
                UpdateSignButton();
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            // Only the kind of failure: a description could carry personal data.
            System.Diagnostics.Debug.WriteLine($"handwriting: {error.GetType().Name}");
            if (!cancellation.IsCancellationRequested)
            {
                Result.Severity = InfoBarSeverity.Warning;
                Result.Message = Loc.Get("ro_images_failed");
                Result.IsOpen = true;
            }
        }
        finally { Unloaded -= Cancel; }
    }

    private async void OnSignClick(object sender, RoutedEventArgs e)
    {
        // While the phone is asked, the same button takes the request back.
        if (UsePhone && State.IsBusy)
        {
            Services.CancelPhoneSigning();
            return;
        }
        await SignRowsAsync(Files.ToArray());
    }

    private async void OnRetryClick(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string path && Files.FirstOrDefault(row => row.Path == path) is { } row)
            await SignRowsAsync([row]);
    }

    private async Task SignRowsAsync(IReadOnlyList<FileRow> rows)
    {
        if (rows.Count == 0 || !CanSignNow) return;
        foreach (var row in rows) row.Error = "";
        var packaging = PackagingButtons.SelectedIndex == 1 ? XadesPackaging.Enveloping : XadesPackaging.Detached;
        var outcome = await App.Current.Services.SignDocumentsAsync(
            [.. rows.Select(f => new DocumentJob(f.Path, f.Format, f.Stamp))], packaging);
        foreach (var path in outcome.Outputs)
        {
            var rowContent = new Grid { ColumnSpacing = 12, MinHeight = 32 };
            rowContent.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            rowContent.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var filename = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            filename.Children.Add(new FontIcon { Glyph = "\uE73E", FontSize = 16 });
            filename.Children.Add(new TextBlock { Text = Path.GetFileName(path), TextTrimming = TextTrimming.CharacterEllipsis });
            var button = new Button
            {
                Content = filename, Tag = path, HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left, Style = (Style)Application.Current.Resources["SubtleButtonStyle"],
            };
            var actions = new DocumentFileActions { FilePath = path, ShowFolderLabel = true };
            Grid.SetColumn(actions, 1);
            rowContent.Children.Add(button);
            rowContent.Children.Add(actions);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(button, "SignedOutput");
            ToolTipService.SetToolTip(button, path);
            button.Click += OnSignedFileClick;
            SignedFiles.Children.Insert(0, rowContent);
        }
        SignedResults.Visibility = SignedFiles.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        foreach (var completed in outcome.CompletedInputs)
            if (Files.FirstOrDefault(row => row.Path == completed) is { } row) Files.Remove(row);
        foreach (var failure in outcome.FailedInputs)
            if (Files.FirstOrDefault(row => row.Path == failure.Key) is { } row) row.Error = failure.Value;
        if (outcome.FailedInput is { } failed && Files.FirstOrDefault(row => row.Path == failed) is { } failedRow)
            failedRow.Error = outcome.Message;
        Result.IsOpen = false;
        // The box with the signed documents is the one confirmation; a simulation says so in its title.
        SignedResultsTitle.Text = Loc.Get(Services.IsDemo ? "demo_sign_success" : "saved_signed");
        var confirmed = outcome.Success && outcome.Outputs.Count > 0;
        if (!confirmed && !string.IsNullOrEmpty(outcome.Message) && outcome.FailedInput is null && outcome.FailedInputs.Count == 0)
        {
            Result.Severity = outcome.Success ? InfoBarSeverity.Success : InfoBarSeverity.Warning;
            Result.Message = outcome.Message;
            Result.IsOpen = true;
        }
        UpdateSignButton();
    }

    /// <summary>Only the list on this page: the files and their entries under Documents stay.</summary>
    private void OnClearResults(object sender, RoutedEventArgs e)
    {
        SignedFiles.Children.Clear();
        SignedResults.Visibility = Visibility.Collapsed;
        Result.IsOpen = false;
        UpdateDocumentsArea();
    }

    private void OnViewDocuments(object sender, RoutedEventArgs e) => App.Current.EnsureMainWindow(activate: false).ShowDocuments();

    private async void OnOfflineHelp(object sender, RoutedEventArgs e)
    {
        if (_pairingOpen) return;
        _pairingOpen = true; // one ContentDialog at a time per window
        try
        {
            await new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("offline_help_title"),
                Content = new ScrollViewer { Content = new TextBlock
                    { Text = Loc.Get("offline_help_why") + "\n\n" + Loc.Get("offline_help_how"), TextWrapping = TextWrapping.Wrap } },
                CloseButtonText = Loc.Get("saved_close"), DefaultButton = ContentDialogButton.Close,
            }.ShowAsync();
        }
        catch (Exception error) { AppLog.Error(error); }
        finally { _pairingOpen = false; }
    }

    private void OnSignedFileClick(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is string path && File.Exists(path))
            WindowHelpers.RevealInExplorer(path);
    }

    /// <summary>No files: the large drop zone alone. Files: their list, then the drop zone, compact, under it.</summary>
    private void UpdateDocumentsArea()
    {
        var hasFiles = Files.Count > 0;
        FileList.Visibility = hasFiles ? Visibility.Visible : Visibility.Collapsed;
        SigningFooter.Visibility = hasFiles ? Visibility.Visible : Visibility.Collapsed;
        ListRow.Height = hasFiles ? new GridLength(1, GridUnitType.Star) : GridLength.Auto;
        DocumentDrop.IsCompact = hasFiles;
        DocumentDrop.Visibility = Advanced.Visibility = Choosing ? Visibility.Visible : Visibility.Collapsed;
        if (_shownChoosing == Choosing) return;
        _shownChoosing = Choosing;
        UpdateSource();
    }

    private bool _shownChoosing = true;

    /// <summary>Everything is signed: only the result shows until it is cleared. A document that waits, or that failed
    /// and can be tried again, brings the card and the drop zone back.</summary>
    private bool Choosing => Files.Count > 0 || SignedFiles.Children.Count == 0;

    /// <summary>
    /// Enabled with files queued and the selected card ready (green light). Accent style only while enabled: a
    /// disabled accent-filled button reads as broken (default style otherwise).
    /// </summary>
    private void UpdateSignButton()
    {
        // The card that would sign now decides what each document can be signed as (spec/country-profiles.md).
        var signer = UsePhone ? (PhoneState.CanSign ? PhoneState.Certificate : null) : ShowingSaved ? null : State.Certificate;
        foreach (var row in Files) row.AdjustFor(signer);
        if (UsePhone && State.IsBusy && _phonePreview is null)
        {
            SignButton.IsEnabled = true;
            SignButton.Style = WindowHelpers.ButtonStyle(accent: false);
            SignButton.Content = Loc.Get("Action_Cancel");
            return;
        }
        var enabled = Files.Count > 0 && CanSignNow;
        SignButton.IsEnabled = enabled;
        SignButton.Style = WindowHelpers.ButtonStyle(accent: enabled);
        SignButton.Content = Files.Count switch
        {
            0 or 1 => Loc.Get("Action_Sign"),
            var n => Loc.Format("Sign_ButtonCount", n),
        };
    }
}
