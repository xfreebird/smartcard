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
                        ForegroundWindow.Activate(owner); // the keyboard checks need it, whatever else is open
                        var options = Elements<Button>(wallet, "TokenFaceOptions").Single();
                        var face = Elements<Button>(wallet, "WalletCard1").Single();
                        if (!options.IsVisible || !options.IsEnabled || Elements<Button>(page, "SignCardOptions").Any() ||
                            AutomationProperties.GetName(options) != TextCatalog.Get("token_options") ||
                            Descendants<Button>(face).Contains(options)) throw new InvalidOperationException();
                        if (!options.Focus() || !options.IsKeyboardFocused) throw new InvalidOperationException("No keyboard focus; window active: " + owner.IsActive);
                        var bounds = options.TransformToVisual(face).TransformBounds(new Rect(options.RenderSize));
                        if (bounds.Left < 0 || bounds.Top < 0 || bounds.Right > face.ActualWidth || bounds.Bottom > face.ActualHeight)
                            throw new InvalidOperationException();
                        options.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, options));
                        var menu = options.ContextMenu ?? throw new InvalidOperationException();
                        var native = family is TokenFamily.EPass2003 or TokenFamily.IdPrime;
                        var pinItems = menu.Items.OfType<MenuItem>().Where(i => AutomationProperties.GetAutomationId(i).StartsWith("TokenPin", StringComparison.Ordinal)).ToArray();
                        if (!menu.IsOpen || !pinItems.Select(AutomationProperties.GetAutomationId).SequenceEqual(native
                                ? new[] { "TokenPinChange", "TokenPinNewWithPuk", "TokenPinSave", "TokenPinHelp" } : []))
                            throw new InvalidOperationException();
                        if (native && (!pinItems[0].IsEnabled || pinItems[1].IsEnabled || !pinItems[2].IsEnabled ||
                            (string)pinItems[0].Header != TextCatalog.Get("Token_ActionChangePin") ||
                            (string)pinItems[1].Header != TextCatalog.Get("Token_ActionNewPinPuk"))) throw new InvalidOperationException();
                        CaptureForm(owner, "legacy-token-menu-" + stage.ToLowerInvariant());
                        CaptureElement(menu, "legacy-token-menu-open-" + stage.ToLowerInvariant());
                        // A replaced card cannot reopen the removed token's menu.
                        wallet.Update([], TextCatalog.Get("Status_NoCard"));
                        options.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, options));
                        if (menu.IsOpen || forbidden != 0) throw new InvalidOperationException();
                        Console.WriteLine("TOKEN_MENU " + stage + " ON_FACE CHANGE_PUK_STUB_SAVE_HELP IDENTITY_BOUND NO_DEVICE_ACCESS");
                    }
                    // Nothing under the wallet moves between no card, an ID card, a token, a saved card and several of them.
                    foreach (var language in new[] { "ro", "en", "ru" })
                    {
                        stage = "NO_JUMP_" + language;
                        TextCatalog.Use(language);
                        owner.Width = 760;
                        LegacyCertificate Card(TokenFamily? family)
                        {
                            var cert = new LegacyCertificate("Fictional " + (family?.ToString() ?? "reader"), [], der, null);
                            typeof(LegacyCertificate).GetField("<Family>k__BackingField", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(cert, family);
                            return cert;
                        }
                        using var page = new SigningPage(owner, service, () => [],
                            new AppPreferences { Language = language, OutputDirectory = folder }, DocumentHistory.InMemory(),
                            new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden()),
                            true, _ => { }, _ => { }, _ => { }, _ => { }, _ => { });
                        owner.Content = page;
                        var wallet = Descendants<CardWalletView>(page).Single();
                        var row = (FrameworkElement)VisualTreeHelper.GetParent(Elements<TextBlock>(page, "SignInsertCard").Single());
                        LegacyCertificate eid = Card(null), token = Card(TokenFamily.EPass2003), second = Card(TokenFamily.IdPrime);
                        var tops = new List<double>();
                        async Task Measure(string name)
                        {
                            typeof(SigningPage).GetMethod("UpdateStatus", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(page, null);
                            owner.UpdateLayout();
                            await Task.Delay(30);
                            tops.Add(row.TransformToAncestor(page).Transform(new Point(0, row.ActualHeight)).Y);
                            CaptureForm(owner, "legacy-sign-" + name + "-" + language);
                        }
                        wallet.Update([], TextCatalog.Get("Status_NoReader")); await Measure("empty");
                        wallet.Update([], TextCatalog.Get("Status_Reading"), busy: true); await Measure("reading");
                        wallet.Update([eid], ""); await Measure("card");
                        // An ID card has the same button in the same corner, clear of the status line.
                        var corner = Elements<Button>(wallet, "SignCardOptions").Single();
                        var card = Elements<Button>(wallet, "WalletCard1").Single();
                        var place = corner.TransformToVisual(card).TransformBounds(new Rect(corner.RenderSize));
                        var status = Descendants<TextBlock>(card).Single(t => t.Text == Ui.Translate("Pregătit pentru semnare"));
                        var words = status.TransformToVisual(card).TransformBounds(new Rect(status.RenderSize));
                        var above = Descendants<TextBlock>(card).Where(t => t.Text.Length > 0 && t != status).Select(t =>
                            t.TransformToVisual(card).TransformBounds(new Rect(0, 0, Math.Min(t.ActualWidth, t.MaxWidth), t.ActualHeight)));
                        if (above.Any(place.IntersectsWith)) throw new InvalidOperationException("The options button covers a field of the card.");
                        if (!corner.IsEnabled || place.Right > card.ActualWidth || place.Bottom > card.ActualHeight || place.IntersectsWith(words) ||
                            AutomationProperties.GetName(corner) != TextCatalog.Get("card_actions")) throw new InvalidOperationException();
                        corner.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, corner));
                        if (corner.ContextMenu is not { IsOpen: true } cardMenu ||
                            !cardMenu.Items.OfType<MenuItem>().Any(i => AutomationProperties.GetAutomationId(i) == "SignCardDetails"))
                            throw new InvalidOperationException();
                        cardMenu.IsOpen = false;
                        wallet.Update([token], ""); await Measure("token");
                        wallet.Update([], "", saved: [eid.Details]); await Measure("saved");
                        wallet.Update([token, second, eid], ""); await Measure("choose");
                        if (!wallet.Select(second)) throw new InvalidOperationException();
                        await Measure("second");
                        if (!wallet.Select(eid)) throw new InvalidOperationException();
                        await Measure("third");
                        Console.WriteLine("SIGN_ROW_BOTTOM " + language + " " + string.Join(" ", tops.Select(y => y.ToString("F1", System.Globalization.CultureInfo.InvariantCulture))));
                        if (tops.Max() - tops.Min() > 0.5) throw new InvalidOperationException();
                    }
                    // Who already signed: under the choices for the new signature; a row opens that signature's details.
                    var contract = Path.Combine(folder, "Contract.pdf");
                    File.WriteAllText(contract, "%PDF-1.7 fictional");
                    foreach (var dark in new[] { false, true })
                    foreach (var language in new[] { "ro", "en", "ru" })
                    {
                        stage = "EXISTING_" + language + (dark ? "_DARK" : "");
                        TextCatalog.Use(language);
                        Ui.ApplyTheme(dark);
                        owner.Background = Ui.Canvas;
                        owner.Width = 760;
                        owner.Height = 900;
                        var eid = new LegacyCertificate("Fictional reader", [], der, null);
                        using var page = new SigningPage(owner, service, () => [],
                            new AppPreferences { Language = language, OutputDirectory = folder }, DocumentHistory.InMemory(),
                            new LegacyCardStore(null, _ => throw Forbidden(), _ => throw Forbidden()),
                            true, _ => { }, _ => { }, _ => { }, _ => { }, _ => { });
                        owner.Content = page;
                        Descendants<CardWalletView>(page).Single().Update([eid], "");
                        page.AddDocuments([contract]);
                        var row = ((System.Collections.IEnumerable)typeof(SigningPage).GetField("_files", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(page)!).Cast<object>().Single();
                        void Render(IReadOnlyList<VerificationReport> reports)
                        {
                            row.GetType().GetField("Reports", BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(row, reports);
                            typeof(SigningPage).GetMethod("RenderQueue", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(page, null);
                            owner.UpdateLayout();
                        }
                        VerificationReport Signed(int index, bool valid = true, bool mine = false) => new()
                        {
                            Kind = "PAdES", Name = "Signature" + index, Level = "PAdES-B-T", Signer = "FICTIONAL SIGNER " + index, ContentIntact = valid,
                            SignatureValid = true, ChainTrusted = true, TimestampImprintValid = true, SigningTime = $"2026-12-1{index}T09:15:00Z",
                            TimestampTime = $"2026-12-1{index}T09:15:02Z",
                            CertificateDetails = new Dictionary<string, string> { ["Subject · Organization"] = "Exemplu de Companie SRL 1000000000000",
                                ["SHA-256 fingerprint"] = mine ? eid.Sha256 : new string('0', 64) }
                        };
                        int Rows() => Enumerable.Range(1, 9).Count(i => Elements<Button>(page, "SignExistingSigner" + i).Any());
                        bool You() => Elements<TextBlock>(page, "SignExistingYou").Any();
                        Render([]);
                        if (Rows() != 0 || Elements<TextBlock>(page, "SignExistingSignatures").Single().Text != TextCatalog.Get("file_no_signature")) throw new InvalidOperationException();
                        Render([Signed(1), Signed(2, valid: false), Signed(3), Signed(4), Signed(5, mine: true)]);
                        if (Rows() != 3 || !You() || !Elements<Button>(page, "SignExistingSigner2").Any() || !Elements<Button>(page, "SignExistingSigner5").Any() ||
                            Descendants<TextBlock>(page).Any(t => t.Text.Contains("1000000000000"))) throw new InvalidOperationException();
                        CaptureForm(owner, "legacy-existing-signatures-" + language + (dark ? "-dark" : ""));
                        var details = DetailsAsync();
                        Elements<Button>(page, "SignExistingSigner2").Single().RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
                        if (!await details) throw new InvalidOperationException();
                        Elements<Button>(page, "SignExistingAll").Single().RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent));
                        owner.UpdateLayout();
                        if (Rows() != 5 || Elements<Button>(page, "SignExistingAll").Any()) throw new InvalidOperationException();
                        // Another person's card is chosen: the note goes.
                        Render([Signed(1)]);
                        if (Rows() != 1 || You()) throw new InvalidOperationException();
                        async Task<bool> DetailsAsync()
                        {
                            await Task.Delay(100);
                            var modal = owner.OwnedWindows.OfType<Window>().Single();
                            try
                            {
                                CaptureForm(modal, "legacy-existing-details-" + language + (dark ? "-dark" : ""));
                                return AutomationProperties.GetAutomationId(modal) == "SignatureDetailsDialog" &&
                                    Descendants<TextBox>(modal).Any(t => t.Text == "FICTIONAL SIGNER 2");
                            }
                            finally { modal.Close(); }
                        }
                    }
                    passed = forbidden == 0;
                }
                catch (Exception error) { passed = false; Console.Error.WriteLine(error); }
                finally { app.Shutdown(passed ? 0 : 1); }
            };
            if (app.Run(owner) != 0 || !passed) throw new InvalidOperationException();
            Console.WriteLine("APP_UI_TOKEN_MENU PASS THREE_LANGUAGES FOUR_FAMILIES TWO_WIDTHS NO_JUMP EXISTING_SIGNERS NO_DEVICE_OR_PROTECTED_ACCESS");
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
