using System.Diagnostics;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Mcp;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Services;

/// <summary>
/// Composition root of the tray app: SigningService (Core) + ReaderWatcher + PinVault + BridgeHost +
/// ConsentCoordinator. Card work runs on the thread pool; AppState is only touched on the UI thread.
///
/// Several cards (docs/09 §3.1b): every reader's card is read PIN-less as soon as it appears (per generation, late
/// answers for a re-inserted card are dropped), the wallet selection decides which reader a signature goes to, and
/// the selected card's certificate SHA-1 travels with it as the identity guard, so a card swapped in the meantime
/// fails with <see cref="CardErrorKind.CardChanged"/> before the PIN is sent.
/// </summary>
public sealed partial class AppServices : IAsyncDisposable
{
    private readonly DispatcherQueue _ui;
    private IReadOnlyList<CardEntry> _bridgeCards = [];
    /// <summary>What web pages are offered while "Phone" is chosen; null while the readers sign. Written on the UI thread.</summary>
    private BridgePhone? _bridgePhone;
    private int _bridgePhoneRequests;
    private sealed record BridgePhone(PhoneSignerComputerSession? Session, CertificateSummary? Certificate);
    private int _busyCount;
    private int _activeOperations;
    private volatile bool _disposed;
    private readonly DemoSession? _demo;
    private bool _demoSelectionApplied;
    private readonly IDocumentSigner _documentSigner;
    private readonly VerifyDocument _verifyDocument;
    private readonly DocumentBatchSigner _batches;
    private readonly ICardDataProvider _cardData;
    private readonly ConsentProvider _authorize;
    private CancellationTokenSource? _phoneCancel;
    private bool _mainWindowVisible;

    /// <param name="ui">UI-thread dispatcher.</param>
    /// <param name="ownerWindow">HWND owning the Windows Hello prompt.</param>
    public AppServices(DispatcherQueue ui, Func<nint> ownerWindow, AppServiceDependencies? dependencies = null)
    {
        dependencies ??= new AppServiceDependencies();
        _ui = ui;
        Settings = AppSettings.Load();
        Stamps = new StampPreferences(Settings, Path.Combine(AppSettings.DataFolder, StampPreferences.PictureFileName));
        Diagnostics = new AppDiagnostics(Path.Combine(AppSettings.DataFolder, AppDiagnostics.FileName), AppInfo.Version,
            Environment.OSVersion.Version, () => string.IsNullOrEmpty(Settings.Language)
                ? System.Globalization.CultureInfo.CurrentUICulture.Name : Settings.Language);
        // Left on in Settings: this start continues the log.
        if (Settings.DiagnosticLogEnabled) Diagnostics.SetEnabled(true);
        var demoScenario = dependencies.DemoScenario ?? DemoMode.Scenario;
        IsDemo = demoScenario is not null;
        Readers = demoScenario is { } scenario ? new DemoReaderSource(scenario) : dependencies.Readers ?? new ReaderWatcher();
        Pins = IsDemo ? new DemoPinVault() : dependencies.Pins ?? new PinVault(ownerWindow);
        Cards = new SavedCards(Path.Combine(AppSettings.DataFolder, "Cards"), Pins, UserDataProtection.ProtectDetails, UserDataProtection.UnprotectDetails);
        TokenPins = new TokenPinStore(Path.Combine(AppSettings.DataFolder, "TokenPins"), Pins);
        Mcp = new AppMcpService(new AppMcpFileStore(Path.Combine(AppSettings.DataFolder, "local-mcp.json")), () => IsDemo,
            SignForClientAsync, signBatch: SignBatchForClientAsync);
        Consent = new ConsentCoordinator(ui, Pins, Settings, new TokenPinSession(Pins, TokenPins));
        // Every operation names its PC/SC reader (the wallet selection); null = the first reader with a card.
        _demo = IsDemo ? new DemoSession() : null;
        Func<string?, ICardTransport> transport = IsDemo
            ? _ => throw new InvalidOperationException("Demo mode never opens a card transport.")
            : dependencies.Transport ?? (reader => WinSCardTransport.Connect(new WinSCardOptions { ReaderName = reader }));
        Signing = new SigningService(transport) { RomanianCEIEnabled = !IsDemo && Settings.UsesRomanianCEI };
        ApplyTokenSettings();
        FileProtection = dependencies.FileProtection ?? new PasswordFileProcessor();
        _documentSigner = IsDemo ? _demo! : dependencies.Documents ?? Signing;
#if DEBUG
        if (IsDemo) _documentSigner = ScenarioDocumentSigner.Wrap(_documentSigner);
#endif
        _verifyDocument = new VerifyDocument(IsDemo ? _demo! : dependencies.Verifier ?? Signing,
            path => !IsDemo || IsDemoDocument(path));
        _cardData = IsDemo ? new DemoCardDataProvider(demoScenario)
            : dependencies.CardData ?? (dependencies.Certificates is { } single
                ? new LiveCardDataProvider(single)
                : new LiveCardDataProvider(reader => Task.Run(() => Signing.Certificates(reader))));
        var authorization = dependencies.Authorize ?? Consent.Request;
        _authorize = IsDemo ? _ => throw new InvalidOperationException("Demo mode never requests a real PIN.")
            : request => _disposed ? ConsentResult.Cancelled : authorization(request);
        _batches = new DocumentBatchSigner(_documentSigner);
        Bridge = new BridgeHost(BridgeOriginPolicy.Default, BridgeTls.ResolvePath,
            () => Volatile.Read(ref _bridgeCards), Signing, _authorize,
            allowsLegacyDesktopClient: Settings.LegacyDesktopClientEnabled && !StartupRegistration.IsPackaged);
        Bridge.AuthorizeCancellable = (request, token) =>
        {
            token.ThrowIfCancellationRequested();
            if (_disposed || IsDemo) return ConsentResult.Cancelled;
            return dependencies.Authorize is { } custom ? custom(request) : Consent.Request(request, token);
        };
        // The card at a paired phone (PS-08). While "Phone" is chosen it is the only card a page sees: the phone
        // approves (it is told the site), asks for the PIN and signs. Nothing is asked on this computer.
        Bridge.RemoteCard = BridgePhoneCard;
        Bridge.RemoteErrorMessage = PhoneBridgeCard.Message;
        Bridge.PreviewPdfEnabled = () => Settings.BrowserStampsEnabled;
        Bridge.PreviewPdf = async (bytes, card, origin, token) =>
        {
            if (!Settings.BrowserStampsEnabled) return null;
            if (_disposed || IsDemo) throw new OperationCanceledException();
            var folder = Directory.CreateTempSubdirectory("pdf-preview-");
            try
            {
                var path = Path.Combine(folder.FullName, "document.pdf"); await File.WriteAllBytesAsync(path, bytes, token);
                var answer = new TaskCompletionSource<PdfStampPlacement?>(TaskCreationOptions.RunContinuationsAsynchronously);
                if (!_ui.TryEnqueue(async () =>
                {
                    try
                    {
                        token.ThrowIfCancellationRequested();
                        var window = App.Current.EnsureMainWindow(activate: true);
                        using var presentation = WindowHelpers.PresentConsent(window, aboveBrowser: true);
                        // The last picture and app line; the reason stays the standard one unless the person names another.
                        var row = new MoldSign.App.Views.FileRow(path) { Stamp = Stamps.NewStamp(website: true) };
                        if (!await MoldSign.App.Views.PdfStampEditor.ShowAsync(window.Content.XamlRoot, row, requester: origin, cancellationToken: token))
                            throw new OperationCanceledException();
                        answer.TrySetResult(row.Stamp);
                    }
                    catch (Exception e) { answer.TrySetException(e); }
                })) throw new OperationCanceledException();
                return await answer.Task;
            }
            finally { folder.Delete(true); }
        };
        BrowserConnection = IsDemo || dependencies.BrowserConnection is null ? new BrowserConnectionController(Bridge, Settings, (enabled, status) =>
        {
            if (_disposed) return;
            State.BridgeEnabled = enabled;
            State.BridgeStatus = status;
            _ = CheckBridgeNameAsync();
        }, IsDemo) : dependencies.BrowserConnection;
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += OnNetworkChanged;
        Phone = new PhoneSignerComputer(
            dependencies.PhoneStore ?? new PhoneSignerFileStore(
                Path.Combine(Path.GetDirectoryName(AppSettings.PreferencesPath)!, "PhoneSigner"),
                UserDataProtection.Protect, UserDataProtection.Unprotect),
            dependencies.PhoneCentral ?? (() => new PhoneSignerCentral()), Environment.MachineName,
            new DispatcherQueueSynchronizationContext(ui));
        Phone.Changed += OnPhoneChanged;
        State.WalletChanged += OnWalletChanged;
        State.WalletChanged += OnWalletForDetails;
        Bridge.SigningStarted += (_, _) =>
        {
            Interlocked.Increment(ref _activeOperations);
            _ui.TryEnqueue(() => { if (!_disposed) SetBusy(true); });
        };
        Bridge.Completed += (_, outcome) =>
        {
            Interlocked.Decrement(ref _activeOperations);
            _ui.TryEnqueue(() =>
        {
            if (_disposed) return;
            SetBusy(false);
            var host = Uri.TryCreate(outcome.Origin, UriKind.Absolute, out var uri) ? uri.Host : "localhost";
            if (outcome is { Error: null, Remote: false } && !IsDemo && !outcome.Card.Certificate.IsUsbToken)
                Cards.Remember(outcome.Card.Certificate.Der);
            if (outcome.Error is { } shown and not CardException { Kind: CardErrorKind.Cancelled }) Diagnostics.ShownError(shown);
            // A PIN mistyped on the phone says nothing about a PIN saved on this computer.
            var action = outcome.Error is null ? Loc.Get("Activity_Signed")
                : outcome.Remote ? PhoneFailureText(outcome.Error)
                : outcome.Error is CardException error ? HandleCardError(error, outcome.Card.Reader, outcome.Card.Certificate)
                : Loc.Get("Error_Generic");
            State.AddActivity(new ActivityItem(host, $"{action} · {outcome.Format}",
                DateTimeOffset.Now, outcome.Error is null, null));
        });
        };

        Signing.Progress += (_, step) => _ui.TryEnqueue(() => State.SetStep(step));
        Readers.Changed += (_, slots) => _ui.TryEnqueue(() => { if (!_disposed) OnReadersChanged(slots); });
    }

    public event EventHandler? CardInserted;
    private readonly MoldSign.Desktop.InsertionActivationPolicy _activationPolicy = new();

    public AppSettings Settings { get; }
    /// <summary>The last reason, picture and app line of a stamp; the reason is also the one of signatures without a stamp.</summary>
    public StampPreferences Stamps { get; }
    /// <summary>The diagnostic log's switch and file, and the app's line on a device report (spec/diagnostics.md).</summary>
    public AppDiagnostics Diagnostics { get; }
    internal UpdateChecker Updates { get; } = new();
    public IPinVault Pins { get; }
    public TokenPinStore TokenPins { get; }

    /// <summary>The cards in Settings: public certificates and sealed copies of photos and details.</summary>
    public SavedCards Cards { get; }

    /// <summary>The app's own local MCP server; off until the person sets it up.</summary>
    public AppMcpService Mcp { get; }
    public IReaderSource Readers { get; }
    public bool IsDemo { get; }
    public bool IsOperationActive => State.IsBusy || Volatile.Read(ref _activeOperations) > 0;
    public IReadOnlyList<string> DemoDocuments => _demo?.Documents ?? [];
    public bool IsDemoDocument(string path) => _demo?.Owns(path) == true;
    private void OnWalletChanged(object? sender, EventArgs args) =>
        Volatile.Write(ref _bridgeCards, Signing.RomanianCEIEnabled ? [] : State.BridgeCards);
    public ConsentCoordinator Consent { get; }
    public SigningService Signing { get; }
    public IPasswordFileProcessor FileProtection { get; }
    public BridgeHost Bridge { get; }
    public IBrowserConnectionController BrowserConnection { get; }

    /// <summary>The paired phone that holds the card when "Phone" is chosen on the Sign page (spec/phone-signer.md).</summary>
    public PhoneSignerComputer Phone { get; }

    /// <summary>True while the Sign page signs through the phone. Never in demo mode (PS-15).</summary>
    public bool UsePhone { get; private set; }

    /// <summary>The Sign page's choice. Bluetooth is used only while "Phone" is chosen or a connection code is on screen.</summary>
    public void SetSigningSource(bool phone, bool remember = true)
    {
        phone &= !IsDemo && !Signing.RomanianCEIEnabled;
        UsePhone = phone;
        ApplyPhoneWanted();
        UpdateSourceStatus();
        PublishBridgePhone();
        if (!remember || Settings.SignWithPhone == phone) return;
        Settings.SignWithPhone = phone;
        Settings.Save();
    }

    /// <summary>A tray app lives for days: with the main window closed nothing looks for the phone.</summary>
    public void SetMainWindowVisible(bool visible)
    {
        _mainWindowVisible = visible;
        ApplyPhoneWanted();
    }

    /// <summary>Not while a request is with the phone: hiding the window must not drop the signature in flight.</summary>
    private void ApplyPhoneWanted()
    {
        // Decided again when the batch, or a page's request to the phone, has ended.
        if (_disposed || _phoneCancel is not null || Volatile.Read(ref _bridgePhoneRequests) > 0) return;
        Phone.SetWanted(UsePhone && _mainWindowVisible);
    }

    private void PublishBridgePhone() =>
        Volatile.Write(ref _bridgePhone, UsePhone ? new BridgePhone(Phone.LiveSession, Phone.Certificate) : null);

    /// <summary>
    /// The phone's card for web pages while "Phone" is chosen (PS-08, spec/phone-signer.md §5). Null: the readers
    /// sign. Throws while the phone is chosen but not connected, so a page hears why and no reader's card stands in.
    /// Called from the bridge's threads.
    /// </summary>
    private BridgeRemoteCard? BridgePhoneCard()
    {
        if (_disposed || IsDemo || Volatile.Read(ref _bridgePhone) is not { } phone) return null;
        if (phone.Session is not { } session || phone.Certificate is not { } certificate)
            throw new PhoneSignerException(PhoneSignerFailureCode.ConnectionLost);
        var card = PhoneBridgeCard.For(session, certificate,
            stage => _ui.TryEnqueue(() => { if (!_disposed) Phone.Report(stage); }));
        return card with
        {
            Sign = (digestInfo, request) =>
            {
                // The window may be closed while the phone is asked: the link stays until the page has its answer.
                Interlocked.Increment(ref _bridgePhoneRequests);
                try { return card.Sign(digestInfo, request); }
                finally
                {
                    Interlocked.Decrement(ref _bridgePhoneRequests);
                    _ui.TryEnqueue(() => ApplyPhoneWanted());
                }
            },
        };
    }

    /// <summary>Words for a failure reported by the phone or its card. A PIN saved on this computer was not used.</summary>
    private static string PhoneFailureText(Exception error) => error switch
    {
        CardException { Kind: CardErrorKind.WrongPin, RemainingAttempts: { } left } card =>
            $"{AppState.ErrorText(card.Kind)} {Loc.Format("Pin_Attempts", left)}",
        CardException { Kind: CardErrorKind.CardChanged } => Loc.Get("phone_error_card_changed"),
        CardException card => AppState.ErrorText(card.Kind),
        PhoneSignerException phone => phone.Code switch
        {
            PhoneSignerFailureCode.Busy => $"{Loc.Get("phone_error_busy")}. {Loc.Get("phone_error_busy_recovery")}",
            PhoneSignerFailureCode.NoCard => $"{Loc.Get("phone_error_no_card")}. {Loc.Get("phone_error_no_card_recovery")}",
            PhoneSignerFailureCode.Unsupported => Loc.Get("phone_error_update"),
            PhoneSignerFailureCode.ConnectionLost => $"{Loc.Get("phone_error_connection")}. {Loc.Get("phone_error_connection_recovery")}",
            PhoneSignerFailureCode.Cancelled => Loc.Get("phone_error_timeout"),
            _ => Loc.Get("phone_error_card"),
        },
        _ => Loc.Get("Error_Generic"),
    };

    /// <summary>The owner pressed Cancel on the computer while the phone was asked.</summary>
    public void CancelPhoneSigning() => _phoneCancel?.Cancel();

    /// <summary>The title bar's light follows the chosen source (the Debug preview stands in for a phone).</summary>
    private void UpdateSourceStatus()
    {
        var preview = PhonePreview.Panel;
        if (preview is null && !UsePhone) { State.SetSourceStatus(null); return; }
        var light = PhoneStatusLight.From(preview ?? PhonePanelState.From(Phone), Phone.Stage);
        var text = light.Argument is { } argument ? Loc.Format(light.TextKey, argument) : Loc.Get(light.TextKey);
        State.SetSourceStatus((light.Light, text), light.TrayText(Loc.Get("phone_source_phone"), text,
            looking: preview is not null || Phone.Connection != PhoneConnection.Off));
    }

    private void OnPhoneChanged()
    {
        if (_disposed) return;
        PublishBridgePhone();
        UpdateSourceStatus();
        State.SetProgressOverride(Phone.Stage is { } stage
            ? Loc.Get(PhoneStatusLight.From(PhonePanelState.From(Phone), stage).TextKey) : null);
    }

    private static AppState State => AppState.Current;

    public void Start()
    {
        State.ResetSession(IsDemo);
        if (!IsDemo) State.LoadActivity(); // demo does not expose real document history
        Readers.Start();
        SetSigningSource(Settings.SignWithPhone, remember: false);
        if (!IsDemo) Updates.Start();
        StartDetails();
        if (!IsDemo) Mcp.Start();
        _ = SetBridgeEnabledAsync(!IsDemo && Settings.BridgeEnabled);
    }

    // MARK: - Bridge name (WIN-13)

    private int _bridgeNameRun;

    /// <summary>
    /// Asks the system resolver whether browsers can find the bridge by its name, and publishes the answer.
    /// Runs when the bridge starts or stops, when the network changes and when the person asks. UI thread.
    /// </summary>
    public async Task CheckBridgeNameAsync()
    {
        var run = ++_bridgeNameRun;
#if DEBUG
        // Isolated previews show the notice without a router that causes it.
        if (IsDemo) { State.BridgeNameBlocked = Environment.GetEnvironmentVariable("MSIGN_DEMO_BRIDGE_NAME") == "blocked"; return; }
#endif
        if (IsDemo || !Bridge.HasTls) { State.BridgeNameBlocked = false; return; }
        BridgeNameStatus status;
        try { status = await Task.Run(() => BridgeNameCheck.RunAsync()); }
        catch (Exception error) { AppLog.Error(error); return; }
        if (_disposed || run != _bridgeNameRun) return;
        // Offline says nothing about the router: no notice.
        State.BridgeNameBlocked = status == BridgeNameStatus.Blocked && Bridge.HasTls;
    }

    private void OnNetworkChanged(object? sender, EventArgs e) =>
        _ui.TryEnqueue(() => { if (!_disposed) _ = CheckBridgeNameAsync(); });

    public Task SetBridgeEnabledAsync(bool enabled) =>
        BrowserConnection.SetEnabledAsync(enabled && !Signing.RomanianCEIEnabled);
    public Task ImportBridgeIdentityAsync(string source) => BrowserConnection.ImportIdentityAsync(source);

    // MARK: - Cards

    /// <summary>Wallet click / arrow keys: the card the next signature uses.</summary>
    public void SelectCard(string reader) => State.Select(reader);

    public async Task SetCardCountryAsync(bool enabled, string country)
    {
        if (IsDemo || !IsIdle() || country is not ("MD" or "RO")) return;
        Settings.RomanianIdEnabled = enabled;
        Settings.CardCountry = enabled ? country : "MD";
        Settings.Save();
        if (Signing.RomanianCEIEnabled == Settings.UsesRomanianCEI) return;
        Signing.RomanianCEIEnabled = Settings.UsesRomanianCEI;
        Consent.LastRemainingAttempts = null;
        SetSigningSource(Settings.SignWithPhone, remember: false);
        OnWalletChanged(this, EventArgs.Empty);
        RereadCards();
        await SetBridgeEnabledAsync(Settings.BridgeEnabled);
    }

    /// <summary>Stable native support and installed clients keep independent saved permissions.</summary>
    private void ApplyTokenSettings()
    {
        if (!Settings.ExperimentalTokensEnabled)
        {
            Settings.SafeNetClientEnabled = false;
            Settings.CryptoMateClientEnabled = false;
        }
        Signing.NativeTokensEnabled = !IsDemo && Settings.NativeTokensEnabled;
        Signing.ExperimentalTokens = !IsDemo && Settings.ExperimentalTokensEnabled;
        Signing.SafeNetClientEnabled = Signing.ExperimentalTokens && Settings.SafeNetClientEnabled;
        Signing.SafeNetMpassEnabled = !IsDemo && Settings.NativeSafeNetMpass;
        Signing.CryptoMateClientEnabled = Signing.ExperimentalTokens && Settings.CryptoMateClientEnabled;
    }

    private void SaveTokenSettings()
    {
        ApplyTokenSettings();
        Settings.Save();
        // Discard every previous selection and outstanding read before offering certificates again.
        RereadCards();
    }

    public void SetSafeNetClient(bool on)
    {
        if (IsDemo || Settings.SafeNetClientEnabled == on) return;
        Settings.ExperimentalTokensEnabled = true; // compatibility with old settings readers
        Settings.SafeNetClientEnabled = on;
        SaveTokenSettings();
    }

    public void SetNativeTokens(bool on)
    {
        if (IsDemo || Settings.NativeTokensEnabled == on) return;
        Settings.NativeTokensEnabled = on;
        SaveTokenSettings();
    }

    public void SetSafeNetMpass(bool on)
    {
        if (IsDemo || Settings.NativeSafeNetMpass == on) return;
        Settings.NativeSafeNetMpass = on;
        SaveTokenSettings();
    }

    public void SetCryptoMateClient(bool on)
    {
        if (IsDemo || Settings.CryptoMateClientEnabled == on) return;
        Settings.ExperimentalTokensEnabled = true;
        Settings.CryptoMateClientEnabled = on;
        SaveTokenSettings();
    }

    /// <summary>"Recitește cardul": one card (its context menu) or every card (toolbar button).</summary>
    public void RereadCards(string? reader = null)
    {
        foreach (var card in State.Reread(reader)) _ = ReadCertificateAsync(card);
        Readers.Refresh();
    }

    private IReadOnlyList<ReaderSlot>? _pendingSlots;
    private void OnReadersChanged(IReadOnlyList<ReaderSlot> slots)
    {
        try
        {
            var inserted = _activationPolicy.Update(slots.Select(slot =>
                new ReaderStatus(slot.Name, slot.State != SlotState.Empty, slot.State == SlotState.Mute, slot.Generation)).ToArray(), Settings);
            Signing.UpdateReaderSlots(slots);
            if (State.IsBusy) { _pendingSlots = slots; return; }
            foreach (var card in State.ApplySlots(slots)) _ = ReadCertificateAsync(card);
            if (IsDemo && !_demoSelectionApplied)
            {
                _demoSelectionApplied = true;
                var selected = int.TryParse(Environment.GetEnvironmentVariable("MSIGN_DEMO_SELECTED"), out var index) ? index : 0;
                if (DemoMode.Scenario == "multiple-second") selected = 1;
                var cards = State.WalletItems.Where(item => item.Kind == WalletItemKind.Card).ToList();
                if (cards.Count > 0 && cards[Math.Clamp(selected, 0, cards.Count - 1)].Reader is { } reader) State.Select(reader);
            }
            if (inserted) CardInserted?.Invoke(this, EventArgs.Empty);
        }
        catch (Exception error)
        {
            AppLog.Error(error);
            throw;
        }
    }

    /// <summary>docs/09 §3.7: PIN-less certificate read so the wallet can greet the holder (full mutual auth, card lock).</summary>
    private async Task ReadCertificateAsync(WalletCard card)
    {
        Interlocked.Increment(ref _activeOperations);
        try
        {
            var result = await _cardData.ReadAsync(card.Reader);
            if (_disposed) return;
            if (result.Problem is { } problem) State.FailRead(card, problem);
            else if (result.Certificates is { } choices) State.CompleteRead(card, choices);
            else if (result.Certificate is { } certificate)
            {
                State.CompleteRead(card, certificate);
                // Sample cards start with the same photo visible as an unlocked saved card.
                if (IsDemo) await OpenDemoDetailsAsync(certificate);
                // A PIN saved by a version that kept no certificate: from now on Settings names its card.
                if (!IsDemo && !certificate.IsRomanianCEI && !certificate.IsUsbToken && Pins.Contains(certificate.Sha1)) Cards.Remember(certificate.Der);
            }
            if (result.Busy) State.SetBusy(true);
        }
        catch (CardException e)
        {
            Debug.WriteLine($"certificate read failed in {card.Reader}: {e.Kind}: {e.Message}");
            // Removed while reading: the next reader snapshot drops the card anyway.
            if (!_disposed && e.Kind is not (CardErrorKind.NoCard or CardErrorKind.NoReader))
            {
                Diagnostics.ShownError(e);
                State.FailRead(card, e.Kind);
            }
        }
        catch (Exception e)
        {
            AppLog.Error(e);
            if (_disposed) return;
            Diagnostics.ShownError(e);
            State.FailRead(card, CardErrorKind.CardNotResponding);
        }
        finally { Interlocked.Decrement(ref _activeOperations); }
    }

    // MARK: - PIN change

    /// <summary>
    /// Changes the PIN of the selected card (<see cref="CardPinChange.Run"/>): nothing is retried, and a PIN saved
    /// for this card follows the PIN that signs. <paramref name="progress"/> runs on the UI thread.
    /// </summary>
    public async Task<PinChangeOutcome> ChangeCardPinAsync(CardPinChangeTarget target, string current, string replacement,
                                                          Action<PinChangeStep> progress)
    {
        if (_disposed || UsePhone || IsOperationActive || Signing.RomanianCEIEnabled) return new PinChangeOutcome(PinChangeEnd.Unavailable);
        if (!target.Matches(State.SelectedCard, UsePhone, IsDemo))
            return new PinChangeOutcome(PinChangeEnd.Failed, Failure: CardErrorKind.CardChanged);
        var reader = target.Reader;
        var certificate = target.Certificate;
        void Report(PinChangeStep step) => _ui.TryEnqueue(() => { if (!_disposed) progress(step); });
        var demo = IsDemo;
        SetBusy(true);
        try
        {
            var outcome = await Task.Run(() => CardPinChange.Run(current, replacement, certificate.Sha1, Pins, () => demo
                ? CardPinChange.Simulate(Report, TimeSpan.FromMilliseconds(300))   // fictional cards: nothing is sent
                : Signing.ChangePin(current, replacement, reader, certificate.Sha1, Report, certificate.Der)));
            if (outcome.Succeeded) Consent.LastRemainingAttempts = null;
            else if (outcome.WrongCurrentPin) Consent.LastRemainingAttempts = outcome.Stop?.RemainingAttempts;
            // Another card sits in the reader now: read it, so the user sees whose PIN would change.
            else if (outcome.Failure == CardErrorKind.CardChanged) RereadCards(reader);
            return outcome;
        }
        catch (Exception e)
        {
            AppLog.Error(e);
            return new PinChangeOutcome(PinChangeEnd.Failed);
        }
        finally
        {
            SetBusy(false);
        }
    }

    // MARK: - USB token PIN

    /// <summary>The PIN entries of a token's menu; none for an installed client.</summary>
    internal IReadOnlyList<TokenPinMenuItem> TokenPinMenuItems(WalletCard? card, CertificateSummary certificate)
    {
        var identity = TokenPinIdentity.FromCertificate(certificate);
        return TokenPinMenu.Items(
            native: !certificate.UsesInstalledClient && certificate.IsUsbToken, certificate.UsesSignaturePin,
            ready: card is { Problem: null } && !UsePhone && !IsOperationActive && (IsDemo || Settings.NativeTokensEnabled),
            TokenPinOperation.IsAvailable(Signing, certificate),
            saved: IsDemo ? DemoMode.SavedTokenPins.Count > 0 : identity is not null && TokenPins.HasPin(identity), canSave: true);
    }

    /// <summary>
    /// "Change saved PIN": only the PIN kept on this computer, also for a token that is not connected. Null when none is
    /// saved for exactly this account or something is running.
    /// </summary>
    internal SavedPinReplacement? BeginSavedPinChange(TokenPinIdentity identity) =>
        IsDemo ? SavedPinReplacement.Fictional(SavedPinReplacement.KindOf(identity)) : Consent.BeginReplacement(identity, IsIdle);

    /// <summary>The same for an ID card, by its certificate's SHA-1.</summary>
    internal SavedPinReplacement? BeginSavedPinChange(string certificateSha1) =>
        IsDemo ? SavedPinReplacement.Fictional(SavedPinKind.IdentityCard) : SavedPinReplacement.ForCard(Pins, certificateSha1, IsIdle);

    private bool IsIdle() => !_disposed && !IsOperationActive;

    /// <summary>The token's public attempt counter; null when it says nothing.</summary>
    internal async Task<TokenPinRetries?> TokenPinStatusAsync(CardPinChangeTarget target)
    {
        if (IsDemo)
            return target.Certificate.IsEPass2003 ? new(TokenPinCounterMeaning.Unknown, Maximum: 10)
                : new(TokenPinCounterMeaning.Remaining, DemoMode.TokenChange == "low" ? 1 : 5, 5);
        if (_disposed || UsePhone || IsOperationActive) return null;
        Interlocked.Increment(ref _activeOperations);
        try { return await Task.Run(() => TokenPinOperation.Status(Signing, target.Certificate, target.Reader)); }
        finally { Interlocked.Decrement(ref _activeOperations); }
    }

    /// <summary>
    /// Changes a token's user PIN once (<see cref="TokenPinOperation.Run"/>). Saved PINs of the token are deleted before
    /// anything is sent. <paramref name="progress"/> runs on the UI thread.
    /// </summary>
    internal async Task<TokenPinChangeSummary> ChangeTokenPinAsync(CardPinChangeTarget target, string current, string replacement,
        string repeated, Action<TokenPinChangeStep> progress)
    {
        // The status read shares the reader; it is short and sends no PIN.
        for (var wait = 0; wait < 50 && !State.IsBusy && IsOperationActive; wait++) await Task.Delay(100);
        if (_disposed || UsePhone || IsOperationActive || !target.IsToken) return new(TokenPinEnd.Stopped);
        if (!target.Matches(State.SelectedCard, State.WalletCards, UsePhone, IsDemo)) return new(TokenPinEnd.CardChanged);
        void Report(TokenPinChangeStep step) => _ui.TryEnqueue(() => { if (!_disposed) progress(step); });
        var demo = IsDemo;
        SetBusy(true);
        try
        {
            var summary = await Task.Run(() => demo
                ? TokenPinChange.Simulate(DemoMode.TokenChange, Report, TimeSpan.FromMilliseconds(400))   // fictional tokens: nothing is sent
                : TokenPinOperation.Run(Signing, TokenPins, target.Certificate, target.Certificates, target.Reader,
                    current, replacement, repeated, Report));
            if (summary.End == TokenPinEnd.CardChanged) RereadCards(target.Reader);
            return summary;
        }
        finally
        {
            SetBusy(false);
            RaiseDetailsChanged();
        }
    }

    /// <summary>Keeps the PIN the token has just confirmed, because the person asked for it.</summary>
    internal async Task<bool> SaveChangedTokenPinAsync(CardPinChangeTarget target, string pin)
    {
        if (IsDemo) return true;
        if (_disposed) return false;
        var saved = await Task.Run(() => Consent.SaveConfirmed(target.Certificate, pin));
        if (saved)
        {
            Settings.RememberPin = true;
            Settings.Save();
        }
        RaiseDetailsChanged();
        return saved;
    }

    internal void RaiseDetailsChanged() => DetailsChanged?.Invoke();

    // MARK: - Signing

    /// <summary>Tray flyout "Semnează…": each file in its default format (PDF → PAdES-T, others → XAdES-T detached).</summary>
    public Task<OperationOutcome> SignFilesAsync(IReadOnlyList<string> paths) =>
        SignDocumentsAsync([.. paths.Select(p => new DocumentJob(p, Signing.RomanianCEIEnabled ? SignatureFormat.PadesB : SignatureFormats.Default(p)))], XadesPackaging.Detached);

    /// <summary>
    /// Signs with the selected wallet card, each document in its chosen format (a PDF can also get XAdES, written as
    /// <c>&lt;name&gt;-semnat.xml</c>). One scoped consent/PIN for the frozen batch; the certificate is checked for every file.
    /// </summary>
    public async Task<OperationOutcome> SignDocumentsAsync(IReadOnlyList<DocumentJob> jobs, XadesPackaging packaging)
    {
        if (IsDemo && jobs.Any(job => !IsDemoDocument(job.Path)))
            return new OperationOutcome(false, Loc.Get("demo_fixture_only"), []);
        var frozenJobs = jobs.ToArray();
        if (frozenJobs.Length == 0) return new OperationOutcome(false, "", []);
        if (Signing.RomanianCEIEnabled && frozenJobs.Any(job => !SignatureFormats.IsPdf(job.Path) || job.Format != SignatureFormat.PadesB))
            return new OperationOutcome(false, Loc.Get("ro_pdf_only"), []);
        if (UsePhone) return await SignWithPhoneAsync(frozenJobs, packaging);
        if (State.SelectedReader is not { } reader || State.Certificate is not { } certificate || !State.CanSign)
            return new OperationOutcome(false, State.LightLabel, []);

        var outputs = new List<string>();
        var completedInputs = new List<string>();
        var failures = new Dictionary<string, string>();
        OperationOutcome Outcome(bool success, string message, bool failed = true) => new(success, message, outputs)
        {
            CompletedInputs = completedInputs.ToArray(),
            FailedInputs = failures,
            FailedInput = !success && failed ? frozenJobs.FirstOrDefault(job => !completedInputs.Contains(job.Path))?.Path : null,
        };
        // The reason from Settings, for every PDF of the batch that has no stamp with its own.
        var reason = Stamps.Reason;
        try
        {
            SetBusy(true);
            await Task.Run(() =>
            {
                var result = _batches.Sign(frozenJobs.Select(job => new SigningDocumentJob(job.Path, job.Format, job.Stamp)).ToArray(),
                    reader, certificate.Sha1, packaging, _authorize, (job, signed) =>
                    {
                        outputs.AddRange(signed.OutputFiles);
                        completedInputs.Add(job.Path);
                        Record(Path.GetFileName(signed.OutputFiles.FirstOrDefault() ?? job.Path), IsDemo ? Loc.Get(OutcomeMessages.SignedActivityKey(demo: true)) : $"{Loc.Get(OutcomeMessages.SignedActivityKey(demo: false))} · {SignatureFormats.Label(job.Format)}",
                            true, signed.OutputFiles.FirstOrDefault(), signedOutput: true);
                    }, failed: (job, error) => failures[job.Path] = DocumentFailureText(error), reason: reason,
                    selectedCertificate: certificate);
                if (result.Error is { } failure) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(failure).Throw();
            });
            if (!certificate.IsUsbToken) Consent.LastRemainingAttempts = null;
            if (!IsDemo && outputs.Count > 0 && !certificate.IsRomanianCEI && !certificate.IsUsbToken) Cards.Remember(certificate.Der);
            return Outcome(failures.Count == 0, failures.Count == 0 ? Loc.Format(OutcomeMessages.BatchSignedKey(IsDemo), outputs.Count) : "", failed: false);
        }
        catch (CardException e) when (e.Kind == CardErrorKind.Cancelled)
        {
            return Outcome(false, "", failed: false);
        }
        catch (CardException e)
        {
            Diagnostics.ShownError(e);
            return Outcome(false, PdfFailureMessages.Text(e, Loc.Get) ?? HandleCardError(e, reader, certificate));
        }
        catch (DocumentBatchBusyException)
        {
            return Outcome(false, Loc.Get("Light_Busy"), failed: false);
        }
        catch (NotImplementedException e)
        {
            Diagnostics.ShownError(e);
            return Outcome(false, Loc.Get("Error_NotImplemented"));
        }
        catch (IOException e)
        {
            Diagnostics.ShownError(e);
            return Outcome(false, e.Message);
        }
        catch (Exception e)
        {
            AppLog.Error(e);
            Diagnostics.ShownError(e);
            return Outcome(false, Loc.Get("Error_Generic"));
        }
        finally
        {
            if (!IsDemo && outputs.Count > 0) _ = TaskbarActions.RefreshAsync(outputs.ToArray());
            SetBusy(false);
        }
    }

    /// <summary>
    /// Signs with the card on the paired phone: documents are built here, the phone's owner approves the batch,
    /// types the PIN and holds the card there. This computer asks for no PIN and touches no stored one.
    /// </summary>
    private async Task<OperationOutcome> SignWithPhoneAsync(DocumentJob[] jobs, XadesPackaging packaging)
    {
        if (Phone.LiveSession is not { } session || Phone.Certificate is not { } certificate)
            return new OperationOutcome(false, Loc.Get("phone_error_connection"), []);
        var outputs = new List<string>();
        var completedInputs = new List<string>();
        var failures = new Dictionary<string, string>();
        OperationOutcome Outcome(bool success, string message, bool failed = true) => new(success, message, outputs)
        {
            CompletedInputs = completedInputs.ToArray(),
            FailedInputs = failures,
            FailedInput = !success && failed ? jobs.FirstOrDefault(job => !completedInputs.Contains(job.Path))?.Path : null,
        };
        using var cancel = new CancellationTokenSource();
        _phoneCancel = cancel;
        // The document is built on this computer, so it takes the reason from Settings as with a reader.
        var reason = Stamps.Reason;
        try
        {
            SetBusy(true);
            await Task.Run(() =>
            {
                var signer = new PhoneDocumentSigner(Signing, session, certificate.Der,
                    new PhoneSignerBatch([.. jobs.Select(job => Path.GetFileName(job.Path))]),
                    stage => _ui.TryEnqueue(() => { if (!_disposed) Phone.Report(stage); }), cancel.Token);
                var result = new DocumentBatchSigner(signer).Sign(
                    jobs.Select(job => new SigningDocumentJob(job.Path, job.Format, job.Stamp)).ToArray(), "", certificate.Sha1,
                    packaging, _ => ConsentResult.Cancelled, (job, signed) =>
                    {
                        outputs.AddRange(signed.OutputFiles);
                        completedInputs.Add(job.Path);
                        Record(Path.GetFileName(signed.OutputFiles.FirstOrDefault() ?? job.Path),
                               $"{Loc.Get(OutcomeMessages.SignedActivityKey(demo: false))} · {signed.Format}", true,
                               signed.OutputFiles.FirstOrDefault(), signedOutput: true);
                    }, cancel.Token, (job, error) => failures[job.Path] = PhoneDocumentFailureText(error), reason);
                if (result.Error is { } failure) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(failure).Throw();
            });
            return Outcome(failures.Count == 0, failures.Count == 0 ? Loc.Format(OutcomeMessages.BatchSignedKey(false), outputs.Count) : "", failed: false);
        }
        catch (Exception e) when (e is OperationCanceledException or CardException { Kind: CardErrorKind.Cancelled })
        {
            return Outcome(false, "", failed: false);
        }
        catch (Exception e) when (e is CardException or PhoneSignerException)
        {
            // Reported by the phone or its card. A PIN saved on this computer for the same card is left alone: it was not used.
            Diagnostics.ShownError(e);
            return Outcome(false, PdfFailureMessages.Text(e, Loc.Get) ?? PhoneFailureText(e));
        }
        catch (DocumentBatchBusyException)
        {
            return Outcome(false, Loc.Get("Light_Busy"), failed: false);
        }
        catch (IOException e)
        {
            Diagnostics.ShownError(e);
            return Outcome(false, e.Message);
        }
        catch (Exception e)
        {
            AppLog.Error(e);
            Diagnostics.ShownError(e);
            return Outcome(false, Loc.Get("Error_Generic"));
        }
        finally
        {
            _phoneCancel = null;
            Phone.Report(null);
            ApplyPhoneWanted();
            if (outputs.Count > 0) _ = TaskbarActions.RefreshAsync(outputs.ToArray());
            SetBusy(false);
        }
    }

    public Task<OperationOutcome> VerifyAsync(string path, IReadOnlyList<string>? detachedDocs = null, bool recordActivity = true)
    {
        Interlocked.Increment(ref _activeOperations);
        return Task.Run(() =>
        {
            try
            {
                var result = _verifyDocument.Execute(path, detachedDocs);
                if (result.Status != VerificationStatus.Completed)
                {
                    if (result.Status == VerificationStatus.Failed && result.Error is { } error) AppLog.Error(error);
                    if (result.Error is { } shown) Diagnostics.ShownError(shown);
                    var message = result.Status == VerificationStatus.Unreadable ? result.Error!.Message
                        : Loc.Get(OutcomeMessages.VerificationFailureKey(result.Status));
                    return new OperationOutcome(false, message, []);
                }
                var allValid = result.Verdict == Verdict.Valid;
                if (recordActivity) Record(Path.GetFileName(path), Loc.Get(OutcomeMessages.VerifiedActivityKey(IsDemo)), allValid, path);
                return new OperationOutcome(allValid,
                    Loc.Get(OutcomeMessages.VerificationKey(IsDemo, DemoMode.ScreenshotCapture, result.Verdict)), [])
                    { Reports = result.Reports };
            }
            catch (Exception error)
            {
                AppLog.Error(error);
                Diagnostics.ShownError(error);
                return new OperationOutcome(false, Loc.Get("Verify_Failed"), []);
            }
            finally { Interlocked.Decrement(ref _activeOperations); }
        });
    }

    private Task? _disposeTask;
    public ValueTask DisposeAsync() => new(_disposeTask ??= DisposeCoreAsync());

    private async Task DisposeCoreAsync()
    {
        _disposed = true;
        System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged -= OnNetworkChanged;
        _phoneCancel?.Cancel();
        Phone.EndPairing();
        Phone.SetWanted(false);
        await Consent.CancelPendingAsync();
        await Updates.StopAsync();
        Mcp.Stop();
        StopDetails();
        await SecretClipboard.ExpireNowAsync();
        State.WalletChanged -= OnWalletChanged;
        State.WalletChanged -= OnWalletForDetails;
        Readers.Dispose();
        if (BrowserConnection is IAsyncDisposable asyncBrowser) await asyncBrowser.DisposeAsync();
        else (BrowserConnection as IDisposable)?.Dispose();
        await Bridge.DisposeAsync();
        // Old in-flight reads / browser work must finish before a new service generation is visible.
        while (Volatile.Read(ref _activeOperations) > 0) await Task.Delay(25);
        Consent.Dispose();
        _demo?.Dispose();
    }

    /// <summary>docs/09 §3.3 on the UI thread: drop rejected PINs, mark stuck cards, re-read swapped ones.</summary>
    /// <summary>
    /// What a document's row says when that document failed and the batch went on. A PDF the signer refused gets
    /// the app's own two sentences (<see cref="PdfFailureMessages"/>); other failures keep their wording.
    /// </summary>
    private string DocumentFailureText(Exception error)
    {
        Diagnostics.ShownError(error);
        return PdfFailureMessages.Text(error, Loc.Get) ?? (error is CardException card
            ? card.Kind == CardErrorKind.Format ? Loc.Get("Error_SignFailed") + "." : AppState.ErrorText(card.Kind)
            : "The signed document could not be saved. Check the destination folder and available disk space.");
    }

    /// <summary>The same for a document built here and signed by the phone's card.</summary>
    private string PhoneDocumentFailureText(Exception error)
    {
        Diagnostics.ShownError(error);
        return PdfFailureMessages.Text(error, Loc.Get) ?? (error is CardException { Kind: CardErrorKind.Network }
            ? AppState.ErrorText(CardErrorKind.Network) : error.Message);
    }

    /// <summary>
    /// The read-only report about the device in the chosen reader, or in the first reader that holds one
    /// (spec/diagnostics.md §2), under the app's line. Null when no reader has a device. Never asks for a PIN.
    /// </summary>
    public async Task<string?> DeviceReportAsync()
    {
        if (IsDemo || _disposed) return null;
        var reader = State.SelectedReader;
        Interlocked.Increment(ref _activeOperations);
        try
        {
            return Diagnostics.Report(await Task.Run(() => Signing.ProbeDevice(reader)));
        }
        catch (CardException)
        {
            // No reader, no device in it, or a device that does not answer: the dialog says what to do.
            return null;
        }
        catch (Exception error)
        {
            AppLog.Error(error);
            return null;
        }
        finally { Interlocked.Decrement(ref _activeOperations); }
    }

    private string HandleCardError(CardException e, string reader, CertificateSummary certificate)
    {
        switch (e.Kind)
        {
            case CardErrorKind.WrongPin:
                // Never auto-retry; drop the stored PIN; show the remaining attempts next time.
                if (!certificate.IsUsbToken && !certificate.IsRomanianCEI)
                {
                    Pins.Delete(certificate.Sha1);
                    Consent.LastRemainingAttempts = e.RemainingAttempts;
                }
                return e.RemainingAttempts is { } n ? $"{AppState.ErrorText(e.Kind)} {Loc.Format("Pin_Attempts", n)}" : AppState.ErrorText(e.Kind);
            case CardErrorKind.PinBlocked:
                if (!certificate.IsUsbToken && !certificate.IsRomanianCEI) Pins.Delete(certificate.Sha1);
                State.MarkProblem(reader, e.Kind);
                break;
            case CardErrorKind.CardNotResponding when certificate.IsUsbToken:
                State.MarkProblem(reader, e.Kind);
                return Loc.Get("Token_EpassPinUnknown");
            case CardErrorKind.TokenPinOutcomeUnknown:
                State.MarkProblem(reader, e.Kind);
                return Loc.Get("Token_MpassSacUnknown");
            case CardErrorKind.TokenPinAttemptsLow:
                State.MarkProblem(reader, e.Kind);
                return Loc.Get("Token_MpassSacPinAttemptsLow");
            case CardErrorKind.CardStateStuck:
                State.MarkProblem(reader, e.Kind);
                break;
            case CardErrorKind.CardChanged:
                // Another card sits in the reader now: read it, so the user sees who will sign before trying again.
                RereadCards(reader);
                break;
        }
        return AppState.ErrorText(e.Kind);
    }

    private void Record(string file, string action, bool success, string? path, bool signedOutput = false) =>
        _ui.TryEnqueue(() => { if (!_disposed) State.AddActivity(new ActivityItem(file, action, DateTimeOffset.Now, success, path, signedOutput)); });

    private void SetBusy(bool busy)
    {
        _busyCount = Math.Max(0, _busyCount + (busy ? 1 : -1));
        State.SetBusy(_busyCount > 0);
        if (_busyCount == 0 && _pendingSlots is { } pending) { _pendingSlots = null; OnReadersChanged(pending); }
    }
}
