// Compiled only into the disposable copy that capture-windows7-guide.py builds. Takes the guide pictures of the
// Windows 7 app: the production window and dialogs around fictional cards, one state after the other.
// No device, no PIN, no website, no saved settings of the computer are used, and nothing is signed.
using System.Collections;
using System.Drawing.Imaging;
using System.Globalization;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Mcp;
using MoldSign.Desktop.PhoneSigner;
using MoldSign.Legacy.FrameworkSmoke;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy.FrameworkSmoke
{
    internal static partial class Program
    {
        // --guide <en|ro|ru> <folder with the sample contracts> <output folder> [scene,scene]
        private static int TakeGuide(string[] args)
        {
            static byte[] Person(int serial, string holder) =>
                Issue(serial, "", false, Issue(85, "", true, holder: "CN=MDQSign"), holder: holder).Cert.GetEncoded();
            var guide = new MainWindow.Guide(Person(0x4BE17C02, "CN=POPESCU ION"), Person(0x4BE17C35, "CN=RUSU ANA"), args[1], args[2], args[3],
                args.Length > 4 ? args[4].Split(',') : null);
            return guide.Run();
        }
    }
}

namespace MoldSign.Legacy
{
    /// <summary>What the patched copy shows for a checked document: the check itself needs a real signature.</summary>
    internal static class GuideReports
    {
        internal static IReadOnlyList<VerificationReport> Current = [];
    }

    internal sealed partial class MainWindow
    {
        internal sealed class Guide(byte[] first, byte[] second, string language, string samples, string output, string[]? only) : HttpMessageHandler
        {
            private const string Folder = @"C:\Documents";
            private static readonly string[] Scenes =
            [
                "connect", "sign-empty", "sign", "sign-signers", "sign-token", "sign-phone", "phone-scan", "phone-code", "stamp", "pin", "progress",
                "success", "sign-failure", "verify-empty", "verify", "verify-details", "verify-invalid", "documents", "browser", "browser-consent",
                "browser-settings", "cards", "card-details", "tokens", "pin-change", "pin-changed", "protect-password", "protect-decrypt",
                "protect-remove", "settings", "stamp-settings", "mcp", "mcp-review",
            ];
            private string _temporary = "";
            private string Contract => Path.Combine(Folder, "contract.pdf");
            private LegacyCardStore _saved = null!, _none = null!;
            private LegacyPinVault _pins = null!, _noPins = null!;
            private Window _backdrop = null!;

            protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => throw new InvalidOperationException();

            private static Exception Forbidden() => new InvalidOperationException("Not in a guide picture.");
            private static string Say(string ro, string en, string ru) => TextCatalog.T(ro, en, ru);

            internal int Run()
            {
                using var limit = new System.Threading.Timer(_ => Environment.Exit(124), null, TimeSpan.FromMinutes(40), Timeout.InfiniteTimeSpan);
                Screen();
                var culture = CultureInfo.GetCultureInfo(language switch { "ro" => "ro-RO", "ru" => "ru-RU", _ => "en-GB" });
                Thread.CurrentThread.CurrentCulture = Thread.CurrentThread.CurrentUICulture = culture;
                CultureInfo.DefaultThreadCurrentCulture = CultureInfo.DefaultThreadCurrentUICulture = culture;
                _temporary = Path.Combine(Path.GetTempPath(), "esemnbun-guide-" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(_temporary);
                Directory.CreateDirectory(Folder);
                Directory.CreateDirectory(output);
                File.Copy(Path.Combine(samples, "contract-" + language + ".pdf"), Contract, true);
                foreach (var name in Signed) File.Copy(Contract, Path.Combine(Folder, name), true);
                File.WriteAllBytes(Contract + ".p7m", MoldSign.Core.Protection.LegacyFileProtection.Encrypt(Contract, "fictional password"));
                var failures = 0;
                try
                {
                    var token = Card(first, TokenFamily.EPass2003, "ePass2003");
                    _pins = Vault("pins", (first, LegacyPinVault.Account(token), 1));
                    _noPins = Vault("no-pins");
                    _saved = Store("cards");
                    _none = Store("no-cards");
                    if (!_saved.Save(Card(second, null, Reader)) || !_saved.Save(Card(first, null, Reader))) throw Forbidden();
                    using var network = new HttpClient(this, disposeHandler: false);
                    var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                    app.DispatcherUnhandledException += (_, e) => { e.Handled = true; Fail("application", e.Exception); failures++; };
                    var service = new LegacySigningService(_ => throw Forbidden(), new TrustServices(network), [], [], _ => throw Forbidden())
                    {
                        IdentityConnect = _ => throw Forbidden(), PinConnect = _ => throw Forbidden(), PinVault = _noPins,
                    };
                    // A plain sheet over the desktop: nothing of it may show at a rounded window corner.
                    _backdrop = new Window
                    {
                        WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, Topmost = true, ShowActivated = false,
                        Background = Brushes.White, Left = 0, Top = 0, Width = SystemParameters.PrimaryScreenWidth, Height = SystemParameters.PrimaryScreenHeight,
                    };
                    _backdrop.Show();
                    var window = new MainWindow(service, () => [], new AppPreferences { Language = language, Theme = "light", OutputDirectory = Folder,
                        StampLanguage = language, NativeTokensEnabled = true }, DocumentHistory.InMemory()) { Topmost = true };
                    var started = false;
                    window.ContentRendered += async (_, _) =>
                    {
                        if (started) return;
                        started = true;
                        // High enough to show the whole queue; the guide pictures of the other systems have about this size.
                        window.Width = 1200; window.Height = 880;
                        window.Left = (SystemParameters.PrimaryScreenWidth - window.Width) / 2; window.Top = 40;
                        foreach (var scene in only ?? Scenes)
                        {
                            try { await TakeAsync(window, scene); }
                            catch (Exception error) { Fail(scene, error); failures++; }
                            foreach (var left in window.OwnedWindows.OfType<Window>().ToArray()) left.Close();
                        }
                        app.Shutdown();
                    };
                    app.Run(window);
                }
                catch (Exception error) { Fail("start", error); failures++; }
                finally { try { Directory.Delete(_temporary, true); } catch (IOException) { } }
                return failures == 0 ? 0 : 1;
            }

            private const string Reader = "USB Smart Card Reader";
            private string[] Signed => language switch
            {
                "ro" => ["contract-semnat.pdf", "factura-semnat.pdf", "raport-semnat.pdf"],
                "ru" => ["contract-semnat.pdf", "счёт-semnat.pdf", "отчёт-semnat.pdf"],
                _ => ["contract-semnat.pdf", "invoice-semnat.pdf", "report-semnat.pdf"],
            };

            private void Fail(string scene, Exception error) => File.WriteAllText(Path.Combine(output, scene + ".error.txt"), error.ToString());

            private LegacyCardStore Store(string name) => new(Path.Combine(_temporary, name), bytes => bytes.ToArray(), bytes => bytes.ToArray());

            private LegacyPinVault Vault(string name, params (byte[] Der, string Account, int Role)[] entries)
            {
                var folder = Directory.CreateDirectory(Path.Combine(_temporary, name)).FullName;
                foreach (var (der, account, role) in entries)
                {
                    // Public metadata and an opaque random blob: no PIN exists and no protector may run.
                    using var record = new BinaryWriter(File.Create(Path.Combine(folder, account.Replace(':', '_') + ".pin")));
                    record.Write(0x314E4950); record.Write((byte)1); record.Write((byte)role); record.Write(DateTime.UtcNow.Ticks);
                    record.Write(der.Length); record.Write(der); record.Write(16); record.Write(Guid.NewGuid().ToByteArray());
                }
                return new LegacyPinVault(folder, (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
            }

            private async Task TakeAsync(MainWindow window, string scene)
            {
                // A fresh window content for every picture, with the controls as in real use.
                window._sign.Dispose();
                Set(window, "_cards", scene is "cards" or "card-details" ? _saved : _none);
                window._service.PinVault = scene is "tokens" or "card-details" ? _pins : _noPins;
                window.BuildShell();
                foreach (var page in new object[] { window._sign, window._settings, window._browser }) Set(page, "_preview", false);
                ((System.Windows.Threading.DispatcherTimer)Field(typeof(SigningPage), "_timer").GetValue(window._sign)!).Stop();
                Set(window._sign, "_inspectingSignatures", true); // the signers of the fictional contract come from here
                ((Button)Field(typeof(SigningPage), "_chooseOutput").GetValue(window._sign)!).IsEnabled = true;
                Set(window._browser, "_startConnection", new Func<bool>(() => throw Forbidden()));
                Set(window._browser, "_connectionActive", new Func<bool>(() => true));
                window._settings.BridgeActive = () => true;
                window.UpdateLayout();
                await Task.Delay(400);
                var eid = Card(first, null, Reader);
                var token = Card(first, TokenFamily.EPass2003, "ePass2003");
                void Document() => window.SetDocument(Contract);
                object Row() => ((IEnumerable)Field(typeof(SigningPage), "_files").GetValue(window._sign)!).Cast<object>().Single();
                Task Settings(string? id)
                {
                    window._shell.Navigate("settings");
                    if (id != null) Press(window, id);
                    return Task.CompletedTask;
                }

                switch (scene)
                {
                    case "connect": break;
                    case "sign-empty": Show(window, eid); break;
                    case "sign": Document(); Show(window, eid); break;
                    case "sign-token": Document(); Show(window, token); break;
                    case "sign-signers":
                        Document(); Show(window, eid);
                        Field(Row().GetType(), "Reports").SetValue(Row(), new[] { Report(1, "RUSU ANA", second), Report(2, "POPESCU ION", first) });
                        Method(window._sign, "RenderQueue");
                        break;
                    case "sign-phone": await PhoneAsync(window, scene); return;
                    case "phone-scan" or "phone-code": await PairAsync(window, scene); return;
                    case "stamp":
                        Document(); Show(window, eid);
                        await DialogAsync(window, scene, () => DocumentOptionsWindow.Edit(window, Contract, new LegacySigningOptions(), window._preferences), 6000);
                        return;
                    case "pin":
                        Document(); Show(window, eid);
                        await DialogAsync(window, scene, () => ApprovalWindow.Request(window, eid, [new LegacyBatchItem(Contract, new LegacySigningOptions())],
                            Folder, vault: _noPins, trustScope: "local:sign"), 900, dialog =>
                        {
                            Program.Within<PasswordBox>(dialog, "SigningPin").Single().Password = "135724"; // made-up digits, seen as dots
                            return Task.CompletedTask;
                        });
                        return;
                    case "browser-consent":
                        Show(window, eid);
                        await DialogAsync(window, scene, () => ApprovalWindow.Request(window, eid, [new LegacyBatchItem("contract.pdf", new LegacySigningOptions())],
                            Say("Fără copie locală. Documentul semnat va fi trimis site-ului solicitant.",
                                "No local copy. The signed document will be sent to the requesting site.",
                                "Без локальной копии. Подписанный документ будет отправлен сайту, запросившему подпись."),
                            "https://msign.gov.md", _noPins, trustScope: "web:https://msign.gov.md"), 900, dialog =>
                        {
                            Program.Within<PasswordBox>(dialog, "SigningPin").Single().Password = "135724"; // made-up digits, seen as dots
                            return Task.CompletedTask;
                        });
                        return;
                    case "progress":
                    {
                        // The same controls as SubmitAsync sets while the card signs.
                        Document(); Show(window, eid);
                        Set(window._sign, "_running", true);
                        window.SetBusy(true);
                        var action = (Button)Field(typeof(SigningPage), "_action").GetValue(window._sign)!;
                        var bar = (ProgressBar)Field(typeof(SigningPage), "_bar").GetValue(window._sign)!;
                        var text = (TextBlock)Field(typeof(SigningPage), "_progress").GetValue(window._sign)!;
                        window._sign.IsEnabled = false;
                        action.Content = Get("Action_Cancel");
                        action.IsEnabled = true;
                        bar.Visibility = Visibility.Visible;
                        bar.IsIndeterminate = true;
                        text.Foreground = Ui.Muted;
                        text.Text = "1 / 1   ·   " + Get("Step_" + SigningStep.Signing);
                        window.Status(text.Text);
                        try { await ShotAsync(window, scene); }
                        finally { Set(window._sign, "_running", false); window._sign.IsEnabled = true; window.SetBusy(false); }
                        return;
                    }
                    case "success":
                        Show(window, eid);
                        window._sign.GetType().GetMethod("Output", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(window._sign, [Path.Combine(Folder, Signed[0])]);
                        Method(window._sign, "RenderQueue");
                        break;
                    case "sign-failure":
                        Document(); Show(window, eid);
                        Field(Row().GetType(), "Error").SetValue(Row(), Get("Error_Network"));
                        Method(window._sign, "RenderQueue");
                        window.Notify(Get("Error_SignFailed"));
                        break;
                    case "verify-empty": window._shell.Navigate("verify"); break;
                    case "verify" or "verify-invalid" or "verify-details":
                    {
                        window._shell.Navigate("verify");
                        GuideReports.Current = [Report(1, "POPESCU ION", first, valid: scene != "verify-invalid")];
                        window._verify.OpenFiles([Path.Combine(Folder, Signed[0])]);
                        for (var i = 0; i < 100 && !Program.Within<Expander>(window, "VerifyCertificateDetails").Any(); i++) await Task.Delay(100);
                        if (scene != "verify-details") break;
                        var details = Program.Within<Expander>(window, "VerifyCertificateDetails").Single();
                        details.IsExpanded = true;
                        window.UpdateLayout();
                        await Task.Delay(400);
                        details.BringIntoView();
                        break;
                    }
                    case "documents" or "protect-remove":
                        History(window);
                        window._shell.Navigate("documents");
                        if (scene == "documents") break;
                        await MessageAsync(window, scene);
                        return;
                    case "browser": window._shell.Navigate("browser"); break;
                    case "browser-settings": await Settings("SettingsBrowser"); break;
                    case "cards": await Settings("SettingsCardsAndDevices"); Press(window, "SettingsSavedCards"); break;
                    case "card-details":
                        await Settings("SettingsCardsAndDevices"); Press(window, "SettingsSavedCards");
                        await DialogAsync(window, scene, () => window.ShowCard(eid.Details, false));
                        return;
                    case "tokens":
                        window._shell.Navigate("settings");
                        window._settings.ShowUsbTokenPins();
                        await Task.Delay(800);
                        break;
                    case "pin-change" or "pin-changed":
                        Show(window, token);
                        await DialogAsync(window, scene, () => ChangePinWindow.ShowToken(window, token, new TokenPinOperations(
                            _ => new TokenPinRetries(Maximum: 10), (_, _, _, step, _) => TokenPinChange.Simulate("changed", step, TimeSpan.Zero), _ => throw Forbidden()),
                            CancellationToken.None, () => true, _ => Task.FromResult(true), _ => { }), 900, async dialog =>
                        {
                            foreach (var (id, value) in new[] { ("PinChangeCurrent", "24681357"), ("PinChangeNew", "97531864"), ("PinChangeRepeat", "97531864") })
                                Program.Within<PasswordBox>(dialog, id).Single().Password = value;
                            if (scene == "pin-changed") { Press(dialog, "PinChangeSubmit"); await Task.Delay(1500); }
                        });
                        return;
                    case "protect-password" or "protect-decrypt":
                        History(window);
                        window._shell.Navigate("documents");
                        await DialogAsync(window, scene, () => FileProtectionWindow.Show(window, scene == "protect-decrypt" ? Contract + ".p7m" : Contract,
                            window._service, () => null), 1500, dialog =>
                        {
                            foreach (var id in new[] { "ProtectionPassword", "ProtectionConfirm" })
                                foreach (var box in Program.Within<PasswordBox>(dialog, id)) box.Password = "fictional password";
                            return Task.CompletedTask;
                        });
                        return;
                    case "settings": await Settings(null); break;
                    case "stamp-settings": await Settings("SettingsStamp"); break;
                    case "mcp": await McpAsync(window, scene); return;
                    case "mcp-review": Show(window, eid); await ReviewAsync(window, scene, eid); return;
                    default: throw new InvalidOperationException("Unknown scene " + scene);
                }
                await ShotAsync(window, scene);
            }

            private void History(MainWindow window)
            {
                var memory = Field(typeof(DocumentHistory), "_memory").GetValue(window._history)!;
                var saved = (List<DocumentEntry>)Field(memory.GetType(), "Saved").GetValue(memory)!;
                saved.Clear();
                var when = new DateTimeOffset(new DateTime(2026, 12, 30, 9, 41, 0, DateTimeKind.Local));
                foreach (var name in Signed)
                {
                    var entry = new DocumentEntry(Guid.NewGuid(), Contract, Path.Combine(Folder, name), "PAdES-T", "Semnat", when);
                    Set(entry, "<FileIdentity>k__BackingField", "guide"); // as a file this app saved: it may offer to delete it
                    saved.Add(entry);
                    when = when.AddHours(-23.4);
                }
            }

            private static VerificationReport Report(int index, string name, byte[] der, bool valid = true)
            {
                using var sha = SHA256.Create();
                var details = LegacyCardDetails.FromDer(der);
                return new()
                {
                    Kind = "PAdES", Name = "Signature" + index, Level = "PAdES-B-T", Signer = name, ContentIntact = valid, SignatureValid = true, ChainTrusted = true,
                    TimestampImprintValid = true, SigningTime = $"2026-12-2{7 + index}T09:41:00+02:00", TimestampTime = $"2026-12-2{7 + index}T09:41:02+02:00",
                    CertificateDetails = new Dictionary<string, string>
                    {
                        ["Subject · Name"] = name, ["Issuer · Name"] = "MDQSign", ["Serial number"] = index == 1 ? "4B E1 7C 02" : "4B E1 7C 35",
                        ["Valid from"] = details.NotBefore.ToString("d"), ["Valid until"] = details.NotAfter.ToString("d"),
                        ["SHA-256 fingerprint"] = Hex.Encode(sha.ComputeHash(der)),
                    },
                };
            }

            // A phone with a card. No radio and no key agreement: nothing can be signed.
            private async Task PhoneAsync(MainWindow window, string scene)
            {
                using var store = new PhoneStore([new PhoneSignerPeer(new byte[65], "iPhone", DateTimeOffset.UtcNow, first, null)]);
                PhoneSignerComputer computer = null!;
                using var controller = new PhoneController(window, () => { }, _ => { }, (_, _) => computer = new PhoneSignerComputer(store, () => new SilentRadio(), "eSemnBun"));
                Set(controller, "_adapter", LegacyPhoneAdapter.Bled112); // set up, as the panel requires; no port is ever opened
                Set(controller, "_port", "COM3");
                Set(window._sign, "<Phone>k__BackingField", controller);
                window._sign.UsePhone(true);
                window.SetDocument(Contract);
                var session = typeof(PhoneSignerComputerSession).GetConstructors(BindingFlags.Instance | BindingFlags.NonPublic).Single().Invoke(
                [
                    new SilentLink(), new PhoneSignerChannel(new byte[32], new byte[32], new byte[32]), new byte[65],
                    new PhoneSignerMessage.Identity(first, "iPhone", Token: null), PhoneSignerTimeouts.Default,
                ]);
                Set(computer, "_session", session);
                Set(computer, "<Connection>k__BackingField", PhoneConnection.Connected);
                Method(controller, "Render");
                Method(window._sign, "UpdateStatus");
                try { await ShotAsync(window, scene); }
                finally
                {
                    window._sign.UsePhone(false);
                    Set(window._sign, "<Phone>k__BackingField", null);
                }
            }

            private async Task PairAsync(MainWindow window, string scene)
            {
                using var store = new PhoneStore([]);
                var computer = new PhoneSignerComputer(store, () => new SilentRadio(), "eSemnBun");
                await DialogAsync(window, scene, () => PhonePairingWindow.Show(window, computer, ""), 900, async _ =>
                {
                    if (scene != "phone-code") return;
                    Set(computer, "<Pairing>k__BackingField", new PhonePairing(computer.Pairing!.Url, PhonePairingStage.Code, "iPhone", "121052"));
                    ((Action)Field(typeof(PhoneSignerComputer), "Changed").GetValue(computer)!)();
                    await Task.Delay(400);
                });
            }

            private async Task McpAsync(MainWindow window, string scene)
            {
                await Task.Yield();
                window._shell.Navigate("settings");
                var service = new AppMcpService(new Grants(), () => false, (_, _, _) => throw Forbidden(), port: 0);
                service.Start();
                try
                {
                    service.ChooseFolder(Folder);
                    service.CreateClient(AppMcpPreset.All[0].Title);
                    await DialogAsync(window, scene, () => McpSettingsPage.Show(window, service), 900, async dialog =>
                    {
                        var enable = Program.Within<CheckBox>(dialog, "McpEnable").Single();
                        enable.IsChecked = true;
                        enable.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, enable));
                        for (var i = 0; i < 100 && service.Status != AppMcpStatus.Running; i++) await Task.Delay(100);
                        await Task.Delay(1200);
                    });
                }
                finally { service.Stop(); }
            }

            private async Task ReviewAsync(MainWindow window, string scene, LegacyCertificate card)
            {
                using var folder = new AppMcpFolder(AppMcpFolder.Select(Folder));
                var job = new AppMcpJob(AppMcpClient.Issue(AppMcpPreset.All[0].Title).Client,
                    [new AppMcpDocument("contract.pdf", LegacySigningService.InputSha256(Contract), null)], TimeSpan.FromMinutes(10), folder);
                try
                {
                    await DialogAsync(window, scene, () => McpReview.Show(window, job, [File.ReadAllBytes(Contract)], Folder, card.Details, card.Reader,
                        window._preferences, job.Withdrawn), 6000);
                }
                finally { job.Fail(cancelled: true); await job.ReleaseAsync(); }
            }

            /// <summary>Opens a dialog of the app, prepares it and takes it alone.</summary>
            private async Task DialogAsync(MainWindow window, string scene, Action open, int settle = 900, Func<Window, Task>? prepare = null)
            {
                Exception? wrong = null;
                async Task Look()
                {
                    await Task.Delay(100);
                    Window? dialog = null;
                    try
                    {
                        for (var i = 0; i < 300 && dialog == null; i++)
                        {
                            await Task.Delay(100);
                            dialog = window.OwnedWindows.OfType<Window>().FirstOrDefault(w => w.IsLoaded && w.IsVisible);
                        }
                        if (dialog == null) throw new TimeoutException("The dialog did not open.");
                        dialog.Topmost = true;
                        await Task.Delay(settle);
                        if (prepare != null) await prepare(dialog);
                        await ShotAsync(dialog, scene, window);
                    }
                    catch (Exception error) { wrong = error; }
                    finally { foreach (var left in window.OwnedWindows.OfType<Window>().ToArray()) left.Close(); }
                }
                var look = Look();
                open();
                await look;
                if (wrong != null) throw new InvalidOperationException(scene, wrong);
            }

            /// <summary>The confirmation before a file is deleted is Windows' own message box. It is answered with No.</summary>
            private async Task MessageAsync(MainWindow window, string scene)
            {
                window.UpdateLayout();
                await Task.Delay(500);
                var own = new WindowInteropHelper(window).Handle;
                Exception? wrong = null;
                var look = Task.Run(() =>
                {
                    try
                    {
                        var box = IntPtr.Zero;
                        for (var i = 0; i < 300 && box == IntPtr.Zero; i++) { Thread.Sleep(100); box = GetLastActivePopup(own); if (box == own) box = IntPtr.Zero; }
                        if (box == IntPtr.Zero) throw new TimeoutException("No message box.");
                        Thread.Sleep(1500);
                        SetForegroundWindow(box);
                        Thread.Sleep(500);
                        GetWindowRect(own, out var edges);
                        Copy(scene, edges);
                        const uint command = 0x0111; const int no = 7;
                        SendMessage(box, command, new IntPtr(no), IntPtr.Zero);
                    }
                    catch (Exception error) { wrong = error; }
                });
                var label = Ui.Translate("Șterge documentul");
                var button = All<Button>(window).First(b => b.IsVisible && (Equals(b.ToolTip, label) || AutomationProperties.GetName(b).StartsWith(label, StringComparison.Ordinal)));
                button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
                await look;
                if (wrong != null) throw new InvalidOperationException(scene, wrong);
            }

            private async Task ShotAsync(Window shown, string scene, Window? behind = null)
            {
                SetCursorPos((int)SystemParameters.PrimaryScreenWidth - 1, (int)SystemParameters.PrimaryScreenHeight - 1);
                double left = behind?.Left ?? 0;
                if (behind != null) behind.Left = -4000;   // only the dialog on the plain sheet
                shown.UpdateLayout();
                shown.Activate();
                var handle = new WindowInteropHelper(shown).Handle;
                SetForegroundWindow(handle);
                await Task.Delay(1200);
                try
                {
                    if (GetForegroundWindow() != handle) throw new InvalidOperationException("The window is not active.");
                    if (!GetWindowRect(handle, out var edges)) throw new InvalidOperationException();
                    Copy(scene, edges);
                    var labels = new List<object>();
                    Labels(shown, Rect.Empty, edges, labels);
                    File.WriteAllText(Path.Combine(output, scene + ".json"), new JavaScriptSerializer().Serialize(new { Scene = scene, shown.Title, Labels = labels }));
                }
                finally { if (behind != null) behind.Left = left; }
            }

            private void Copy(string scene, Edges edges)
            {
                using var picture = new System.Drawing.Bitmap(edges.Right - edges.Left, edges.Bottom - edges.Top);
                using (var graphics = System.Drawing.Graphics.FromImage(picture)) graphics.CopyFromScreen(edges.Left, edges.Top, 0, 0, picture.Size);
                picture.Save(Path.Combine(output, scene + ".png"), ImageFormat.Png);
            }

            /// <summary>Every visible text with its box in percent of the picture, from the visual tree.</summary>
            private static void Labels(DependencyObject node, Rect clip, Edges edges, List<object> found)
            {
                if (node is UIElement { IsVisible: false } or PasswordBox) return;
                if (node is FrameworkElement element and not Window && element.ActualWidth > 0)
                {
                    var box = new Rect(element.PointToScreen(new Point(0, 0)), element.PointToScreen(new Point(element.ActualWidth, element.ActualHeight)));
                    if (node is ScrollContentPresenter) clip = clip.IsEmpty ? box : Rect.Intersect(clip, box);
                    var text = node switch { TextBlock block => new System.Windows.Documents.TextRange(block.ContentStart, block.ContentEnd).Text, TextBox field => field.Text, _ => "" };
                    var seen = clip.IsEmpty ? box : Rect.Intersect(clip, box);
                    if (text.Any(char.IsLetterOrDigit) && !seen.IsEmpty && seen.Width > 1 && seen.Height > 4)
                    {
                        double width = edges.Right - edges.Left, height = edges.Bottom - edges.Top;
                        found.Add(new
                        {
                            text = text.Trim(), x = Math.Round((seen.X - edges.Left) / width * 100, 2), y = Math.Round((seen.Y - edges.Top) / height * 100, 2),
                            width = Math.Round(seen.Width / width * 100, 2), height = Math.Round(seen.Height / height * 100, 2),
                        });
                        return;
                    }
                }
                for (var i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++) Labels(VisualTreeHelper.GetChild(node, i), clip, edges, found);
            }

            private static IEnumerable<T> All<T>(DependencyObject root) where T : DependencyObject
            {
                for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                {
                    var child = VisualTreeHelper.GetChild(root, i);
                    if (child is T match) yield return match;
                    foreach (var deeper in All<T>(child)) yield return deeper;
                }
            }

            private static LegacyCertificate Card(byte[] der, TokenFamily? family, string reader)
            {
                var card = new LegacyCertificate(reader, [], der, null);
                Set(card, "<Family>k__BackingField", family);
                return card;
            }

            private static void Show(MainWindow window, LegacyCertificate card)
            {
                Set(window._sign, "_readerState", Get("Status_Ready"));
                ((CardWalletView)Field(typeof(SigningPage), "_wallet").GetValue(window._sign)!).Update([card], Get(card.Family == null ? "Status_Ready" : "Wallet_StatusReady"));
                Method(window._sign, "UpdateStatus");
                window.UpdateLayout();
            }

            private static void Press(Window window, string id)
            {
                window.UpdateLayout();
                var button = Program.Within<ButtonBase>(window, id).First(b => b.IsVisible);
                button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
                window.UpdateLayout();
            }

            private static FieldInfo Field(Type type, string name) =>
                type.GetField(name, BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public) ?? throw new MissingFieldException(type.Name, name);
            private static void Set(object target, string name, object? value) => Field(target.GetType(), name).SetValue(target, value);
            private static void Method(object target, string name) =>
                target.GetType().GetMethod(name, BindingFlags.Instance | BindingFlags.NonPublic, null, Type.EmptyTypes, null)!.Invoke(target, null);

            private sealed class Grants : IAppMcpStore
            {
                private string? _settings;
                public string? Load() => _settings;
                public void Save(string? settings) => _settings = settings;
            }

            private sealed class PhoneStore(IReadOnlyList<PhoneSignerPeer> peers) : IPhoneSignerStore, IDisposable
            {
                private readonly PhoneSignerIdentityKey _key = new();
                public IReadOnlyList<PhoneSignerPeer> Peers { get; private set; } = peers;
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
                public Task SendAsync(byte[] record) => throw Forbidden();
                public Task<byte[]> ReceiveAsync() => new TaskCompletionSource<byte[]>().Task;
                public void Close() => IsOpen = false;
            }

            /// <summary>The test computer starts at 1024 by 768, less than the window's usual size.</summary>
            private static void Screen()
            {
                var mode = new Mode { Size = (ushort)Marshal.SizeOf(typeof(Mode)) };
                if (!EnumDisplaySettings(null, -1, ref mode) || mode.Width >= 1280) return;
                mode.Width = 1280;
                mode.Height = 1024;
                mode.Fields = 0x180000;
                ChangeDisplaySettings(ref mode, 0);
                Thread.Sleep(3000);
            }

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            private struct Mode
            {
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
                public ushort SpecVersion, DriverVersion, Size, DriverExtra;
                public uint Fields;
                public int X, Y;
                public uint Orientation, FixedOutput;
                public short Color, Duplex, YResolution, TrueType, Collate;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form;
                public ushort LogPixels;
                public uint BitsPerPixel, Width, Height, Flags, Frequency, IcmMethod, IcmIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct Edges { public int Left, Top, Right, Bottom; }

            [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "EnumDisplaySettingsW")] private static extern bool EnumDisplaySettings(string? device, int mode, ref Mode settings);
            [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsW")] private static extern int ChangeDisplaySettings(ref Mode settings, uint flags);
            [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Edges edges);
            [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
            [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
            [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
            [DllImport("user32.dll")] private static extern IntPtr GetLastActivePopup(IntPtr window);
            [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
        }
    }
}
