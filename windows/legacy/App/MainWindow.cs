using System.ComponentModel;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using MoldSign.Core;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

internal sealed partial class MainWindow : Window
{
    [STAThread]
    private static void Main()
    {
        if (PdfRenderer.TryRunWorker(Environment.GetCommandLineArgs())) return;
        using var activation = ActivationHost.Start(Environment.GetCommandLineArgs());
        if (activation == null) return;
        var application = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var service = new LegacySigningService();
        var window = new MainWindow(service, WinSCardTransport.GetReaderStates, preview: false);
        application.MainWindow = window;
        activation.Listen(window.Dispatcher, window.HandleActivation);
        application.Startup += (_, _) => window.StartBackgroundFeatures();
        application.SessionEnding += (_, _) => window.EndSession();
        var atLogin = activation.Initial.Action == ActivationAction.Autostart;
        if (!atLogin) window.Loaded += (_, _) => window.HandleActivation(activation.Initial);
        // Run(window) always shows the window. For an explicit background start,
        // run just the dispatcher and let the notification icon show it on demand.
        if (atLogin && !window._preferences.ShowWindowAtLogin && window._tray?.Visible == true)
            application.Run();
        else application.Run(window);
    }

    private readonly LegacySigningService _service;
    private readonly Func<IReadOnlyList<ReaderStatus>> _readers;
    private readonly bool _preview;
    private readonly AppPreferences _preferences;
    private readonly DocumentHistory _history;
    private readonly LegacyCardStore _cards = new();
    private DesktopShell _shell = null!;
    private SigningPage _sign = null!;
    private VerificationPage _verify = null!;
    private BrowserPage _browser = null!;
    private SettingsPage _settings = null!;
    private Forms.NotifyIcon? _tray;
    private Drawing.Icon? _trayIcon;
    private LegacyBridgeHost? _bridge;
    private McpController? _mcp;
    private readonly Queue<ActivationRequest> _activations = new();
    private DispatcherTimer? _activationPump;
    private bool _sessionLocked, _resumeBridge;
    private CancellationTokenSource? _readerIdentity;
    private string? _externalOwner;
    private bool _externalPhone;
    private bool _busy, _approving, _quitting, _closed, _endingSession;

    // Only the separate offline harness injects a reader provider. Its settings, history,
    // bookmarks and card choices never come from the desktop user's stores.
    internal MainWindow(LegacySigningService service, Func<IReadOnlyList<SmartCardReaderInfo>> readers)
        : this(service, () => readers().Select(r => new ReaderStatus(r.Name, r.CardPresent)).ToArray(),
            preview: true) { }

    internal MainWindow(LegacySigningService service, Func<IReadOnlyList<ReaderStatus>> readers,
        AppPreferences preferences, DocumentHistory history)
        : this(service, readers, preview: true, preferences, history) { }

    private MainWindow(LegacySigningService service, Func<IReadOnlyList<ReaderStatus>> readers, bool preview,
        AppPreferences? previewPreferences = null, DocumentHistory? previewHistory = null)
    {
        _service = service;
        _readers = readers;
        _preview = preview;
        _preferences = preview ? previewPreferences ?? new AppPreferences() : AppPreferences.Load();
        _history = preview ? previewHistory ?? DocumentHistory.InMemory() : new DocumentHistory();
        if (!preview)
        {
            _service.PinVault ??= new LegacyPinVault();
            _service.PinVault.SaveFailed += PinSaveFailed;
        }
        _service.NativeTokensEnabled = _preferences.NativeTokensEnabled;
        _service.ExperimentalTokens = _preferences.ExperimentalTokens;
        _service.SafeNetClientEnabled = _preferences.ExperimentalTokens && _preferences.SafeNetClient;
        _service.SafeNetMpassEnabled = _preferences.NativeSafeNetMpass;
        _service.CryptoMateClientEnabled = _preferences.ExperimentalTokens && _preferences.CryptoMateClient;
        Title = "eSemnBun";
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        var work = SystemParameters.WorkArea;
        MinWidth = Math.Min(860, work.Width);
        MinHeight = Math.Min(580, work.Height);
        Width = Math.Min(1100, work.Width);
        Height = Math.Min(720, work.Height);
        FontFamily = new FontFamily("Segoe UI");
        FontSize = 14;
        UseLayoutRounding = true;
        BuildShell();
        if (!preview)
        {
            CreateTray();
            _mcp = new McpController(this, _service, _preferences, () => _sign.Selected,
                () => _sign.UsesPhone, () => _sign.CapturePhone(), BeginExternalReview, EndExternalReview, Notify);
            SystemEvents.SessionSwitch += SessionChanged;
        }
        Loaded += async (_, _) => await _sign.RefreshReadersAsync();
        if (!preview && !_preferences.FirstRunDone) ContentRendered += AskFirstRun;
        PreviewKeyDown += Shortcut;
        Closing += OnClosingWindow;
        Closed += (_, _) =>
        {
            _closed = true;
            if (!_preview) SystemEvents.SessionSwitch -= SessionChanged;
            _activationPump?.Stop();
            _activations.Clear();
            _mcp?.Dispose();
            _bridge?.Dispose();
            _sign.Dispose();
            if (!_preview && _service.PinVault is { } vault)
            {
                vault.SaveFailed -= PinSaveFailed;
                vault.Dispose();
            }
            DisposeTray();
        };
    }

    internal void SetDocument(string path)
    {
        if (_preview) _preferences.OutputDirectory = Path.GetDirectoryName(Path.GetFullPath(path))!;
        _sign.AddDocuments([path]);
    }

    private void BuildShell()
    {
        TextCatalog.Use(_preferences.Language);
        Ui.ApplyTheme(_preferences.Theme switch { "light" => false, "dark" => true, _ => null });
        Background = Ui.Pane;
        Foreground = Ui.Ink;
        _shell = new DesktopShell();
        _verify = new VerificationPage(Verified);
        _browser = new BrowserPage(Notify, EnsureBridge, _preview, () => _bridge?.IsRunning == true && _bridge.HasTls,
            () => EnsureBridge(asked: true));
        _sign = new SigningPage(this, _service, _readers, _preferences, _history, _cards, _preview,
            Notify, Status, SetBusy, VerifyFile, ShowSelectedCard);
        _sign.ShowSavedCard = details => ShowCard(details, false);
        _sign.ManagePin = ManagePin;
        _sign.ShowDocuments = () => _shell.Navigate("documents");
        _sign.TokenSettingsRequested = () => { _shell.Navigate("settings"); _settings.ShowUsbTokenPins(); };
        _sign.TokenPinRequested = TokenPinAction;
        _sign.SignerChanged += SignerChanged;
        _settings = new SettingsPage(_preferences, _service, _cards, () => _sign.Selected,
            Notify, AppearanceChanged, ShowCard, _preview)
        {
            TokenSettingsChanged = _sign.ClearCards,
            ManagePin = ManagePin,
            ConnectedCards = () => _sign.ConnectedCards,
            ChangeSavedPin = entry => ChangeSavedPin(entry.Account),
            ManageTokenPin = card => { if (_sign.Select(card)) ManagePin(card); },
            BridgeActive = () => _bridge?.IsRunning == true && _bridge.HasTls,
            BridgeHost = () => _bridge,
            StartBridge = () => EnsureBridge(),
            StopBridge = TurnOffBridge,
            PhoneSettings = () => _sign.ShowPhoneSettings(),
            McpSettings = () => _mcp?.ShowSettings(),
            PinVault = _service.PinVault
        };
        _shell.AddPage("sign", Get("NavSign.Content"), _sign, _sign.Footer, _sign.SourceBar);
        _shell.AddPage("verify", Get("NavVerify.Content"), _verify);
        _shell.AddPage("documents", Get("NavActivity.Content"), new DocumentsPage(_history, VerifyFile,
            path => FileProtectionWindow.Show(this, path, _service, () => _sign.Selected)));
        _shell.AddPage("browser", Get("ui_browser"), _browser);
        _shell.AddPage("settings", Get("SettingsPageTitle.Text"), _settings);
        _shell.Navigated += page =>
        {
            if (page == "settings") _settings.Refresh();
            if (page == "sign") _sign.SettingsChanged();
        };
        Content = _shell;
    }

    private void AppearanceChanged()
    {
        var queue = _sign.CaptureQueue();
        var choice = _sign.SavedChoice;
        var phone = _sign.UsesPhone;
        _sign.Dispose();
        BuildShell();
        _sign.RestoreQueue(queue);
        _sign.SavedChoice = choice;
        _sign.UsePhone(phone);
        _shell.Navigate("settings");
        _settings.ShowGeneral();
        if (_tray != null) UpdateTrayMenu();
        if (!_preview) ShellActions.InstallJumpList();
        _ = _sign.RefreshReadersAsync();
    }

    private void Notify(string message) => _shell.ShowMessage(message);

    private void PinSaveFailed()
    {
        try
        {
            if (!Dispatcher.HasShutdownStarted) Dispatcher.BeginInvoke(new Action(() =>
            {
                if (!_closed) Notify(T("PIN-ul nu a putut fi salvat pentru acest cont Windows.",
                    "The PIN could not be saved for this Windows account.",
                    "Не удалось сохранить PIN-код для этой учётной записи Windows."));
            }));
        }
        catch (InvalidOperationException) { }
    }

    private void Status(string text) =>
        _shell.SetStatus(text, text == Get("Status_Ready") || text == Get("Wallet_StatusReady") ? Ui.Success : Ui.Muted);

    private void SetBusy(bool busy)
    {
        _busy = busy;
        _shell.SetBusy(busy);
        if (_quitting && !_endingSession && !_closed && !busy) Dispatcher.BeginInvoke(new Action(Close));
    }

    private void StartBackgroundFeatures()
    {
        if (_preview || _closed || _quitting) return;
        ShellActions.InstallJumpList();
        _mcp?.Start();
        // On unless the person turned it off. The Browser page says so when it could not start.
        if (_preferences.BrowserService) EnsureBridge(asked: true, quiet: true);
        if (_preferences.OpenOnCard && BackgroundCardMonitor.Registered)
            // This independent login companion survives the main window. A card-details
            // dialog's cancellation must not abort its bounded startup handshake.
            _ = Task.Run(BackgroundCardMonitor.Start, CancellationToken.None);
    }

    private void SignerChanged()
    {
        _service.PinVault?.ClearTrust();
        if (_shell.Current == "settings" && !_busy) _settings.RefreshCard();
        if (_bridge == null || _preview) return;
        _bridge.PhoneSource = _sign.UsesPhone
            ? () => Dispatcher.HasShutdownStarted ? null : Dispatcher.Invoke(() => _sign.CapturePhone())
            : null;
    }

    private bool BeginExternalReview() => BeginExternalReview("mcp");

    private bool BeginExternalReview(string source) => !_preview && TryAcquireReview(source);

    private bool TryAcquireReview(string source)
    {
        if (_sessionLocked || _quitting || _closed || _busy || _approving ||
            _externalOwner != null || !IsEnabled || OwnedWindows.Count != 0 || ComponentDispatcher.IsThreadModal)
            return false;
        Reveal();
        _externalOwner = source;
        _sign.Footer.IsEnabled = false;
        _externalPhone = _sign.UsesPhone;
        if (_externalPhone) _sign.SetPhoneRequestActive(true);
        SetBusy(true);
        return true;
    }

    private void EndExternalReview()
    {
        if (_externalOwner == null) return;
        if (_externalPhone) _sign.SetPhoneRequestActive(false);
        _externalPhone = false;
        _externalOwner = null;
        _sign.Footer.IsEnabled = true;
        SetBusy(false);
    }

    private void AskFirstRun(object? sender, EventArgs e)
    {
        ContentRendered -= AskFirstRun;
        if (!_closed && !_quitting && !_sessionLocked && !_busy && !_approving && OwnedWindows.Count == 0)
            FirstRunWindow.Show(this, _preferences);
    }

    private void HandleActivation(ActivationRequest request)
    {
        if (!_preview) DispatchActivation(request);
    }

    private void DispatchActivation(ActivationRequest request)
    {
        if (_closed || _quitting || request.Action == ActivationAction.Autostart) return;
        if (request.Action == ActivationAction.Card)
        {
            // The optional companion reports an insertion without a reader name.
            // Clear a sensitive modal before considering whether to reveal the app.
            if (_readerIdentity != null)
            {
                _readerIdentity.Cancel();
                _ = _sign.RefreshReadersAsync(false);
                return;
            }
            if (_preferences.OpenOnCard && !_sessionLocked && !_busy && !_approving && OwnedWindows.Count == 0)
                Reveal("sign");
            return;
        }
        if (_activations.Count >= 16) return;
        _activations.Enqueue(request);
        _activationPump ??= new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Background,
            (_, _) => DrainActivations(), Dispatcher);
        _activationPump.Start();
        DrainActivations();
    }

    private void DrainActivations()
    {
        if (_closed || _quitting) { _activations.Clear(); _activationPump?.Stop(); return; }
        if (_sessionLocked || _busy || _approving || !IsEnabled || OwnedWindows.Count != 0 ||
            ComponentDispatcher.IsThreadModal) return;
        while (_activations.Count > 0)
        {
            var request = _activations.Dequeue();
            var page = request.Action switch
            {
                ActivationAction.Sign => "sign", ActivationAction.Verify => "verify",
                ActivationAction.Documents => "documents", ActivationAction.Browser => "browser",
                ActivationAction.Settings => "settings", _ => null
            };
            Reveal(page);
            if (request.Action == ActivationAction.Sign && request.Files.Count != 0) _sign.AddDocuments(request.Files.ToArray());
            else if (request.Action == ActivationAction.Verify && request.Files.Count != 0) _verify.OpenFiles(request.Files.ToArray());
        }
        _activationPump?.Stop();
    }

    private void SessionChanged(object sender, SessionSwitchEventArgs args)
    {
        if (Dispatcher.HasShutdownStarted) return;
        Dispatcher.BeginInvoke(new Action(() =>
        {
            if (_closed || _quitting) return;
            if (args.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.SessionLogoff or
                SessionSwitchReason.ConsoleDisconnect or SessionSwitchReason.RemoteDisconnect)
            {
                _sessionLocked = true;
                _readerIdentity?.Cancel();
                _service.PinVault?.ClearTrust();
                _sign.Cancel();
                _resumeBridge = _bridge?.IsRunning == true;
                _bridge?.Stop();
                _browser.RefreshConnection();
                _mcp?.Stop();
            }
            else if (args.Reason is SessionSwitchReason.SessionUnlock or SessionSwitchReason.SessionLogon or
                SessionSwitchReason.ConsoleConnect or SessionSwitchReason.RemoteConnect)
            {
                _sessionLocked = false;
                _mcp?.Start();
                if (_resumeBridge) { _resumeBridge = false; EnsureBridge(asked: true, quiet: true); }
                DrainActivations();
            }
        }));
    }

    private void VerifyFile(string path)
    {
        if (_busy) return;
        _shell.Navigate("verify");
        _verify.OpenFiles([path]);
    }

    private void Verified(string path, IReadOnlyList<VerificationReport> reports)
    {
        var incomplete = reports.Any(report => report.VerificationIncomplete) &&
            !reports.Any(report => !report.VerificationIncomplete && report.Verdict == Verdict.Invalid);
        var outcome = incomplete ? "Nedeterminat" : Validator.OverallVerdict(reports) switch
        {
            Verdict.Valid => "Valid",
            Verdict.Invalid => "Invalid",
            Verdict.Indeterminate => "Nedeterminat",
            _ => "Fără semnături"
        };
        var format = Path.GetExtension(path).Equals(".pdf", StringComparison.OrdinalIgnoreCase) ? "PDF" : "XML";
        if (!_history.Record(path, null, format, outcome))
            Notify(T("Verificarea nu a putut fi adăugată în istoric.", "Could not save verification history.",
                "Не удалось сохранить результат проверки в истории."));
    }

    private void ShowSelectedCard(LegacyCertificate selected)
    {
        if (_sessionLocked || _busy || _approving || _quitting || _closed || _readerIdentity != null ||
            !ReferenceEquals(selected, _sign.Selected)) return;
        if (_preview || !LegacySigningService.CanReadIdentityDocument(selected))
        {
            ShowCard(selected.Details, true);
            return;
        }

        using var lifetime = new CancellationTokenSource();
        _readerIdentity = lifetime;
        var managePin = false;
        try { CardIdentityWindow.Show(this, _service, _sign, selected, lifetime.Token, () => managePin = true); }
        finally { _readerIdentity = null; }
        if (managePin && !lifetime.IsCancellationRequested) ManagePin(selected);
    }

    private void TokenPinAction(LegacyCertificate token, MoldSign.Desktop.TokenPinAction action)
    {
        switch (action)
        {
            case MoldSign.Desktop.TokenPinAction.Change:
                ManagePin(token);
                break;
            case MoldSign.Desktop.TokenPinAction.ChangeSaved:
                ChangeSavedPin(LegacyPinVault.Account(token));
                break;
            case MoldSign.Desktop.TokenPinAction.Save:
                // Never saved unverified: the next approval has the choice ticked, and a verified signature saves it.
                ApprovalWindow.OfferToRemember(token);
                MessageBox.Show(this, Get("Token_SaveExplain"), "eSemnBun", MessageBoxButton.OK, MessageBoxImage.Information);
                break;
            case MoldSign.Desktop.TokenPinAction.Delete:
                if (_service.PinVault is not { } vault || MessageBox.Show(this, CardDetailsView.Display(token.SigningHolder) + "\n" +
                        TokenHeader.Product(token.Family) + " · " + Get(token.UsesSignaturePin ? "Token_SignaturePin" : "Token_UserPin") +
                        "\n\n" + Get("card_remove_pin_question"), "eSemnBun", MessageBoxButton.YesNo, MessageBoxImage.Question,
                        MessageBoxResult.No) != MessageBoxResult.Yes) return;
                if (!vault.Forget(token)) Notify(Get("Error_Generic"));
                break;
            case MoldSign.Desktop.TokenPinAction.Help:
                if (TokenPinHelpWindow.Show(this, token)) _sign.TokenSettingsRequested?.Invoke();
                break;
        }
    }

    private void ManagePin(LegacyCertificate selected)
    {
        if (_preview || _busy || _approving || _quitting || _closed || _sessionLocked ||
            _readerIdentity != null || _sign.UsesPhone || !ReferenceEquals(selected, _sign.Selected) ||
            !(LegacySigningService.CanManagePin(selected) || LegacySigningService.CanManageTokenPin(selected))) return;
        using var lifetime = new CancellationTokenSource();
        _readerIdentity = lifetime;
        SetBusy(true);
        try
        {
            if (selected.Family == null) ChangePinWindow.Show(this, _service, _sign, selected, lifetime.Token);
            else ChangePinWindow.ShowToken(this, _service, _sign, selected, lifetime.Token);
        }
        finally
        {
            _readerIdentity = null;
            SetBusy(false);
            if (_shell.Current == "settings") _settings.RefreshCard();
        }
    }

    /// <summary>Only the PIN kept on this computer: no reader is opened. The window owns the form, not the list it came from.</summary>
    private void ChangeSavedPin(string account)
    {
        bool Ready() => !_preview && !_approving && !_quitting && !_closed && !_sessionLocked;
        if (!Ready() || _busy || _readerIdentity != null || _service.PinVault is not { } vault) return;
        var entry = vault.SavedPins().FirstOrDefault(saved => saved.Account == account);
        if (entry?.Certificate == null || vault.BeginReplacement(account, Ready) is not { } change) return;
        using var lifetime = new CancellationTokenSource();
        _readerIdentity = lifetime;
        SetBusy(true);
        try
        {
            if (SavedPinWindow.Show(this, change, entry.Certificate, lifetime.Token) == MoldSign.Desktop.SavedPinOutcome.Withdrawn)
                Notify(Get("card_pin_save_failed"));
        }
        finally
        {
            _readerIdentity = null;
            SetBusy(false);
            if (_shell.Current == "settings") _settings.RefreshCard();
        }
    }

    private void ShowCard(LegacyCardDetails details, bool connected)
    {
        var dialog = new Window
        {
            Owner = this, Title = Get("cert_label_certificate_details"), ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = Ui.Canvas,
            Foreground = Ui.Ink, FontFamily = FontFamily, FontSize = FontSize, UseLayoutRounding = true,
            Width = Math.Min(640, ActualWidth), Height = Math.Min(580, ActualHeight)
        };
        AutomationProperties.SetAutomationId(dialog, "CardDetailsDialog");
        var close = Ui.Button(T("Închide", "Close", "Закрыть"), dialog.Close);
        close.IsCancel = true;
        close.HorizontalAlignment = HorizontalAlignment.Right;
        close.Margin = new Thickness(0, 12, 0, 0);
        DockPanel.SetDock(close, Dock.Bottom);
        var fields = new ScrollViewer
        {
            Content = new CardDetailsView(details, connected),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        dialog.Content = new DockPanel { Margin = new Thickness(20), Children = { close, fields } };
        dialog.ShowDialog();
    }

    private bool EnsureBridge() => EnsureBridge(asked: false);

    /// <param name="asked">The person pressed Start: no second question.</param>
    /// <param name="quiet">The app starts it by itself, so nothing is announced and the saved choice stays.</param>
    private bool EnsureBridge(bool asked, bool quiet = false)
    {
        if (_preview || _quitting || _busy || _closed) return false;
        if (_bridge?.IsRunning == true && _bridge.HasTls) return true;
        if (!asked && _shell.Current == "browser" &&
            MessageBox.Show(this, Get("browser_start_service"), Get("BridgeLabel.Text"),
                MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes)
            return false;
        try
        {
            _bridge ??= new LegacyBridgeHost(_service, ApproveBrowser);
            _bridge.ApproveCancellable = ApproveBrowser;
            _bridge.ApproveMpassSacCancellable = ApproveBrowser;
            _bridge.StampsWanted = () => _preferences.BrowserStamps;
            _bridge.PlaceStamp = PlaceBrowserStamp;
            _bridge.ApprovePhone = ApprovePhone;
            _bridge.ApprovePhoneCancellable = ApprovePhone;
            _bridge.TryBeginRequest = () => !Dispatcher.HasShutdownStarted &&
                Dispatcher.Invoke(() => BeginExternalReview("browser"));
            _bridge.EndRequest = () =>
            {
                if (!Dispatcher.HasShutdownStarted) Dispatcher.Invoke(EndExternalReview);
            };
            SignerChanged();
            _bridge.Start();
            if (!_bridge.IsRunning || !_bridge.HasTls) throw new InvalidDataException();
            if (!quiet)
            {
                _shell.ShowMessage(Get("Bridge_On"), Ui.Success);
                RememberBridge(true);
            }
            _browser.RefreshConnection();
            if (_tray != null) UpdateTrayMenu();
            if (_shell.Current == "settings") _settings.Refresh();
            return true;
        }
        catch (Exception error)
        {
            StopBridge();
            if (quiet) return false;
            var message = error switch
            {
                InvalidDataException => T("Identitatea HTTPS lipsește, este invalidă sau a expirat. Conexiunea browser este oprită.",
                    "The HTTPS identity is missing, invalid or expired. The browser connection is off.",
                    "Сертификат HTTPS отсутствует, недействителен или просрочен. Подключение браузера отключено."),
                System.Net.Sockets.SocketException => T("Porturile locale 18443 și 18480 trebuie să fie libere. Închide cealaltă aplicație de semnare.",
                    "Local ports 18443 and 18480 must be available. Close the other signing application.",
                    "Локальные порты 18443 и 18480 должны быть свободны. Закройте другое приложение для подписи."),
                _ => T("Conexiunea securizată cu browserul nu a pornit.", "The secure browser connection could not start.",
                    "Не удалось запустить защищённое подключение браузера.")
            };
            _shell.ShowMessage(message, Ui.Danger);
            return false;
        }
    }

    private void TurnOffBridge()
    {
        StopBridge();
        RememberBridge(false);
    }

    private void RememberBridge(bool on)
    {
        if (_preview || _preferences.BrowserService == on) return;
        _preferences.BrowserService = on;
        _preferences.Save();
    }

    private void StopBridge()
    {
        _bridge?.Stop();
        _browser.RefreshConnection();
        _service.PinVault?.ClearTrust();
        if (_tray != null) UpdateTrayMenu();
        if (_shell.Current == "settings") _settings.Refresh();
        Notify("");
    }

    // The bridge runs on a worker thread and supplies a fixed digest description.
    // Never treat it as a document path, merge approvals or substitute another card.
    private string? ApproveBrowser(LegacyCertificate certificate, string origin, string description,
        LegacySigningOptions options) => ApproveBrowser(certificate, origin, description, options, CancellationToken.None);

    private string? ApproveBrowser(LegacyCertificate certificate, string origin, string description,
        LegacySigningOptions options, CancellationToken cancellation)
    {
        if (Dispatcher.HasShutdownStarted) return null;
        var item = new LegacyBatchItem(description, options);
        return Dispatcher.Invoke(() =>
        {
            if (_preview || _sessionLocked || _quitting || _closed || !_busy || _externalOwner != "browser" ||
                _approving || cancellation.IsCancellationRequested || !IsEnabled ||
                OwnedWindows.Count != 0 || ComponentDispatcher.IsThreadModal ||
                _bridge?.IsRunning != true || !_bridge.HasTls) return null;
            _approving = true;
            try
            {
                Reveal();
                var destination = origin == LegacyBridgeHost.NativeRequester ? _bridge.NativeFolder ?? "" :
                    T("Fără copie locală. Documentul semnat va fi trimis site-ului solicitant.",
                    "No local copy. The signed document will be sent to the requesting site.",
                    "Без локальной копии. Подписанный документ будет отправлен сайту, запросившему подпись.");
                var scope = Uri.TryCreate(origin, UriKind.Absolute, out var website) &&
                    (website.Scheme == "https" || website.Scheme == "http")
                    ? "web:" + website.GetLeftPart(UriPartial.Authority) : null;
                return ApprovalWindow.Request(this, certificate, [item], destination, origin,
                    vault: _service.PinVault, cancellation: cancellation,
                    trustScope: options.UsesMpassSac ? null : scope, usesMpassSac: options.UsesMpassSac);
            }
            finally { _approving = false; }
        });
    }

    /// <summary>Where the stamp goes on a document from a website. Closing the editor refuses the request.</summary>
    private LegacySigningOptions? PlaceBrowserStamp(byte[] pdf, string origin, LegacySigningOptions options, CancellationToken cancellation)
    {
        if (Dispatcher.HasShutdownStarted) return null;
        return Dispatcher.Invoke(() =>
        {
            if (_preview || _sessionLocked || _quitting || _closed || !_busy || _externalOwner != "browser" ||
                _approving || cancellation.IsCancellationRequested || !IsEnabled ||
                OwnedWindows.Count != 0 || ComponentDispatcher.IsThreadModal || _bridge?.IsRunning != true) return null;
            _approving = true;
            try
            {
                Reveal();
                return DocumentOptionsWindow.EditSnapshot(this, "document.pdf", pdf,
                    options with { Stamp = _preferences.NewStamp(options.Reason) }, _preferences, cancellation,
                    origin == LegacyBridgeHost.NativeRequester ? "" : origin);
            }
            finally { _approving = false; }
        });
    }

    private bool ApprovePhone(LegacyCardDetails certificate, string origin, string description,
        LegacySigningOptions options) => ApprovePhone(certificate, origin, description, options, CancellationToken.None);

    private bool ApprovePhone(LegacyCardDetails certificate, string origin, string description,
        LegacySigningOptions options, CancellationToken cancellation)
    {
        if (Dispatcher.HasShutdownStarted) return false;
        return Dispatcher.Invoke(() =>
        {
            if (_preview || _sessionLocked || _quitting || _closed || !_busy || _externalOwner != "browser" ||
                _approving || cancellation.IsCancellationRequested || !IsEnabled || OwnedWindows.Count != 0 || ComponentDispatcher.IsThreadModal ||
                !_sign.UsesPhone || _sign.CapturePhone() is not { } phone ||
                phone.Details.Sha256 != certificate.Sha256 || _bridge?.IsRunning != true || !_bridge.HasTls)
                return false;
            _approving = true;
            try
            {
                Reveal();
                var destination = origin == LegacyBridgeHost.NativeRequester ? _bridge.NativeFolder ?? "" :
                    T("Documentul semnat va fi trimis site-ului solicitant.",
                        "The signed document will be sent to the requesting site.",
                        "Подписанный документ будет отправлен сайту, запросившему подпись.");
                return ExternalPhoneApproval.Show(this, certificate, origin, description, options, destination,
                    () => !cancellation.IsCancellationRequested && !_quitting && !_sessionLocked && _bridge?.IsRunning == true && _sign.UsesPhone &&
                        phone.IsSameSession(_sign.CapturePhone()));
            }
            finally { _approving = false; }
        });
    }

    private async void Shortcut(object sender, KeyEventArgs e) => await HandleShortcutAsync(e, Keyboard.Modifiers);

    private async Task HandleShortcutAsync(KeyEventArgs e, ModifierKeys modifiers)
    {
        if (_busy || _approving || _quitting || e.IsRepeat || modifiers != ModifierKeys.Control) return;
        var page = e.Key switch
        {
            Key.D1 or Key.NumPad1 => "sign",
            Key.D2 or Key.NumPad2 => "verify",
            Key.D3 or Key.NumPad3 => "documents",
            Key.D4 or Key.NumPad4 => "browser",
            Key.D5 or Key.NumPad5 => "settings",
            _ => null
        };
        if (page != null)
        {
            e.Handled = true;
            _shell.Navigate(page);
        }
        else if (e.Key == Key.Enter && _shell.Current == "sign")
        {
            e.Handled = true;
            await _sign.SubmitAsync();
        }
        else if (e.Key == Key.L)
        {
            e.Handled = true;
            _shell.Navigate("browser");
            _browser.FocusAddress();
        }
        else if (e.Key == Key.O)
        {
            e.Handled = true;
            if (_shell.Current == "verify")
            {
                var picker = new OpenFileDialog
                {
                    Multiselect = true, CheckFileExists = true, AddExtension = false, RestoreDirectory = true,
                    Filter = "PDF, XML|*.pdf;*.xml"
                };
                try { if (picker.ShowDialog(this) == true) _verify.OpenFiles(picker.FileNames); }
                catch (Exception) { Notify(T("Nu am putut deschide fișierul.", "Could not open the file.", "Не удалось открыть файл.")); }
            }
            else
            {
                _shell.Navigate("sign");
                _sign.Choose();
            }
        }
    }

    private void CreateTray()
    {
        try
        {
            _trayIcon = Drawing.Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location);
            if (_trayIcon == null) return;
            Icon = Imaging.CreateBitmapSourceFromHIcon(_trayIcon.Handle, Int32Rect.Empty,
                System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
            _tray = new Forms.NotifyIcon { Text = "eSemnBun", Icon = _trayIcon };
            UpdateTrayMenu();
            _tray.MouseClick += (_, e) =>
            {
                if (e.Button == Forms.MouseButtons.Left) Reveal();
            };
            _tray.Visible = true;
        }
        catch (Exception)
        {
            // Without a working tray entry the close button must still let the user exit.
            DisposeTray();
        }
    }

    private void UpdateTrayMenu()
    {
        if (_tray == null) return;
        var previous = _tray.ContextMenu;
        _tray.ContextMenu = BuildTrayMenu();
        previous?.Dispose();
    }

    private Forms.ContextMenu BuildTrayMenu()
    {
        var menu = new Forms.ContextMenu();
        void Section(string label, string page) =>
            menu.MenuItems.Add(Get(label), (_, _) => Reveal(page));
        Section("NavSign.Content", "sign");
        Section("NavVerify.Content", "verify");
        Section("NavActivity.Content", "documents");
        Section("ui_browser", "browser");
        Section("SettingsPageTitle.Text", "settings");
        menu.MenuItems.Add(Get("BridgeLabel.Text"), (_, _) =>
        {
            if (_busy || _approving || OwnedWindows.Count != 0) return;
            if (_bridge?.IsRunning == true) TurnOffBridge(); else EnsureBridge();
        });
        menu.MenuItems.Add(T("Automatizare (MCP)", "Automation (MCP)", "Автоматизация (MCP)"),
            (_, _) => { if (!_busy && !_approving && OwnedWindows.Count == 0) { Reveal(); _mcp?.ShowSettings(); } });
        menu.MenuItems.Add("-");
        menu.MenuItems.Add(Get("Tray_Quit"), (_, _) =>
        {
            if (_approving || OwnedWindows.Count > 0) return;
            _quitting = true;
            _service.PinVault?.ClearTrust();
            if (!_preview && BackgroundCardMonitor.Registered) BackgroundCardMonitor.Stop();
            _mcp?.Stop();
            _bridge?.Stop();
            if (_busy) Reveal();
            Close();
        });
        return menu;
    }

    private void DisposeTray()
    {
        if (_tray != null)
        {
            _tray.Visible = false;
            _tray.ContextMenu?.Dispose();
            _tray.Dispose();
            _tray = null;
        }
        _trayIcon?.Dispose();
        _trayIcon = null;
    }

    private void Reveal(string? page = null)
    {
        if (_closed) return;
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        if (page != null && !_busy && !_approving && OwnedWindows.Count == 0) _shell.Navigate(page);
    }

    private void EndSession()
    {
        // WPF proceeds to application shutdown after SessionEnding. Do not hide
        // the window or defer logoff while waiting for a device to respond.
        _endingSession = _quitting = true;
        _readerIdentity?.Cancel();
        _service.PinVault?.ClearTrust();
        if (!_preview && BackgroundCardMonitor.Registered) BackgroundCardMonitor.Stop();
        _mcp?.Stop();
        _sign.Cancel();
        _bridge?.Stop();
    }

    private void OnClosingWindow(object? sender, CancelEventArgs e)
        => CloseOrHide(e, !_preview && _tray?.Visible == true);

    private void CloseOrHide(CancelEventArgs e, bool hasVisibleTray)
    {
        if (_endingSession) return;
        if (!_quitting && hasVisibleTray)
        {
            e.Cancel = true;
            Hide();
            return;
        }
        if (_busy)
        {
            // An operation already sent to the card cannot be interrupted or retried.
            // Let its worker return before disposing the host or closing the dispatcher.
            e.Cancel = true;
            _quitting = true;
            _sign.Cancel();
        }
    }
}
