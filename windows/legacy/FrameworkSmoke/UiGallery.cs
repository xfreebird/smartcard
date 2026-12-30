using System.Drawing.Imaging;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.PhoneSigner;
using MoldSign.Legacy.FrameworkSmoke;

namespace MoldSign.Legacy.FrameworkSmoke
{
    internal static partial class Program
    {
        // Pictures of the production window, as it is on the screen, around fictional cards. No device, PIN or protector.
        private static int CheckAppUiGallery()
        {
            using var limit = new System.Threading.Timer(_ => Environment.Exit(124), null, 120000, Timeout.Infinite);
            var gallery = new MainWindow.Gallery(Person(83, "CN=POPESCU ANA"), Person(84, "CN=RUSU ION"));
            static byte[] Person(int serial, string holder) =>
                Issue(serial, "", false, Issue(85, "", true, holder: "CN=Emitent fictiv"), holder: holder).Cert.GetEncoded();
            try
            {
                gallery.Run();
                Console.WriteLine("APP_UI_GALLERY PASS");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine("APP_UI_GALLERY FAIL " + gallery.Stage + " " + error);
                return 1;
            }
        }

        internal static IEnumerable<T> Within<T>(DependencyObject root, string id) where T : FrameworkElement => Elements<T>(root, id);
    }
}

namespace MoldSign.Legacy
{
    internal sealed partial class MainWindow
    {
        internal sealed class Gallery(byte[] first, byte[] second) : HttpMessageHandler
        {
            [StructLayout(LayoutKind.Sequential)]
            private struct Edges { public int Left, Top, Right, Bottom; }

            [DllImport("user32.dll")]
            [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
            private static extern bool GetWindowRect(IntPtr window, out Edges edges);

            [DllImport("user32.dll")]
            [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
            private static extern bool SetCursorPos(int x, int y);

            internal string Stage { get; private set; } = "START";

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => throw new InvalidOperationException();

            internal void Run()
            {
                var folder = Path.Combine(Path.GetTempPath(), "esemnbun-gallery-" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(folder);
                Exception Forbidden() => new InvalidOperationException();
                try
                {
                    using var network = new HttpClient(this, disposeHandler: false);
                    using var vault = new LegacyPinVault(Path.Combine(folder, "pins"), (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
                    var safeNet = Card(first, TokenFamily.IdPrime, "SafeNet eToken 5110");
                    foreach (var (der, account, role) in new[] { (first, LegacyPinVault.Account(safeNet), (byte)2),
                        (second, LegacyPinVault.Account(Card(second, TokenFamily.EPass2003, "ePass2003")), (byte)1),
                        (first, LegacyPinVault.Account(Card(first, null, "Card reader")), (byte)0), (second, LegacyPinVault.Account(Card(second, null, "Card reader")), (byte)0) })
                    {
                        // Public metadata and an opaque random blob: no PIN exists and no protector may run.
                        Directory.CreateDirectory(Path.Combine(folder, "pins"));
                        using var record = new BinaryWriter(File.Create(Path.Combine(folder, "pins", account.Replace(':', '_') + ".pin")));
                        record.Write(0x314E4950); record.Write((byte)1); record.Write(role); record.Write(DateTime.UtcNow.Ticks);
                        record.Write(der.Length); record.Write(der); record.Write(16); record.Write(Guid.NewGuid().ToByteArray());
                    }
                    var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                    var service = new LegacySigningService(_ => throw Forbidden(), new TrustServices(network), [], [], _ => throw Forbidden())
                    {
                        IdentityConnect = _ => throw Forbidden(), PinConnect = _ => throw Forbidden(), PinVault = vault,
                    };
                    var window = new MainWindow(service, () => [], new AppPreferences { Language = "ro", Theme = "light", OutputDirectory = folder, NativeTokensEnabled = true },
                        DocumentHistory.InMemory()) { Topmost = true };
                    // Never the desktop user's saved cards.
                    var cards = new LegacyCardStore(Path.Combine(folder, "cards"), bytes => bytes.ToArray(), bytes => bytes.ToArray());
                    if (!cards.Save(Card(first, null, "Card reader")) || !cards.Save(Card(second, null, "Card reader"))) throw new InvalidOperationException();
                    Set(window, "_cards", cards);
                    window._sign.Dispose();
                    window.BuildShell();
                    Set(window._settings, "_preview", false); // this vault is the fixture's
                    Exception? wrong = null;
                    var started = false;
                    window.ContentRendered += async (_, _) =>
                    {
                        if (started) return;
                        started = true;
                        try { await ShootAsync(window, safeNet, folder); }
                        catch (Exception error) { wrong = error; }
                        finally { app.Shutdown(); }
                    };
                    app.Run(window);
                    if (wrong != null) throw new InvalidOperationException(wrong.ToString(), wrong);
                }
                finally { Directory.Delete(folder, true); }
            }

            private async Task ShootAsync(MainWindow window, LegacyCertificate token, string folder)
            {
                SetCursorPos(0, 0);
                await Task.Delay(1200); // the first look at the (absent) readers is over
                Stage = "HOME";
                Show(window, token);
                await Shot(window, "home-token");
                Stage = "MENU";
                window.Activate();
                Press(window, "TokenFaceOptions");
                var menu = Program.Within<Button>(window, "TokenFaceOptions").Single(b => b.IsVisible).ContextMenu;
                menu.StaysOpen = true; // also when another program has the focus
                menu.IsOpen = true;
                await Shot(window, "token-menu");
                if (!menu.IsOpen) throw new InvalidOperationException();
                menu.IsOpen = false;
                Stage = "CHANGE_SAVED";
                using (var stop = new CancellationTokenSource())
                {
                    var look = Look();
                    SavedPinWindow.Show(window, new SavedPinReplacement(SavedPinKind.SafeNetUser, () => true, _ => false, () => true), token.Details, stop.Token);
                    await look;
                    async Task Look()
                    {
                        await Task.Delay(300);
                        try { await Shot(window, "change-saved-pin"); }
                        finally { stop.Cancel(); }
                    }
                }
                Stage = "SETTINGS";
                window._shell.Navigate("settings");
                Press(window, "SettingsCardsAndDevices");
                await Shot(window, "settings");
                Stage = "TOKENS";
                window._settings.ShowUsbTokenPins();
                await Task.Delay(800);
                await Shot(window, "tokens");
                Stage = "DETAILS";
                Press(window, "SavedTokenPinDetails");
                Program.Within<TextBox>(window, "SavedTokenFingerprint").First(t => t.IsVisible).BringIntoView(new Rect(0, 0, 10, 90));
                await Shot(window, "token-details");
                Stage = "SAVED_CARDS";
                Press(window, "SettingsBack");
                Press(window, "SettingsSavedPins");
                await Task.Delay(800);
                await Shot(window, "saved-card-pins");
                Press(window, "SettingsBack");
                Press(window, "SettingsSavedCards");
                await Task.Delay(800);
                await Shot(window, "saved-cards");
                Stage = "PHONE_TOKEN";
                window._shell.Navigate("sign");
                await PhoneAsync(window, "phone-token-epass", first, TokenFamily.EPass2003, connected: true);
                await PhoneAsync(window, "phone-token-safenet", second, TokenFamily.IdPrime, connected: true);
                await PhoneAsync(window, "phone-token-away", first, TokenFamily.EPass2003, connected: false);
                await PhoneAsync(window, "phone-identity-card", first, null, connected: true);
                Stage = "SIGNED";
                window._shell.Navigate("sign");
                var contract = Path.Combine(folder, "Contract.pdf");
                File.WriteAllText(contract, "%PDF-1.7 fictional");
                window.SetDocument(contract);
                Show(window, token);
                var row = ((System.Collections.IEnumerable)Field(typeof(SigningPage), "_files").GetValue(window._sign)!).Cast<object>().Single();
                Field(row.GetType(), "Reports").SetValue(row, new[]
                {
                    Signed(1, "MUNTEANU MARIA", true), Signed(2, "RUSU ION", false), Signed(3, "POPESCU ANA", true),
                });
                Method(window._sign, "RenderQueue");
                window.UpdateLayout();
                Program.Within<TextBlock>(window, "SignExistingYou").Single().BringIntoView(new Rect(0, 0, 10, 60));
                await Shot(window, "already-signed");
                Press(window, "SignExistingSigner2", async () =>
                {
                    await Task.Delay(400);
                    try { await Shot(window, "already-signed-details"); }
                    finally { foreach (var modal in window.OwnedWindows.OfType<Window>().ToArray()) modal.Close(); }
                });
            }

            // A phone that holds a USB token (or an identity card). No radio and no key agreement: nothing can be signed.
            private static async Task PhoneAsync(MainWindow window, string name, byte[] der, TokenFamily? family, bool connected)
            {
                using var store = new PhoneStore(new PhoneSignerPeer(new byte[65], "iPhone", DateTimeOffset.UtcNow, der, family));
                PhoneSignerComputer computer = null!;
                using var controller = new PhoneController(window, () => { }, _ => throw new InvalidOperationException(), (_, _) =>
                    computer = new PhoneSignerComputer(store, () => new SilentRadio(), "Fixture"));
                Set(window._sign, "<Phone>k__BackingField", controller);
                Set(window._sign, "_preview", false); // the preview window leaves the phone alone; this one has no radio
                window._sign.UsePhone(true);
                if (connected)
                {
                    var session = typeof(PhoneSignerComputerSession).GetConstructors(BindingFlags.Instance | BindingFlags.NonPublic).Single().Invoke(
                    [
                        new SilentLink(), new PhoneSignerChannel(new byte[32], new byte[32], new byte[32]), new byte[65],
                        new PhoneSignerMessage.Identity(der, "iPhone", Token: family), PhoneSignerTimeouts.Default,
                    ]);
                    Set(computer, "_session", session);
                    Set(computer, "<Connection>k__BackingField", PhoneConnection.Connected);
                }
                Method(controller, "Render");
                await Shot(window, name);
                var product = family switch { TokenFamily.EPass2003 => "ePass2003", TokenFamily.IdPrime => "SafeNet", _ => null };
                var texts = Texts(controller.Panel).ToArray();
                if (product != null && !texts.Any(t => t.Contains(product))) throw new InvalidOperationException(name);
                if (product == null && texts.Any(t => t.Contains("ePass2003") || t.Contains("SafeNet"))) throw new InvalidOperationException(name);
                window._sign.UsePhone(false);
                Set(window._sign, "<Phone>k__BackingField", null);
                Set(window._sign, "_preview", true);
            }

            private static IEnumerable<string> Texts(DependencyObject parent)
            {
                if (parent is TextBlock block) yield return block.Text;
                for (var i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(parent); i++)
                    foreach (var text in Texts(System.Windows.Media.VisualTreeHelper.GetChild(parent, i))) yield return text;
            }

            private sealed class PhoneStore(PhoneSignerPeer peer) : IPhoneSignerStore, IDisposable
            {
                private readonly PhoneSignerIdentityKey _key = new();
                public IReadOnlyList<PhoneSignerPeer> Peers { get; private set; } = [peer];
                public void Save(IReadOnlyList<PhoneSignerPeer> peers) => Peers = peers.ToArray();
                public PhoneSignerIdentityKey Identity() => _key;
                public void Reset() => Peers = [];
                public void Dispose() => _key.Key.Dispose();
            }

            private sealed class SilentRadio : IPhoneSignerCentral
            {
                public event Action<PhoneSignerAvailability>? AvailabilityChanged { add { } remove { } }
                public event Action<IPhoneSignerLink, string>? Connected { add { } remove { } }
                public void Start() { }
                public void Stop() { }
                public void Ignore(string phone, TimeSpan duration) { }
                public void ResetBackoff() { }
            }

            private sealed class SilentLink : IPhoneSignerLink
            {
                public bool IsOpen { get; private set; } = true;
                public Task SendAsync(byte[] record) => throw new InvalidOperationException();
                public Task<byte[]> ReceiveAsync() => new TaskCompletionSource<byte[]>().Task;
                public void Close() => IsOpen = false;
            }

            private VerificationReport Signed(int index, string name, bool valid)
            {
                using var sha = SHA256.Create();
                return new()
                {
                    Kind = "PAdES", Name = "Signature" + index, Level = "PAdES-B-T", Signer = name, ContentIntact = valid, SignatureValid = true, ChainTrusted = true,
                    TimestampImprintValid = true, SigningTime = $"2026-12-1{index}T09:15:00Z", TimestampTime = $"2026-12-1{index}T09:15:02Z",
                    CertificateDetails = new Dictionary<string, string>
                    {
                        ["Subject · Organization"] = index == 2 ? "" : "Exemplu de Companie SRL 1000000000000",
                        ["SHA-256 fingerprint"] = Hex.Encode(sha.ComputeHash(index == 3 ? first : [(byte)index])),
                    },
                };
            }

            private static LegacyCertificate Card(byte[] der, TokenFamily? family, string reader)
            {
                var card = new LegacyCertificate(reader, [], der, null);
                Set(card, "<Family>k__BackingField", family);
                return card;
            }

            private static void Show(MainWindow window, LegacyCertificate token)
            {
                ((CardWalletView)Field(typeof(SigningPage), "_wallet").GetValue(window._sign)!).Update([token], TextCatalog.Get("Wallet_StatusReady"));
                Method(window._sign, "UpdateStatus");
                window.UpdateLayout();
            }

            private static void Press(MainWindow window, string id, Func<Task>? meanwhile = null)
            {
                window.UpdateLayout();
                var button = Program.Within<Button>(window, id).First(b => b.IsVisible);
                _ = meanwhile?.Invoke();
                button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
                window.UpdateLayout();
            }

            private static FieldInfo Field(Type type, string name) =>
                type.GetField(name, BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public) ?? throw new MissingFieldException(type.Name, name);
            private static void Set(object target, string name, object? value) => Field(target.GetType(), name).SetValue(target, value);
            private static void Method(object target, string name) =>
                target.GetType().GetMethod(name, BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(target, null);

            private static async Task Shot(MainWindow window, string name)
            {
                window.UpdateLayout();
                await Task.Delay(500);
                var directory = Environment.GetEnvironmentVariable("MSIGN_QA_CAPTURE_DIRECTORY");
                if (string.IsNullOrEmpty(directory)) return;
                if (!GetWindowRect(new WindowInteropHelper(window).Handle, out var edges)) throw new InvalidOperationException();
                using var picture = new System.Drawing.Bitmap(edges.Right - edges.Left, edges.Bottom - edges.Top);
                using (var graphics = System.Drawing.Graphics.FromImage(picture))
                    graphics.CopyFromScreen(edges.Left, edges.Top, 0, 0, picture.Size);
                picture.Save(Path.Combine(directory, name + ".png"), ImageFormat.Png);
            }
        }
    }
}
