using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Mcp;
using MoldSign.Desktop.PhoneSigner;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiServices()
    {
        using var timer = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI_SERVICES FAIL TIMEOUT");
            Environment.Exit(124);
        }, null, 120000, Timeout.Infinite);
        var journey = new ServiceJourney();
        try
        {
            journey.Run();
            Console.WriteLine("APP_UI_SERVICES PASS PHONE MCP_SETTINGS MCP_REVIEW");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("APP_UI_SERVICES FAIL " + journey.Stage);
            return 1;
        }
    }

    private sealed class ServiceJourney
    {
        private sealed class PairingStore : IPhoneSignerStore, IDisposable
        {
            private readonly PhoneSignerIdentityKey _key = new();
            public IReadOnlyList<PhoneSignerPeer> Peers { get; private set; } = [];
            public void Save(IReadOnlyList<PhoneSignerPeer> peers) => Peers = peers.ToArray();
            public PhoneSignerIdentityKey Identity() => _key;
            public void Reset() => Peers = [];
            public void Dispose() => _key.Key.Dispose();
        }

        private sealed class Radio : IPhoneSignerCentral
        {
            public event Action<PhoneSignerAvailability>? AvailabilityChanged;
            public event Action<IPhoneSignerLink, string>? Connected { add { } remove { } }
            internal bool Running;
            public void Start() => Running = true;
            public void Stop() => Running = false;
            public void Ignore(string phone, TimeSpan duration) => throw new InvalidOperationException();
            public void ResetBackoff() { }
            internal void Publish(PhoneSignerAvailability state) => AvailabilityChanged?.Invoke(state);
        }

        private sealed class Grants : IAppMcpStore
        {
            private string? _settings;
            public string? Load() => _settings;
            public void Save(string? settings) => _settings = settings;
        }

        internal string Stage { get; private set; } = "BOOT";
        private readonly string _folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        private Window _owner = null!;
        private LegacyCardDetails _signer = null!;
        private static void Check(bool ok)
        {
            if (!ok) throw new InvalidOperationException();
        }

        internal void Run()
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            TextCatalog.Use("en");
            Ui.ApplyTheme(false);
            _owner = new Window { Width = 650, Height = 540, ShowInTaskbar = false, Content = new Grid() };
            var started = false;
            var success = false;
            app.DispatcherUnhandledException += (_, args) => { args.Handled = true; app.Shutdown(1); };
            _owner.ContentRendered += async (_, _) =>
            {
                if (started) return;
                started = true;
                try
                {
                    Stage = "FIXTURE";
                    _signer = LegacyCardDetails.FromDer(Issue(55, "Services", false).Cert.GetEncoded());
                    await Phone();
                    await Settings();
                    await Review();
                    success = true;
                }
                catch (Exception error) { Console.Error.WriteLine(error.GetType().Name + " " + error.StackTrace); success = false; }
                finally { if (!app.Dispatcher.HasShutdownStarted) app.Shutdown(success ? 0 : 1); }
            };
            Directory.CreateDirectory(_folder);
            try { Check(app.Run(_owner) == 0 && success); }
            finally { Directory.Delete(_folder, recursive: true); }
        }

        private static IEnumerable<T> Tree<T>(DependencyObject parent, string? id = null) where T : FrameworkElement
        {
            if (parent is T t && (id == null || AutomationProperties.GetAutomationId(t) == id)) yield return t;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); ++i)
                foreach (var item in Tree<T>(VisualTreeHelper.GetChild(parent, i), id)) yield return item;
        }

        private static T One<T>(Window window, string? id = null) where T : FrameworkElement
        {
            window.UpdateLayout();
            return Tree<T>(window, id).Single();
        }

        private static void Click(ButtonBase button)
        {
            Check(button.IsEnabled && button.IsVisible);
            if (button is CheckBox check) check.IsChecked = check.IsChecked != true;
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
        }

        private static async Task Until(Func<bool> ready)
        {
            var clock = Stopwatch.StartNew();
            while (!ready())
            {
                if (clock.Elapsed > TimeSpan.FromSeconds(20)) throw new TimeoutException();
                await Task.Delay(40);
            }
        }

        private static async Task Modal(Window owner, string id, Action show, Func<Window, Task> inspect)
        {
            async Task Watch()
            {
                await Task.Delay(40);
                try
                {
                    await Until(() => owner.OwnedWindows.OfType<Window>().Any(w => w.IsVisible && w.IsLoaded));
                    var dialog = owner.OwnedWindows.OfType<Window>().Single(w => w.IsVisible);
                    Check(AutomationProperties.GetAutomationId(dialog) == id);
                    await inspect(dialog);
                }
                finally
                {
                    foreach (var child in owner.OwnedWindows.OfType<Window>().Where(w => w.IsVisible).ToArray())
                        child.Close();
                }
            }
            var watch = Watch();
            show();
            await watch;
        }

        private async Task Phone()
        {
            Stage = "PHONE_INTRO";
            using var store = new PairingStore();
            var failures = 0;
            var generations = 0;
            var changed = 0;
            Radio radio = null!;
            PhoneSignerComputer computer = null!;
            LegacyPhoneAdapter chosen = LegacyPhoneAdapter.None;
            string? port = null;
            PhoneSignerComputer Make(LegacyPhoneAdapter adapter, string? device)
            {
                chosen = adapter;
                port = device;
                generations++;
                var active = radio = new Radio();
                return computer = new PhoneSignerComputer(store, () => active, "Fixture",
                    new DispatcherSynchronizationContext(_owner.Dispatcher), pairingLifetime: TimeSpan.FromSeconds(3));
            }
            PhoneController Create() => new(_owner, () => changed++, _ => failures++, Make);
            using (var controller = Create())
            {
                _owner.Content = controller.Panel;
                controller.SetWanted(true);
                Check(generations == 1 && controller.Capture() == null && !radio.Running);
                Check(One<TextBlock>(_owner, "PhoneStatus").Text == TextCatalog.Get("phone_intro_title"));
                Stage = "PHONE_ADAPTER";
                await Modal(_owner, "SettingsPhoneDialog", () => Click(One<Button>(_owner, "PhoneConnect")), dialog =>
                {
                    var adapter = One<ComboBox>(dialog, "PhoneAdapter");
                    var save = One<Button>(dialog, "PhoneApplyAdapter");
                    void Choose(LegacyPhoneAdapter value) =>
                        adapter.SelectedItem = adapter.Items.OfType<ComboBoxItem>().Single(item => Equals(item.Tag, value));
                    Choose(LegacyPhoneAdapter.None);
                    Click(save);
                    Check(dialog.IsVisible);
                    Choose(LegacyPhoneAdapter.Broadcom);
                    Choose(LegacyPhoneAdapter.Bled112);
                    var field = One<TextBox>(dialog, "PhonePort");
                    foreach (var invalid in new[] { "", "COM0", "COM257", "COM01" })
                    {
                        field.Text = invalid;
                        Click(save);
                        Check(dialog.IsVisible && generations == 1 && !radio.Running);
                    }
                    field.Text = " com256 ";
                    Click(save);
                    return Task.CompletedTask;
                });
                Check(generations == 2 && chosen == LegacyPhoneAdapter.Bled112 && port == "COM256");
                Stage = "PHONE_PAIR";
                await Modal(_owner, "SettingsPhoneDialog", controller.ShowSettings, async settings =>
                {
                    Click(One<Button>(settings, "SettingsPhonePair"));
                    await Until(() => _owner.OwnedWindows.OfType<Window>().Any(w => w.IsVisible &&
                        AutomationProperties.GetAutomationId(w) == "PhonePairingDialog"));
                    var dialog = _owner.OwnedWindows.OfType<Window>().Single(w => w.IsVisible);
                    Check(One<Image>(dialog, "PhonePairingQr").Source != null && radio.Running);
                    var original = computer.Pairing;
                    Check(original?.Stage == PhonePairingStage.Waiting && controller.Capture() == null);
                    Stage = "PHONE_EXPIRY";
                    await Until(() => computer.Pairing?.Stage == PhonePairingStage.Expired && !radio.Running &&
                        One<TextBlock>(dialog, "PhonePairingNotice").Text == TextCatalog.Get("phone_pair_expired"));
                    Click(One<Button>(dialog, "PhonePairingRenew"));
                    Check(computer.Pairing?.Stage == PhonePairingStage.Waiting && original!.Url != computer.Pairing!.Url);
                    Check(One<Image>(dialog, "PhonePairingQr").Source != null && radio.Running);
                    Click(Tree<Button>(dialog).Single(button => button.IsCancel));
                });
                Check(computer.Pairing == null && !radio.Running && store.Peers.Count == 0);
            }

            Stage = "PHONE_CACHE";
            using var peer = new PairingStore();
            store.Save([new PhoneSignerPeer(peer.Identity().PublicKey, "Fixture Phone", DateTimeOffset.UtcNow, _signer.ExportDer())]);
            using (var controller = Create())
            {
                _owner.Content = controller.Panel;
                controller.SetWanted(true);
                Check(radio.Running && computer.Certificate?.Sha1 == _signer.Sha1);
                Check(controller.Current == null && controller.Capture() == null && Tree<Viewbox>(controller.Panel).Any());
                foreach (var (availability, status) in new[]
                {
                    (PhoneSignerAvailability.PoweredOff, PhoneConnection.BluetoothOff),
                    (PhoneSignerAvailability.Unauthorized, PhoneConnection.BluetoothDenied),
                    (PhoneSignerAvailability.Unsupported, PhoneConnection.Unsupported),
                    (PhoneSignerAvailability.Ready, PhoneConnection.Searching)
                })
                {
                    var before = changed;
                    radio.Publish(availability);
                    await Until(() => computer.Connection == status);
                    Check(changed > before && One<TextBlock>(_owner, "PhoneStatus").Text == controller.Status);
                    Check(controller.Current == null && controller.Capture() == null);
                }
                Check(computer.ForgetCard(_signer.Sha1) && store.Peers.Single().Certificate == null && computer.Certificate == null);
                await Modal(_owner, "SettingsPhoneDialog", () => Click(One<Button>(_owner, "PhoneOptions")), settings =>
                {
                    Check(One<Button>(settings, "SettingsPhoneForget").IsVisible);
                    Click(Tree<Button>(settings).Single(button => button.IsCancel));
                    return Task.CompletedTask;
                });
                controller.SetWanted(false);
                Check(!radio.Running && controller.Capture() == null);
            }
            Stage = "PHONE_INTRO";
            foreach (var dark in new[] { false, true })
            {
                // Before a phone is connected the choice says that the phone can use a card or a USB token.
                using var none = new PairingStore();
                Ui.ApplyTheme(dark);
                _owner.Background = Ui.Canvas;
                using var controller = new PhoneController(_owner, () => { }, _ => failures++, (_, _) => new PhoneSignerComputer(none,
                    () => new Radio(), "Fixture", new DispatcherSynchronizationContext(_owner.Dispatcher)));
                _owner.Content = controller.Panel;
                controller.SetWanted(true);
                await Until(() => Tree<TextBlock>(controller.Panel).Any(text => text.Text == TextCatalog.Get("phone_intro_body")));
                CaptureForm(_owner, "legacy-phone-intro" + (dark ? "-dark" : ""));
                controller.SetWanted(false);
            }
            Ui.ApplyTheme(false);
            _owner.Background = Ui.Canvas;
            Check(failures == 0);
            _owner.Content = null;
        }

        private async Task Settings()
        {
            Stage = "MCP_DISABLED";
            var grants = new Grants();
            var attempts = 0;
            var service = new AppMcpService(grants, () => false, (_, _, _) =>
            {
                Interlocked.Increment(ref attempts);
                throw new InvalidOperationException();
            }, port: 0);
            service.Start();
            try
            {
                await Modal(_owner, "McpSettingsDialog", () => McpSettingsPage.Show(_owner, service), async dialog =>
                {
                    Check(!service.HasFolder && !service.Enabled && One<Button>(dialog, "McpChooseFolder").IsEnabled);
                    service.ChooseFolder(_folder);
                    await Until(() => Tree<CheckBox>(dialog, "McpEnable").Any());
                    Check(One<TextBox>(dialog, "McpFolder").Text == _folder && !One<Button>(dialog, "McpAddClient").IsEnabled);
                    Stage = "MCP_ENABLE";
                    var client = service.CreateClient("Fixture").Client;
                    Click(One<CheckBox>(dialog, "McpEnable"));
                    await Until(() => service.Status == AppMcpStatus.Running && Tree<Button>(dialog, "McpAddClient").Any(b => b.IsEnabled));
                    Check(One<TextBox>(dialog, "McpEndpoint").Text == AppMcpPreset.Endpoint);
                    Stage = "MCP_VALIDATION";
                    await Modal(dialog, "McpAddDialog", () => Click(One<Button>(dialog, "McpAddClient")), add =>
                    {
                        var name = One<TextBox>(add, "McpClientName");
                        var preset = One<ComboBox>(add, "McpClientApp");
                        var create = One<Button>(add, "McpCreateCopy");
                        Check(name.Text == AppMcpPreset.All[0].Title && create.IsEnabled);
                        preset.SelectedIndex = preset.Items.Count - 1;
                        Check(name.Text.Length == 0 && !create.IsEnabled && One<TextBox>(add, "McpDestination").Text == AppMcpPreset.Endpoint);
                        name.Text = "  FIXTURE ";
                        Check(!create.IsEnabled);
                        name.Text = "Synthetic client";
                        preset.SelectedIndex = 0;
                        Check(create.IsEnabled && name.Text == "Synthetic client");
                        Click(One<Button>(add, "McpAddCancel"));
                        return Task.CompletedTask;
                    });
                    Check(service.Clients.Single().Id == client.Id);
                    var previous = One<CheckBox>(dialog, "McpEnable");
                    Click(previous);
                    await Until(() => !service.Enabled && service.Status == AppMcpStatus.Off &&
                        Tree<CheckBox>(dialog, "McpEnable").Any(c => !ReferenceEquals(c, previous) && c.IsEnabled && c.IsChecked != true) &&
                        Tree<Button>(dialog, "McpAddClient").Any(b => !b.IsEnabled));
                    service.Revoke(client.Id);
                    service.ForgetFolder();
                    await Until(() => Tree<Button>(dialog, "McpChooseFolder").Any());
                    Click(One<Button>(dialog, "McpClose"));
                });
                Check(grants.Load() == null && attempts == 0);
            }
            finally { service.Stop(); }
        }

        private async Task Review()
        {
            Stage = "MCP_FOLDER";
            var files = (Fields)Load("manifest.json")["files"];
            byte[] Pdf(string key) => Convert.FromBase64String((string)((Fields)files[key])["pdfBase64"]);
            var names = new[] { "One.pdf", "Two.pdf" };
            var sources = new[] { Pdf("object-streams"), Pdf("classic-minimal") };
            var review = Directory.CreateDirectory(Path.Combine(_folder, "review")).FullName;
            for (var i = 0; i < names.Length; ++i) File.WriteAllBytes(Path.Combine(review, names[i]), sources[i]);
            var sibling = Path.Combine(_folder, "Other.pdf");
            File.WriteAllBytes(sibling, sources[0]);
            using var folder = new AppMcpFolder(AppMcpFolder.Select(review));
            foreach (var bad in new[] { @"..\Other.pdf", sibling, "other.txt" })
            {
                try { folder.ReadPdf(bad); throw new InvalidOperationException(); }
                catch (IOException) { }
            }
            var snapshots = names.Select(name => folder.ReadPdf(name)).ToArray();
            var requests = names.Select((name, index) => new AppMcpDocument(name, LegacySigningService.InputSha256(Path.Combine(review, name)),
                index == 1 ? new PdfStampPlacement() : null)).ToArray();
            var client = AppMcpClient.Issue("Fixture").Client;
            var preferences = new AppPreferences { Language = "en", OutputDirectory = review, StampLanguage = "en" };
            foreach (var batch in new[] { true, false })
            {
                Stage = batch ? "MCP_BATCH" : "MCP_CANCEL";
                var length = batch ? 2 : 1;
                var job = new AppMcpJob(client, requests.Take(length).ToArray(), TimeSpan.FromSeconds(80), folder);
                LegacySigningOptions[]? result = [];
                try
                {
                    await Modal(_owner, "McpReviewDialog", () => result = McpReview.Show(_owner, job,
                        snapshots.Take(length).ToArray(), review, _signer, "Fixture", preferences, job.Withdrawn), async dialog =>
                    {
                        var approve = One<Button>(dialog, "McpApprove");
                        One<Expander>(dialog).IsExpanded = true;
                        var hash = One<TextBlock>(dialog, "McpFingerprints");
                        var name = One<TextBlock>(dialog, "McpFileName");
                        Button Label(string title) => Tree<Button>(dialog).Single(button => Equals(button.Content, title));
                        async Task Rendered(int index)
                        {
                            var preview = One<PdfPreview>(dialog);
                            await Until(() => preview.IsReady);
                            Check(hash.Text.Contains(requests[index].Hash) && hash.Text.Contains(MoldSign.Desktop.CertificateFingerprint.Full(_signer.Sha256)) && hash.Text.Contains(review));
                            Check(name.Text == names[index]);
                        }
                        await Rendered(0);
                        if (!batch)
                        {
                            Check(approve.IsEnabled);
                            Click(Tree<Button>(dialog).Single(button => button.IsCancel));
                            return;
                        }
                        Check(!approve.IsEnabled);
                        Stage = "MCP_STAMP";
                        Click(Label(TextCatalog.Get("automation_mcp_batch_next")));
                        await Rendered(1);
                        Check(!approve.IsEnabled && One<Button>(dialog, "McpStamp").IsEnabled);
                        Click(Label("Remove stamp"));
                        Check(approve.IsEnabled && One<Button>(dialog, "McpStamp").Visibility == Visibility.Collapsed);
                        Click(Label(TextCatalog.Get("automation_mcp_batch_previous")));
                        await Rendered(0);
                        Check(approve.IsEnabled);
                        Stage = "MCP_WITHDRAW";
                        job.Cancel();
                        await Until(() => !dialog.IsVisible);
                    });
                    Check(result == null && !job.IsSigning && job.Authorized != batch);
                }
                finally { job.Fail(cancelled: true); await job.ReleaseAsync(); }
            }
            Check(Directory.GetFiles(review).Length == 2);
            for (var i = 0; i < names.Length; ++i) Check(folder.ReadPdf(names[i]).SequenceEqual(sources[i]));
        }
    }
}
