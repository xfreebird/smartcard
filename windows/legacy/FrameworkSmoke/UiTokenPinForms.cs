using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Blank, cancelled production forms only. No token/reader/provider or OS PIN protector is constructed.
    private static int CheckAppUiTokenPins()
    {
        using var timeout = new System.Threading.Timer(_ => Environment.Exit(124), null, 120000, Timeout.Infinite);
        var folder = Path.Combine(Path.GetTempPath(), "esemnbun-token-forms-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        var stage = "BOOT";
        var forbidden = 0;
        Exception Forbidden() { Interlocked.Increment(ref forbidden); return new InvalidOperationException(); }
        using var vault = new LegacyPinVault(folder, (_, _) => throw Forbidden(), (_, _) => throw Forbidden());
        var verifier = new NoPinFormBiometrics(() => throw Forbidden());
        try
        {
            TextCatalog.Use("en");
            var der = Issue(77, "Fictional token PIN holder", false).Cert.GetEncoded();
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var owner = new Window { Title = "eSemnBun · Fictional PIN fixture", Width = 720, Height = 620,
                Content = new Grid(), Background = Ui.Canvas };
            var started = false;
            var passed = false;
            owner.ContentRendered += async (_, _) =>
            {
                if (started) return;
                started = true;
                try
                {
                    foreach (var stress in new[] { false, true })
                    foreach (var choice in new[] { ("epass", TokenFamily.EPass2003, false), ("user", TokenFamily.IdPrime, false),
                        ("signature", TokenFamily.IdPrime, true), ("client", TokenFamily.SafeNetJava, false),
                        ("cryptomate", TokenFamily.CryptoMate64, false) })
                    {
                        stage = choice.Item1 + (stress ? "_LAYOUT_STRESS" : "_NATIVE_LAYOUT");
                        var cert = new LegacyCertificate("Fictional USB device", [], der, null);
                        // Only presentation metadata is substituted. The eID binding is never used: every modal cancels.
                        typeof(LegacyCertificate).GetField("<Family>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, choice.Item2);
                        typeof(LegacyCertificate).GetField("<UsesSignaturePin>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, choice.Item3);
                        var perDocument = choice.Item3 || choice.Item2 is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64;
                        var items = Enumerable.Range(0, perDocument ? 1 : 4).Select(i =>
                            new LegacyBatchItem(@"C:\Fictional\authentication-" + (i + 1) + ".txt", new(LegacySignatureFormat.XadesBes))).ToArray();
                        var inspected = false;
                        var observer = ObserveAsync();
                        var result = ApprovalWindow.Request(owner, cert, items, folder, "https://example.test", vault,
                            default, "web:https://example.test", verifier);
                        await observer;
                        if (result != null || !inspected) throw new InvalidOperationException();

                        async Task ObserveAsync()
                        {
                            await Task.Delay(60);
                            var modal = owner.OwnedWindows.OfType<Window>().Single();
                            try
                            {
                                if (stress)
                                {
                                    modal.MaxHeight = 560;
                                    ((FrameworkElement)modal.Content).LayoutTransform = new ScaleTransform(1.5, 1.5);
                                }
                                modal.UpdateLayout();
                                await Task.Delay(60);
                                var pin = Elements<PasswordBox>(modal, "SigningPin").Single();
                                var cancel = Elements<Button>(modal, "PinCancel").Single();
                                var submit = Elements<Button>(modal, "PinSubmit").Single();
                                var remember = Elements<CheckBox>(modal, "RememberSigningPin").Single();
                                var trust = Elements<CheckBox>(modal, "TrustSigningPin").Single();
                                if (pin.Password.Length != 0 || submit.IsEnabled || string.IsNullOrWhiteSpace(AutomationProperties.GetName(pin)))
                                    throw new InvalidOperationException();
                                if (remember.IsVisible && remember.IsChecked == true || perDocument && trust.IsVisible)
                                    throw new InvalidOperationException();
                                if (!remember.IsVisible)
                                    throw new InvalidOperationException();
                                foreach (var action in new[] { cancel, submit })
                                {
                                    var bounds = action.TransformToAncestor(modal).TransformBounds(new Rect(action.RenderSize));
                                    if (!action.IsVisible || bounds.Top < 0 || bounds.Bottom > modal.ActualHeight)
                                        throw new InvalidOperationException();
                                }
                                CaptureForm(modal, "legacy-pin-" + stage.ToLowerInvariant() + "-review");
                                pin.BringIntoView();
                                await Task.Delay(60);
                                CaptureForm(modal, "legacy-pin-" + stage.ToLowerInvariant() + "-input");
                                Console.WriteLine("PIN_FORM " + stage + " EMPTY REMEMBER_OFF ACTIONS_VISIBLE INPUT=" +
                                    AutomationProperties.GetName(pin) + " HELP=" + AutomationProperties.GetHelpText(pin));
                                inspected = true;
                            }
                            finally { modal.Close(); }
                        }
                    }
                    foreach (var helpRole in new[] { "epass", "signature" })
                    {
                        stage = "HELP_" + helpRole;
                        var cert = new LegacyCertificate("Fictional USB device", [], der, null);
                        typeof(LegacyCertificate).GetField("<Family>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert,
                            helpRole == "epass" ? TokenFamily.EPass2003 : TokenFamily.IdPrime);
                        typeof(LegacyCertificate).GetField("<UsesSignaturePin>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, helpRole == "signature");
                        var observer = ObserveHelpAsync();
                        if (TokenPinHelpWindow.Show(owner, cert)) throw new InvalidOperationException();
                        await observer;

                        async Task ObserveHelpAsync()
                        {
                            await Task.Delay(60);
                            var modal = owner.OwnedWindows.OfType<Window>().Single();
                            try
                            {
                                if (Elements<PasswordBox>(modal, "SigningPin").Any() ||
                                    Elements<TextBlock>(modal, "TokenPinHelpIdentity").Single().Text != cert.SigningHolder ||
                                    !Elements<TextBlock>(modal, "TokenPinHelpRole").Single().Text.Contains(TextCatalog.Get(helpRole == "signature" ? "Token_SignaturePin" : "Token_UserPin")) ||
                                    Elements<TextBox>(modal, "TokenPinHelpReference").Single().Text != MoldSign.Desktop.CertificateFingerprint.Labelled(cert.Sha256))
                                    throw new InvalidOperationException();
                                CaptureForm(modal, "legacy-token-pin-help-" + helpRole);
                            }
                            finally { modal.Close(); }
                        }
                    }
                    if (forbidden != 0 || vault.SavedPins().Count != 0) throw new InvalidOperationException();
                    passed = true;
                }
                catch (Exception) { passed = false; }
                finally { app.Shutdown(passed ? 0 : 1); }
            };
            if (app.Run(owner) != 0 || !passed) throw new InvalidOperationException();
            Console.WriteLine("APP_UI_TOKEN_PINS PASS FIVE_ROLES BLANK_CANCELLED NATIVE_LAYOUT_AND_150_PERCENT_LAYOUT_STRESS NO_DEVICE_OR_PROTECTED_ACCESS");
            return 0;
        }
        catch (Exception) { Console.Error.WriteLine("APP_UI_TOKEN_PINS FAIL " + stage); return 1; }
        finally { Directory.Delete(folder, recursive: true); }
    }

    private static IEnumerable<T> Elements<T>(DependencyObject root, string id) where T : FrameworkElement
    {
        if (root is T value && AutomationProperties.GetAutomationId(value) == id) yield return value;
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
            foreach (var child in Elements<T>(VisualTreeHelper.GetChild(root, i), id)) yield return child;
    }

    private static void CaptureElement(FrameworkElement element, string name)
    {
        var directory = Environment.GetEnvironmentVariable("MSIGN_QA_CAPTURE_DIRECTORY");
        if (string.IsNullOrEmpty(directory)) return;
        Directory.CreateDirectory(directory);
        element.UpdateLayout();
        var drawing = new DrawingVisual();
        using (var context = drawing.RenderOpen())
        {
            var all = new Rect(0, 0, element.ActualWidth, element.ActualHeight);
            context.DrawRectangle(Ui.Canvas, null, all);
            context.DrawRectangle(new VisualBrush(element) { Stretch = Stretch.None }, null, all);
        }
        var bitmap = new RenderTargetBitmap(Math.Max(1, (int)Math.Ceiling(element.ActualWidth)), Math.Max(1, (int)Math.Ceiling(element.ActualHeight)),
            96, 96, PixelFormats.Pbgra32);
        bitmap.Render(drawing);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var output = new FileStream(Path.Combine(directory, name + ".png"), FileMode.CreateNew);
        encoder.Save(output);
    }

    private static void CaptureForm(Window window, string name)
    {
        var directory = Environment.GetEnvironmentVariable("MSIGN_QA_CAPTURE_DIRECTORY");
        if (string.IsNullOrEmpty(directory)) return;
        Directory.CreateDirectory(directory);
        window.UpdateLayout();
        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(window.ActualWidth), (int)Math.Ceiling(window.ActualHeight),
            96, 96, PixelFormats.Pbgra32);
        bitmap.Render(window);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var output = new FileStream(Path.Combine(directory, name + ".png"), FileMode.CreateNew);
        encoder.Save(output);
    }

    private sealed class NoPinFormBiometrics(Func<Exception> forbidden) : IBiometricVerifier
    {
        public Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default) => throw forbidden();
        public Task<bool> VerifyAsync(CancellationToken cancellationToken = default) => throw forbidden();
    }
}
