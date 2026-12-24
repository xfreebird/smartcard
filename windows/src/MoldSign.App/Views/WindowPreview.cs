using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.Core;

namespace MoldSign.App.Views;

/// <summary>
/// Debug builds with isolated test settings only: opens one window at the first fictional saved card, for screenshots
/// without a reader. MSIGN_DEMO_WINDOW=details asks for the printed details; review shows a client's signing request
/// for the PDF in MSIGN_DEMO_PDF. Nothing can be read or signed from either.
/// </summary>
internal static class WindowPreview
{
#if DEBUG
    private static bool s_shown;
#endif

    internal static async Task ShowAsync(Page page)
    {
#if DEBUG
        if (s_shown || !AppSettings.IsolatedTestPreferences || Environment.GetEnvironmentVariable("MSIGN_DEMO_WINDOW") is not { } window) return;
        s_shown = true;
        if (App.Current.Services.Cards.List().Select(card => card.CertificateDer).FirstOrDefault(der => der is not null) is not { } der) return;
        var certificate = CertificateSummary.FromDer(der);
        if (window == "details") await CardDetailsDialog.ShowAsync(page, new CardDetailsTarget(certificate, Reader: "Demo"));
        if (window != "review" || Environment.GetEnvironmentVariable("MSIGN_DEMO_PDF") is not { } path) return;
        var pdf = await File.ReadAllBytesAsync(path);
        var stamp = App.Current.Services.Stamps.NewStamp(website: true) with { X = 0.55, Y = 0.8 };
        await PdfStampEditor.ShowAsync(page.XamlRoot, new FileRow(Path.GetFileName(path)), review: new McpReviewRequest(pdf, Path.GetFileName(path),
            "Codex", certificate.CommonName, Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(pdf)),
            Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(der)), null, stamp));
#else
        await Task.CompletedTask;
#endif
    }
}
