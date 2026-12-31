using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using MoldSign.Core;
using MoldSign.Core.Protection;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Security;
using static MoldSign.Legacy.TextCatalog;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiValidation()
    {
        using var journey = new ValidationJourney();
        using var limit = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI_VALIDATION FAIL TIMEOUT " + journey.Stage);
            Environment.Exit(124);
        }, null, 120000, Timeout.Infinite);
        try
        {
            journey.Run();
            Console.WriteLine("APP_UI_VALIDATION PASS PDF XML STAMP SAVED_CARDS RECIPIENT");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("APP_UI_VALIDATION FAIL " + journey.Stage);
            return 1;
        }
    }

    // The only documents, certificates and selected readers in this process are fixtures.
    // Run the production dialogs on their own dispatcher, without starting the app shell.
    private sealed class ValidationJourney : HttpMessageHandler
    {
        private readonly string _folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        private readonly AppPreferences _preferences = new() { Language = "en", StampEmblem = "none" };
        private Window _owner = null!;
        private LegacySigningService _service = null!;
        private LegacyCertificate _card = null!, _replacement = null!;
        private byte[] _pdf = [];
        private int _forbidden, _connections;
        private readonly Stopwatch _elapsed = Stopwatch.StartNew();
        private volatile string _stage = "BOOT";

        // Fixed synthetic stage names and elapsed time only. The watchdog runs off-dispatcher.
        internal string Stage
        {
            get => _stage;
            private set
            {
                _stage = value;
                Console.WriteLine($"APP_UI_VALIDATION_STAGE {value} elapsedMs={_elapsed.ElapsedMilliseconds}");
            }
        }

        private string At(string name) => Path.Combine(_folder, name);

        private static void Expect(bool condition)
        {
            if (!condition) throw new InvalidOperationException();
        }

        private Exception Forbidden()
        {
            Interlocked.Increment(ref _forbidden);
            return new InvalidOperationException();
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw Forbidden();

        // A different ATR must stop decryption before any command, including authentication.
        private sealed class Disconnected(Func<Exception> forbidden) : ICardTransport
        {
            public string ReaderName => Reader.Name;
            public bool IsLocalReader => true;
            public byte[] Atr => [0x3B, 0];
            public bool UsesT0 => false;
            public byte[] Transmit(byte[] command) => throw forbidden();
            public bool PowerCycle() => throw forbidden();
            public void BeginExclusive() => throw forbidden();
            public void BeginExclusive(bool required) => throw forbidden();
            public void EndExclusive() => throw forbidden();
            public void EndExclusive(bool unpower) => throw forbidden();
            public void Dispose() { }
        }

        private void Fixtures(TrustServices offline)
        {
            Stage = "FIXTURE_SIGNER";
            var signer = Issue(90, "Review", false);
            Stage = "FIXTURE_TIMESTAMP";
            var other = Issue(91, "Review", false);
            Stage = "FIXTURE_PDF";
            var der = signer.Cert.GetEncoded();
            var atr = Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78");
            _card = new LegacyCertificate(Reader.Name, atr, der, null);
            _replacement = new LegacyCertificate(Reader.Name, atr, other.Cert.GetEncoded(), null);
            Expect(_card.Holder == _replacement.Holder && _card.Sha256 != _replacement.Sha256);
            _service = new LegacySigningService(name =>
            {
                if (name != Reader.Name || Interlocked.Increment(ref _connections) != 1) throw Forbidden();
                return new Disconnected(Forbidden);
            }, offline, der, der, _ => throw Forbidden())
            {
                PinConnect = _ => throw Forbidden(), IdentityConnect = _ => throw Forbidden()
            };

            using var key = RSA.Create();
            key.ImportParameters(DotNetUtilities.ToRSAParameters((RsaPrivateCrtKeyParameters)signer.Key.Private));
            byte[] Sign(byte[] info) =>
                key.SignHash(info.Skip(info.Length - 32).ToArray(), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            var corpus = (Fields)Load("manifest.json")["files"];
            _pdf = Convert.FromBase64String((string)((Fields)corpus["object-streams"])["pdfBase64"]);
            File.WriteAllBytes(At("unsigned.pdf"), _pdf);
            var timestamp = new Timestamp(other);
            using var http = new HttpClient(timestamp);
            var signed = new PadesSigner(new TrustServices(http)).Sign(_pdf, der, Sign);
            Expect(timestamp.Calls == 1);
            File.WriteAllBytes(At("signed.pdf"), signed);
            signed[7] ^= 1;
            File.WriteAllBytes(At("changed.pdf"), signed);
            File.WriteAllText(At("limited.pdf"), "%PDF-1.7\n" + string.Concat(
                Enumerable.Repeat("1 0 obj <<>> endobj\n", 100_001)), Encoding.ASCII);

            Stage = "FIXTURE_XML";
            File.WriteAllText(At("unsigned.xml"), "<sample/>");
            File.WriteAllBytes(At("payload.bin"), [1, 2, 3, 4]);
            Directory.CreateDirectory(At("other"));
            File.WriteAllBytes(At(@"other\payload.bin"), [1, 2, 3, 5]);
            var xml = new XadesSigner(offline);
            foreach (var mode in new[] { XadesPackaging.Detached, XadesPackaging.Enveloping })
            {
                var document = xml.Sign([At("payload.bin")], XadesFormat.Bes, mode, der, [], Sign);
                File.WriteAllBytes(At(mode == XadesPackaging.Detached ? "detached.xml" : "embedded.xml"), document);
            }
            File.WriteAllBytes(At("picture.png"), PdfStampEmblem.EncodeRaster(2, 2,
                Enumerable.Range(0, 16).Select(i => (byte)(i * 17)).ToArray()) ?? throw new InvalidOperationException());
            File.WriteAllBytes(At("broken.png"), [0, 1, 2]);
        }

        internal void Run()
        {
            Stage = "FIXTURES";
            TextCatalog.Use("en");
            using var offline = new HttpClient(this, disposeHandler: false);
            Directory.CreateDirectory(_folder);
            try
            {
                Fixtures(new TrustServices(offline));
                Stage = "WINDOW";
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                _owner = new Window { Title = "eSemnBun", Width = 790, Height = 690, Content = new Grid() };
                var started = false;
                var passed = false;
                app.DispatcherUnhandledException += (_, e) =>
                {
                    e.Handled = true;
                    app.Shutdown(1);
                };
                _owner.ContentRendered += async (_, _) =>
                {
                    if (started) return;
                    started = true;
                    try
                    {
                        await VerifyAsync();
                        await SettingsAsync();
                        await RecipientAsync();
                        await StampAsync();
                        Stage = "ISOLATION";
                        Expect(_forbidden == 0 && _connections == 1 && _service.PinVault == null);
                        Expect(File.ReadAllBytes(At("unsigned.pdf")).SequenceEqual(_pdf));
                        passed = true;
                    }
                    catch (Exception error) { Console.Error.WriteLine(error.GetType().Name + " " + error.StackTrace); passed = false; }
                    finally { if (!app.Dispatcher.HasShutdownStarted) app.Shutdown(passed ? 0 : 1); }
                };
                Expect(app.Run(_owner) == 0 && passed);
                Stage = "CLEANUP";
            }
            finally { Directory.Delete(_folder, recursive: true); }
        }

        private static IEnumerable<T> Find<T>(DependencyObject root, string? id = null) where T : FrameworkElement
        {
            if (root is T element && (id == null || AutomationProperties.GetAutomationId(element) == id))
                yield return element;
            for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
                foreach (var child in Find<T>(VisualTreeHelper.GetChild(root, index), id)) yield return child;
        }

        private static T One<T>(FrameworkElement root, string? id = null) where T : FrameworkElement
        {
            root.UpdateLayout();
            return Find<T>(root, id).Single();
        }

        private static void Click(ButtonBase button)
        {
            Expect(button.IsVisible && button.IsEnabled);
            if (button is CheckBox check) check.IsChecked = check.IsChecked != true;
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
        }

        private static void Press(FrameworkElement root, string id) => Click(One<ButtonBase>(root, id));

        private static async Task UntilAsync(Func<bool> condition)
        {
            var clock = Stopwatch.StartNew();
            while (!condition())
            {
                if (clock.Elapsed > TimeSpan.FromSeconds(20)) throw new TimeoutException();
                await Task.Delay(40);
            }
        }

        private async Task ModalAsync(Action open, Func<Window, Task> inspect)
        {
            async Task ObserveAsync()
            {
                await Task.Delay(40);
                await UntilAsync(() => _owner.OwnedWindows.OfType<Window>().Any(w => w.IsVisible && w.IsLoaded));
                var dialog = _owner.OwnedWindows.OfType<Window>().Single(w => w.IsVisible);
                try { await inspect(dialog); }
                finally { if (dialog.IsVisible) dialog.Close(); }
            }
            var observer = ObserveAsync();
            open();
            await observer;
            Expect(_owner.OwnedWindows.Count == 0);
        }

        private async Task VerifyAsync()
        {
            Stage = "VERIFY_PICKER";
            string[]? selection = null;
            var callbacks = new List<(string Path, IReadOnlyList<VerificationReport> Reports)>();
            var failHistory = false;
            var originals = false;
            var page = new VerificationPage((path, reports) =>
            {
                callbacks.Add((path, reports));
                if (failHistory) throw new IOException();
            }, detached =>
            {
                originals = detached;
                return selection;
            });
            _owner.Content = new ScrollViewer { Content = page };
            await UntilAsync(() => page.IsLoaded);
            void Clear()
            {
                Press(page, "VerifyClearResults");
                page.UpdateLayout();
                Expect(!Find<TextBlock>(page, "VerificationFileName").Any());
            }
            Button Icon(string label, bool last = false)
            {
                page.UpdateLayout();
                var buttons = Find<Button>(page).Where(b => Equals(b.ToolTip, Ui.Translate(label)));
                return last ? buttons.Last() : buttons.First();
            }
            bool HasText(string text)
            {
                page.UpdateLayout();
                return Find<TextBlock>(page).Any(t => t.IsVisible && t.Text.Contains(text));
            }
            void Disclosure(string id)
            {
                var expander = One<Expander>(page, id);
                Expect(!expander.IsExpanded && expander.Content == null);
                expander.IsExpanded = true;
                page.UpdateLayout();
                var details = expander.Content as StackPanel ?? throw new System.InvalidOperationException("Expander '" + id + "' content is not a StackPanel after expansion.");
                Expect(details.Children.OfType<Grid>().Count() >= 2);
                expander.IsExpanded = false;
                expander.IsExpanded = true;
                Expect(ReferenceEquals(details, expander.Content));
            }
            async Task<IReadOnlyList<VerificationReport>> ObserveAsync(Action dispatch, string name, string label)
            {
                var before = callbacks.Count;
                dispatch();
                await UntilAsync(() => callbacks.Count > before);
                var result = callbacks.Last();
                Expect(callbacks.Count == before + 1 && result.Path == At(name));
                Expect(One<TextBlock>(page, "VerificationOutcome").Text == Ui.Translate(label));
                Expect(One<TextBlock>(page, "VerificationFilePath").Text.Contains(At(name)));
                return result.Reports;
            }
            Task<IReadOnlyList<VerificationReport>> OpenAsync(string name, string label)
            {
                selection = [At(name), At(name)];
                return ObserveAsync(() => Press(page, "ChooseDocuments"), name, label);
            }
            const string unknown = "Nu poate fi confirmată", invalid = "Semnătură invalidă", unsigned = "Nu s-au găsit semnături";
            Press(page, "ChooseDocuments");
            Expect(!originals && callbacks.Count == 0);
            page.OpenFiles([At("payload.bin"), "\0"]);
            Expect(callbacks.Count == 0 && HasText("Unable to open"));
            Stage = "VERIFY_PDF";
            var pdf = (await OpenAsync("signed.pdf", unknown)).Single();
            Expect(pdf.ContentIntact && pdf.SignatureValid && !pdf.ChainTrusted && pdf.TimestampImprintValid == true);
            Expect(!pdf.TimestampSignatureValidated && !pdf.RevocationValidated &&
                Find<TextBox>(page).Any(t => t.IsReadOnly && t.Text == pdf.Signer));
            Disclosure("VerifyCertificateDetails");
            Disclosure("VerifyTechnicalDetails");
            failHistory = true;
            var recheck = await ObserveAsync(() => Click(Icon("Verifică")), "signed.pdf", unknown);
            Expect(recheck.Single().SignatureValid && HasText("not be saved in history"));
            failHistory = false;
            Click(Icon("Elimină fișierul"));
            Expect(One<Button>(page, "ChooseDocuments").IsVisible);
            var changed = (await OpenAsync("changed.pdf", invalid)).Single();
            Expect(!changed.ContentIntact && changed.SignatureValid && !changed.VerificationIncomplete);
            Clear();
            Expect((await OpenAsync("unsigned.pdf", unsigned)).Count == 0);
            Clear();
            Stage = "VERIFY_LIMIT";
            var limited = (await OpenAsync("limited.pdf", "Verification could not complete")).Single();
            Expect(limited.VerificationIncomplete && One<TextBlock>(page, "VerificationIncompleteResult").IsVisible);
            Expect(!Find<Expander>(page).Any());
            Clear();

            Stage = "VERIFY_XML";
            Expect((await OpenAsync("unsigned.xml", unsigned)).Count == 0);
            Clear();
            var embedded = (await OpenAsync("embedded.xml", unknown)).Single();
            Expect(embedded.Kind == "XAdES" && embedded.Level == "XAdES-BES" && embedded.SignatureValid && embedded.ContentIntact);
            Disclosure("VerifyTechnicalDetails");
            Clear();
            Stage = "VERIFY_DETACHED";
            var missing = (await OpenAsync("detached.xml", invalid)).Single();
            Expect(missing.MissingDetachedReferences.Count == 1 && HasText("Missing files"));
            void PickOriginal()
            {
                page.UpdateLayout();
                Click(Find<Button>(page).Single(b => Equals(b.Content, Ui.Translate("Alege documentele semnate…"))));
            }
            var count = callbacks.Count;
            selection = null;
            PickOriginal();
            Expect(originals && callbacks.Count == count);
            selection = [At("payload.bin"), At(@"other\payload.bin")];
            PickOriginal();
            Expect(callbacks.Count == count && HasText("distinct names"));
            selection = [At("detached.xml")];
            PickOriginal();
            Expect(callbacks.Count == count && !Find<TextBlock>(page, "VerificationOriginalPath").Any());
            selection = [At(@"other\payload.bin")];
            var tampered = (await ObserveAsync(PickOriginal, "detached.xml", invalid)).Single();
            Expect(!tampered.ContentIntact && tampered.SignatureValid && tampered.MissingDetachedReferences.Count == 0);
            var removed = await ObserveAsync(() => Click(Icon("Elimină fișierul", last: true)), "detached.xml", invalid);
            Expect(removed.Single().MissingDetachedReferences.Count == 1);
            selection = [At("payload.bin")];
            var complete = (await ObserveAsync(PickOriginal, "detached.xml", unknown)).Single();
            Expect(complete.SignatureValid && complete.ContentIntact && complete.MissingDetachedReferences.Count == 0);
            Expect(One<TextBlock>(page, "VerificationOriginalPath").Text == At("payload.bin"));
            Clear();
            // Clear an active row before its continuation runs. A re-open must own the only result.
            page.OpenFiles([At("signed.pdf")]);
            Clear();
            count = callbacks.Count;
            Expect((await OpenAsync("signed.pdf", unknown)).Single().ContentIntact && callbacks.Count == count + 1);
            Clear();
        }

        private async Task SettingsAsync()
        {
            Stage = "SETTINGS_SAVE";
            var store = new LegacyCardStore(At("cards"), bytes => bytes.ToArray(), bytes => bytes.ToArray());
            LegacyCertificate? selected = null;
            string? displayed = null;
            bool connected = false;
            var message = "";
            var settings = new SettingsPage(_preferences, _service, store, () => selected, value => message = value,
                () => throw Forbidden(), (details, live) => { displayed = details.Sha256; connected = live; });
            _owner.Content = new ScrollViewer { Content = settings };
            await UntilAsync(() => settings.IsLoaded);
            void Open(string id)
            {
                Press(settings, id);
                settings.UpdateLayout();
            }
            void Back() => Open("SettingsBack");
            Open("SettingsCardsAndDevices");
            Open("SettingsCardDetails");
            Expect(!Find<Button>(settings, "SettingsViewCertificate").Any());
            selected = _card;
            settings.RefreshCard();
            Open("SettingsViewCertificate");
            Expect(connected && displayed == _card.Sha256);
            Open("SettingsSaveCard");
            settings.UpdateLayout();
            Expect(store.Contains(_card.Sha256) && !store.Contains(_replacement.Sha256) && message == "Card saved.");
            Expect(!Find<Button>(settings, "SettingsSaveCard").Any());
            Back();
            Stage = "SETTINGS_REOPEN";
            selected = _replacement;
            Open("SettingsSavedCards");
            Open("SettingsViewCertificate");
            Expect(!connected && displayed == _card.Sha256 && One<Button>(settings, "SettingsForgetCard").IsEnabled);
            Expect(!Find<Button>(settings, "ChangePinButton").Any());
            Back();
            Open("SettingsCardDetails");
            Open("SettingsViewCertificate");
            Expect(connected && displayed == _replacement.Sha256 && One<Button>(settings, "SettingsSaveCard").IsEnabled);
            Back();
            Expect(store.Forget(_card.Sha256));
            Open("SettingsSavedCards");
            Expect(Find<TextBlock>(settings).Any(t => t.Text == Get("card_saved_empty")));
            Back();
            Open("SettingsSavedPins");
            Expect(message == "Saved PINs are unavailable.");
            using var empty = new LegacyPinVault(At("empty"), (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
            settings.PinVault = empty;
            Open("SettingsSavedPins");
            Expect(One<SavedPinsPage>(settings).IsVisible);
            Back();
            Back();
            Open("SettingsAbout");
            settings.UpdateLayout();
            Expect(Find<Button>(settings).Count(b => b.ToolTip is string url &&
                url.StartsWith("https://esemnbun.md/", StringComparison.Ordinal)) == 2);
            Back();
            Expect(_connections == 0 && _forbidden == 0);
        }

        private async Task RecipientAsync()
        {
            const CertificateRecipientPolicy policy = CertificateRecipientPolicy.CardPublicKey;
            var primary = new CardEncryptionIdentity(new EncryptionKey("a", "Current", 2, 256, 4, 8, 2),
                _card.CopyDer(), policy);
            var secondary = new CardEncryptionIdentity(new EncryptionKey("b", "Alternative", 3, 256, 4, 8, 3),
                _replacement.CopyDer(), policy);
            var current = _card;
            var reads = 0;
            string? destination = null;
            using var release = new ManualResetEventSlim();
            IReadOnlyList<CardEncryptionIdentity> Discover(LegacyCertificate selection, CertificateRecipientPolicy requested)
            {
                if (!ReferenceEquals(selection, _card) || requested != policy || _owner.Dispatcher.CheckAccess())
                    throw Forbidden();
                var request = Interlocked.Increment(ref reads);
                if (request == 1 && !release.Wait(TimeSpan.FromSeconds(10))) throw Forbidden();
                return request == 2 ? [secondary, primary] : [primary];
            }
            static Task Idle(Window window) => UntilAsync(() => One<Button>(window, "ProtectionCancel").IsEnabled);
            static async Task Act(Window window, string id)
            {
                Press(window, id);
                await Idle(window);
            }
            static string Status(Window window) => One<TextBlock>(window, "ProtectionStatus").Text;
            Task Open(string path, Func<Window, Task> check) =>
                ModalAsync(() => FileProtectionWindow.Show(_owner, path, _service, () => current,
                    pickPath: _ => throw Forbidden(), savePath: (_, _) => destination, readPublicKeys: Discover),
                    async window =>
                    {
                        await Idle(window);
                        await check(window);
                        Press(window, "ProtectionCancel");
                        Expect(!window.IsVisible);
                    });

            Stage = "RECIPIENT_SELECTION";
            await Open(At("payload.bin"), async dialog =>
            {
                var submit = One<Button>(dialog, "ProtectionSubmit");
                var operation = One<ComboBox>(dialog, "ProtectionOperation");
                operation.SelectedIndex = 1;
                await Idle(dialog);
                operation.SelectedIndex = 0;
                One<ComboBox>(dialog, "ProtectionMethod").SelectedIndex = 1;
                Press(dialog, "ProtectionCardPublicKey");
                Press(dialog, "ProtectionReadCard");
                try
                {
                    await UntilAsync(() => Volatile.Read(ref reads) == 1);
                    current = _replacement;
                }
                finally { release.Set(); }
                await Idle(dialog);
                Expect(Status(dialog) == Get("protect_no_key") && !submit.IsEnabled);
                current = _card;
                await Act(dialog, "ProtectionReadCard");
                var keys = One<ComboBox>(dialog, "ProtectionIdentity");
                Expect(keys.IsVisible && keys.Items.Count == 2 && keys.SelectedIndex == -1 && !submit.IsEnabled);
                keys.SelectedIndex = 1;
                Expect(submit.IsEnabled);
                Stage = "RECIPIENT_EXPORT";
                await Act(dialog, "ProtectionExport");
                destination = At("payload.bin");
                await Act(dialog, "ProtectionExport");
                Expect(Status(dialog) == Get("protect_error") && File.ReadAllBytes(destination).SequenceEqual(new byte[] { 1, 2, 3, 4 }));
                destination = At("public.cer");
                await Act(dialog, "ProtectionExport");
                Expect(Status(dialog) == Get("protect_saved") && File.ReadAllBytes(destination).SequenceEqual(primary.Certificate));
                current = _replacement;
                await Act(dialog, "ProtectionSubmit");
                Expect(Status(dialog) == Get("protect_no_key") && !submit.IsEnabled && _connections == 0);
                current = _card;
                await Act(dialog, "ProtectionReadCard");
                Expect(submit.IsEnabled && !keys.IsVisible);
                await Act(dialog, "ProtectionSubmit");
                Expect(Status(dialog) == Get("protect_ready"));
                destination = At("encrypted.p7m");
                await Act(dialog, "ProtectionSubmit");
                Expect(LegacyFileProtection.IsRecipientEnvelope(destination));
            });

            Stage = "RECIPIENT_DISCONNECTED";
            destination = null;
            await Open(At("encrypted.p7m"), async dialog =>
            {
                Expect(One<ComboBox>(dialog, "ProtectionOperation").SelectedIndex == 1);
                Expect(One<ComboBox>(dialog, "ProtectionMethod").SelectedIndex == 1);
                Press(dialog, "ProtectionCardPublicKey");
                await Act(dialog, "ProtectionReadCard");
                var secret = One<PasswordBox>(dialog, "DecryptionPin");
                var submit = One<Button>(dialog, "ProtectionSubmit");
                Expect(secret.IsVisible && !submit.IsEnabled && reads == 4);
                secret.Password = new string('0', 3);
                await Act(dialog, "ProtectionSubmit");
                Expect(!submit.IsEnabled && secret.Password.Length == 0 && _connections == 0);
                secret.Password = new string('0', 4);
                await Act(dialog, "ProtectionSubmit");
                Expect(_connections == 1 && _forbidden == 0 && !submit.IsVisible && secret.Password.Length == 0);
                Expect(Status(dialog).Contains("Decryption failed"));
            });
        }

        private async Task StampAsync()
        {
            Stage = "STAMP_CHANGED_DOCUMENT";
            string? picture = null;
            var stale = new LegacySigningOptions(Stamp: new PdfStampPlacement(
                DocumentSHA256: new string('0', 64), Emblem: PdfStampEmblem.None));
            LegacySigningOptions? result = null;
            await ModalAsync(() => result = DocumentOptionsWindow.Edit(_owner, At("unsigned.pdf"), stale,
                _preferences, () => picture), async dialog =>
            {
                var apply = One<Button>(dialog, "DocumentApply");
                var notice = One<TextBlock>(dialog, "DocumentNotice");
                await UntilAsync(() => Find<PdfPreview>(dialog).Any(p => p.IsReady));
                var preview = One<PdfPreview>(dialog);
                Expect(preview.PageCount == 2 && !apply.IsEnabled && notice.Text.Contains("file changed"));
                Click(Find<Button>(dialog).Single(b => Equals(b.Content, "Place again")));
                Stage = "STAMP_CHOICES";
                var scope = One<ComboBox>(dialog, "StampScope");
                scope.SelectedIndex = 1;
                Expect(One<CheckBox>(dialog, "StampSamePlace").IsVisible);
                scope.SelectedIndex = 2;
                var pages = One<TextBox>(dialog, "StampPages");
                pages.Text = "3";
                Expect(!apply.IsEnabled && notice.Text == TextCatalog.Format("Stamp_PagesInvalid", 2));
                pages.Text = "1,2";
                One<ComboBox>(dialog, "DocumentReason").SelectedIndex = 2;
                One<ComboBox>(dialog, "DocumentReason").SelectedIndex = 3;
                var reason = One<TextBox>(dialog, "DocumentCustomReason");
                Expect(reason.IsVisible && reason.MaxLength == PdfSignatureReason.MaximumLength);
                reason.Text = "Reviewed offline";
                One<ComboBox>(dialog, "StampLanguage").SelectedIndex = 1;
                Press(dialog, "StampShowsAppName");
                One<ComboBox>(dialog, "StampPicture").SelectedIndex = 2;
                dialog.UpdateLayout();
                var choose = Find<Button>(dialog).Single(b => Equals(b.Content, Get("Stamp_PictureChoose")));
                Click(choose);
                Expect(!apply.IsEnabled && notice.Text == Get("Stamp_PictureInvalid"));
                picture = At("broken.png");
                Click(choose);
                await UntilAsync(() => choose.IsEnabled);
                Expect(!apply.IsEnabled && notice.Text == Get("Stamp_PictureInvalid"));
                Stage = "STAMP_RASTER";
                picture = At("picture.png");
                Click(choose);
                await UntilAsync(() => choose.IsEnabled && apply.IsEnabled);
                Expect(preview.StampContent is Image { Source: not null } && preview.Stamp.HasValue);

                Stage = "STAMP_PAGES";
                pages.Text = "2";
                Expect(preview.Stamp == null && notice.Text.Contains("outside your selection"));
                pages.Text = "1-2";
                Press(dialog, "StampSamePlace");
                var page = Find<Canvas>(preview).Single(c => c.Focusable);
                var start = preview.Stamp!.Value;
                var arrow = new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(page),
                    Environment.TickCount, Key.Right) { RoutedEvent = Keyboard.KeyDownEvent };
                page.RaiseEvent(arrow);
                Expect(arrow.Handled && preview.Stamp!.Value.X > start.X);
                preview.PageIndex = 1;
                await UntilAsync(() => preview.IsReady && apply.IsEnabled);
                Expect(preview.PageIndex == 1 && preview.Stamp.HasValue);
                Click(apply);
            });

            var saved = result ?? throw new InvalidOperationException();
            var stamp = saved.Stamp ?? throw new InvalidOperationException();
            Expect(saved.Reason?.CustomText == "Reviewed offline" && saved.Reason == stamp.Reason);
            Expect(stamp.Language == PdfStampLanguage.En && !stamp.ShowsAppName && stamp.Emblem?.Kind == PdfStampEmblemKind.Raster);
            Expect(stamp.DocumentSHA256 == stamp.BoundTo(_pdf).DocumentSHA256 && stamp.CanApplyTo(_pdf));
            Expect(stamp.StampedPages(2).OrderBy(i => i).SequenceEqual(new[] { 0, 1 }) && stamp.PlaceOn(0).X > stamp.PlaceOn(1).X);
            Stage = "STAMP_SNAPSHOT";
            using var withdrawn = new CancellationTokenSource();
            await ModalAsync(() =>
            {
                result = DocumentOptionsWindow.EditSnapshot(_owner, "detached.pdf", _pdf, saved, _preferences, withdrawn.Token);
                Stage = "STAMP_SNAPSHOT_RETURNED";
            }, async dialog =>
            {
                Stage = "STAMP_SNAPSHOT_PAGE";
                Expect(One<ComboBox>(dialog, "DocumentFormat").Items.Count == 1);
                // Keep one combined deadline for the page and the artwork.
                await UntilAsync(() =>
                {
                    if (!Find<PdfPreview>(dialog).Any(p => p.IsReady)) return false;
                    if (Stage == "STAMP_SNAPSHOT_PAGE") Stage = "STAMP_SNAPSHOT_ARTWORK";
                    return One<Button>(dialog, "DocumentApply").IsEnabled;
                });
                Expect(One<TextBox>(dialog, "DocumentCustomReason").Text == "Reviewed offline");
                Stage = "STAMP_SNAPSHOT_CANCEL";
                withdrawn.Cancel();
                Stage = "STAMP_SNAPSHOT_DISMISS";
                await UntilAsync(() => !dialog.IsVisible);
            });
            Stage = "STAMP_SNAPSHOT_PRECANCELLED";
            Expect(result == null && DocumentOptionsWindow.EditSnapshot(_owner, "detached.pdf", _pdf, saved,
                _preferences, withdrawn.Token) == null);
            Expect(_owner.OwnedWindows.Count == 0);
            Stage = "STAMP_UNAVAILABLE";
            await ModalAsync(() => result = DocumentOptionsWindow.Edit(_owner, At("absent.pdf"), new(), _preferences), async dialog =>
            {
                var apply = One<Button>(dialog, "DocumentApply");
                var notice = One<TextBlock>(dialog, "DocumentNotice");
                await UntilAsync(() => notice.Text.Contains(Get("Stamp_Unavailable")));
                Expect(!apply.IsEnabled);
                Press(dialog, "StampVisible");
                One<ComboBox>(dialog, "DocumentReason").SelectedIndex = 1;
                Expect(apply.IsEnabled);
                Click(apply);
            });
            Expect(result is { Stamp: null } && result.Reason == PdfSignatureReason.Approved);
        }
    }
}
