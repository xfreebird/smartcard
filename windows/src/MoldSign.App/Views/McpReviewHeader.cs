using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Services;

namespace MoldSign.App.Views;

/// <summary>What a client's signing request says above its options: the file, who asks, who signs, and the hashes.</summary>
internal static class McpReviewHeader
{
    internal static UIElement Create(McpReviewRequest review, bool batch = false)
    {
        TextBlock Text(string text, double opacity = 1, double size = 14) =>
            new() { Text = text, TextWrapping = TextWrapping.Wrap, Opacity = opacity, FontSize = size };
        var panel = new StackPanel { Spacing = 10 };
        var name = Text(review.FileName, size: 18);
        name.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        AutomationProperties.SetAutomationId(name, "McpReviewFile");
        panel.Children.Add(name);
        var client = Text(Loc.Format("automation_mcp_from", review.Client), .7);
        AutomationProperties.SetAutomationId(client, "McpReviewClient");
        panel.Children.Add(client);
        var signer = Text(Loc.Format("automation_mcp_sign_as", review.Holder));
        signer.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        AutomationProperties.SetAutomationId(signer, "McpReviewSigner");
        panel.Children.Add(signer);
        if (review.Romanian) panel.Children.Add(Text("CEI · PAdES-B-B"));
        panel.Children.Add(Text(Loc.Get(batch ? "automation_mcp_batch_review" : "automation_mcp_review"), .7));
        if (review.Phone is { } phone) panel.Children.Add(Text(Loc.Format("automation_approve_phone", phone), .7));

        var hashes = new StackPanel { Spacing = 8 };
        foreach (var (label, hash) in new[] { ("automation_mcp_file_hash", review.DocumentHash), ("automation_mcp_cert_hash", review.CertificateHash) })
        {
            hashes.Children.Add(Text(Loc.Get(label), .7, 12));
            // Two rows of 32 digits; copying them gives one value.
            hashes.Children.Add(new TextBlock
            {
                Text = hash, FontFamily = new FontFamily("Consolas"), FontSize = 12, IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap,
                Width = 32 * 6.6 + 4, HorizontalAlignment = HorizontalAlignment.Left,
            });
        }
        var details = new Expander { Header = Loc.Get("automation_mcp_hashes"), Content = hashes, HorizontalAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetAutomationId(details, "McpReviewDetails");
        panel.Children.Add(details);
        return panel;
    }
}
