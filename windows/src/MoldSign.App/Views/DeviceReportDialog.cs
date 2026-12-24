using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Services;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

/// <summary>
/// Reads the device in the reader with read-only commands and shows the report before the person saves or copies
/// it (spec/diagnostics.md §2). It asks for no PIN; nothing leaves this computer on its own.
/// </summary>
internal static class DeviceReportDialog
{
    public static async Task ShowAsync(FrameworkElement owner)
    {
        var services = App.Current.Services;
        var caption = (Style)Application.Current.Resources["MsCaptionTextStyle"];
        var read = new Button { Content = Loc.Get("Diag_ProbeRun"), Style = WindowHelpers.ButtonStyle(accent: true) };
        var progress = new ProgressRing { IsActive = false, Width = 20, Height = 20, Visibility = Visibility.Collapsed };
        var start = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        start.Children.Add(read);
        start.Children.Add(progress);
        var none = new TextBlock
        {
            Text = Loc.Get("Diag_ProbeNone"), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed,
            Foreground = WindowHelpers.ThemeBrush("SystemFillColorCriticalBrush"),
        };
        var text = new TextBlock { FontFamily = new FontFamily("Consolas"), FontSize = 12, IsTextSelectionEnabled = true };
        var box = new Border
        {
            Background = WindowHelpers.ThemeBrush("CardBackgroundFillColorDefaultBrush"),
            BorderBrush = WindowHelpers.ThemeBrush("CardStrokeColorDefaultBrush"), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8), Visibility = Visibility.Collapsed,
            Child = new ScrollViewer
            {
                Content = text, Padding = new Thickness(12), MaxHeight = 240,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            },
        };
        var save = new Button { Content = Loc.Get("Diag_ProbeSave") };
        var copy = new Button { Content = Loc.Get("Diag_Copy") };
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Visibility = Visibility.Collapsed };
        actions.Children.Add(save);
        actions.Children.Add(copy);
        var status = new TextBlock { Style = caption, TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        foreach (var (element, automationId) in new (FrameworkElement, string)[] { (read, "DeviceReportRead"), (none, "DeviceReportNone"),
            (text, "DeviceReportText"), (save, "DeviceReportSave"), (copy, "DeviceReportCopy"), (status, "DeviceReportStatus") })
            AutomationProperties.SetAutomationId(element, automationId);
        AutomationProperties.SetLiveSetting(none, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        var panel = new StackPanel { Spacing = 16, Width = 460 };
        panel.Children.Add(new TextBlock { Text = Loc.Get("Diag_ProbeDetail"), TextWrapping = TextWrapping.Wrap });
        foreach (var child in new UIElement[] { start, none, box, actions, status }) panel.Children.Add(child);

        string? report = null;
        void Say(string message)
        {
            status.Text = message;
            status.Visibility = message.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }
        read.Click += async (_, _) =>
        {
            read.IsEnabled = false;
            progress.IsActive = true;
            progress.Visibility = Visibility.Visible;
            none.Visibility = Visibility.Collapsed;
            Say("");
            try { report = await services.DeviceReportAsync(); }
            finally
            {
                read.IsEnabled = true;
                progress.IsActive = false;
                progress.Visibility = Visibility.Collapsed;
            }
            text.Text = report ?? "";
            none.Visibility = report is null ? Visibility.Visible : Visibility.Collapsed;
            box.Visibility = actions.Visibility = report is null ? Visibility.Collapsed : Visibility.Visible;
        };
        save.Click += async (_, _) =>
        {
            if (report is not { } content) return;
            Say("");
            try { await WindowHelpers.SaveFileAsync(owner.XamlRoot, AppDiagnostics.ReportFileName, Encoding.UTF8.GetBytes(content)); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
            {
                AppLog.Error(error);
                Say(Loc.Get("Diag_SaveFailed"));
            }
        };
        copy.Click += (_, _) =>
        {
            if (report is not { } content) return;
            var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
            data.SetText(content);
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
        };
        var dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, Title = Loc.Get("Diag_ProbeTitle"),
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            CloseButtonText = Loc.Get("saved_close"), DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "DeviceReportDialog");
        await dialog.ShowAsync();
    }
}
