using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using MoldSign.Core;
using Org.BouncyCastle.Security;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckAppUiSecurity()
    {
        using var journey = new SecurityJourney();
        using var limit = new System.Threading.Timer(_ =>
        {
            Console.Error.WriteLine("APP_UI_SECURITY FAIL TIMEOUT " + journey.Stage);
            Environment.Exit(124);
        }, null, 120000, Timeout.Infinite);
        try
        {
            journey.Run();
            Console.WriteLine("APP_UI_SECURITY PASS APPROVAL TRUST SAVED DETAILS CHANGE_CANCEL STATUS_REFUSAL");
            return 0;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("APP_UI_SECURITY FAIL " + journey.Stage);
            return 1;
        }
    }

    private sealed class SecurityJourney : HttpMessageHandler, IBiometricVerifier
    {
        private const string Scope = "local:security-fixture";
        private static byte[] Atr => Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78");
        private readonly string _folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N"));
        private readonly string _demo = new(Guid.NewGuid().ToByteArray().Take(8).Select(n => (char)('0' + n % 10)).ToArray());
        private Window _owner = null!;
        private LegacyPinVault _vault = null!;
        private LegacyCertificate _selected = null!, _other = null!;
        private byte[] _payload = [], _purpose = [], _handle = [];
        private long _ticks;
        private int _forbidden, _released, _checks, _verified, _armed;
        private BiometricAvailability _availability;
        private bool _verifiedResult;
        internal string Stage { get; private set; } = "BOOT";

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

        // Never construct a Windows biometric verifier, use DPAPI or open a user's PIN folder.
        public Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            _checks++;
            return Task.FromResult(_availability);
        }

        public Task<bool> VerifyAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (_availability != BiometricAvailability.Available) throw Forbidden();
            _verified++;
            return Task.FromResult(_verifiedResult);
        }

        // Only a random lookup handle and the synthetic public metadata ever reach disk.
        private byte[] Protect(byte[] data, byte[] purpose)
        {
            if (_payload.Length != 0) throw Forbidden();
            _payload = (byte[])data.Clone();
            _purpose = (byte[])purpose.Clone();
            _handle = Guid.NewGuid().ToByteArray();
            return (byte[])_handle.Clone();
        }

        private byte[] Unprotect(byte[] handle, byte[] purpose)
        {
            if (!_handle.SequenceEqual(handle) || !_purpose.SequenceEqual(purpose)) throw Forbidden();
            _released++;
            return (byte[])_payload.Clone();
        }

        internal void Run()
        {
            Stage = "FIXTURES";
            TextCatalog.Use("en");
            var signer = Issue(73, "Synthetic", false);
            _selected = new LegacyCertificate(Reader.Name, Atr, signer.Cert.GetEncoded(), null);
            _other = new LegacyCertificate(Reader.Name, Atr, Issue(74, "Synthetic", false).Cert.GetEncoded(), null);
            Expect(_selected.Holder == _other.Holder && _selected.Sha256 != _other.Sha256);
            Directory.CreateDirectory(_folder);
            try
            {
                using var vault = new LegacyPinVault(_folder, Protect, Unprotect, monotonicTicks: () => Interlocked.Read(ref _ticks));
                _vault = vault;
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                _owner = new Window { Title = "eSemnBun", Width = 720, Height = 650, Content = new Grid() };
                var started = false;
                var passed = false;
                app.DispatcherUnhandledException += (_, args) =>
                {
                    args.Handled = true;
                    app.Shutdown(1);
                };
                _owner.ContentRendered += async (_, _) =>
                {
                    if (started) return;
                    started = true;
                    try
                    {
                        await ManualAsync();
                        await StageTrustAsync();
                        Stage = "CONFIRM";
                        // Mirror the service's confirmation boundary with an ephemeral fixture key.
                        var proof = SignerUtilities.GetSigner("SHA256WITHRSA");
                        var message = Guid.NewGuid().ToByteArray();
                        proof.Init(true, signer.Key.Private);
                        proof.BlockUpdate(message, 0, message.Length);
                        var signature = proof.GenerateSignature();
                        using var leaf = SigningAsn.Certificate(_selected.CopyDer());
                        using var rsa = leaf.GetRSAPublicKey();
                        using var sha = SHA256.Create();
                        Expect(rsa != null && rsa.VerifyHash(sha.ComputeHash(message), signature,
                            HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
                        Expect(vault.Confirm(_selected, _demo));
                        await ReuseAsync();
                        await SavedAsync();
                        await ChangeAsync();
                        Stage = "ISOLATION";
                        Expect(Volatile.Read(ref _forbidden) == 0 && _released == 1);
                        passed = true;
                    }
                    catch (Exception error) { Console.Error.WriteLine(error.GetType().Name + " " + error.StackTrace); passed = false; }
                    finally { if (!app.Dispatcher.HasShutdownStarted) app.Shutdown(passed ? 0 : 1); }
                };
                Expect(app.Run(_owner) == 0 && passed);
                Stage = "CLEANUP";
            }
            finally
            {
                Array.Clear(_payload, 0, _payload.Length);
                var accounts = new[] { _selected, _other }.Select(card => LegacyPinVault.Account(card).ToUpperInvariant()).ToArray();
                foreach (var account in accounts)
                {
                    var path = Path.Combine(_folder, account + ".pin");
                    File.Delete(path);
                    File.Delete(path + ".invalid");
                }
                var revisions = Path.Combine(_folder, "Revisions");
                if (Directory.Exists(revisions))
                {
                    foreach (var account in accounts) File.Delete(Path.Combine(revisions, account + ".rev"));
                    Directory.Delete(revisions);
                }
                Directory.Delete(_folder);
            }
        }

        private static IEnumerable<T> Find<T>(DependencyObject root, string? id = null) where T : FrameworkElement
        {
            if (root is T item && (id == null || AutomationProperties.GetAutomationId(item) == id)) yield return item;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
                foreach (var nested in Find<T>(VisualTreeHelper.GetChild(root, i), id)) yield return nested;
        }

        private static T One<T>(FrameworkElement parent, string id) where T : FrameworkElement
        {
            parent.UpdateLayout();
            return Find<T>(parent, id).Single();
        }

        private static void Press(ButtonBase button)
        {
            Expect(button.IsVisible && button.IsEnabled);
            if (button is CheckBox tick) tick.IsChecked = tick.IsChecked != true;
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
        }

        private static void Click(Window window, string id) => Press(One<ButtonBase>(window, id));

        private static async Task UntilAsync(Func<bool> ready)
        {
            var clock = Stopwatch.StartNew();
            while (!ready())
            {
                if (clock.Elapsed > TimeSpan.FromSeconds(18)) throw new TimeoutException();
                await Task.Delay(40);
            }
        }

        private async Task ModalAsync(Action open, Action<Window> inspect, Func<Window, bool>? done = null, int settle = 0)
        {
            async Task ObserveAsync()
            {
                await Task.Delay(40);
                await UntilAsync(() => _owner.OwnedWindows.OfType<Window>().Any(w => w.IsLoaded && w.IsVisible));
                var dialog = _owner.OwnedWindows.OfType<Window>().Single(w => w.IsVisible);
                try
                {
                    dialog.UpdateLayout();
                    await Task.Delay(settle);
                    inspect(dialog);
                    if (done != null) await UntilAsync(() => done(dialog));
                }
                finally
                {
                    if (dialog.IsVisible) dialog.Close();
                    // A failed assertion during a busy operation can veto Close.
                    // Exit the dispatcher so the outer finally can still clean up.
                    if (dialog.IsVisible) Application.Current.Shutdown(1);
                }
            }

            var observation = ObserveAsync();
            open();
            await observation;
            Expect(_owner.OwnedWindows.Count == 0);
        }

        private async Task ReviewAsync(LegacyCertificate card, Action<Window> inspect, bool accepted = false,
            bool storage = true, CancellationToken cancellation = default)
        {
            LegacyBatchItem[] documents =
            [
                new(@"C:\Fixture\Review.pdf", new()),
                new("Summary\u202e.xml", new(LegacySignatureFormat.XadesBes, XadesPackaging.Enveloping))
            ];
            string? result = null;
            PasswordBox? input = null;
            await ModalAsync(() => result = ApprovalWindow.Request(_owner, card, documents, _folder,
                "Synthetic requester", storage ? _vault : null, cancellation, Scope, this), window =>
            {
                foreach (var details in Find<Expander>(window)) details.IsExpanded = true;
                window.UpdateLayout();
                Expect(One<TextBlock>(window, "ApprovalSha256").Text == MoldSign.Desktop.CertificateFingerprint.Full(card.Sha256));
                Expect(One<TextBlock>(window, "ApprovalReader").Text == Reader.Name);
                Expect(One<TextBlock>(window, "SigningRequester").Text == "Synthetic requester");
                Expect(One<TextBlock>(window, "ApprovalOutputFolder").Text == _folder);
                Expect(Find<TextBlock>(window, "ApprovalDocument").Select(t => t.Text)
                    .SequenceEqual(new[] { "Review.pdf", @"Summary\u202E.xml" }));
                input = One<PasswordBox>(window, "SigningPin");
                Expect(input.Password.Length == 0 && !input.AllowDrop);
                inspect(window);
            }, w => !w.IsVisible, settle: 800); // a request from another program cannot be approved at once
            Expect(input != null && input.Password.Length == 0);
            Expect(accepted ? result == _demo : result == null);
        }

        private async Task ManualAsync()
        {
            Stage = "APPROVAL_CANCEL";
            await ReviewAsync(_selected, window =>
            {
                Expect(!One<CheckBox>(window, "RememberSigningPin").IsEnabled); // shown with the reason, but nothing can be saved
                var pin = One<PasswordBox>(window, "SigningPin");
                var submit = One<Button>(window, "PinSubmit");
                Expect(!submit.IsEnabled);
                pin.Password = "invalid";
                Expect(!submit.IsEnabled && One<TextBlock>(window, "PinFormatError").IsVisible);
                pin.Password = _demo;
                Expect(!One<TextBlock>(window, "PinFormatError").IsVisible);
                Click(window, "PinCancel");
            }, storage: false);
            Stage = "APPROVAL_REVOKE";
            using var cancellation = new CancellationTokenSource();
            await ReviewAsync(_selected, window =>
            {
                Click(window, "RememberSigningPin");
                One<PasswordBox>(window, "SigningPin").Password = _demo;
                // Revoke after Stage, before the nested ShowDialog loop returns
                // and hands the approved value back to the caller.
                Click(window, "PinSubmit");
                Expect(!window.IsVisible);
                cancellation.Cancel();
            }, cancellation: cancellation.Token);
            Expect(!_vault.HasRecord(_selected) && !_vault.Confirm(_selected, _demo));
        }

        private async Task StageTrustAsync()
        {
            void Enter(Window window)
            {
                Expect(!One<CheckBox>(window, "UseSavedPin").IsVisible);
                Click(window, "RememberSigningPin");
                Click(window, "TrustSigningPin");
                One<PasswordBox>(window, "SigningPin").Password = _demo;
                Click(window, "PinSubmit");
            }

            Stage = "TRUST_DENIED";
            _availability = BiometricAvailability.Available;
            _verifiedResult = false;
            await ReviewAsync(_selected, window =>
            {
                Enter(window);
                Expect(One<TextBlock>(window, "PinFormatError").IsVisible);
                Click(window, "PinCancel");
            });
            Expect(_checks == 1 && _verified == 1 && !_vault.Confirm(_selected, _demo));
            Stage = "TRUST_STAGED";
            _verifiedResult = true;
            await ReviewAsync(_selected, Enter, accepted: true);
            Expect(_checks == 2 && _verified == 2 && !_vault.HasRecord(_selected));
            Expect(!_vault.IsTrusted(_selected, Scope));
        }

        private async Task ReuseAsync()
        {
            Stage = "TRUST_BINDING";
            Expect(_vault.HasSaved(_selected) && _vault.IsTrusted(_selected, Scope));
            Expect(!_vault.IsTrusted(_selected, "local:other") && !_vault.IsTrusted(_other, Scope));
            await ReviewAsync(_other, window =>
            {
                Expect(!One<CheckBox>(window, "UseSavedPin").IsVisible && One<PasswordBox>(window, "SigningPin").IsVisible);
                Expect(!One<Button>(window, "PinSubmit").IsEnabled);
                Click(window, "PinCancel");
            });
            Stage = "TRUST_CONSENT";
            Interlocked.Exchange(ref _ticks, TimeSpan.FromMinutes(9).Ticks);
            await ReviewAsync(_selected, window =>
            {
                Expect(One<CheckBox>(window, "UseSavedPin").IsChecked == true);
                Expect(!One<CheckBox>(window, "TrustSigningPin").IsEnabled);
                Expect(!One<PasswordBox>(window, "SigningPin").IsVisible);
                Click(window, "PinSubmit");
            }, accepted: true);
            _vault.ClearPending(_selected);
            Expect(_released == 0 && _checks == 2 && _verified == 2);
            Stage = "TRUST_EXPIRY";
            Interlocked.Exchange(ref _ticks, TimeSpan.FromMinutes(10).Ticks);
            Expect(!_vault.IsTrusted(_selected, Scope) && _vault.HasSaved(_selected));
            _availability = BiometricAvailability.NoDevice;
            await ReviewAsync(_selected, window =>
            {
                Expect(One<CheckBox>(window, "TrustSigningPin").IsEnabled);
                Expect(One<CheckBox>(window, "AllowAccountOnlyPin").IsChecked == false);
                Click(window, "PinSubmit");
                Expect(_released == 0 && One<TextBlock>(window, "PinFormatError").IsVisible);
                Click(window, "UseSavedPin");
                Expect(One<PasswordBox>(window, "SigningPin").IsVisible && !One<Button>(window, "PinSubmit").IsEnabled);
                Click(window, "PinCancel");
            });
            Stage = "EXPLICIT_UNLOCK";
            await ReviewAsync(_selected, window =>
            {
                Click(window, "AllowAccountOnlyPin");
                Click(window, "PinSubmit");
            }, accepted: true);
            Expect(_released == 1 && _checks == 5 && _verified == 2 && !_vault.IsTrusted(_selected, Scope));
            _vault.ClearPending(_selected);
        }

        private async Task SavedAsync()
        {
            Stage = "SAVED_LIST";
            LegacyCardDetails? shown = null;
            var page = new SavedPinsPage(_vault, _ => throw Forbidden(), card => shown = card);
            _owner.Content = page;
            await UntilAsync(() => page.IsLoaded);
            var entry = One<StackPanel>(page, "SavedPinCertificate");
            Expect(Find<TextBox>(entry).Any(t => t.IsReadOnly && t.Text == MoldSign.Desktop.CertificateFingerprint.Labelled(_selected.Sha256)));
            Expect(One<Button>(page, "ForgetSavedPin").IsVisible);
            Press(Find<Button>(page).Single(b => AutomationProperties.GetName(b) == Get("cert_label_certificate_details")));
            Expect(shown != null && shown.ExportDer().SequenceEqual(_selected.CopyDer()));
            Stage = "DETAILS";
            var details = new CardDetailsView(shown!, connected: false);
            _owner.Content = details;
            _owner.UpdateLayout();
            var expand = Find<Expander>(details).Single();
            expand.IsExpanded = true;
            details.UpdateLayout();
            Expect(Find<TextBox>(details).Any(t => t.IsReadOnly && t.Text == MoldSign.Desktop.CertificateFingerprint.Full(_selected.Sha256)));
            Expect(Find<TextBox>(details).Any(t => t.IsReadOnly && t.Text == CardDetailsView.Display(shown!.Subject)));
            Expect(!Find<Button>(details, "ChangePinButton").Any());
            var saved = false;
            var manage = false;
            var live = new CardDetailsView(_selected.Details, connected: true, save: () => saved = true,
                managePin: () => manage = true);
            _owner.Content = live;
            Press(One<Button>(live, "SaveCard"));
            Press(One<Button>(live, "ChangePinButton"));
            Expect(saved && manage);
            Stage = "SAVED_FORGET";
            // Exercise the actual vault deletion and list refresh without opening a native MessageBox.
            Expect(_vault.Forget(_selected));
            _owner.Content = page;
            page.Refresh();
            page.UpdateLayout();
            Expect(!Find<Button>(page, "ForgetSavedPin").Any() && !_vault.HasRecord(_selected));
        }

        private async Task ChangeAsync()
        {
            Stage = "CHANGE_SELECTION";
            using var network = new HttpClient(this, disposeHandler: false);
            var swapped = new FixtureReader(_other.CopyDer(), Forbidden);
            var service = new LegacySigningService(name => name == Reader.Name ? new FixtureReader(null, Forbidden) : throw Forbidden(),
                new TrustServices(network), [], [], _ => throw Forbidden())
            {
                PinConnect = name => name == Reader.Name && Interlocked.Exchange(ref _armed, 0) == 1
                    ? swapped : throw Forbidden(),
                IdentityConnect = _ => throw Forbidden()
            };
            using var page = new SigningPage(_owner, service, () => [new ReaderStatus(Reader.Name, true, EventCount: 3)],
                new AppPreferences { OutputDirectory = _folder, Language = "en" }, DocumentHistory.InMemory(),
                new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden()),
                true, _ => { }, _ => { }, _ => { }, _ => { }, _ => { });
            _owner.Content = page;
            _owner.UpdateLayout();
            await page.RefreshReadersAsync();
            Find<CardWalletView>(page).Single().Update([_selected], Get("Status_Ready"));
            Expect(page.SelectedReaderEvent(_selected) == 3 && page.SelectedReaderEvent(_other) == null);
            void Open(CancellationToken token) => ChangePinWindow.Show(_owner, service, page, _selected, token);
            Stage = "CHANGE_CANCEL";
            PasswordBox[] boxes = [];
            await ModalAsync(() => Open(CancellationToken.None), dialog =>
            {
                var current = One<PasswordBox>(dialog, "PinChangeCurrent");
                var next = One<PasswordBox>(dialog, "PinChangeNew");
                var again = One<PasswordBox>(dialog, "PinChangeRepeat");
                boxes = [current, next, again];
                Expect(boxes.All(box => box.MaxLength == 8 && !box.AllowDrop && box.Password == ""));
                var submit = One<Button>(dialog, "PinChangeSubmit");
                var hint = One<TextBlock>(dialog, "PinChangeHint");
                Expect(!submit.IsEnabled);
                current.Password = _demo;
                next.Password = "invalid";
                Expect(!submit.IsEnabled && hint.Text == Get("PinChange_NewFormat"));
                next.Password = _demo;
                Expect(!submit.IsEnabled && hint.Text == Get("PinChange_Same"));
                next.Password = (_demo[0] == '0' ? "1" : "0") + _demo.Substring(1);
                again.Password = _demo;
                Expect(!submit.IsEnabled && hint.Text == Get("PinChange_Mismatch"));
                again.Password = next.Password;
                Expect(submit.IsEnabled && !hint.IsVisible);
                // Never activate PinChangeSubmit. Close with the form fully populated.
                Press(Find<Button>(dialog).Single(b => b.IsCancel));
            });
            Expect(boxes.All(box => box.Password == "") && swapped.Selects == 0);
            Stage = "CHANGE_INVALIDATE";
            using var lifetime = new CancellationTokenSource();
            await ModalAsync(() => Open(lifetime.Token), dialog =>
            {
                var input = One<PasswordBox>(dialog, "PinChangeCurrent");
                input.Password = _demo;
                lifetime.Cancel();
                Expect(input.Password == "" && !One<Button>(dialog, "PinChangeSubmit").IsVisible);
                Expect(One<TextBlock>(dialog, "PinChangeResult").Text == Get("PinChange_CardChanged"));
            });
            Stage = "STATUS_REFUSAL";
            await ModalAsync(() => Open(CancellationToken.None), dialog =>
            {
                Interlocked.Exchange(ref _armed, 1);
                Click(dialog, "PinStatusButton");
            }, dialog =>
            {
                var result = One<TextBlock>(dialog, "PinChangeResult");
                if (result.Text.Length == 0) return false;
                Expect(result.Text == Get("PinChange_CardChanged"));
                Expect(!One<Button>(dialog, "PinStatusButton").IsVisible);
                return true;
            });
            Expect(swapped.Selects == 3 && swapped.Read == _other.CopyDer().Length && swapped.Closed == 1);
            Expect(Volatile.Read(ref _armed) == 0 && service.PinVault == null);
        }

        // Enumeration sees an unknown ATR and may send no commands. The status
        // check sees the same holder and reader, but a different public EF.
        private sealed class FixtureReader(byte[]? der, Func<Exception> fail) : ICardTransport
        {
            internal int Selects, Read, Closed;
            public string ReaderName => Reader.Name;
            public bool IsLocalReader => true;
            public byte[] Atr => der == null ? [0x3B, 0] : SecurityJourney.Atr;
            public bool UsesT0 => false;
            public byte[] Transmit(byte[] command)
            {
                if (der == null) throw fail();
                if (command is [0, 0xA4, ..] && Selects < 3 && Read == 0)
                {
                    Selects++;
                    return [0x90, 0];
                }
                if (command is [0, 0xB0, var hi, var lo, var count] && Selects == 3 &&
                    (hi << 8 | lo) == Read && count is > 0 and <= 128 && Read + count <= der.Length)
                {
                    var part = der.AsSpan(Read, count);
                    Read += count;
                    return [.. part, 0x90, 0];
                }
                throw fail();
            }
            public void BeginExclusive() => throw fail();
            public void BeginExclusive(bool required) => throw fail();
            public void EndExclusive() => throw fail();
            public void EndExclusive(bool unpower) => throw fail();
            public bool PowerCycle() => throw fail();
            public void Dispose() => Closed++;
        }
    }
}
