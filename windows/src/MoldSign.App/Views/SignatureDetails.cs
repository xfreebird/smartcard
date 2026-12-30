using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;

namespace MoldSign.App.Views;

/// <summary>
/// The signatures of one document in a dialog: the fresh check and the certificate view of Verify, without leaving
/// the page, replacing Verify's chosen files or adding a history row.
/// </summary>
internal static class SignatureDetails
{
    private static bool s_open;

    /// <summary>True when the person pressed <paramref name="action"/> (offered only when given).</summary>
    internal static Task<bool> ShowAsync(XamlRoot root, ElementTheme theme, string path, string action = "") =>
        ShowAsync(root, theme, action, details => details.VerifyFilesAsync(new[] { path }));

    /// <summary>One signature that was already checked, as Verify shows it.</summary>
    internal static Task ShowAsync(XamlRoot root, ElementTheme theme, string path, MoldSign.Core.VerificationReport report, int number) =>
        ShowAsync(root, theme, "", details => { details.ShowReport(path, report, number); return Task.CompletedTask; });

    private static async Task<bool> ShowAsync(XamlRoot root, ElementTheme theme, string action, Func<VerifyPage, Task> fill)
    {
        if (s_open) return false;
        s_open = true;
        try
        {
            var details = new VerifyPage(detailsMode: true)
            {
                MaxHeight = Math.Max(200, root.Size.Height - 180), HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            var dialog = new ContentDialog
            {
                XamlRoot = root, RequestedTheme = theme, Title = Loc.Get("document_signatures"), Content = details,
                PrimaryButtonText = action, CloseButtonText = Loc.Get("saved_close"), DefaultButton = ContentDialogButton.Close,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(dialog, "SignatureDetailsDialog");
            dialog.Opened += async (_, _) => await fill(details);
            dialog.Closed += (_, _) => details.CancelInspection();
            return await dialog.ShowAsync() == ContentDialogResult.Primary;
        }
        finally { s_open = false; }
    }
}
