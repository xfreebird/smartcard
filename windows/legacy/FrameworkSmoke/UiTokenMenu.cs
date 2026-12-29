using System.Net.Http;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Public fictional certificate metadata only. Any device, network or protected-store access fails.
    private static int CheckAppUiTokenMenu()
    {
        using var timeout = new System.Threading.Timer(_ => Environment.Exit(124), null, 120000, Timeout.Infinite);
        var forbidden = 0;
        Exception Forbidden() { Interlocked.Increment(ref forbidden); return new InvalidOperationException(); }
        var folder = Path.Combine(Path.GetTempPath(), "esemnbun-token-menu-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        var stage = "BOOT";
        try
        {
            var der = Issue(79, "Fictional LONG-HOLDER-NAME MARGARETA FLORESCU", false).Cert.GetEncoded();
            using var network = new HttpClient(new TokenMenuNoNetwork(() => throw Forbidden()));
            var service = new LegacySigningService(_ => throw Forbidden(), new TrustServices(network), [], [], _ => throw Forbidden())
            {
                IdentityConnect = _ => throw Forbidden(), PinConnect = _ => throw Forbidden(),
            };
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var owner = new Window { Title = "eSemnBun · Fictional token options", Width = 640, Height = 630,
                Background = Ui.Canvas, Content = new Grid() };
            var started = false;
            var passed = false;
            owner.ContentRendered += async (_, _) =>
            {
                if (started) return;
                started = true;
                try
                {
                    foreach (var language in new[] { "en", "ro", "ru" })
                    foreach (var family in new[] { TokenFamily.EPass2003, TokenFamily.IdPrime, TokenFamily.SafeNetJava, TokenFamily.CryptoMate64 })
                    foreach (var narrow in new[] { false, true })
                    {
                        stage = language + "_" + family + (narrow ? "_NARROW" : "_WIDE");
                        TextCatalog.Use(language);
                        owner.Width = narrow ? 420 : 640;
                        var cert = new LegacyCertificate("Fictional USB device", [], der, null);
                        typeof(LegacyCertificate).GetField("<Family>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, family);
                        using var page = new SigningPage(owner, service, () => [],
                            new AppPreferences { Language = language, OutputDirectory = folder }, DocumentHistory.InMemory(),
                            new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden()),
                            true, _ => { }, _ => { }, _ => { }, _ => { }, _ => { });
                        owner.Content = page;
                        var wallet = Descendants<CardWalletView>(page).Single();
                        wallet.Update([cert], TextCatalog.Get("Wallet_StatusReady"));
                        typeof(SigningPage).GetMethod("UpdateStatus", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(page, null);
                        owner.UpdateLayout();
                        await Task.Delay(50);
                        var options = Elements<Button>(wallet, "TokenFaceOptions").Single();
                        var face = Elements<Button>(wallet, "WalletCard1").Single();
                        var below = Elements<Button>(page, "SignCardOptions").Single();
                        if (!options.IsVisible || !options.IsEnabled || below.IsVisible ||
                            AutomationProperties.GetName(options) != TextCatalog.Get("token_options") ||
                            Descendants<Button>(face).Contains(options)) throw new InvalidOperationException();
                        if (!options.Focus() || !options.IsKeyboardFocused) throw new InvalidOperationException();
                        var bounds = options.TransformToVisual(face).TransformBounds(new Rect(options.RenderSize));
                        if (bounds.Left < 0 || bounds.Top < 0 || bounds.Right > face.ActualWidth || bounds.Bottom > face.ActualHeight)
                            throw new InvalidOperationException();
                        options.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, options));
                        var menu = options.ContextMenu ?? throw new InvalidOperationException();
                        var stub = menu.Items.OfType<MenuItem>().Single(i => AutomationProperties.GetAutomationId(i) == "TokenChangePinNotImplemented");
                        if (!menu.IsOpen || stub.IsEnabled || (string)stub.Header != TextCatalog.Get("Token_PinChangeNotImplemented"))
                            throw new InvalidOperationException();
                        CaptureForm(owner, "legacy-token-menu-" + stage.ToLowerInvariant());
                        // A replaced card cannot reopen the removed token's menu.
                        wallet.Update([], TextCatalog.Get("Status_NoCard"));
                        options.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, options));
                        if (menu.IsOpen || forbidden != 0) throw new InvalidOperationException();
                        Console.WriteLine("TOKEN_MENU " + stage + " ON_FACE STUB_DISABLED IDENTITY_BOUND NO_DEVICE_ACCESS");
                    }
                    passed = forbidden == 0;
                }
                catch (Exception) { passed = false; }
                finally { app.Shutdown(passed ? 0 : 1); }
            };
            if (app.Run(owner) != 0 || !passed) throw new InvalidOperationException();
            Console.WriteLine("APP_UI_TOKEN_MENU PASS THREE_LANGUAGES FOUR_FAMILIES TWO_WIDTHS NO_DEVICE_OR_PROTECTED_ACCESS");
            return 0;
        }
        catch (Exception) { Console.Error.WriteLine("APP_UI_TOKEN_MENU FAIL " + stage); return 1; }
        finally { Directory.Delete(folder, recursive: true); }
    }

    private static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T value) yield return value;
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
            foreach (var child in Descendants<T>(VisualTreeHelper.GetChild(root, i))) yield return child;
    }

    private sealed class TokenMenuNoNetwork(Func<HttpResponseMessage> forbidden) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(forbidden());
    }
}
