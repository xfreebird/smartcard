using System.Diagnostics;
using System.Net.Http;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using MoldSign.Core;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUi()
    {
        // A blocked dispatcher cannot run its own timeout. Bound this isolated
        // process as well as each asynchronous stage of the journey.
        using var limit = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI FAIL TIMEOUT");
            Environment.Exit(124);
        }, null, 120000, Timeout.Infinite);
        var journey = new UiJourney();
        try
        {
            journey.Run();
            Console.WriteLine("APP_UI PASS SIGN CAROUSEL OPTIONS CANCEL VERIFY DOCUMENTS BROWSER SETTINGS");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("APP_UI FAIL " + journey.Stage);
            return 1;
        }
    }

    // This mode has no signing key, no user vault and no real transport.
    // Producing a PIN command or reaching a network service fails the journey.
    private sealed class UiJourney : HttpMessageHandler, ISafeNetClientProvider
    {
        private readonly string _folder = Path.Combine(Path.GetTempPath(), Path.GetRandomFileName());
        private readonly DocumentHistory _history = DocumentHistory.InMemory();
        private byte[] _public = [];
        private int _attempted, _readerEvent = 7;
        private MainWindow _window = null!;
        private bool _passed;
        internal string Stage { get; private set; } = "BOOT";

        public ClientCertificates Certificates(string reader)
        {
            Expect(reader == Reader.Name);
            return new ClientCertificates([_public], new byte[16]);
        }

        public byte[] Sign(byte[] info, byte[] selected, string pin, string reader, byte[] serial)
        {
            Interlocked.Increment(ref _attempted);
            throw new InvalidOperationException();
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Interlocked.Increment(ref _attempted);
            throw new InvalidOperationException();
        }

        private static void Expect(bool condition)
        {
            if (!condition) throw new InvalidOperationException();
        }

        internal void Run()
        {
            using var network = new HttpClient(this);
            // The installed-client path validates leaf -> issuing CA -> pinned
            // root during discovery, before any signing request can be made.
            Stage = "FIXTURE_CHAIN";
            var root = Issue(29, "Root", true);
            var issuer = Issue(30, "Issuer", true, root);
            _public = Issue(31, "Connected", false, issuer).Cert.GetEncoded();
            var saved = LegacyCardDetails.FromDer(Issue(32, "Registered", false, issuer).Cert.GetEncoded());
            var issuingCertificate = issuer.Cert.GetEncoded();
            var anchor = root.Cert.GetEncoded();
            Expect(new UsbTokenTrust(issuingCertificate, anchor).IsEligible(_public));
            Stage = "FIXTURE_SERVICE";
            var service = new LegacySigningService(
                name => name == Reader.Name ? new Reader() : throw new InvalidOperationException(),
                new TrustServices(network), issuingCertificate, anchor,
                family => family == TokenFamily.SafeNetJava ? this : throw new InvalidOperationException())
            {
                IdentityConnect = _ => throw new InvalidOperationException(),
                PinConnect = _ => throw new InvalidOperationException()
            };
            var preferences = new AppPreferences
            {
                Language = "en", Theme = "light", ExperimentalTokens = true,
                SafeNetClient = true, OutputDirectory = _folder
            };
            var manifest = (Fields)Load("manifest.json")["files"];
            var pdf = Convert.FromBase64String((string)((Fields)manifest["object-streams"])["pdfBase64"]);
            var input = Path.Combine(_folder, "Sample.pdf");
            var missing = Path.Combine(_folder, "Removed.pdf");
            Directory.CreateDirectory(_folder);
            try
            {
                File.WriteAllBytes(input, pdf);
                File.WriteAllBytes(missing, pdf);
                Stage = "WINDOW";
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                _window = new MainWindow(service,
                    () => [new ReaderStatus(Reader.Name, true, EventCount: Volatile.Read(ref _readerEvent))],
                    preferences, _history);
                var started = false;
                app.DispatcherUnhandledException += (_, e) =>
                {
                    e.Handled = true;
                    app.Shutdown(1);
                };
                _window.ContentRendered += async (_, _) =>
                {
                    if (started) return;
                    started = true;
                    try
                    {
                        await SigningAsync(input, missing, saved);
                        await VerificationAsync(input, missing);
                        Documents(input, missing);
                        await BrowserAsync();
                        await SettingsAsync(preferences, input);
                        Stage = "ISOLATION";
                        Expect(service.PinVault == null && Volatile.Read(ref _attempted) == 0);
                        Expect(Directory.GetFiles(_folder).Length == 1 && File.ReadAllBytes(input).SequenceEqual(pdf));
                        _passed = true;
                    }
                    catch (Exception error) { Console.Error.WriteLine(error.GetType().Name + " " + error.StackTrace); _passed = false; }
                    finally { if (!app.Dispatcher.HasShutdownStarted) app.Shutdown(_passed ? 0 : 1); }
                };
                Expect(app.Run(_window) == 0 && _passed);
                Stage = "CLEANUP";
            }
            finally
            {
                File.Delete(input);
                File.Delete(missing);
                Directory.Delete(_folder);
            }
        }

        private static IEnumerable<T> Controls<T>(DependencyObject parent, string? id = null) where T : FrameworkElement
        {
            if (parent is T value && (id == null || AutomationProperties.GetAutomationId(value) == id))
                yield return value;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                foreach (var child in Controls<T>(VisualTreeHelper.GetChild(parent, i), id)) yield return child;
        }

        private static T One<T>(FrameworkElement parent, string? id = null) where T : FrameworkElement
        {
            parent.UpdateLayout();
            return Controls<T>(parent, id).Single();
        }

        private static void Click(ButtonBase button)
        {
            Expect(button.IsEnabled && button.IsVisible);
            if (button is RadioButton radio) radio.IsChecked = true;
            else if (button is CheckBox box) box.IsChecked = box.IsChecked != true;
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
        }

        private void Press(string id) => Click(One<ButtonBase>(_window, id));

        private T Navigate<T>(string page) where T : FrameworkElement
        {
            Press("Nav" + page);
            Expect(((DesktopShell)_window.Content).Current == page.ToLowerInvariant());
            var view = One<T>(_window);
            Expect(view.IsVisible && view.ActualWidth > 0 && One<TextBlock>(_window, page + "PageTitle").Text.Length > 0);
            return view;
        }

        private static async Task UntilAsync(Func<bool> ready)
        {
            var clock = Stopwatch.StartNew();
            while (!ready())
            {
                if (clock.Elapsed > TimeSpan.FromSeconds(18)) throw new TimeoutException();
                await Task.Delay(40);
            }
        }

        // The dispatcher continues to pump inside ShowDialog. Schedule the
        // observer first so the same helper works for synchronous and queued UI.
        private async Task ReviewAsync(Action show, Action<Window> inspect)
        {
            async Task InspectAsync()
            {
                await Task.Delay(40);
                await UntilAsync(() => _window.OwnedWindows.OfType<Window>().Any(d => d.IsLoaded && d.IsVisible));
                var dialog = _window.OwnedWindows.OfType<Window>().Single(d => d.IsVisible);
                try
                {
                    dialog.UpdateLayout();
                    Expect(dialog.ActualWidth > 0 && dialog.ActualHeight > 0);
                    inspect(dialog);
                }
                finally { if (dialog.IsVisible) dialog.Close(); }
            }

            var observation = InspectAsync();
            show();
            await observation;
            await UntilAsync(() => _window.OwnedWindows.Count == 0);
        }

        private void FileOption(string id)
        {
            var menu = One<Button>(_window, "SignFileOptions").ContextMenu;
            var command = menu.Items.OfType<MenuItem>().Single(item => AutomationProperties.GetAutomationId(item) == id);
            Expect(command.IsEnabled);
            command.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, command));
        }

        /// <summary>An entry of the menu behind "…" on the card in front.</summary>
        private void CardOption(string id)
        {
            _window.UpdateLayout();
            // An ID card and a USB token name this button differently.
            var options = Controls<Button>(_window).Single(b => b.IsVisible &&
                (AutomationProperties.GetAutomationId(b) is "SignCardOptions" or "TokenFaceOptions"));
            Click(options);
            var menu = options.ContextMenu;
            Expect(menu is { IsOpen: true });
            var command = menu!.Items.OfType<MenuItem>().Single(item => AutomationProperties.GetAutomationId(item) == id);
            Expect(command.IsEnabled);
            menu.IsOpen = false;
            command.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, command));
        }

        private async Task SigningAsync(string input, string missing, LegacyCardDetails saved)
        {
            Stage = "SIGN_PAGE";
            var sign = One<SigningPage>(_window);
            Stage = "SIGN_DISCOVERY";
            await UntilAsync(() => sign.Selected != null);
            Stage = "SIGN_INITIAL_EVENT";
            var previous = sign.Selected!;
            Expect(previous.Reader == Reader.Name && sign.SelectedReaderEvent(previous) == 7);
            Stage = "SIGN_REFRESH";
            Interlocked.Increment(ref _readerEvent);
            await sign.RefreshReadersAsync(false);
            Stage = "SIGN_REPLACEMENT";
            await UntilAsync(() => sign.Selected != null && !ReferenceEquals(sign.Selected, previous));
            Stage = "SIGN_REPLACEMENT_EVENT";
            var live = sign.Selected!;
            Expect(live.Sha256 == previous.Sha256 && sign.SelectedReaderEvent(previous) == null &&
                sign.SelectedReaderEvent(live) == 8);
            Stage = "SIGN_QUEUE";
            sign.AddDocuments([missing, missing]);
            Expect(sign.CaptureQueue().Count == 1);
            Stage = "SIGN_ACTION";
            Expect(One<Button>(_window, "SignDocuments").IsEnabled);
            Stage = "REMOVE_FIXTURE";
            File.Delete(missing);
            Stage = "MISSING_INPUT";
            await sign.SubmitAsync();
            Expect(One<TextBlock>(sign, "SignFileError").Text.Length > 0 &&
                _history.Entries().Any(e => e.InputPath == missing && e.Outcome == "Eroare"));
            FileOption("RemoveSigningFile");
            Expect(sign.CaptureQueue().Count == 0);
            _window.SetDocument(input);

            Stage = "CAROUSEL";
            var wallet = One<CardWalletView>(sign);
            // The preview deliberately ignores the desktop card store. Feed
            // only synthetic public metadata into the actual rendered wallet.
            wallet.Update([live], TextCatalog.Get("Status_Ready"), saved: [saved]);
            Press("CardNext");
            Expect(sign.Selected == null && wallet.SavedPreview?.Sha256 == saved.Sha256 &&
                !One<Button>(_window, "SignDocuments").IsEnabled);
            await ReviewAsync(() => CardOption("SignCardDetails"), dialog =>
            {
                Expect(AutomationProperties.GetAutomationId(dialog) == "CardDetailsDialog");
                Expect(Controls<TextBox>(dialog).Any(t => t.IsReadOnly && t.Text == saved.Holder));
                Expect(!Controls<Button>(dialog, "IdentityRead").Any());
            });
            Press("CardPrevious");
            Expect(ReferenceEquals(sign.Selected, live) && wallet.SavedPreview == null &&
                One<Button>(_window, "SignDocuments").IsEnabled);
            await ReviewAsync(() => CardOption("SignCardDetails"), dialog =>
            {
                Expect(Controls<TextBox>(dialog).Any(t => t.IsReadOnly && t.Text == live.Details.Holder));
                Expect(One<Button>(dialog, "ExportCertificate").IsEnabled);
            });

            Stage = "OPTIONS";
            FileOption("SignFormat1");
            LegacySigningOptions Options() => sign.CaptureQueue().Single().Options;
            Expect(Options().Format == LegacySignatureFormat.XadesBes);
            await ReviewAsync(() => FileOption("EditSigningFile"), dialog =>
            {
                One<ComboBox>(dialog, "DocumentFormat").SelectedIndex = 2;
                One<ComboBox>(dialog, "DocumentPackaging").SelectedIndex = 1;
                Click(One<Button>(dialog, "DocumentCancel"));
            });
            Expect(Options().Format == LegacySignatureFormat.XadesBes && Options().Packaging == XadesPackaging.Detached);
            await ReviewAsync(() => FileOption("EditSigningFile"), dialog =>
            {
                One<ComboBox>(dialog, "DocumentFormat").SelectedIndex = 2;
                One<ComboBox>(dialog, "DocumentPackaging").SelectedIndex = 1;
                Click(One<Button>(dialog, "DocumentApply"));
            });
            Expect(Options().Format == LegacySignatureFormat.XadesT && Options().Packaging == XadesPackaging.Enveloping);
            FileOption("SignFormat0");
            One<Expander>(sign, "SignAdvanced").IsExpanded = true;
            One<ComboBox>(sign, "SigningReason").SelectedIndex = 1;
            Expect(Options().Format == LegacySignatureFormat.PadesT && Options().Reason == PdfSignatureReason.Approved);

            Stage = "CANCEL";
            await ReviewAsync(() => Press("SignDocuments"), dialog =>
            {
                Expect(AutomationProperties.GetAutomationId(dialog) == "SigningApproval");
                Expect(!One<Button>(dialog, "PinSubmit").IsEnabled);
                // Saving the PIN is shown with the reason, but there is no storage to save it in.
                Expect(!Controls<CheckBox>(dialog).Any(box => box.IsVisible && box.IsEnabled));
                Click(One<Button>(dialog, "PinCancel"));
            });
            await UntilAsync(() => sign.IsEnabled && _history.Entries().Any(e => e.InputPath == input && e.Outcome == "Anulat"));
            Expect(sign.CaptureQueue().Single().Path == input && _history.SavedOutputs().Count == 0);
        }

        private async Task VerificationAsync(string input, string missing)
        {
            Stage = "VERIFY";
            var verify = Navigate<VerificationPage>("Verify");
            verify.OpenFiles([input, input, missing]);
            await UntilAsync(() =>
            {
                verify.UpdateLayout();
                return Controls<TextBlock>(verify, "VerificationOutcome").Count() == 1 &&
                    Controls<TextBlock>(verify).Any(t => t.Text == DocumentFileActions.UnavailableMessage(missing));
            });
            Expect(Controls<TextBlock>(verify, "VerificationFileName").Count() == 2);
            Expect(_history.Entries().Any(e => e.InputPath == input && e.Outcome == "Fără semnături"));
            Press("VerifyClearResults");
            verify.UpdateLayout();
            Expect(!Controls<TextBlock>(verify, "VerificationFileName").Any());
        }

        private void Documents(string input, string missing)
        {
            Stage = "DOCUMENTS";
            // A saved history record can outlive an output deleted in Explorer.
            Expect(_history.Record(input, missing, "PAdES-T", "Semnat"));
            var docs = Navigate<DocumentsPage>("Documents");
            docs.Refresh();
            Expect(One<TextBlock>(docs, "SavedDocumentName").Text == Path.GetFileName(missing));
            Expect(!One<Button>(docs, "ClearDocuments").IsVisible);
            var verifyName = Ui.Translate("Verifică") + " · " + CardDetailsView.Display(missing);
            var check = Controls<Button>(docs).Single(b => AutomationProperties.GetName(b) == verifyName);
            Click(check);
            Expect(Controls<TextBlock>(docs).Any(t => t.Text == DocumentFileActions.UnavailableMessage(missing)));
            Press("HistoryFilter");
            Expect(One<Button>(docs, "ClearDocuments").IsEnabled);
            Expect(Controls<TextBlock>(docs, "SavedDocumentName").Any(t => t.Text == Path.GetFileName(input)));
            Press("SignedFilter");
            Expect(One<TextBlock>(docs, "SavedDocumentName").Text == Path.GetFileName(missing));
        }

        private async Task BrowserAsync()
        {
            Stage = "BROWSER";
            var browser = Navigate<BrowserPage>("Browser");
            Expect(!One<Button>(browser, "BrowserGo").IsEnabled && !One<Button>(browser, "BrowserTile_msign").IsEnabled);
            Expect(!Controls<Button>(browser, "BrowserImportIdentity").Any());
            const string address = "https://example.invalid/service";
            One<TextBox>(browser, "BrowserAddress").Text = address;
            await ReviewAsync(() => Press("BrowserAdd"), editor =>
            {
                var title = One<TextBox>(editor, "BookmarkTitle");
                var url = One<TextBox>(editor, "BookmarkAddress");
                var save = Controls<Button>(editor).Single(b => b.IsDefault);
                Expect(url.Text == address);
                title.Text = "Offline service";
                url.Text = "file:///test.pdf";
                Click(save);
                Expect(editor.IsVisible);
                url.Text = address;
                Click(save);
            });
            browser.UpdateLayout();
            var tile = Controls<Button>(browser).Single(b => Equals(b.ToolTip, address));
            Expect(!tile.IsEnabled);
            Press("BrowserManage");
            browser.UpdateLayout();
            var edit = Controls<Button>(browser).Single(b => Equals(b.ToolTip, address));
            await ReviewAsync(() => Click(edit), editor =>
            {
                Expect(One<TextBox>(editor, "BookmarkTitle").Text == "Offline service");
                Click(Controls<Button>(editor).Single(b => b.IsCancel));
            });
            Press("BrowserManage");
            Expect(!One<Button>(browser, "BrowserTile_msign").IsEnabled);
        }

        private async Task SettingsAsync(AppPreferences preferences, string input)
        {
            Stage = "SETTINGS";
            var settings = Navigate<SettingsPage>("Settings");
            foreach (var id in new[] { "SettingsPhone", "SettingsAutomation" })
                Expect(!One<Button>(settings, id).IsEnabled);
            Press("SettingsCardsAndDevices");
            Expect(!One<Button>(settings, "SettingsSavedPins").IsEnabled);
            Press("SettingsCardDetails");
            Expect(One<Button>(settings, "SettingsViewCertificate").IsEnabled &&
                !Controls<Button>(settings, "ChangePinButton").Any());
            Press("SettingsBack");
            Press("SettingsSavedCards");
            Expect(!Controls<Button>(settings, "SettingsViewCertificate").Any());
            Press("SettingsBack");
            Press("SettingsBack");
            Press("SettingsBrowser");
            Expect(!Controls<Button>(settings, "SettingsBridgeToggle").Any());
            Press("SettingsBack");

            Stage = "STAMP_SETTINGS";
            Press("SettingsStamp");
            Press("StampVisible");
            One<ComboBox>(settings, "StampLanguage").SelectedIndex = 1;
            One<ComboBox>(settings, "StampPicture").SelectedIndex = 1;
            Press("StampAppLine");
            Expect(preferences.VisibleStamp && !preferences.ShowAppName &&
                preferences.StampLanguage == "en" && preferences.StampEmblem == "none");
            Press("SettingsBack");

            Stage = "TOKEN_SETTINGS";
            Press("SettingsCardsAndDevices");
            Press("SettingsUsbTokens");
            // The demonstration shows the choices and changes none of them; --app-ui-token-settings covers the real page.
            foreach (var id in new[] { "SettingsNativeTokens", "SettingsMpassSac", "SettingsSafeNetClient", "SettingsCryptoMateClient" })
                Expect(!One<CheckBox>(settings, id).IsEnabled);
            Press("SettingsBack");
            Press("SettingsBack");

            Stage = "APPEARANCE";
            Press("SettingsGeneral");
            foreach (var id in new[] { "StartAtLoginToggle", "ShowWindowAtLoginToggle", "OpenOnCardToggle",
                         "ExplorerToggle", "SettingsOutputFolder" })
                Expect(!One<ButtonBase>(settings, id).IsEnabled);
            var oldShell = _window.Content;
            One<ComboBox>(settings, "SettingsTheme").SelectedIndex = 2;
            Expect(!ReferenceEquals(oldShell, _window.Content) && preferences.Theme == "dark");
            One<ComboBox>(_window, "SettingsLanguage").SelectedIndex = 2;
            Expect(TextCatalog.LanguageCode == "ru" && preferences.Language == "ru");
            var sign = Navigate<SigningPage>("Sign");
            await UntilAsync(() => sign.Selected != null);
            var item = sign.CaptureQueue().Single();
            Expect(item.Path == input && item.Options.Format == LegacySignatureFormat.PadesT &&
                item.Options.Reason == PdfSignatureReason.Approved);
            Expect(One<TextBlock>(_window, "SignPageTitle").Text == TextCatalog.Get("NavSign.Content"));
        }
    }
}
