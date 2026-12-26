using System.Diagnostics;
using System.Net.Http;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;
using MoldSign.Core.Protection;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiDocuments()
    {
        using var journey = new DocumentJourney();
        using var limit = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI_DOCUMENTS FAIL TIMEOUT " + journey.Stage);
            Environment.Exit(124);
        }, null, 120000, Timeout.Infinite);
        try
        {
            journey.Run();
            Console.WriteLine("APP_UI_DOCUMENTS PASS PASSWORD RECIPIENT OUTPUT_GUARDS IDENTITY PHOTO CANCEL");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("APP_UI_DOCUMENTS FAIL " + journey.Stage);
            return 1;
        }
    }

    // Redirect just the native file choosers. Exercise the modal windows, validation,
    // asynchronous transformations, exclusive output creation and teardown unchanged.
    private sealed class DocumentJourney : HttpMessageHandler
    {
        private readonly string _folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        private readonly byte[] _input = Enumerable.Range(0, 257).Select(i => (byte)(i % 251)).ToArray();
        private readonly string _password = Guid.NewGuid().ToString("N");
        private Window _owner = null!;
        private LegacySigningService _service = null!;
        private byte[] _der = [];
        private string? _source, _destination, _photo;
        private int _forbidden, _saves;
        internal string Stage { get; private set; } = "BOOT";

        private string FileAt(string name) => Path.Combine(_folder, name);
        private static void Expect(bool valid)
        {
            if (!valid) throw new InvalidOperationException();
        }

        private Exception Forbidden()
        {
            Interlocked.Increment(ref _forbidden);
            return new InvalidOperationException();
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) =>
            throw Forbidden();

        internal void Run()
        {
            Stage = "FIXTURES";
            TextCatalog.Use("en");
            _der = Issue(71, "Document", false).Cert.GetEncoded();
            using var network = new HttpClient(this, disposeHandler: false);
            _service = new LegacySigningService(
                name => name == Reader.Name ? new Reader() : throw Forbidden(),
                new TrustServices(network), _der, _der, _ => throw Forbidden())
            {
                IdentityConnect = _ => throw Forbidden(),
                PinConnect = _ => throw Forbidden()
            };
            Directory.CreateDirectory(_folder);
            try
            {
                ProtectedFileIO.SaveNew(FileAt("input.bin"), _input);
                ProtectedFileIO.SaveNew(FileAt("signing.cer"), _der);
                CreatePhoto();
                Stage = "PHOTO_DECODER";
                var loader = typeof(CardIdentityWindow).GetMethod("LoadPhoto",
                    System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.NonPublic)!;
                try
                {
                    var decoded = Task.Run(() => loader.Invoke(null,
                        new object[] { FileAt("reference.png"), CancellationToken.None })).GetAwaiter().GetResult();
                    Expect(decoded is BitmapSource { PixelWidth: 2, PixelHeight: 2, IsFrozen: true });
                }
                catch (System.Reflection.TargetInvocationException failure)
                {
                    Console.Error.WriteLine("PHOTO_DECODER " + failure.InnerException?.GetType().Name);
                    throw;
                }
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                // ContentRendered needs initial content before the identity page replaces it.
                _owner = new Window { Title = "eSemnBun", Width = 720, Height = 650, Content = new Grid() };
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
                        await EncryptAsync();
                        await DecryptAsync(wrong: true);
                        await DecryptAsync(wrong: false);
                        await RecipientAsync();
                        await IdentityAsync();
                        Stage = "ISOLATION";
                        Expect(Volatile.Read(ref _forbidden) == 0 && _service.PinVault == null);
                        Expect(File.ReadAllBytes(FileAt("input.bin")).SequenceEqual(_input));
                        Expect(File.ReadAllBytes(FileAt("signing.cer")).SequenceEqual(_der));
                        passed = true;
                    }
                    catch (Exception) { passed = false; }
                    finally { if (!app.Dispatcher.HasShutdownStarted) app.Shutdown(passed ? 0 : 1); }
                };
                Expect(app.Run(_owner) == 0 && passed);
                Stage = "CLEANUP";
            }
            finally
            {
                foreach (var name in new[] { "input.bin", "signing.cer", "reference.png", "password.p7m",
                    "unexpected.bin", "restored.bin", "recipient.p7m" }) File.Delete(FileAt(name));
                Directory.Delete(_folder);
            }
        }

        private static IEnumerable<T> Find<T>(DependencyObject root) where T : FrameworkElement
        {
            if (root is T item) yield return item;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                foreach (var nested in Find<T>(VisualTreeHelper.GetChild(root, i))) yield return nested;
        }

        private static T Control<T>(FrameworkElement root, string id) where T : FrameworkElement
        {
            root.UpdateLayout();
            return Find<T>(root).Single(c => AutomationProperties.GetAutomationId(c) == id);
        }

        private static void Press(ButtonBase button)
        {
            Expect(button.IsVisible && button.IsEnabled);
            if (button is CheckBox toggle) toggle.IsChecked = toggle.IsChecked != true;
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
        }

        private static async Task UntilAsync(Func<bool> ready)
        {
            var clock = Stopwatch.StartNew();
            while (!ready())
            {
                if (clock.Elapsed > TimeSpan.FromSeconds(20)) throw new TimeoutException();
                await Task.Delay(40);
            }
        }

        private async Task ModalAsync(Action open, Func<Window, Task> check)
        {
            // ShowDialog starts its own dispatcher loop before returning.
            async Task ObserveAsync()
            {
                await Task.Delay(40);
                await UntilAsync(() => _owner.OwnedWindows.OfType<Window>().Any(w => w.IsLoaded && w.IsVisible));
                var dialog = _owner.OwnedWindows.OfType<Window>().Single(w => w.IsVisible);
                try
                {
                    dialog.UpdateLayout();
                    Expect(dialog.ActualWidth > 0 && dialog.ActualHeight > 0);
                    await check(dialog);
                }
                finally { if (dialog.IsVisible) dialog.Close(); }
            }

            var observation = ObserveAsync();
            open();
            await observation;
            Expect(_owner.OwnedWindows.Count == 0);
        }

        private static Task IdleAsync(Window window)
        {
            var cancel = Control<Button>(window, "ProtectionCancel");
            return UntilAsync(() => cancel.IsEnabled);
        }

        private static async Task PressAsync(Window window, string id = "ProtectionSubmit")
        {
            Press(Control<Button>(window, id));
            await IdleAsync(window);
        }

        private static string Status(Window window) => Control<TextBlock>(window, "ProtectionStatus").Text;

        private Task ProtectionAsync(string source, Func<Window, Task> inspect)
        {
            _source = _destination = null;
            return ModalAsync(() => FileProtectionWindow.Show(_owner, source, _service, () => null,
                pickPath: certificate => certificate ? FileAt("signing.cer") : _source,
                savePath: (_, _) => { _saves++; return _destination; }), async window =>
            {
                await IdleAsync(window);
                await inspect(window);
                Press(Control<Button>(window, "ProtectionCancel"));
                Expect(!window.IsVisible);
            });
        }

        private async Task SaveAsync(Window window, string file)
        {
            var count = _saves;
            _destination = FileAt(file);
            Expect(!File.Exists(_destination));
            await PressAsync(window);
            Expect(_saves == count + 1 && File.Exists(_destination));
            Expect(Status(window).StartsWith(Get("protect_saved"), StringComparison.Ordinal));
            Expect(!Control<Button>(window, "ProtectionSubmit").IsVisible);
        }

        private Task EncryptAsync()
        {
            Stage = "PASSWORD_CHOOSE";
            return ProtectionAsync("", async window =>
            {
                var submit = Control<Button>(window, "ProtectionSubmit");
                await PressAsync(window, "ProtectionChooseFile");
                Expect(!submit.IsEnabled);
                _source = FileAt("input.bin");
                await PressAsync(window, "ProtectionChooseFile");
                Expect(Control<ComboBox>(window, "ProtectionOperation").SelectedIndex == 0);
                var size = Control<ComboBox>(window, "ProtectionKeySize");
                Expect(size.SelectedIndex == 2);
                size.SelectedIndex = 1;
                var password = Control<PasswordBox>(window, "ProtectionPassword");
                var confirm = Control<PasswordBox>(window, "ProtectionConfirm");
                Stage = "PASSWORD_MISMATCH";
                password.Password = _password;
                Expect(!submit.IsEnabled);
                confirm.Password = _password + "x";
                await PressAsync(window);
                Expect(Status(window) == Get("protect_mismatch") && !submit.IsEnabled);
                Expect(password.Password.Length == 0 && confirm.Password.Length == 0);

                Stage = "PASSWORD_ENCRYPT";
                password.Password = confirm.Password = _password;
                await PressAsync(window);
                Expect(Status(window) == Get("protect_ready") && _saves == 0);
                Expect(password.Password.Length == 0 && confirm.Password.Length == 0);
                Stage = "OUTPUT_GUARDS";
                await PressAsync(window); // Cancel the save picker and retain the pending result.
                Expect(_saves == 1 && submit.IsEnabled && Status(window) == Get("protect_ready"));
                foreach (var path in new[] { _source, FileAt("signing.cer"), _folder })
                {
                    _destination = path;
                    await PressAsync(window);
                    Expect(submit.IsEnabled && Status(window).Length > 0 && Status(window) != Get("protect_ready"));
                }
                Expect(_saves == 4 && File.ReadAllBytes(_source).SequenceEqual(_input));
                Expect(File.ReadAllBytes(FileAt("signing.cer")).SequenceEqual(_der));
                await SaveAsync(window, "password.p7m");
                Expect(!LegacyFileProtection.IsRecipientEnvelope(FileAt("password.p7m")));
            });
        }

        private Task DecryptAsync(bool wrong)
        {
            Stage = wrong ? "PASSWORD_WRONG" : "PASSWORD_DECRYPT";
            return ProtectionAsync(FileAt("password.p7m"), async window =>
            {
                Expect(Control<ComboBox>(window, "ProtectionOperation").SelectedIndex == 1);
                Expect(Control<ComboBox>(window, "ProtectionMethod").SelectedIndex == 0);
                var password = Control<PasswordBox>(window, "ProtectionPassword");
                password.Password = wrong ? _password + "x" : _password;
                var count = _saves;
                await PressAsync(window);
                Expect(_saves == count && password.Password.Length == 0);
                if (wrong && Status(window) == Get("protect_error"))
                {
                    Expect(!Control<Button>(window, "ProtectionSubmit").IsEnabled);
                    return;
                }
                // CBC sometimes accepts padding with a wrong password. Such bytes
                // must never be silently saved or mistaken for the original input.
                Expect(Status(window) == Get("protect_ready"));
                var output = wrong ? "unexpected.bin" : "restored.bin";
                await SaveAsync(window, output);
                Expect(File.ReadAllBytes(FileAt(output)).SequenceEqual(_input) == !wrong);
            });
        }

        private async Task RecipientAsync()
        {
            Stage = "RECIPIENT_POLICY";
            await ProtectionAsync(FileAt("input.bin"), async window =>
            {
                Control<ComboBox>(window, "ProtectionMethod").SelectedIndex = 1;
                Expect(!Control<Button>(window, "ProtectionReadCard").IsEnabled);
                var compatibility = Control<CheckBox>(window, "ProtectionCardPublicKey");
                Expect(compatibility.IsChecked == false);
                await PressAsync(window, "ProtectionLoadCertificate");
                Expect(Status(window) == Get("protect_error") && !Control<Button>(window, "ProtectionSubmit").IsEnabled);
                Stage = "RECIPIENT_ENCRYPT";
                Press(compatibility);
                await PressAsync(window, "ProtectionLoadCertificate");
                await PressAsync(window);
                Expect(Status(window) == Get("protect_ready"));
                await SaveAsync(window, "recipient.p7m");
            });
            Stage = "RECIPIENT_DETECT";
            var file = FileAt("recipient.p7m");
            Expect(LegacyFileProtection.IsRecipientEnvelope(file));
            await ProtectionAsync(file, window =>
            {
                Expect(Control<ComboBox>(window, "ProtectionOperation").SelectedIndex == 1);
                Expect(Control<ComboBox>(window, "ProtectionMethod").SelectedIndex == 1);
                Expect(!Control<Button>(window, "ProtectionLoadCertificate").IsVisible);
                Expect(!Control<Button>(window, "ProtectionReadCard").IsEnabled);
                Expect(!Control<Button>(window, "ProtectionSubmit").IsEnabled);
                return Task.CompletedTask;
            });
        }

        private void CreatePhoto()
        {
            var encoder = new PngBitmapEncoder();
            var pixels = Enumerable.Range(0, 16).Select(x => (byte)(x * 17)).ToArray();
            encoder.Frames.Add(BitmapFrame.Create(BitmapSource.Create(2, 2, 96, 96, PixelFormats.Bgra32, null, pixels, 8)));
            using var file = new FileStream(FileAt("reference.png"), FileMode.CreateNew, FileAccess.Write);
            encoder.Save(file);
        }

        private async Task IdentityAsync()
        {
            Stage = "IDENTITY_SELECT";
            var generation = 7;
            var preferences = new AppPreferences { OutputDirectory = _folder, Language = "en" };
            using var page = new SigningPage(_owner, _service,
                () => [new ReaderStatus(Reader.Name, true, EventCount: Volatile.Read(ref generation))],
                preferences, DocumentHistory.InMemory(), new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden()),
                true, _ => { }, _ => { }, _ => { }, _ => { }, _ => { });
            _owner.Content = page;
            _owner.UpdateLayout();
            // Only the fixture reader supplies presence. Present a synthetic eID
            // in the wallet without ever connecting a chip or enabling USB.
            await page.RefreshReadersAsync();
            var selected = new LegacyCertificate(Reader.Name,
                Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78"), _der, null);
            Find<CardWalletView>(page).Single().Update([selected], Get("Status_Ready"));
            Expect(page.SelectedReaderEvent(selected) == generation);

            Stage = "IDENTITY_CANCEL";
            using var session = new CancellationTokenSource();
            void Open(CancellationToken token) => CardIdentityWindow.Show(_owner, _service, page, selected, token,
                choosePhoto: () => _photo);
            await ModalAsync(() => Open(session.Token), dialog =>
            {
                var number = Control<TextBox>(dialog, "IdentityNumber");
                number.Text = "SAMPLE01";
                session.Cancel();
                Expect(!dialog.IsVisible && number.Text == "");
                return Task.CompletedTask;
            });

            await ModalAsync(() => Open(CancellationToken.None), async dialog =>
            {
                Stage = "IDENTITY_FIELDS";
                var number = Control<TextBox>(dialog, "IdentityNumber");
                var birth = Control<TextBox>(dialog, "IdentityBirth");
                var expiry = Control<TextBox>(dialog, "IdentityExpiry");
                var read = Control<Button>(dialog, "IdentityRead");
                Expect(!read.IsEnabled && !number.IsUndoEnabled && !birth.IsUndoEnabled && !expiry.IsUndoEnabled);
                number.Text = "SAMPLE01";
                birth.Text = "31.02.2001";
                expiry.Text = "31.12.2035";
                Expect(!read.IsEnabled);
                birth.Text = "29.02.2000";
                Expect(read.IsEnabled); // Never activate IdentityRead.

                var choose = Control<Button>(dialog, "IdentityChoosePhoto");
                var image = Find<Image>(dialog).Single(i => AutomationProperties.GetName(i) == "Reference photo");
                async Task PickAsync(string? path)
                {
                    _photo = path;
                    Press(choose);
                    await UntilAsync(() => choose.IsEnabled);
                    Expect(dialog.IsVisible && read.IsEnabled);
                }

                Stage = "PHOTO_PREVIEW";
                await PickAsync(FileAt("reference.png"));
                if (!image.IsVisible || image.Source is not BitmapSource { PixelWidth: 2, PixelHeight: 2 })
                    Console.Error.WriteLine("PHOTO_PREVIEW visible=" + image.IsVisible + " source=" +
                        (image.Source is BitmapSource bitmap ? bitmap.PixelWidth + "x" + bitmap.PixelHeight : "none"));
                Expect(image.IsVisible && image.Source is BitmapSource { PixelWidth: 2, PixelHeight: 2 });
                Stage = "PHOTO_PICKER_CANCEL";
                await PickAsync(null);
                Expect(image.Source != null);
                Stage = "PHOTO_REMOVE";
                Press(Find<Button>(dialog).Single(b => Equals(b.Content, "Remove photo")));
                Expect(image.Source == null && !image.IsVisible);
                Stage = "PHOTO_MALFORMED";
                await PickAsync(FileAt("reference.png"));
                Expect(image.Source != null);
                await PickAsync(FileAt("input.bin"));
                Expect(image.Source == null && !image.IsVisible);
                await PickAsync(FileAt("reference.png"));
                Expect(image.Source != null);

                Stage = "IDENTITY_REINSERT";
                Interlocked.Increment(ref generation);
                await page.RefreshReadersAsync(force: false);
                await UntilAsync(() => !dialog.IsVisible);
                Expect(image.Source == null && number.Text == "" && birth.Text == "" && expiry.Text == "");
            });
        }
    }
}
