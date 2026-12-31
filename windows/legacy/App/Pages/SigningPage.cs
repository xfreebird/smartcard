using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Core.PhoneSigner;
using Forms = System.Windows.Forms;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

internal sealed class SigningPage : StackPanel, IDisposable
{
    private sealed class Row(string path, long size, LegacySigningOptions options)
    {
        internal readonly string Path = path;
        internal readonly long Size = size;
        internal LegacySigningOptions Options = options;
        internal string Error = "";
        internal string SignatureVersion = "";
        internal IReadOnlyList<VerificationReport>? Reports;
        internal bool ShowsAllSignatures;
    }

    private readonly Window _owner;
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(2) };
    private readonly LegacySigningService _service;
    private readonly Func<IReadOnlyList<ReaderStatus>> _readers;
    private readonly AppPreferences _preferences;
    private readonly DocumentHistory _history;
    private readonly LegacyCardStore _cards;
    private readonly bool _preview;
    private readonly Action<string> _notify, _status, _verify;
    private readonly Action<bool> _busy;
    private byte[]? _signer; // the certificate that would sign now
    private readonly CardWalletView _wallet;
    private readonly TextBlock _insert = Ui.Text("", 13, Ui.Muted);
    private readonly DockPanel _cardRow;
    private readonly FrameworkElement _advanced, _driver, _reinsert;
    private readonly UnseenCard _unseen = new();
    private bool _driverMissing;
    private int _driverChecks;
    /// <summary>Asked off the window's thread, with whether a SafeNet certificate was read.</summary>
    internal Func<bool, bool> SafeNetDriverMissing { get; set; } = SafeNetDriver.Missing;
    private readonly Button _action, _chooseOutput;
    private readonly TextBlock _outputFolder = Ui.Text("", 12, Ui.Muted);
    private readonly ComboBox _xml = Ui.Selector(Get("SignPackaging.Header"));
    private readonly StackPanel _results = new(), _outputs = new(), _queue = new();
    private readonly Border _resultsFrame;
    private readonly ScrollViewer _viewport;
    private readonly Grid _large, _compact;
    private readonly TextBlock _progress = Ui.Text("", 13, Ui.Muted);
    private readonly ProgressBar _bar = new() { Height = 3, Foreground = Ui.Brand, Margin = new Thickness(0, 6, 0, 0) };
    private readonly List<Row> _files = [];
    private readonly Dictionary<string, IReadOnlyList<LegacyCertificate>> _present = new(StringComparer.Ordinal);
    private HashSet<(string Name, bool Present, int EventCount)> _presence = new();
    private LegacyPhoneSigner? _announcedPhone;
    private int _phoneRequests;
    private bool _phoneWanted;
    private LegacyBatchConsent? _batch;
    private CancellationTokenSource? _stop;
    private readonly RadioButton _readerChoice, _phoneChoice;
    private readonly Border _phonePanel = new() { Visibility = Visibility.Collapsed };
    private XadesPackaging _packaging;
    private PdfSignatureReason _reason = PdfSignatureReason.Standard;
    private string _readerState = Get("Status_NoReader");
    private bool _inspectingSignatures;
    private bool _polling, _scanning, _refreshRequested, _running, _cancelled, _disposed;
    private CancellationTokenSource? _readerRefresh;
    private Action? _invalidateIdentity;

    public FrameworkElement Footer { get; }
    public FrameworkElement SourceBar { get; }
    public bool UsesPhone { get; private set; }
    public PhoneController? Phone { get; private set; }
    public event Action? SignerChanged;
    /// <summary>The PIN entries of a token's menu; none for an installed client.</summary>
    internal IReadOnlyList<TokenPinMenuItem> TokenMenu(LegacyCertificate token)
    {
        var native = token.Family is TokenFamily.EPass2003 or TokenFamily.IdPrime;
        return TokenPinMenu.Items(native, token.UsesSignaturePin, ready: !_running && !_scanning && !_disposed && !UsesPhone,
            available: LegacySigningService.CanManageTokenPin(token) && LegacySigningService.TokenPinCapability(token).IsAvailable,
            saved: _service.PinVault?.HasRecord(token) == true, canSave: _preview || _service.PinVault?.Available == true);
    }

    /// <summary>A PIN action of a token's menu was chosen.</summary>
    internal Action<LegacyCertificate, TokenPinAction>? TokenPinRequested { get; set; }

    internal IReadOnlyList<LegacyCertificate> ConnectedCards => UsesPhone ? [] : _wallet.Connected;

    internal bool Select(LegacyCertificate certificate) => !_running && !_scanning && !_disposed && !UsesPhone && _wallet.Select(certificate);

    public LegacyCertificate? Selected => UsesPhone ? null : _wallet.Selected;
    internal Action<LegacyCardDetails>? ShowSavedCard { get; set; }
    internal Action<LegacyCertificate>? ManagePin { get; set; }
    internal Action? TokenSettingsRequested { get; set; }
    internal LegacyCardDetails? SavedChoice
    {
        get => _wallet.SavedChoice;
        set => _wallet.SavedChoice = value;
    }
    public LegacyPhoneSigner? CapturePhone() => UsesPhone && !_disposed ? Phone?.Capture() : null;

    internal SigningPage(Window owner, LegacySigningService service, Func<IReadOnlyList<ReaderStatus>> readers,
        AppPreferences preferences, DocumentHistory history, LegacyCardStore cards, bool preview, Action<string> notify,
        Action<string> status, Action<bool> busy, Action<string> verify, Action<LegacyCertificate> details)
    {
        _owner = owner;
        _service = service;
        _readers = readers;
        _preferences = preferences;
        _history = history;
        _cards = cards;
        _preview = preview;
        _notify = notify;
        _status = status;
        _busy = busy;
        _verify = verify;
        _packaging = preferences.EnvelopingXml ? XadesPackaging.Enveloping : XadesPackaging.Detached;
        _readerChoice = Source("reader", "phone_source_reader", "SignSourceReader");
        _phoneChoice = Source("phone", "phone_source_phone", "SignSourcePhone");
        _phoneChoice.Margin = new Thickness(6, 0, 0, 0);
        SourceBar = new StackPanel
        {
            Orientation = Orientation.Horizontal, Children = { _readerChoice, _phoneChoice },
            Visibility = preview ? Visibility.Collapsed : Visibility.Visible
        };
        AutomationProperties.SetAutomationId(SourceBar, "SignSource");
        AutomationProperties.SetName(SourceBar, Get("phone_source_label"));
        _readerChoice.Click += (_, _) => UsePhone(false);
        _phoneChoice.Click += (_, _) => UsePhone(true);
        SourceAppearance();

        void Details()
        {
            if (_running || _scanning || _disposed || UsesPhone) return;
            if (Selected is { } selection) details(selection);
            else if (_wallet?.SavedPreview is { } saved) ShowSavedCard?.Invoke(saved);
        }
        _wallet = new CardWalletView(async () => await RefreshReadersAsync(), Details, () =>
        {
            _service.PinVault?.ClearTrust();
            SignerChanged?.Invoke();
            UpdateStatus();
        });
        _wallet.Update([], _readerState);
        _wallet.Margin = new Thickness(0, 8, 0, 0);
        void ShowOptions(Button anchor)
        {
            if (_running || _scanning || _disposed || UsesPhone) return;
            var selected = Selected;
            bool Current() => ReferenceEquals(selected, Selected) && !_running && !_scanning && !_disposed && !UsesPhone;
            var menu = new ContextMenu { Background = Ui.Surface, Foreground = Ui.Ink, BorderBrush = Ui.Stroke };
            void Add(string text, string id, Action action, bool enabled = true)
            {
                var item = new MenuItem { Header = text, IsEnabled = enabled };
                AutomationProperties.SetAutomationId(item, id);
                item.Click += (_, _) => { if (Current()) action(); };
                menu.Items.Add(item);
            }
            if (selected?.Family is not null)
            {
                foreach (var entry in TokenMenu(selected))
                {
                    Add(Get(entry.TextKey), entry.AutomationId, () => TokenPinRequested?.Invoke(selected, entry.Action), entry.Enabled);
                    // A disabled entry says why in words.
                    if (!entry.Enabled && entry.ReasonKey is { } reason)
                        menu.Items.Add(new MenuItem { Header = Get(reason), IsEnabled = false, FontSize = 12 });
                }
                if (menu.Items.Count > 0) menu.Items.Add(new Separator());
            }
            Add(Get("cert_label_certificate_details"), "SignCardDetails", Details);
            if (selected != null && LegacySigningService.CanManagePin(selected))
            {
                if (!_preview && ManagePin != null) Add(Get("PinChange_Title"), "SignCardChangePin", () => ManagePin?.Invoke(selected));
                Add(Get(TokenPinMenu.NewWithPuk.TextKey), "SignCardNewPinPuk", () => { }, enabled: false);
            }
            var reread = new MenuItem { Header = Get("Wallet_Reread") };
            reread.Click += async (_, _) => { if (Current()) await RefreshReadersAsync(); };
            menu.Items.Add(reread);
            anchor.ContextMenu = menu;
            menu.PlacementTarget = anchor;
            menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
            menu.IsOpen = true;
        }
        _wallet.TokenOptionsRequested = ShowOptions;
        // One row of a fixed height: the certificate picker, or what to do with a saved card.
        _insert.Text = Get("HomeCardInsert");
        _insert.MaxWidth = 400;
        _insert.VerticalAlignment = VerticalAlignment.Center;
        _insert.TextAlignment = TextAlignment.Center;
        AutomationProperties.SetAutomationId(_insert, "SignInsertCard");
        _cardRow = new DockPanel { HorizontalAlignment = HorizontalAlignment.Center, MinHeight = 38, Margin = new Thickness(0, 6, 0, 0),
            Children = { _wallet.PickerRow, _insert } };
        _resultsFrame = Ui.Card(_results);
        _resultsFrame.Visibility = Visibility.Collapsed;
        _resultsFrame.Margin = new Thickness(0, 0, 0, 12);
        _resultsFrame.Padding = new Thickness(14, 10, 14, 12);
        Children.Add(_resultsFrame);
        Children.Add(_wallet);
        _driver = DriverNotice();
        Children.Add(_driver);
        _reinsert = ReinsertNotice();
        Children.Add(_reinsert);
        Children.Add(_cardRow);
        Children.Add(_phonePanel);

        _viewport = new ScrollViewer
        {
            MaxHeight = 420, Margin = new Thickness(0, 16, 0, 0), Content = _queue,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        AutomationProperties.SetAutomationId(_viewport, "SignQueue");
        AutomationProperties.SetName(_viewport, Translate("Documente de semnat"));
        Children.Add(_viewport);
        _large = Ui.DropZone(Get("Drop_Title"), Get("DropHint.Text"), Get("DropBrowse.Content"), Choose, AddDocuments);
        _compact = Ui.DropZone(Get("DropTitleCompact.Text"), "", Get("DropBrowseCompact.Content"), Choose, AddDocuments, true);
        _large.Margin = new Thickness(0, 20, 0, 0);
        _compact.Margin = new Thickness(0, 10, 0, 0);
        Children.Add(_large);
        Children.Add(_compact);
        _advanced = Advanced();
        Children.Add(_advanced);

        _action = Ui.Button("", async () => { if (_running) Cancel(); else await SubmitAsync(); }, true);
        _action.MinWidth = 180;
        _action.MinHeight = 40;
        AutomationProperties.SetAutomationId(_action, "SignDocuments");
        AutomationProperties.SetAcceleratorKey(_action, "Ctrl+Enter");
        AutomationProperties.SetAutomationId(_progress, "SigningProgress");
        var progress = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { _progress, _bar } };
        _chooseOutput = Ui.Button(T("Alege dosarul…", "Choose folder…", "Выбрать папку…"), ChooseOutputDirectory);
        _chooseOutput.IsEnabled = !_preview;
        AutomationProperties.SetAutomationId(_chooseOutput, "SignChooseOutputFolder");
        AutomationProperties.SetName(_chooseOutput, T("Alege dosarul pentru documentele semnate",
            "Choose the signed documents folder", "Выбрать папку для подписанных документов"));
        AutomationProperties.SetAutomationId(_outputFolder, "SignOutputFolder");
        var outputLocation = Ui.Row(new StackPanel
        {
            Children = { Ui.Text(T("Documentele semnate se salvează în", "Signed documents are saved to",
                "Подписанные документы сохраняются в"), 12), _outputFolder }
        }, _chooseOutput);
        outputLocation.Margin = new Thickness(0, 0, 0, 10);
        Footer = new StackPanel { Children = { outputLocation, Ui.Row(progress, _action) } };
        RefreshOutputDirectory();
        Footer.Visibility = _viewport.Visibility = _compact.Visibility = _insert.Visibility = Visibility.Collapsed;
        _action.IsEnabled = false;
        _owner.IsVisibleChanged += OwnerVisibilityChanged;
        _timer.Tick += Poll;
        _timer.Start();
    }

    private static RadioButton Source(string iconName, string label, string id)
    {
        var icon = Ui.Icon(iconName, 16);
        icon.Margin = new Thickness(0, 0, 8, 0);
        var choice = new RadioButton
        {
            Content = new DockPanel { Children = { icon, Ui.Text(Get(label)) } },
            GroupName = "SigningSource", Template = Ui.Standard, MinHeight = 34,
            Padding = new Thickness(12, 6, 12, 6), BorderThickness = new Thickness(1),
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center
        };
        AutomationProperties.SetAutomationId(choice, id);
        AutomationProperties.SetName(choice, Get(label));
        return choice;
    }

    private void SourceAppearance()
    {
        foreach (var choice in new[] { _readerChoice, _phoneChoice })
        {
            var active = (choice == _phoneChoice) == UsesPhone;
            choice.IsChecked = active;
            choice.Background = active ? Ui.BrandSoft : Ui.Surface;
            choice.BorderBrush = active ? Ui.Brand : Ui.Stroke;
        }
    }

    private PhoneController Controller() => Phone ??= new PhoneController(_owner, PhoneChanged, _notify);

    private void PhoneChanged()
    {
        if (_disposed || !UsesPhone) return;
        // The same certificate on a reconnected phone is a different session.
        // UI hints and signing progress on an unchanged session leave offers intact.
        var current = CapturePhone();
        if (current == null ? _announcedPhone != null : !current.IsSameSession(_announcedPhone))
        {
            _announcedPhone = current;
            SignerChanged?.Invoke();
        }
        UpdateStatus();
    }

    private void OwnerVisibilityChanged(object sender, DependencyPropertyChangedEventArgs e) => ApplyPhoneVisibility();

    // External callers bracket an in-flight approval on the UI thread. As in the
    // modern desktop app, hiding the window must not cut a signature in half.
    public void SetPhoneRequestActive(bool active)
    {
        if (_disposed) return;
        if (active) _phoneRequests++;
        else if (_phoneRequests > 0) _phoneRequests--;
        ApplyPhoneVisibility();
    }

    private void ApplyPhoneVisibility()
    {
        if (_disposed || !UsesPhone || _running || _phoneRequests != 0 || Phone == null) return;
        if (_phoneWanted == _owner.IsVisible) return;
        _phoneWanted = _owner.IsVisible;
        Phone.SetWanted(_phoneWanted);
        // The controller clears its panel without notifying when stopped.
        if (!_phoneWanted) PhoneChanged();
    }

    public void ShowPhoneSettings()
    {
        if (!_preview && !_disposed && !_running) Controller().ShowSettings();
    }

    public void UsePhone(bool wanted)
    {
        if (_preview || _disposed || _running || wanted == UsesPhone) { SourceAppearance(); return; }
        UsesPhone = wanted;
        _announcedPhone = null;
        SourceAppearance();
        _notify("");
        ClearCards();
        Arrange();
        if (wanted)
        {
            var controller = Controller();
            _phonePanel.Child = controller.Panel;
            ApplyPhoneVisibility();
        }
        else
        {
            _phoneWanted = false;
            Phone?.SetWanted(false);
            _ = RefreshReadersAsync();
        }
        UpdateStatus();
    }

    private async void Poll(object? sender, EventArgs e)
    {
        if (!_disposed) await RefreshSignaturePreviews();
        if (!_polling && !_running && !_disposed) await RefreshReadersAsync(false);
        await CheckDriverAsync();
    }

    /// <summary>Windows takes a few seconds to set up a token that was just connected, so one look proves nothing.</summary>
    private async Task CheckDriverAsync()
    {
        if (_preview || _disposed || _running || UsesPhone || _polling) return;
        var read = _present.Values.Any(cards => cards.Any(card => card.Family == TokenFamily.IdPrime));
        var missing = await Task.Run(() => SafeNetDriverMissing(read), CancellationToken.None);
        if (_disposed) return;
        _driverChecks = missing ? Math.Min(_driverChecks + 1, 4) : 0;
        if (_driverMissing == _driverChecks >= 4) return;
        _driverMissing = !_driverMissing;
        Arrange();
    }

    private static Border ReinsertNotice()
    {
        var title = Ui.Text(T("Cardul din cititor nu apare?", "Is the card in the reader missing here?",
            "Карта в считывателе не отображается?"), 14, Ui.Warning, bold: true);
        var body = Ui.Text(T("Scoate cardul din cititor și introdu-l din nou. Windows nu vede un card care era deja în cititor când l-ai conectat.",
            "Take the card out of the reader and insert it again. Windows does not see a card that was already in the reader when you connected it.",
            "Извлеките карту из считывателя и вставьте её снова. Windows не видит карту, которая уже была в считывателе при его подключении."),
            13, Ui.Muted);
        body.Margin = new Thickness(0, 4, 0, 0);
        var notice = Ui.Card(new StackPanel { Children = { title, body } });
        notice.Margin = new Thickness(0, 12, 0, 4);
        notice.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(notice, "ReinsertCardNotice");
        return notice;
    }

    private static Border DriverNotice()
    {
        var title = Ui.Text(T("Tokenul SafeNet are nevoie de driver", "The SafeNet token needs a driver",
            "Токену SafeNet нужен драйвер"), 14, Ui.Warning, bold: true);
        var bits = Environment.Is64BitOperatingSystem ? "64" : "32";
        var release = SafeNetDriver.Release(Environment.OSVersion.Version);
        var which = release == null ? "" : T($" Alege versiunea {release}, pe {bits} de biți.",
            $" Choose version {release}, {bits}-bit.", $" Выберите версию {release}, {bits}-разрядную.");
        var body = Ui.Text(T("Tokenul este conectat, dar Windows nu îl poate folosi încă." + which +
                " După instalare, scoate tokenul și conectează-l din nou.",
            "The token is connected, but Windows cannot use it yet." + which + " After installing, unplug the token and connect it again.",
            "Токен подключён, но Windows пока не может его использовать." + which + " После установки отключите токен и подключите его снова."),
            13, Ui.Muted);
        body.Margin = new Thickness(0, 4, 12, 0);
        var download = Ui.Button(T("Descarcă driverul", "Download the driver", "Скачать драйвер"), () =>
        {
            try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(SafeNetDriver.Downloads) { UseShellExecute = true }); }
            catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException) { }
        }, primary: true);
        download.ToolTip = SafeNetDriver.Downloads;
        AutomationProperties.SetAutomationId(download, "SafeNetDriverDownload");
        var notice = Ui.Card(Ui.Row(new StackPanel { Children = { title, body } }, download));
        notice.Margin = new Thickness(0, 12, 0, 4);
        notice.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(notice, "SafeNetDriverNotice");
        return notice;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _invalidateIdentity?.Invoke();
        _readerRefresh?.Cancel();
        _owner.IsVisibleChanged -= OwnerVisibilityChanged;
        _announcedPhone = null;
        _timer.Stop();
        _timer.Tick -= Poll;
        Cancel();
        Phone?.Dispose();
    }

    public void Cancel()
    {
        if (!_running) return;
        _cancelled = true;
        _stop?.Cancel();
        _batch?.Dispose();
        _action.IsEnabled = false;
        _progress.Text = T("Se oprește după documentul curent…", "Stopping after this document…", "Остановка после текущего документа…");
    }

    public void ClearCards()
    {
        _service.PinVault?.ClearTrust();
        _readerRefresh?.Cancel();
        _refreshRequested = false;
        _present.Clear();
        _presence.Clear();
        Cancel();
        _scanning = false;
        _readerState = Get("Status_NoReader");
        if (UsesPhone) _wallet.Update([], _readerState, busy: true);
        else ShowReaderCards([]);
        SignerChanged?.Invoke();
        UpdateStatus();
    }

    // The sign carousel can display saved public data, but Selected (including
    // for settings, PIN changes, file protection and MCP) is strictly live.
    private void ShowReaderCards(IReadOnlyList<LegacyCertificate> connected) =>
        _wallet.Update(connected, _readerState, saved: _preview ? [] : _cards.SavedCards());

    internal void WatchIdentity(Action? invalidate)
    {
        _invalidateIdentity = invalidate;
        _timer.Interval = invalidate == null ? TimeSpan.FromSeconds(2) : TimeSpan.FromMilliseconds(500);
    }

    internal int? SelectedReaderEvent(LegacyCertificate selected)
    {
        if (_disposed || !ReferenceEquals(Selected, selected)) return null;
        foreach (var state in _presence)
            if (state.Present && state.Name == selected.Reader) return state.EventCount;
        return null;
    }

    // A fresh, non-connecting snapshot before chip access and before revealing
    // personal data. Nothing is published on a failed or ambiguous status check.
    internal async Task<bool> ConfirmReaderAsync(LegacyCertificate selected, int expected, CancellationToken token)
    {
        if (SelectedReaderEvent(selected) != expected || token.IsCancellationRequested) return false;
        try
        {
            var states = await Task.Run(_readers, token);
            return !token.IsCancellationRequested && SelectedReaderEvent(selected) == expected &&
                states.SingleOrDefault(r => r.Name == selected.Reader) is { CardPresent: true } state &&
                state.EventCount == expected;
        }
        catch (Exception) { return false; }
    }

    // Always watch the PC/SC event count, independently of the optional launch
    // companion. A failed read occupies its slot until removal, replacement or
    // an explicit reread. A mute-state change alone never triggers another read.
    public async Task RefreshReadersAsync(bool force = true)
    {
        if (_disposed || _running || UsesPhone) return;
        // An explicit refresh ends the old view immediately, even if a poll is
        // still in flight and the next selection has exactly the same DER.
        if (force) _invalidateIdentity?.Invoke();
        if (_polling) { _refreshRequested |= force; return; }
        _polling = true;
        // Cancel queued discovery independently of a signing batch. PC/SC calls already
        // in progress must finish, so also reject their stale results after each await.
        using var refresh = new CancellationTokenSource();
        _readerRefresh = refresh;
        var changed = false;
        bool Stale() => _disposed || _running || refresh.IsCancellationRequested;
        try
        {
            var readers = await Task.Run(_readers, refresh.Token);
            if (Stale()) return;
            var unseen = _unseen.Waiting;
            _unseen.Update(readers);
            if (unseen != _unseen.Waiting) Arrange();
            var presence = new HashSet<(string Name, bool Present, int EventCount)>(
                readers.Select(r => (r.Name, r.CardPresent, r.EventCount)));
            var presenceChanged = !_presence.SetEquals(presence);
            var replaced = _presence.Where(old => old.Present && !presence.Contains(old))
                .Select(old => old.Name).ToArray();
            _presence = presence;
            if (force || presenceChanged) _service.PinVault?.ClearTrust();
            var active = readers.Where(r => r.CardPresent).Select(r => r.Name)
                .Distinct(StringComparer.Ordinal).ToArray();
            var empty = Get(readers.Count == 0 ? "Status_NoReader" : "Status_Empty");
            if (!force && replaced.Length == 0 && active.Length == _present.Count && active.All(_present.ContainsKey) &&
                (active.Length != 0 || empty == _readerState))
            {
                // An empty reader may have appeared or disappeared. Invalidate
                // outstanding offers without reading any occupied slot again.
                if (presenceChanged) SignerChanged?.Invoke();
                return;
            }

            changed = true;
            static (string, string, TokenFamily?, bool) Identity(LegacyCertificate card) =>
                (card.Reader, card.Sha256, card.Family, card.UsesSignaturePin);
            var previous = new HashSet<(string, string, TokenFamily?, bool)>(
                _present.Values.SelectMany(items => items).Select(Identity));
            if (force) _present.Clear();
            foreach (var reader in replaced) _present.Remove(reader);
            foreach (var removed in _present.Keys.Except(active, StringComparer.Ordinal).ToArray()) _present.Remove(removed);
            _scanning = true;
            _readerState = Get("Status_Reading");
            // Also cover a dialog opened while the status call was pending.
            _invalidateIdentity?.Invoke();
            _wallet.Update([], _readerState, true);
            if (presenceChanged) SignerChanged?.Invoke();
            UpdateStatus();
            string? failure = null;
            foreach (var reader in active)
            {
                if (_present.ContainsKey(reader)) continue;
                _present[reader] = [];
                try
                {
                    var choices = await Task.Run(() => _service.Certificates(reader), refresh.Token);
                    if (Stale()) return;
                    _present[reader] = choices;
                }
                catch (Exception error)
                {
                    if (Stale()) return;
                    failure ??= Message(error);
                }
            }
            var cards = active.SelectMany(name => _present[name]).ToArray();
            _readerState = active.Length == 0 ? empty : cards.Length == 0 ? Get("Wallet_MuteTitle") : Get("Status_Ready");
            ShowReaderCards(cards);
            if (!previous.SetEquals(cards.Select(Identity))) SignerChanged?.Invoke();
            if (failure != null) _notify(failure);
        }
        catch (Exception)
        {
            if (Stale()) return;
            // Failure to list readers is not evidence that the card has been removed.
            changed = true;
            _service.PinVault?.ClearTrust();
            var hadReaders = _presence.Count != 0 || Selected != null;
            _presence.Clear();
            foreach (var key in _present.Keys.ToArray()) _present[key] = [];
            _readerState = Get("Wallet_MuteTitle");
            ShowReaderCards([]);
            if (hadReaders) SignerChanged?.Invoke();
        }
        finally
        {
            _readerRefresh = null;
            _polling = false;
            if (!Stale() && changed)
            {
                _scanning = false;
                UpdateStatus();
            }
            if (_refreshRequested)
            {
                _refreshRequested = false;
                _ = RefreshReadersAsync();
            }
        }
    }

    private void UpdateStatus()
    {
        if (_running || _disposed) return;
        var card = Selected;
        var details = UsesPhone ? Phone?.Current : card?.Details;
        var signer = details?.ExportDer();
        if (signer == null ? _signer != null : _signer == null || !signer.SequenceEqual(_signer))
        {
            _signer = signer;
            if (_files.Any(row => row.Reports is { Count: > 0 })) { RenderQueue(); return; } // comes back here
        }
        var issue = details == null ? null : CardDetailsView.ValidityIssue(details);
        var previewing = !UsesPhone && _wallet.SavedPreview != null;
        var state = previewing ? Get("HomeCardInsert") : issue ??
            (UsesPhone ? (_phoneWanted ? Phone?.Status ?? Get("phone_settings_none") : Get("phone_source_phone")) :
            card != null ? Get(card.Family != null ? "Wallet_StatusReady" : "Status_Ready") :
            _readerState == Get("Status_Ready") ? Get("Token_ChooseCertificate") : _readerState);
        _status(state);
        _insert.Visibility = previewing ? Visibility.Visible : Visibility.Collapsed;
        Footer.Visibility = _files.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        _bar.Visibility = Visibility.Collapsed;
        _progress.Foreground = issue != null ? Ui.Danger : details != null ? Ui.Success : Ui.Muted;
        _progress.Text = state;
        _action.Content = _files.Count < 2 ? Get("Action_Sign") : Format("Sign_ButtonCount", _files.Count);
        _action.IsEnabled = !_scanning && details != null && issue == null && _files.Count != 0;
    }

    internal Action? ShowDocuments { get; set; }

    public void Choose()
    {
        if (_running || _disposed) return;
        var picker = new OpenFileDialog
        {
            Multiselect = true, CheckFileExists = true, AddExtension = false, RestoreDirectory = true,
            Filter = T("Toate fișierele", "All files", "Все файлы") + "|*.*|PDF|*.pdf"
        };
        try { if (picker.ShowDialog(_owner) == true) AddDocuments(picker.FileNames); }
        catch (Exception) { _notify(FileError()); }
    }

    // The queue holds only paths and editor options. A shell rebuild may also
    // retain a public eID preference, never a live reader or an approval.
    public IReadOnlyList<LegacyBatchItem> CaptureQueue() =>
        Array.AsReadOnly(_files.Select(row => new LegacyBatchItem(row.Path, row.Options)).ToArray());

    public void RestoreQueue(IReadOnlyList<LegacyBatchItem> items)
    {
        if (_running || _disposed) return;
        _files.Clear();
        AddRows(items.Select(item => (item.Path, (LegacySigningOptions?)item.Options)));
    }

    public void SettingsChanged()
    {
        if (_disposed || _running) return;
        // Set the default first so the selector event leaves queued overrides intact.
        _packaging = _preferences.EnvelopingXml ? XadesPackaging.Enveloping : XadesPackaging.Detached;
        _xml.SelectedIndex = _packaging == XadesPackaging.Enveloping ? 1 : 0;
        RefreshOutputDirectory();
        if (!UsesPhone && !_scanning)
        {
            // Saving or forgetting in Settings needs no new card connection.
            var previous = Selected;
            ShowReaderCards(_present.Values.SelectMany(cards => cards).ToArray());
            if (!ReferenceEquals(previous, Selected)) SignerChanged?.Invoke();
            UpdateStatus();
        }
    }

    private void RefreshOutputDirectory()
    {
        string folder;
        try { folder = OutputDirectory(); }
        catch (Exception) { folder = _preferences.OutputDirectory; }
        _outputFolder.Text = CardDetailsView.Display(folder);
        _outputFolder.ToolTip = _outputFolder.Text;
        AutomationProperties.SetName(_outputFolder, _outputFolder.Text);
    }

    private sealed class FolderOwner(Window window) : Forms.IWin32Window
    {
        public IntPtr Handle => new WindowInteropHelper(window).Handle;
    }

    private void ChooseOutputDirectory()
    {
        if (_preview || _disposed || _running) return;
        try
        {
            using var picker = new Forms.FolderBrowserDialog
            {
                Description = T("Dosarul pentru documente semnate", "Signed documents folder",
                    "Папка для подписанных документов"),
                SelectedPath = _preferences.OutputDirectory, ShowNewFolderButton = true
            };
            if (picker.ShowDialog(new FolderOwner(_owner)) != Forms.DialogResult.OK) return;
            var folder = Path.GetFullPath(picker.SelectedPath);
            if (!LocalPath(folder) || !Directory.Exists(folder)) throw new IOException();
            var previous = _preferences.OutputDirectory;
            _preferences.OutputDirectory = folder;
            if (!_preferences.Save())
            {
                _preferences.OutputDirectory = previous;
                _notify(T("Nu am putut salva dosarul ales. Locația anterioară rămâne activă.",
                    "Could not save the chosen folder. The previous location remains active.",
                    "Не удалось сохранить выбранную папку. Используется прежнее расположение."));
            }
            RefreshOutputDirectory();
        }
        catch (Exception) { _notify(FileError()); }
    }

    public void AddDocuments(IEnumerable<string> paths) =>
        AddRows(paths.Select(path => (path, (LegacySigningOptions?)null)));

    private void AddRows(IEnumerable<(string Path, LegacySigningOptions? Options)> items)
    {
        if (_running || _disposed) return;
        var known = new HashSet<string>(_files.Select(row => row.Path), StringComparer.OrdinalIgnoreCase);
        foreach (var (input, options) in items)
        {
            try
            {
                var path = Path.GetFullPath(input);
                if (!LocalPath(path)) throw new IOException();
                if (_preview && (!string.Equals(Path.GetDirectoryName(path), OutputDirectory().TrimEnd('\\'), StringComparison.OrdinalIgnoreCase)
                    || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0))
                {
                    _notify(Get("demo_fixture_only"));
                    continue;
                }
                if (!known.Add(path)) continue;
                if (options != null && !_preview && !File.Exists(path))
                {
                    _files.Add(new Row(path, -1, options) { Error = FileError() });
                    continue;
                }
                var size = new FileInfo(path).Length;
                var format = IsPdf(path) ? LegacySignatureFormat.PadesT : LegacySignatureFormat.XadesT;
                _files.Add(new Row(path, size, options ?? Defaults(format)));
            }
            catch (Exception) { _notify(FileError()); }
        }
        RenderQueue();
        _viewport.ScrollToBottom();
    }

    private static bool LocalPath(string path) =>
        path.Length >= 3 && path[1] == ':' && path[2] == '\\' && path.IndexOf(':', 2) < 0;

    private static bool IsPdf(string path) => Path.GetExtension(path).Equals(".pdf", StringComparison.OrdinalIgnoreCase);

    private LegacySigningOptions Defaults(LegacySignatureFormat format)
    {
        if (format != LegacySignatureFormat.PadesT) return new(format, _packaging);
        var stamp = _preferences.VisibleStamp ? _preferences.NewStamp(_reason) : null;
        return new(format, _packaging, stamp, _reason);
    }

    private FrameworkElement Advanced()
    {
        var options = new StackPanel { Margin = new Thickness(8, 12, 8, 8) };
        options.Children.Add(Ui.Text(Get("SignPdfFormat.Text"), 13, Ui.Muted));
        var xml = _xml;
        xml.ItemsSource = new[] { Get("Packaging_Detached"), Get("Packaging_Enveloping") };
        xml.SelectedIndex = _packaging == XadesPackaging.Enveloping ? 1 : 0;
        xml.SelectionChanged += (_, _) =>
        {
            var selected = xml.SelectedIndex == 1 ? XadesPackaging.Enveloping : XadesPackaging.Detached;
            if (_running || _packaging == selected) return;
            _packaging = selected;
            foreach (var row in _files)
                row.Options = row.Options with { Packaging = _packaging };
            RenderQueue();
        };
        var reason = Ui.Selector(Get("Reason_Setting"));
        reason.ItemsSource = new[] { Get("Reason_Standard"), Get("Reason_Approved"), Get("Reason_Endorsed"), Get("Reason_Custom") };
        reason.SelectedIndex = 0;
        var custom = Ui.Field(Get("Reason_CustomField"));
        custom.Visibility = Visibility.Collapsed;
        custom.MaxLength = PdfSignatureReason.MaximumLength;
        custom.Margin = new Thickness(0, 8, 0, 0);
        void ReasonChanged()
        {
            if (_running) return;
            custom.Visibility = reason.SelectedIndex == 3 ? Visibility.Visible : Visibility.Collapsed;
            _reason = reason.SelectedIndex switch
            {
                1 => PdfSignatureReason.Approved, 2 => PdfSignatureReason.Endorsed,
                3 => PdfSignatureReason.Custom(custom.Text), _ => PdfSignatureReason.Standard
            };
            foreach (var row in _files.Where(f => f.Options.Format == LegacySignatureFormat.PadesT))
                row.Options = row.Options with { Reason = _reason,
                    Stamp = row.Options.Stamp is { } stamp ? stamp with { Reason = _reason } : null };
        }
        reason.SelectionChanged += (_, _) => ReasonChanged();
        custom.TextChanged += (_, _) => ReasonChanged();
        void Setting(string name, ComboBox box, string id)
        {
            var row = Ui.Row(Ui.Text(name), box);
            box.MinWidth = 152;
            row.Margin = new Thickness(0, 10, 0, 0);
            AutomationProperties.SetAutomationId(box, id);
            options.Children.Add(row);
        }
        Setting(Get("SignPackaging.Header"), xml, "PackagingButtons");
        Setting(Get("Reason_Setting") + " · PDF", reason, "SigningReason");
        options.Children.Add(custom);
        var algorithm = Ui.Text(Get("SignAlgorithm.Text"), 13, Ui.Muted);
        algorithm.Margin = new Thickness(0, 10, 0, 0);
        options.Children.Add(algorithm);
        var advanced = new Expander
        {
            Header = Ui.Text(Get("SignAdvanced.Header")), Foreground = Ui.Ink,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = options
        };
        AutomationProperties.SetAutomationId(advanced, "SignAdvanced");
        var frame = Ui.Card(advanced);
        frame.Margin = new Thickness(0, 16, 0, 0);
        return frame;
    }

    private async Task RefreshSignaturePreviews()
    {
        if (_preview || _disposed || _inspectingSignatures) return;
        _inspectingSignatures = true;
        var changed = false;
        try
        {
            foreach (var row in _files.ToArray())
            {
                if (_disposed) return;
                if (!string.Equals(Path.GetExtension(row.Path), ".pdf", StringComparison.OrdinalIgnoreCase)) continue;
                var version = PdfSignatureInspection.Version(row.Path);
                if (row.SignatureVersion == version) continue;
                row.Reports = null;
                row.ShowsAllSignatures = false;
                RenderQueue();
                IReadOnlyList<VerificationReport>? reports = null;
                // Finish this bounded read before starting another; late results are discarded below.
                // The signing operation's _stop token belongs to a different workflow.
                try { reports = await Task.Run(() => PdfSignatureInspection.InspectFile(row.Path), CancellationToken.None); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or CardException or ArgumentException or System.Security.Cryptography.CryptographicException) { }
                if (_disposed || !_files.Contains(row) || version != PdfSignatureInspection.Version(row.Path)) continue;
                row.SignatureVersion = version;
                row.Reports = reports;
                changed = true;
            }
        }
        finally { _inspectingSignatures = false; }
        if (changed && !_disposed) RenderQueue();
    }

    private void RenderQueue()
    {
        _ = RefreshSignaturePreviews();
        _queue.Children.Clear();
        foreach (var row in _files) _queue.Children.Add(FileRow(row));
        Arrange();
        UpdateStatus();
    }

    /// <summary>Everything is signed: only the result shows until it is cleared. A document that waits, or that failed
    /// and can be tried again, brings the card and the drop zone back.</summary>
    private void Arrange()
    {
        static Visibility When(bool shown) => shown ? Visibility.Visible : Visibility.Collapsed;
        var waiting = _files.Count != 0;
        var choosing = waiting || _outputs.Children.Count == 0;
        SourceBar.Visibility = _advanced.Visibility = When(choosing);
        _wallet.Visibility = _cardRow.Visibility = When(choosing && !UsesPhone);
        _phonePanel.Visibility = When(choosing && UsesPhone);
        _driver.Visibility = When(choosing && !UsesPhone && _driverMissing);
        _reinsert.Visibility = When(choosing && !UsesPhone && _unseen.Waiting);
        _viewport.Visibility = _compact.Visibility = When(waiting);
        _large.Visibility = When(choosing && !waiting);
    }

    private static string FormatName(LegacySignatureFormat format) => format switch
    {
        LegacySignatureFormat.PadesT => "PAdES-T", LegacySignatureFormat.XadesBes => "XAdES-BES",
        LegacySignatureFormat.XadesT => "XAdES-T", LegacySignatureFormat.XadesC => "XAdES-C",
        _ => throw new ArgumentOutOfRangeException(nameof(format))
    };

    private static string FormatLabel(LegacySignatureFormat format) => Get(format switch
    {
        LegacySignatureFormat.PadesT => "format_pdf", LegacySignatureFormat.XadesBes => "format_xml",
        LegacySignatureFormat.XadesT => "format_xml_time", _ => "format_xml_data"
    });

    private static string Summary(LegacySigningOptions options)
    {
        if (options.Format != LegacySignatureFormat.PadesT)
            return Get(options.Packaging == XadesPackaging.Enveloping ? "Packaging_Enveloping" : "Packaging_Detached");
        var stamp = options.Stamp;
        if (stamp == null) return Get("file_stamp_off");
        if (stamp.AllPages) return Get("file_stamp_all");
        if (stamp.OtherPages is { Count: > 0 }) return Format("File_StampPages", PdfStampPages.Text(stamp.StampedPages(0)));
        return $"{Get("file_stamp_page")} {stamp.Page + 1}";
    }

    private static TextBlock FileName(string path)
    {
        var name = Ui.Text("");
        name.Text = CardDetailsView.Display(Path.GetFileName(path));
        name.ToolTip = CardDetailsView.Display(path);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextWrapping = TextWrapping.NoWrap;
        return name;
    }

    private Border FileRow(Row row)
    {
        var name = FileName(row.Path);
        var size = Ui.Text(row.Size < 0 ? "" : row.Size < 1024 * 1024
            ? Format("File_SizeKB", Math.Max(1, row.Size / 1024))
            : Format("File_SizeMB", (row.Size / (1024.0 * 1024)).ToString("0.#")), 12, Ui.Muted);
        var chip = Ui.Chip(FormatLabel(row.Options.Format));
        chip.ToolTip = FormatName(row.Options.Format);
        var stamp = Ui.Chip(Summary(row.Options));
        stamp.Background = Ui.Pane;
        stamp.Margin = new Thickness(6, 0, 0, 0);
        var body = new StackPanel
        {
            Children =
            {
                Ui.Row(name, size),
                new WrapPanel { Margin = new Thickness(0, 5, 0, 0), Children = { chip, stamp } }
            }
        };
        if (row.Error.Length > 0)
        {
            var error = Ui.Text(row.Error, 13, Ui.Danger);
            error.Margin = new Thickness(0, 6, 0, 0);
            AutomationProperties.SetAutomationId(error, "SignFileError");
            body.Children.Add(error);
            if (row.Error == Get("Error_Network"))
            {
                var why = Ui.Button(Get("offline_help_action"), () => MessageBox.Show(_owner,
                    Get("offline_help_why") + "\n\n" + Get("offline_help_how"), Get("offline_help_title"),
                    MessageBoxButton.OK, MessageBoxImage.Information));
                why.HorizontalAlignment = HorizontalAlignment.Left;
                why.Margin = new Thickness(0, 8, 0, 0);
                AutomationProperties.SetAutomationId(why, "SignOfflineHelp");
                body.Children.Add(why);
            }
        }
        var icon = Ui.Icon("document", 18, Ui.Muted);
        icon.Margin = new Thickness(0, 0, 12, 0);
        var menu = Options(row);
        var more = Ui.IconButton("more", Get("file_options"), () => menu.IsOpen = true);
        menu.PlacementTarget = more;
        more.ContextMenu = menu;
        AutomationProperties.SetAutomationId(more, "SignFileOptions");
        AutomationProperties.SetName(more, Get("file_options") + " · " + name.Text);
        var content = new StackPanel { Children = { Ui.Row(new DockPanel { Children = { icon, body } }, more) } };
        // After the choices for the new signature, over the whole width of the row.
        if (row.Reports is { } reports)
            content.Children.Add(ExistingSignaturesView.Create(reports, _signer, row.ShowsAllSignatures,
                () => { row.ShowsAllSignatures = true; RenderQueue(); },
                index => ExistingSignaturesView.ShowDetails(_owner, row.Path, reports[index], index)));
        var frame = Ui.Card(content);
        frame.Padding = new Thickness(10);
        frame.Margin = new Thickness(0, 4, 0, 4);
        return frame;
    }

    private ContextMenu Options(Row row)
    {
        var menu = new ContextMenu { Background = Ui.Surface, Foreground = Ui.Ink, BorderBrush = Ui.Stroke,
            Placement = PlacementMode.Bottom };
        void Item(string label, string id, Action action, bool chosen = false)
        {
            var item = new MenuItem { Header = label, IsChecked = chosen };
            AutomationProperties.SetAutomationId(item, id);
            item.Click += (_, _) =>
            {
                if (_running || _disposed || !_files.Contains(row)) return;
                action();
                RenderQueue();
            };
            menu.Items.Add(item);
        }

        menu.Items.Add(new MenuItem { Header = Get("file_signing_type"), IsEnabled = false });
        int index = 0;
        foreach (var format in Enum.GetValues(typeof(LegacySignatureFormat)).Cast<LegacySignatureFormat>())
        {
            if (format == LegacySignatureFormat.PadesT && !IsPdf(row.Path)) continue;
            Item(FormatLabel(format) + " · " + FormatName(format), "SignFormat" + index++, () =>
            {
                if (row.Options.Format == format) return;
                row.Options = Defaults(format);
                row.Error = "";
            }, format == row.Options.Format);
        }
        menu.Items.Add(new Separator());
        var pdf = row.Options.Format == LegacySignatureFormat.PadesT;
        Item(Get(!pdf ? "file_options" : row.Options.Stamp == null ? "Stamp_Add" : "Stamp_Edit"),
            pdf ? "EditStamp" : "EditSigningFile", () =>
            {
                try
                {
                    if (DocumentOptionsWindow.Edit(_owner, row.Path, row.Options, _preferences) is { } edited)
                    {
                        row.Options = edited;
                        row.Error = "";
                    }
                }
                catch (Exception) { _notify(FileError()); }
            });
        menu.Items.Add(new Separator());
        Item(Get("file_remove"), "RemoveSigningFile", () => _files.Remove(row));
        return menu;
    }

    private void Output(string path)
    {
        // Keep the published path with this result. Later folder settings must not
        // redirect Open, Verify or Explorer to another file with the same name.
        var output = Path.GetFullPath(path);
        if (_results.Children.Count == 0)
        {
            var mark = Ui.Icon("success", 18, Ui.Success);
            mark.Margin = new Thickness(0, 0, 8, 0);
            var clear = Ui.IconButton("close", Get("results_clear"), ClearResults);
            AutomationProperties.SetAutomationId(clear, "SignClearResults");
            _results.Children.Add(Ui.Row(new DockPanel
                { Children = { mark, Ui.Text(Get("Sign_SignedFiles"), 15, Ui.Success, bold: true) } }, clear));
            _results.Children.Add(_outputs);
            var hint = Ui.Text(Get("results_hint"), 12, Ui.Muted);
            hint.VerticalAlignment = VerticalAlignment.Center;
            var documents = Ui.Button(Get("results_documents"), () => ShowDocuments?.Invoke());
            AutomationProperties.SetAutomationId(documents, "SignViewDocuments");
            var foot = Ui.Row(hint, documents);
            foot.Margin = new Thickness(0, 8, 0, 0);
            _results.Children.Add(foot);
            _resultsFrame.Visibility = Visibility.Visible;
        }

        var name = FileName(output);
        name.FontWeight = FontWeights.SemiBold;
        AutomationProperties.SetAutomationId(name, "SignedOutputName");
        var savedTo = Ui.Text("", 12, Ui.Muted);
        savedTo.Text = T("Salvat în: ", "Saved to: ", "Сохранено в: ") +
            CardDetailsView.Display(Path.GetDirectoryName(output) ?? output);
        savedTo.TextWrapping = TextWrapping.NoWrap;
        savedTo.TextTrimming = TextTrimming.CharacterEllipsis;
        savedTo.ToolTip = CardDetailsView.Display(output);
        AutomationProperties.SetAutomationId(savedTo, "SignedOutputFolder");
        var file = Ui.Button("", () => DocumentFileActions.Open(output, false, _notify));
        file.Background = System.Windows.Media.Brushes.Transparent;
        file.BorderThickness = file.Padding = new Thickness(0);
        file.HorizontalAlignment = file.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        file.Content = new StackPanel { Children = { name, savedTo } };
        file.ToolTip = CardDetailsView.Display(output);
        AutomationProperties.SetAutomationId(file, "SignedOutput");
        AutomationProperties.SetName(file, Get("file_open_document") + " · " + CardDetailsView.Display(output));
        // One line for each document. The name opens it; the rest is in the row's menu.
        var menu = new ContextMenu { Background = Ui.Surface, Foreground = Ui.Ink, BorderBrush = Ui.Stroke,
            Placement = PlacementMode.Bottom };
        void ResultAction(string title, string id, Action click)
        {
            var item = new MenuItem { Header = Get(title) };
            item.Click += (_, _) => click();
            AutomationProperties.SetAutomationId(item, id);
            AutomationProperties.SetName(item, Get(title) + " · " + CardDetailsView.Display(output));
            menu.Items.Add(item);
        }
        ResultAction("file_open_document", "SignedOutputOpen", () => DocumentFileActions.Open(output, false, _notify));
        ResultAction("Action_Verify", "SignedOutputVerify", () => { if (DocumentFileActions.Available(output, _notify)) _verify(output); });
        ResultAction("File_ShowInFolder", "SignedOutputReveal", () => DocumentFileActions.Open(output, true, _notify));
        var more = Ui.IconButton("more", Get("file_options"), () => menu.IsOpen = true);
        menu.PlacementTarget = more;
        more.ContextMenu = menu;
        AutomationProperties.SetAutomationId(more, "SignedOutputOptions");
        AutomationProperties.SetName(more, Get("file_options") + " · " + CardDetailsView.Display(Path.GetFileName(output)));
        var line = Ui.Row(file, more);
        line.Margin = new Thickness(0, 8, 0, 0);
        _outputs.Children.Add(line);
    }

    // Only the list on this page: the files and their entries under Documents stay.
    private void ClearResults()
    {
        _outputs.Children.Clear();
        _results.Children.Clear();
        _resultsFrame.Visibility = Visibility.Collapsed;
        Arrange();
    }

    private string OutputDirectory()
    {
        var folder = Path.GetFullPath(_preferences.OutputDirectory);
        if (!LocalPath(folder)) throw new IOException();
        if (_preview)
        {
            var temp = Path.GetFullPath(Path.GetTempPath()).TrimEnd('\\') + "\\";
            if (!folder.TrimEnd('\\').StartsWith(temp, StringComparison.OrdinalIgnoreCase) ||
                !Directory.Exists(folder) || (File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0)
                throw new IOException();
        }
        return folder;
    }

    private static string Destination(string directory, LegacyBatchItem item, ISet<string> inputs)
    {
        var stem = Path.GetFileNameWithoutExtension(item.Path) + "-semnat";
        var extension = item.Options.Format == LegacySignatureFormat.PadesT ? ".pdf" : ".xml";
        for (int n = 1; n <= 10000; n++)
        {
            var suffix = n == 1 ? "" : $" ({n})";
            var path = Path.Combine(directory, stem + suffix + extension);
            if (!inputs.Contains(path) && !File.Exists(path) && !Directory.Exists(path)) return path;
        }
        throw new IOException();
    }

    public async Task SubmitAsync()
    {
        if (_disposed || _running || _scanning || _files.Count == 0) return;
        var selected = Selected;
        var phone = CapturePhone();
        // Capture the live phone session once. A cached certificate or the reader
        // previously shown on the other tab can never approve this operation.
        if (UsesPhone && (phone == null || phone.Details.Sha256 != Phone?.Current?.Sha256))
        {
            _notify(Get("phone_error_connection"));
            return;
        }
        var certificate = phone?.Details ?? selected?.Details;
        if (certificate == null) return;
        if (CardDetailsView.ValidityIssue(certificate) is { } issue) { _notify(issue); UpdateStatus(); return; }
        var rows = _files.ToArray();
        using var stop = new CancellationTokenSource();
        _stop = stop;
        var previous = _service.Progress;
        _readerRefresh?.Cancel();
        _running = true;
        _cancelled = false;
        _busy(true);
        IsEnabled = false;
        _action.Content = Get("Action_Cancel");
        _action.IsEnabled = true;
        _chooseOutput.IsEnabled = false;
        _bar.Visibility = Visibility.Visible;
        _bar.IsIndeterminate = true;
        _progress.Foreground = Ui.Muted;
        var preparing = T("Se verifică fișierele…", "Checking files…", "Проверка файлов…");
        _progress.Text = preparing;
        _notify("");
        ClearResults();
        foreach (var row in rows) row.Error = "";
        RenderQueue();
        var completed = 0;
        var historySaved = true;
        var metadataSaved = true;
        string? stopped = null;
        try
        {
            var folder = OutputDirectory();
            var inputs = new HashSet<string>(rows.Select(row => row.Path), StringComparer.OrdinalIgnoreCase);
            // Bind every input before the first approval. Read one bounded file at a
            // time and retain only its digest. Equal names or contents in distinct
            // folders remain distinct queue rows, including after an earlier failure.
            var prepared = new List<(Row Source, LegacyBatchItem Item)>(rows.Length);
            for (var i = 0; i < rows.Length && !_cancelled && !_disposed; i++)
            {
                var row = rows[i];
                _progress.Text = $"{i + 1} / {rows.Length}   ·   {preparing}";
                try
                {
                    var digest = await Task.Run(() => LegacySigningService.InputSha256(row.Path), stop.Token);
                    if (_cancelled || _disposed) break;
                    prepared.Add((row, new LegacyBatchItem(row.Path, row.Options, digest)));
                }
                catch (Exception error)
                {
                    if (_cancelled || _disposed) break;
                    row.Error = Message(error);
                    historySaved &= _history.Record(row.Path, null, FormatName(row.Options.Format), "Eroare");
                    if (error is not (IOException or UnauthorizedAccessException or System.Security.SecurityException
                        or CardException { Kind: CardErrorKind.Format })) throw;
                }
            }
            if (!_cancelled && !_disposed && prepared.Count != rows.Length) RenderQueue();
            var itemsToSign = Array.AsReadOnly(prepared.Select(entry => entry.Item).ToArray());
            var phoneBatch = Guid.NewGuid().ToString("D");
            using var batch = _cancelled || _disposed || prepared.Count == 0 || selected == null ? null :
                new LegacyBatchConsent(selected, itemsToSign,
                    (cert, items) => Dispatcher.Invoke(() => _cancelled || _disposed ? null :
                        ApprovalWindow.Request(_owner, cert, items, folder,
                            vault: _preview ? null : _service.PinVault, cancellation: stop.Token, trustScope: "local:sign")),
                    _preview ? null : _service.PinVault);
            _batch = batch;
            if (!_cancelled && !_disposed && prepared.Count > 0) Directory.CreateDirectory(folder);
            for (var index = 0; index < itemsToSign.Count && batch?.IsEnded != true && !_cancelled && !_disposed; index++)
            {
                var i = index;
                var row = prepared[i].Source;
                var item = batch?.Items[i] ?? itemsToSign[i];
                SigningStep? lastStep = null;
                void Report(string message)
                {
                    if (_cancelled || _disposed) return;
                    _progress.Text = $"{i + 1} / {itemsToSign.Count}   ·   {message}";
                    _status(_progress.Text);
                }
                _service.Progress = step => Dispatcher.Invoke(() =>
                {
                    lastStep = step;
                    Report(Get("Step_" + step));
                });
                string output;
                try
                {
                    output = Destination(folder, item, inputs);
                    // Require this same digest on the held signing snapshot before
                    // opening the reader, requesting approval or releasing a cached PIN.
                    if (phone != null)
                    {
                        void Stage(PhoneSignerStage? stage)
                        {
                            if (stage != null) Dispatcher.Invoke(() => Report(PhoneController.Stage(stage, phone.Session.Announcement.Token)));
                        }
                        Report(Get("phone_stage_approval"));
                        await Task.Run(() => phone.SignFile(_service, itemsToSign, i, output, phoneBatch, Stage, stop.Token), stop.Token);
                    }
                    else if (batch != null && selected != null)
                        await Task.Run(() => _service.SignFile(item.Path, output, selected,
                            current => batch.Request(i, current), item.Options, expectedInputSha256: item.InputSha256,
                            cancellation: stop.Token), stop.Token);
                    else throw new InvalidOperationException();
                }
                catch (Exception error)
                {
                    if (error is CardException { Kind: CardErrorKind.Cancelled } or OperationCanceledException or
                        PhoneSignerException { Code: PhoneSignerFailureCode.Cancelled or PhoneSignerFailureCode.Declined })
                    {
                        _cancelled = true;
                        historySaved &= _history.Record(item.Path, null, FormatName(item.Options.Format), "Anulat");
                        break;
                    }
                    row.Error = lastStep == null && error is CardException { Kind: CardErrorKind.Format }
                        ? T("Fișierul s-a schimbat. Verifică documentul înainte de semnare.",
                            "The file changed. Review it before signing.",
                            "Файл изменился. Проверьте документ перед подписанием.")
                        : Message(error);
                    historySaved &= _history.Record(item.Path, null, FormatName(item.Options.Format), "Eroare");
                    if (phone != null || selected == null || batch == null)
                    {
                        // A phone approval covers one immutable, contiguous batch.
                        stopped = row.Error;
                        break;
                    }
                    // A transport can also throw IOException. Advance only for local file
                    // errors before connecting or after the card operation has completed.
                    var documentFailure = error is CardException { Kind: CardErrorKind.Format or CardErrorKind.Network } ||
                        ((error is IOException or UnauthorizedAccessException) && (lastStep is null or SigningStep.Writing));
                    if (selected.Family == null && documentFailure)
                    {
                        batch.Skip(i);
                        continue;
                    }
                    if (!documentFailure && !_disposed && _present.ContainsKey(selected.Reader))
                    {
                        _service.PinVault?.ClearTrust(selected);
                        // Invalidate this reader without treating it as a new insertion on the next poll.
                        _present[selected.Reader] = [];
                        var remaining = _present.Values.SelectMany(choices => choices).ToArray();
                        _readerState = Get(remaining.Length == 0 ? "Wallet_MuteTitle" : "Status_Ready");
                        ShowReaderCards(remaining);
                        SignerChanged?.Invoke();
                    }
                    stopped = row.Error;
                    break;
                }

                _files.Remove(row);
                completed++;
                historySaved &= _history.Record(item.Path, output, FormatName(item.Options.Format), "Semnat");
                if (!_preview && selected is { Family: null } && completed == 1) metadataSaved = _cards.Save(selected);
                if (!_disposed) Output(output);
            }
        }
        catch (Exception error) { stopped = Message(error); }
        finally
        {
            _batch?.Dispose();
            _batch = null;
            _stop = null;
            _service.Progress = previous;
            _running = false;
            if (!_disposed)
            {
                ApplyPhoneVisibility();
                _bar.IsIndeterminate = false;
                IsEnabled = true;
                _chooseOutput.IsEnabled = !_preview;
                _busy(false);
                RenderQueue();
            }
        }
        if (_disposed) return;
        // The box with the signed documents is the one confirmation. This line is for what went wrong.
        var summary = new List<string>();
        if (stopped != null) summary.Add(stopped);
        else if (_cancelled && _files.Count > 0) summary.Add(T("Semnare anulată.", "Signing cancelled.", "Подписание отменено."));
        else if (_files.Any(r => r.Error.Length > 0)) summary.Add(Get("Error_SignFailed"));
        if (!historySaved || !metadataSaved) summary.Add(T("Unele date locale nu au fost salvate.",
            "Some local records could not be saved.", "Не все локальные записи сохранены."));
        _notify(string.Join("  ·  ", summary));
        if (_files.Any(r => r.Error.Length > 0)) _viewport.BringIntoView();
        else if (completed > 0) _results.BringIntoView();
    }

    private static string FileError() => T("Verifică fișierul și accesul la dosarul de salvare.",
        "Check the file and access to the output folder.", "Проверьте файл и доступ к папке для сохранения.");

    // Only fixed, localized explanations leave the signing layer.
    private static string Message(Exception error) => error switch
    {
        PhoneSignerException { Code: PhoneSignerFailureCode.NoCard } => Get("phone_error_no_card"),
        PhoneSignerException { Code: PhoneSignerFailureCode.Busy } => Get("phone_error_busy"),
        PhoneSignerException { Code: PhoneSignerFailureCode.CardChanged } => Get("phone_error_card_changed"),
        PhoneSignerException { Code: PhoneSignerFailureCode.WrongPin, AttemptsLeft: int left } =>
            Get("Error_WrongPin") + " " + Format("Pin_Attempts", left),
        PhoneSignerException { Code: PhoneSignerFailureCode.WrongPin } => Get("Error_WrongPin"),
        PhoneSignerException { Code: PhoneSignerFailureCode.PinBlocked } blocked => Message(blocked.ToCardError()),
        PhoneSignerException { Code: PhoneSignerFailureCode.Unsupported } => Get("phone_error_update"),
        PhoneSignerException { Code: PhoneSignerFailureCode.ConnectionLost } => Get("phone_error_connection"),
        PhoneSignerException => Get("phone_error_card"),
        TimeoutException => Get("phone_error_timeout"),
        CardException { Kind: CardErrorKind.NoReader } => Get("Status_NoReader"),
        CardException { Kind: CardErrorKind.NoCard } => Get("Status_Empty"),
        CardException { Kind: CardErrorKind.UnsupportedToken } => Get("Error_UnsupportedToken"),
        CardException { Kind: CardErrorKind.CardChanged } => Get("Error_CardChanged"),
        CardException { Kind: CardErrorKind.WrongPin, RemainingAttempts: int n } =>
            Get("Error_WrongPin") + " " + Format("Pin_Attempts", n),
        CardException { Kind: CardErrorKind.WrongPin } => Get("Error_WrongPin"),
        CardException { Kind: CardErrorKind.TokenPinOutcomeUnknown } => Get("Token_MpassSacUnknown"),
        CardException { Kind: CardErrorKind.TokenPinAttemptsLow } => Get("Token_MpassSacPinAttemptsLow"),
        CardException { Kind: CardErrorKind.PinBlocked } => T("PIN blocat. Contactează emitentul.",
            "PIN blocked. Contact the issuer.", "PIN-код заблокирован. Свяжитесь с эмитентом."),
        CardException { Kind: CardErrorKind.InvalidPinFormat } => T("Verifică formatul PIN-ului.",
            "Check the PIN format.", "Проверьте формат PIN-кода."),
        CardException { Kind: CardErrorKind.CardStateStuck or CardErrorKind.SmOutOfSync } => Get("Error_CardStuck"),
        CardException { Kind: CardErrorKind.Network } => Get("Error_Network"),
        CardException { Kind: CardErrorKind.Format, Message: PdfSigningFailure.Encrypted } => Get("Error_PdfEncrypted"),
        CardException { Kind: CardErrorKind.Format, Message: PdfSigningFailure.Damaged } => Get("Error_PdfDamaged"),
        CardException { Kind: CardErrorKind.Format, Message: PdfSigningFailure.Emblem } => Get("Error_StampPicture"),
        CardException { Kind: CardErrorKind.Format } => Get("Error_SignFailed"),
        IOException or UnauthorizedAccessException => FileError(),
        _ => T("Operația s-a oprit. Verifică dispozitivul înainte de o nouă încercare.",
            "Operation stopped. Check the device before another attempt.",
            "Операция остановлена. Проверьте устройство перед следующей попыткой.")
    };
}
