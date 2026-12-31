// Compiled only into the disposable copy that capture-windows-guide.py builds inside the test VM.
// Puts the app's real pages and dialogs into one state for a picture. Nothing is read from a card or signed.
#if DEBUG
using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Views;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Desktop.Mcp;

namespace MoldSign.App.Services;

internal static class GuideCapture
{
    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(nint window, int attribute, out Rect value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(nint window, int attribute, ref int value, int size);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint window, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(nint window, ref Point point);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(nint window);

    public static string? Scene => Environment.GetEnvironmentVariable("MSIGN_GUIDE_SCENE");
    /// <summary>The window of the stamp editor, set by the editor itself in the patched copy.</summary>
    internal static Window? Editor;

    internal static void SetCulture()
    {
        if (Scene is null) return;
        var culture = CultureInfo.GetCultureInfo(Environment.GetEnvironmentVariable("MSIGN_GUIDE_CULTURE")!);
        CultureInfo.CurrentCulture = CultureInfo.CurrentUICulture = culture;
        // The focus stays where the app puts it, without the frame drawn for a person who uses the keyboard.
        FocusManager.GettingFocus += (_, change) => { if (change.NewFocusedElement is Control control) control.UseSystemFocusVisuals = false; };
        CultureInfo.DefaultThreadCurrentCulture = CultureInfo.DefaultThreadCurrentUICulture = culture;
    }

    internal static async Task RunAsync(MainWindow main)
    {
        try { await StageAsync(main, Scene!); }
        catch (Exception error)
        {
            AppLog.Error(error);
            File.WriteAllText(Environment.GetEnvironmentVariable("MSIGN_DEMO_READY_FILE")! + ".error", error.ToString());
        }
    }

    private static async Task StageAsync(MainWindow main, string scene)
    {
        var services = App.Current.Services;
        var state = AppState.Current;
        if (!services.IsDemo || !AppSettings.IsolatedTestPreferences) throw new InvalidOperationException("Guide pictures need the isolated demo.");
        Place(main, 1280, 860);
        Window shown = main;
        string File(string name) => services.DemoDocuments.First(path => Path.GetFileName(path) == name);
        async Task<T> Show<T>(string section) where T : Page
        {
            main.ShowSection(section);
            for (var wait = 0; wait < 100 && !(main.GuidePage is T { IsLoaded: true }); wait++) await Task.Delay(50);
            await Task.Delay(300);
            return (T)main.GuidePage!;
        }
        for (var wait = 0; wait < 100 && scene != "connect" && state.Certificate is null; wait++) await Task.Delay(50);

        switch (scene)
        {
            case "connect" or "sign-empty" or "phone-scan" or "phone-code":
                await Show<SignPage>("sign");
                break;
            case "sign" or "sign-signers" or "sign-token" or "sign-phone":
                (await Show<SignPage>("sign")).QueueFiles([File("contract.pdf")]);
                break;
            case "stamp" or "mcp-review":
            {
                var page = await Show<SignPage>("sign");
                var path = File("contract.pdf");
                page.QueueFiles([path]);
                if (scene == "stamp") _ = PdfStampEditor.ShowAsync(page.XamlRoot, page.Files[0], _ => { });
                else
                {
                    var pdf = await System.IO.File.ReadAllBytesAsync(path);
                    var stamp = services.Stamps.NewStamp(website: true) with { X = 0.55, Y = 0.8 };
                    _ = PdfStampEditor.ShowAsync(page.XamlRoot, new FileRow("contract.pdf"), review: new McpReviewRequest(pdf, "contract.pdf",
                        AppMcpPreset.All[0].Title, state.Certificate!.CommonName, Convert.ToHexString(SHA256.HashData(pdf)), Convert.ToHexString(SHA256.HashData([1])), null, stamp));
                }
                for (var wait = 0; wait < 100 && Editor is null; wait++) await Task.Delay(50);
                shown = Editor!;
                // The pages and the stamp are drawn after the window opens; the button works from then on.
                var action = Loc.Get(scene == "stamp" ? "Stamp_Save" : "automation_approve");
                for (var wait = 0; wait < 600 && !Descendants(shown.Content).OfType<Button>().Any(button => action.Equals(button.Content) && button.IsEnabled); wait++)
                    await Task.Delay(100);
                main.AppWindow.Move(new Windows.Graphics.PointInt32(40, 6000));   // it showed through the thin frame of the editor
                await Task.Delay(1500);
                break;
            }
            case "pin" or "browser-consent":
            {
                var window = new PinWindow(state.Certificate!, scene == "pin" ? null : Loc.Format("Consent_Title", "https://msign.gov.md"),
                    ["contract.pdf", "PAdES-T"], remember: false, attemptsLeft: null, appearance: ElementTheme.Light);
                window.ClearPreviewPlaceholder();
                _ = window.ShowAsync(CancellationToken.None);
                shown = window;
                await Task.Delay(800);
                if (scene == "pin") window.FillGuidePin();   // made-up digits, seen as dots
                SetForegroundWindow(WindowHelpers.Handle(window));   // while this process still has the front
                main.AppWindow.Hide();
                break;
            }
            case "progress":
                (await Show<SignPage>("sign")).QueueFiles([File("contract.pdf")]);
                state.SetBusy(true);
                state.SetStep(SigningStep.Signing);
                break;
            case "success" or "sign-failure":
            {
                var page = await Show<SignPage>("sign");
                page.QueueFiles([File("contract.pdf")]);
                await Task.Delay(300);
                await page.SignRowsAsync(page.Files.ToArray());
                break;
            }
            case "verify-empty":
                await Show<VerifyPage>("verify");
                break;
            case "verify" or "verify-invalid" or "verify-details":
            {
                var page = await Show<VerifyPage>("verify");
                await page.VerifyFilesAsync([File("contract-semnat.pdf")]);
                await Task.Delay(300);
                if (scene != "verify-details") break;
                var details = Descendants(page).OfType<Expander>().First(found => AutomationProperties.GetAutomationId(found) == "VerifyCertificateDetails");
                details.IsExpanded = true;
                await Task.Delay(900);
                details.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false, VerticalAlignmentRatio = 1 });
                await Task.Delay(500);
                // A line of text cut by the upper edge is moved out of the view.
                DependencyObject ancestor = details;
                while (ancestor is not ScrollViewer) ancestor = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetParent(ancestor);
                var view = (ScrollViewer)ancestor;
                var cut = Descendants(page).OfType<TextBlock>().Where(text => text.ActualHeight > 0)
                    .Select(text => (Top: text.TransformToVisual(view).TransformPoint(default).Y, text.ActualHeight))
                    .Where(line => line.Top < 0 && line.Top + line.ActualHeight > 0).Select(line => line.Top + line.ActualHeight + 2).DefaultIfEmpty(0).Max();
                if (cut > 0) view.ChangeView(null, view.VerticalOffset + cut, null, true);
                break;
            }
            case "documents" or "details" or "protect-password" or "protect-decrypt" or "protect-remove":
            {
                var label = Loc.Get("Activity_Signed");
                var when = new DateTimeOffset(2026, 12, 28, 10, 24, 0, DateTimeOffset.Now.Offset);
                foreach (var path in services.DemoDocuments.Where(path => Path.GetFileName(path).Contains("-semnat")).Reverse())
                {
                    var format = SignatureFormats.Label(path.EndsWith(".pdf") ? SignatureFormat.PadesT : SignatureFormat.XadesT);
                    state.SignedDocuments.Insert(0, new ActivityItem(Path.GetFileName(path), $"{label} · {format}", when, true, path, true));
                    when = when.AddHours(23.4);
                }
                var page = await Show<ActivityPage>("activity");   // opens the dialog named by MSIGN_CAPTURE_DIALOG
                if (scene == "details")
                    _ = SignatureDetails.ShowAsync(page.XamlRoot, page.ActualTheme, File("contract-semnat.pdf"), Loc.Get("saved_delete"));
                break;
            }
            case "browser":
                await Show<BrowserPage>("browser");
                break;
            case "browser-settings":
                state.BridgeEnabled = true;
                state.BridgeStatus = Loc.Get("Bridge_On");
                await Settings("browser");
                break;
            case "cards":
                await Settings("cards");
                break;
            case "card-details":
            {
                var page = await Settings("cards");
                _ = CardDetailsDialog.ShowAsync(page, new CardDetailsTarget(state.Certificate!,
                    Saved: new SavedCard(state.Certificate!.Sha1, null, HasPin: true, HasDetails: true)));
                break;
            }
            case "tokens":
                await Settings("tokens");
                main.ShowTokenSettings();
                break;
            case "pin-change" or "pin-changed":
            {
                var page = await Show<SignPage>("sign");
                var token = CardPinChangeTarget.CaptureToken(state.SelectedCard, state.Certificate, false, isDemo: true)!;
                _ = ChangePinDialog.ShowAsync(page, token);
                break;
            }
            case "settings": await Settings(null); break;
            case "stamp-settings": await Settings("stamp"); break;
            case "mcp": await Settings("automation"); break;
            default: throw new InvalidOperationException("Unknown scene " + scene);
        }

        async Task<SettingsPage> Settings(string? category)
        {
            SettingsPage.RequestedCategory = category;
            return await Show<SettingsPage>("settings");
        }

        await Task.Delay(1600);   // dialogs fade in, lists settle
        var handle = WindowHelpers.Handle(shown);
        SetForegroundWindow(handle);
        shown.Activate();
        await Task.Delay(400);
        DwmGetWindowAttribute(handle, 9, out var frame, Marshal.SizeOf<Rect>());
        var ready = Environment.GetEnvironmentVariable("MSIGN_DEMO_READY_FILE")!;
        await System.IO.File.WriteAllTextAsync(ready + ".tmp", JsonSerializer.Serialize(new
        {
            Scene = scene, ProcessId = Environment.ProcessId, Window = handle.ToInt64(), Title = shown.Title,
            Left = frame.Left, Top = frame.Top, Width = frame.Right - frame.Left, Height = frame.Bottom - frame.Top,
            Labels = Labels(shown, handle, frame),
        }));
        System.IO.File.Move(ready + ".tmp", ready);
    }

    /// <summary>The visible frame gets the asked size; the invisible resize border lies outside it.</summary>
    private static void Place(Window window, int width, int height)
    {
        var handle = WindowHelpers.Handle(window);
        var square = 1;   // no rounded corners, so nothing behind the window shows in a rectangular picture
        DwmSetWindowAttribute(handle, 33, ref square, sizeof(int));
        var scale = WindowHelpers.Scale(window);
        GetWindowRect(handle, out var outer);
        DwmGetWindowAttribute(handle, 9, out var frame, Marshal.SizeOf<Rect>());
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(40, 10,
            (int)(width * scale) + (outer.Right - outer.Left) - (frame.Right - frame.Left),
            (int)(height * scale) + (outer.Bottom - outer.Top) - (frame.Bottom - frame.Top)));
        if (window.AppWindow.Presenter is OverlappedPresenter presenter) presenter.IsAlwaysOnTop = true;
    }

    internal static void Square(Window window)
    {
        var square = 1;
        DwmSetWindowAttribute(WindowHelpers.Handle(window), 33, ref square, sizeof(int));
    }

    private static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            var child = VisualTreeHelper.GetChild(root, index);
            yield return child;
            foreach (var deeper in Descendants(child)) yield return deeper;
        }
    }

    /// <summary>Every text on screen with its box in percent of the picture, from the visual tree.</summary>
    private static List<object> Labels(Window window, nint handle, Rect frame)
    {
        var found = new List<object>();
        if (window.Content is not FrameworkElement content) return found;
        var origin = new Point();
        ClientToScreen(handle, ref origin);
        double scale = content.XamlRoot.RasterizationScale, width = frame.Right - frame.Left, height = frame.Bottom - frame.Top;
        var popups = VisualTreeHelper.GetOpenPopupsForXamlRoot(content.XamlRoot).Select(popup => popup.Child).OfType<UIElement>().ToList();
        var modal = popups.Any(popup => popup is ContentDialog || Descendants(popup).OfType<ContentDialog>().Any());
        void Walk(DependencyObject node, Windows.Foundation.Rect clip)
        {
            if (node is UIElement { Visibility: Visibility.Collapsed } or UIElement { Opacity: 0 }) return;
            if (node is FrameworkElement element && element.ActualWidth > 0)
            {
                var box = element.TransformToVisual(null).TransformBounds(new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
                if (node is ScrollContentPresenter) clip.Intersect(box);
                if (node is TextBlock { Text.Length: > 0 } text && !clip.IsEmpty)
                {
                    box.Intersect(clip);
                    if (!box.IsEmpty && box.Width > 1 && box.Height > 4 && text.Text.Any(char.IsLetterOrDigit))
                        found.Add(new
                        {
                            text = text.Text,
                            x = Math.Round((origin.X - frame.Left + box.X * scale) / width * 100, 2), y = Math.Round((origin.Y - frame.Top + box.Y * scale) / height * 100, 2),
                            width = Math.Round(box.Width * scale / width * 100, 2), height = Math.Round(box.Height * scale / height * 100, 2),
                        });
                }
            }
            for (var index = 0; index < VisualTreeHelper.GetChildrenCount(node); index++) Walk(VisualTreeHelper.GetChild(node, index), clip);
        }
        var all = new Windows.Foundation.Rect(0, 0, content.XamlRoot.Size.Width, content.XamlRoot.Size.Height);
        foreach (var popup in popups.Distinct()) Walk(popup, all);
        if (!modal) Walk(content, all);   // behind a dialog the page is dimmed and cannot be used
        return found;
    }
}
#endif
