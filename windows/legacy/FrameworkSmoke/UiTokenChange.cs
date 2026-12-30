using System.Reflection;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // The production change dialog, approval and saved list around fictional tokens. No reader, vault protector or real PIN.
    private static int CheckAppUiTokenChange()
    {
        const string old = "00000000", next = "13572468";
        using var timeout = new System.Threading.Timer(_ => Environment.Exit(124), null, 600000, Timeout.Infinite);
        var stage = "BOOT";
        var forbidden = 0;
        Exception Forbidden() { Interlocked.Increment(ref forbidden); return new InvalidOperationException(); }
        var folder = Path.Combine(Path.GetTempPath(), "esemnbun-token-change-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        static void Expect(bool value) { if (!value) throw new InvalidOperationException(); }
        static void Click(Window window, string id)
        {
            window.UpdateLayout();
            var button = Elements<Button>(window, id).Single();
            Expect(button.IsVisible && button.IsEnabled);
            button.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, button));
            window.UpdateLayout();
        }
        static async Task Until(Func<bool> done)
        {
            for (var i = 0; i < 100 && !done(); i++) await Task.Delay(30);
            Expect(done());
        }
        try
        {
            var der = Issue(81, "Fictional MARGARETA FLORESCU", false).Cert.GetEncoded();
            LegacyCertificate Token(TokenFamily? family, bool signature = false, string reader = "Fictional USB token 1")
            {
                var cert = new LegacyCertificate(reader, [], der, null);
                typeof(LegacyCertificate).GetField("<Family>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, family);
                typeof(LegacyCertificate).GetField("<UsesSignaturePin>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, signature);
                return cert;
            }
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var owner = new Window { Title = "eSemnBun · Fictional token change", Width = 720, Height = 760, Background = Ui.Canvas, Content = new Grid() };
            bool started = false, passed = false;
            owner.ContentRendered += async (_, _) =>
            {
                if (started) return;
                started = true;
                try
                {
                    foreach (var dark in new[] { false, true })
                    foreach (var language in dark ? new[] { "en" } : new[] { "en", "ro", "ru" })
                    foreach (var family in new[] { TokenFamily.IdPrime, TokenFamily.EPass2003 })
                    foreach (var state in new[] { "form", "low", "changed", "wrong", "blocked", "unknown", "removed" })
                    {
                        stage = language + (dark ? "_DARK_" : "_") + family + "_" + state;
                        TextCatalog.Use(language);
                        Ui.ApplyTheme(dark);
                        owner.Background = Ui.Canvas;
                        int sent = 0, saves = 0;
                        Action? removed = null;
                        using var gate = new ManualResetEventSlim();
                        var operations = new TokenPinOperations(
                            _ => family == TokenFamily.EPass2003 ? new(Maximum: 10) : new(TokenPinCounterMeaning.Remaining, state == "low" ? 1 : 5),
                            (current, replacement, repeated, step, _) =>
                            {
                                Expect(current == old && replacement == next && repeated == next);
                                Interlocked.Increment(ref sent);
                                step(TokenPinChangeStep.Changing);
                                Expect(gate.Wait(10000));
                                return TokenPinChange.Simulate(state, null, TimeSpan.Zero);
                            },
                            pin => { Expect(pin == next); saves++; return true; });
                        var finished = false;
                        Exception? failure = null;
                        ChangePinWindow.ShowToken(owner, Token(family), operations, default, () => true, _ => Task.FromResult(true),
                            action => removed = action, async window =>
                            {
                                try { await InspectAsync(window); finished = true; }
                                catch (Exception error) { failure = error; }
                                finally { gate.Set(); await Task.Delay(100); window.Close(); }
                            });
                        Expect(finished && failure == null && removed == null);

                        async Task InspectAsync(Window window)
                        {
                            void Shot(string name) => CaptureForm(window, "legacy-change-" + stage.ToLowerInvariant() + name);
                            PasswordBox Box(string id) => Elements<PasswordBox>(window, id).Single();
                            TextBlock Line(string id) => Elements<TextBlock>(window, id).Single();
                            bool Submit() => Elements<Button>(window, "PinChangeSubmit").Single().IsEnabled;
                            Expect(!Submit() && Line("TokenHeaderHolder").Text.Contains("FLORESCU") && Line("PinChangeAttempts").IsVisible);
                            Expect(new[] { "TokenChange_RuleFormat", "TokenChange_RuleDifferent", "TokenChange_RuleMatch" }.All(id => Line(id).Text[0] == '•'));
                            if (state == "removed")
                            {
                                removed!();
                                Expect(Line("PinChangeResult").Text == TextCatalog.Get("TokenChange_CardChanged") && sent == 0);
                                Shot("");
                                return;
                            }
                            if (state == "form") Shot("-empty");
                            Box("PinChangeCurrent").Password = old;
                            Box("PinChangeNew").Password = "1357";
                            window.UpdateLayout();
                            Expect(!Submit() && Line("TokenChange_RuleFormat").Text[0] == '✗' && Line("TokenChange_RuleDifferent").Text[0] == '✓');
                            if (state == "form")
                            {
                                Shot("-typing");
                                Click(window, "PinReveal");
                                Shot("-shown");
                                // Shown digits are only painted: no automation text carries them.
                                Expect(!Values(new WindowAutomationPeer(window)).Any(value => value.Contains(old) || value.Contains("1357")));
                                Click(window, "PinReveal");
                            }
                            Box("PinChangeNew").Password = next;
                            Box("PinChangeRepeat").Password = next;
                            window.UpdateLayout();
                            Expect(Submit() == (state != "low" || family == TokenFamily.EPass2003));
                            if (state is "form") return;
                            if (state == "low") { Shot(""); return; }
                            Click(window, "PinChangeSubmit");
                            await Until(() => sent == 1 && Line("PinChangeProgress").Text == TextCatalog.Get("TokenChange_StepChanging"));
                            Expect(!Elements<Button>(window, "PinChangeClose").Single().IsEnabled);
                            window.Close(); // refused while the token is at work
                            Expect(window.IsVisible);
                            if (state == "changed") Shot("-progress");
                            gate.Set();
                            await Until(() => Line("PinChangeResult").IsVisible);
                            window.UpdateLayout();
                            Shot("");
                            var final = state != "wrong";
                            Expect(Elements<Button>(window, "PinChangeSubmit").Single().IsVisible == !final && Box("PinChangeCurrent").Password == "");
                            Expect(final ? Box("PinChangeNew").Password == "" : Box("PinChangeNew").Password == next && !Submit());
                            Expect(sent == 1 && saves == 0 && Elements<Button>(window, "PinChangeSaveNew").Single().IsVisible == (state == "changed"));
                            if (state != "changed") return;
                            Click(window, "PinChangeSaveNew");
                            Expect(saves == 1 && !Elements<Button>(window, "PinChangeSaveNew").Single().IsVisible &&
                                Line("PinChangeResult").Text.Contains(TextCatalog.Get("TokenChange_SaveNewDone")));
                            Shot("-saved");
                        }
                    }

                    using var vault = new LegacyPinVault(folder, (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
                    using var sha = SHA256.Create();
                    var digest = Hex.Encode(sha.ComputeHash(der)).ToLowerInvariant();
                    foreach (var (account, role) in new[] { ("token-v1:idprime:user:", (byte)2), ("token-v1:idprime:signature:", (byte)3) })
                    {
                        // Public metadata and an opaque random blob: no PIN exists and no protector may run.
                        using var record = new BinaryWriter(File.Create(Path.Combine(folder, (account + digest).Replace(':', '_') + ".pin")));
                        record.Write(0x314E4950); record.Write((byte)1); record.Write(role); record.Write(DateTime.UtcNow.Ticks);
                        record.Write(der.Length); record.Write(der); record.Write(16); record.Write(Guid.NewGuid().ToByteArray());
                    }
                    foreach (var dark in new[] { false, true })
                    foreach (var language in dark ? new[] { "en" } : new[] { "en", "ro", "ru" })
                    {
                        stage = "LIST_" + language + (dark ? "_DARK" : "");
                        TextCatalog.Use(language);
                        Ui.ApplyTheme(dark);
                        owner.Background = Ui.Canvas;
                        LegacyCertificate? chosen = null;
                        var prime = Token(TokenFamily.IdPrime);
                        var page = new SavedPinsPage(vault, _ => throw Forbidden(), _ => { }, tokensOnly: true,
                            connected: () => [prime, Token(TokenFamily.EPass2003, reader: "Fictional USB token 2")], changePin: card => chosen = card);
                        owner.Content = new ScrollViewer { Content = page, Padding = new Thickness(24), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
                        await Until(() => Elements<StackPanel>(page, "SavedPinCertificate").Count() == 2);
                        owner.UpdateLayout();
                        Expect(Elements<StackPanel>(page, "ConnectedToken").Count() == 1 && Elements<Button>(page, "ForgetSavedPin").Count() == 2);
                        Expect(Elements<Button>(page, "SavedTokenPinChange").Select(button => button.IsEnabled).SequenceEqual(new[] { true, true, false }));
                        Elements<Button>(page, "SavedTokenPinChange").First().RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
                        Expect(ReferenceEquals(chosen, prime));
                        CaptureForm(owner, "legacy-saved-tokens-" + language + (dark ? "-dark" : ""));

                        var details = Token(TokenFamily.IdPrime).Details;
                        foreach (var kind in new[] { SavedPinKind.EPass2003, SavedPinKind.SafeNetSignature, SavedPinKind.IdentityCard })
                        foreach (var end in new[] { "saved", "failed", "locked" })
                        {
                            stage = "SAVED_FORM_" + language + "_" + kind + "_" + end + (dark ? "_DARK" : "");
                            using var session = new CancellationTokenSource();
                            string? written = null;
                            var change = new SavedPinReplacement(kind, () => true, pin => { written = pin; return end == "saved"; }, () => true);
                            Exception? wrong = null;
                            var looked = LookAsync();
                            var outcome = SavedPinWindow.Show(owner, change, details, session.Token);
                            await looked;
                            Expect(wrong == null && !change.IsAvailable && outcome == (end == "saved" ? SavedPinOutcome.Saved
                                : end == "locked" ? SavedPinOutcome.Withdrawn : SavedPinOutcome.Invalid) && written == (end == "locked" ? null : old));
                            async Task LookAsync()
                            {
                                await Task.Delay(80);
                                var modal = owner.OwnedWindows.OfType<Window>().Single();
                                try
                                {
                                    var first = Elements<PasswordBox>(modal, "SavedPinNew").Single();
                                    var again = Elements<PasswordBox>(modal, "SavedPinAgain").Single();
                                    var save = Elements<Button>(modal, "SavedPinSave").Single();
                                    var problem = Elements<TextBlock>(modal, "SavedPinProblem").Single();
                                    Expect(!save.IsEnabled && first.Password == "");
                                    if (end == "saved") CaptureForm(modal, "legacy-change-saved-" + language + "-" + kind + (dark ? "-dark" : ""));
                                    first.Password = old;
                                    again.Password = "7531";
                                    Expect(!save.IsEnabled && problem.Text == TextCatalog.Get("card_pin_mismatch"));
                                    again.Password = old;
                                    Expect(save.IsEnabled && problem.Text == "");
                                    if (end == "locked") { session.Cancel(); await Until(() => !modal.IsVisible); return; }
                                    save.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
                                    Expect(first.Password == "" && again.Password == "");
                                    if (end != "failed") return;
                                    Expect(modal.IsVisible && problem.Text == TextCatalog.Get("card_pin_save_failed") && !save.IsEnabled);
                                }
                                catch (Exception error) { wrong = error; }
                                finally { if (modal.IsVisible) modal.Close(); }
                            }
                        }

                        foreach (var family in new[] { TokenFamily.IdPrime, TokenFamily.EPass2003 })
                        {
                            stage = "PROMPT_" + language + "_" + family + (dark ? "_DARK" : "");
                            ApprovalWindow.OfferToRemember(Token(family));
                            using var empty = new LegacyPinVault(Path.Combine(folder, "empty"), (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
                            Exception? failure = null;
                            var observer = ObserveAsync();
                            var result = ApprovalWindow.Request(owner, Token(family), [new(@"C:\Fictional\authentication.txt", new(LegacySignatureFormat.XadesT))],
                                folder, "https://mpass.gov.md", empty, default, null, new NoPinFormBiometrics(() => throw Forbidden()));
                            await observer;
                            Expect(result == null && failure == null);
                            async Task ObserveAsync()
                            {
                                await Task.Delay(80);
                                var modal = owner.OwnedWindows.OfType<Window>().Single();
                                try
                                {
                                    var pin = Elements<PasswordBox>(modal, "SigningPin").Single();
                                    var submit = Elements<Button>(modal, "PinSubmit").Single();
                                    Expect(Elements<CheckBox>(modal, "RememberSigningPin").Single().IsChecked == true && !submit.IsEnabled);
                                    CaptureForm(modal, "legacy-prompt-" + stage.ToLowerInvariant());
                                    pin.Password = "123\u0219";
                                    Expect(!submit.IsEnabled && Elements<TextBlock>(modal, "PinFormatError").Single().IsVisible);
                                    CaptureForm(modal, "legacy-prompt-error-" + stage.ToLowerInvariant());
                                    pin.Password = old;
                                    Expect(submit.IsEnabled && !Elements<TextBlock>(modal, "PinFormatError").Single().IsVisible);
                                }
                                catch (Exception error) { failure = error; }
                                finally { modal.Close(); }
                            }
                        }
                    }
                    passed = forbidden == 0;
                }
                catch (Exception error) { Console.Error.WriteLine(error.GetType().Name + " " + error.StackTrace); passed = false; }
                finally { app.Shutdown(passed ? 0 : 1); }
            };
            if (app.Run(owner) != 0 || !passed) throw new InvalidOperationException();
            Console.WriteLine("APP_UI_TOKEN_CHANGE PASS TWO_FAMILIES SEVEN_STATES THREE_LANGUAGES DARK LIST CHANGE_SAVED PROMPT NO_DEVICE_OR_PROTECTED_ACCESS");
            return 0;
        }
        catch (Exception) { Console.Error.WriteLine("APP_UI_TOKEN_CHANGE FAIL " + stage); return 1; }
        finally { Directory.Delete(folder, recursive: true); }
    }

    private static IEnumerable<string> Values(AutomationPeer peer)
    {
        yield return peer.GetName();
        yield return peer.GetHelpText();
        yield return peer.GetItemStatus();
        foreach (var child in peer.GetChildren() ?? []) foreach (var text in Values(child)) yield return text;
    }
}
