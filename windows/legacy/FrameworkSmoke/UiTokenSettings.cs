using System.Net.Http;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiTokenSettings()
    {
        using var timeout = new System.Threading.Timer(_ => Environment.Exit(124), null, 60000, Timeout.Infinite);
        using var fixture = new TokenSettingsFixture();
        try
        {
            fixture.Run();
            Console.WriteLine("APP_UI_TOKEN_SETTINGS PASS HIERARCHY SINGLE_NATIVE_SWITCH SAVED_PINS_SEPARATE CLIENTS_SEPARATE NO_DEVICE_ACCESS");
            return 0;
        }
        catch (Exception) { Console.Error.WriteLine("APP_UI_TOKEN_SETTINGS FAIL " + fixture.Stage); return 1; }
    }

    // Construct the actual page with fictional inputs. No user preference/vault path, reader or provider is opened.
    private sealed class TokenSettingsFixture : HttpMessageHandler
    {
        internal string Stage = "BOOT";
        private int _forbidden;
        private Exception Forbidden() { Interlocked.Increment(ref _forbidden); return new InvalidOperationException(); }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => throw Forbidden();
        private static void Expect(bool value) { if (!value) throw new InvalidOperationException(); }
        private static IEnumerable<T> Find<T>(DependencyObject root, string? id = null) where T : FrameworkElement
        {
            if (root is T value && (id == null || AutomationProperties.GetAutomationId(value) == id)) yield return value;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                foreach (var child in Find<T>(VisualTreeHelper.GetChild(root, i), id)) yield return child;
        }
        private static void Press(Window window, string id)
        {
            window.UpdateLayout();
            var button = Find<Button>(window, id).Single();
            Expect(button.IsVisible && button.IsEnabled);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent, button));
            window.UpdateLayout();
        }
        private static void Capture(Window window, string name)
        {
            var folder = Environment.GetEnvironmentVariable("MSIGN_QA_CAPTURE_DIRECTORY");
            if (string.IsNullOrEmpty(folder)) return;
            Directory.CreateDirectory(folder);
            window.UpdateLayout();
            var bitmap = new RenderTargetBitmap((int)Math.Ceiling(window.ActualWidth), (int)Math.Ceiling(window.ActualHeight),
                96, 96, PixelFormats.Pbgra32);
            bitmap.Render(window);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(bitmap));
            using var output = new FileStream(Path.Combine(folder, name + ".png"), FileMode.CreateNew);
            encoder.Save(output);
        }
        internal void Run()
        {
            TextCatalog.Use("en");
            using var network = new HttpClient(this, disposeHandler: false);
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var service = new LegacySigningService(_ => throw Forbidden(), new TrustServices(network), [], [], _ => throw Forbidden());
            var cards = new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden());
            var folder = Path.Combine(Path.GetTempPath(), "esemnbun-token-metadata-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(folder);
            using var vault = new LegacyPinVault(folder, (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
            var der = Issue(76, "Fictional token holder", false).Cert.GetEncoded();
            using var sha = SHA256.Create();
            var digest = Hex.Encode(sha.ComputeHash(der)).ToLowerInvariant();
            var eid = new LegacyCertificate("Fictional reader", [], der, null);
            var entries = new[] { (LegacyPinVault.Account(eid), (byte)0), ("token-v1:epass2003:user:" + digest, (byte)1),
                ("token-v1:idprime:user:" + digest, (byte)2), ("token-v1:idprime:signature:" + digest, (byte)3) };
            foreach (var entry in entries)
            {
                // Public metadata plus an opaque random fixture blob. No PIN exists and neither protector may run.
                using var record = new BinaryWriter(File.Create(Path.Combine(folder, entry.Item1.Replace(':', '_') + ".pin")));
                record.Write(0x314E4950); record.Write((byte)1); record.Write(entry.Item2); record.Write(DateTime.UtcNow.Ticks);
                record.Write(der.Length); record.Write(der); record.Write(16); record.Write(Guid.NewGuid().ToByteArray());
            }
            var asked = new List<LegacySavedPin>();
            var page = new SettingsPage(new AppPreferences { Language = "en", NativeTokensEnabled = true }, service, cards,
                () => null, _ => throw Forbidden(), () => throw Forbidden(), (_, _) => throw Forbidden()) { PinVault = vault, ChangeSavedPin = asked.Add };
            var scroll = new ScrollViewer { Content = page, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(24) };
            var window = new Window { Title = "eSemnBun · Fictional USB settings fixture", Width = 720, Height = 680,
                Content = scroll, Background = Ui.Canvas, Foreground = Ui.Ink, FontFamily = new FontFamily("Segoe UI"), FontSize = 14 };
            bool started = false, passed = false;
            window.ContentRendered += async (_, _) =>
            {
                if (started) return;
                started = true;
                try
                {
                    Stage = "CARDS_CATEGORY";
                    Press(window, "SettingsCardsAndDevices");
                    Expect(Find<Button>(page, "SettingsUsbTokens").Single().IsVisible);
                    Capture(window, "legacy-cards-devices");
                    Stage = "USB_PAGE";
                    Press(window, "SettingsUsbTokens");
                    Stage = "USB_SWITCH";
                    Expect(AutomationProperties.GetAutomationId(page) == "UsbTokenSettingsPage");
                    Expect(Find<CheckBox>(page, "SettingsNativeTokens").Count() == 1);
                    Expect(Find<CheckBox>(page, "SettingsNativeTokens").Single().IsEnabled);
                    Stage = "USB_CLIENTS";
                    Expect(Find<CheckBox>(page, "SettingsSafeNetClient").Count() == 1 &&
                        Find<CheckBox>(page, "SettingsCryptoMateClient").Count() == 1);
                    Stage = "USB_SAVED_ROWS";
                    var deadline = DateTime.UtcNow.AddSeconds(5);
                    while (Find<StackPanel>(page, "SavedPinCertificate").Count() != 3 && DateTime.UtcNow < deadline)
                        await Task.Delay(40);
                    Expect(Find<StackPanel>(page, "SavedPinCertificate").Count() == 3 && vault.SavedPins().Count == 4);
                    Stage = "USB_ROLE_LABELS";
                    Expect(Find<TextBlock>(page).Any(t => t.Text == TextCatalog.Get("Token_SignaturePin")) &&
                        Find<TextBlock>(page).Any(t => t.Text == "SafeNet eToken"));
                    Expect(!Find<Button>(page, "SettingsSaveCard").Any() && !Find<ComboBox>(page, "SavedCardsUnlockTime").Any());
                    await Task.Delay(80);
                    Capture(window, "legacy-usb-tokens");
                    scroll.ScrollToBottom();
                    await Task.Delay(80);
                    Capture(window, "legacy-usb-clients");
                    Stage = "USB_ROWS";
                    foreach (var id in new[] { "SavedTokenPinChange", "ChangeSavedPin", "ForgetSavedPin", "SavedTokenPinDetails" })
                        Expect(Find<Button>(page, id).Count() == 3);
                    Expect(Find<Button>(page, "ChangeSavedPin").All(b => b.IsEnabled) && Find<Button>(page, "SavedTokenPinChange").All(b => !b.IsEnabled));
                    Find<Button>(page, "ChangeSavedPin").First().RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    Expect(asked.Count == 1 && asked[0].Account.StartsWith("token-v1:", StringComparison.Ordinal));
                    var details = Find<Button>(page, "SavedTokenPinDetails").First();
                    details.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    window.UpdateLayout();
                    var fingerprint = Find<TextBox>(page, "SavedTokenFingerprint").Single(t => t.IsVisible);
                    Expect(fingerprint.IsReadOnly && fingerprint.Text == MoldSign.Desktop.CertificateFingerprint.Labelled(digest));
                    details.BringIntoView();
                    await Task.Delay(80);
                    Capture(window, "legacy-usb-token-details");
                    Stage = "READ_ONLY_PIN_HELP";
                    var help = ObserveHelpAsync();
                    Press(window, "SettingsTokenPinHelp");
                    await help;
                    Expect(vault.SavedPins().Count == 4 && window.OwnedWindows.Count == 0);
                    Capture(window, "legacy-usb-managed-pins-unchanged");
                    Stage = "BACK_TO_CARDS";
                    Press(window, "SettingsBack");
                    Expect(Find<Button>(page, "SettingsUsbTokens").Single().IsVisible);
                    Stage = "SAVED_PINS_ID_CARDS_ONLY";
                    Press(window, "SettingsSavedPins");
                    var cardsOnly = DateTime.UtcNow.AddSeconds(5);
                    while (!Find<StackPanel>(page, "SavedPinCertificate").Any() && DateTime.UtcNow < cardsOnly) await Task.Delay(40);
                    Expect(Find<StackPanel>(page, "SavedPinCertificate").Count() == 1 && Find<Button>(page, "ForgetSavedPin").Count() == 1);
                    Press(window, "ChangeSavedPin");
                    Expect(asked.Count == 2 && asked[1].Family == null && asked[1].Account == LegacyPinVault.Account(eid));
                    Capture(window, "legacy-saved-pins-id-cards");
                    Press(window, "SettingsBack");
                    Press(window, "SettingsBack");
                    Stage = "DIAGNOSTICS_SEPARATE";
                    Press(window, "SettingsDiagnostics");
                    Expect(!Find<CheckBox>(page, "SettingsNativeTokens").Any() && !Find<CheckBox>(page, "SettingsSafeNetClient").Any());
                    Expect(Volatile.Read(ref _forbidden) == 0);
                    passed = true;
                }
                catch (Exception) { Capture(window, "legacy-failure-" + Stage); passed = false; }
                finally { app.Shutdown(passed ? 0 : 1); }
            };
            try { Expect(app.Run(window) == 0 && passed); }
            finally { Directory.Delete(folder, recursive: true); }

            async Task ObserveHelpAsync()
            {
                await Task.Delay(60);
                var modal = window.OwnedWindows.OfType<Window>().Single();
                try
                {
                    Expect(AutomationProperties.GetAutomationId(modal) == "TokenPinHelp" &&
                        !Find<PasswordBox>(modal).Any() && !Find<TextBox>(modal).Any() &&
                        !Find<TextBlock>(modal, "TokenPinHelpIdentity").Any() &&
                        !Find<TextBlock>(modal, "TokenPinHelpRole").Any() &&
                        !Find<TextBlock>(modal, "TokenPinHelpReference").Any());
                    Capture(modal, "legacy-token-pin-help-generic");
                    Press(modal, "TokenPinHelpManage");
                }
                finally { if (modal.IsVisible) modal.Close(); }
            }
        }
    }
}
