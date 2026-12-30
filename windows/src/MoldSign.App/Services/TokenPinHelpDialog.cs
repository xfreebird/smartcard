using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>Read-only issuer guidance. Never opens a device, credential, provider or external program.</summary>
internal static class TokenPinHelpDialog
{
    internal static async Task<bool> ShowAsync(FrameworkElement anchor, CertificateSummary? certificate = null)
    {
        var dialog = Create(anchor, certificate);
        return dialog is not null && await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    internal static ContentDialog? Create(FrameworkElement anchor, CertificateSummary? certificate = null)
    {
        var identity = certificate is null ? null : TokenPinIdentity.FromCertificate(certificate);
        if (certificate is not null && identity is null) return null;
        var body = new StackPanel { Spacing = 12, MaxWidth = 480 };
        void Text(string value, string id)
        {
            var text = new TextBlock { Text = value, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
            AutomationProperties.SetAutomationId(text, id);
            body.Children.Add(text);
        }
        if (certificate is not null && identity is not null)
        {
            Text(certificate.SigningLabel, "TokenPinHelpIdentity");
            Text(identity.Product + " · " + Loc.Get(identity.RoleKey), "TokenPinHelpRole");
            Text(CertificateFingerprint.Labelled(identity.CertificateSha256), "TokenPinHelpReference");
        }
        Text(Loc.Get("Token_PinChangeHelpDetail"), "TokenPinHelpReadOnly");
        if (identity?.Family == "epass2003") Text(Loc.Get("Token_PinChangeHelpEpass"), "TokenPinHelpFamily");
        else if (identity is not null)
            Text(Loc.Get(identity.Role == "signature" ? "Token_PinChangeHelpSafenetSignature" : "Token_PinChangeHelpSafenetUser"), "TokenPinHelpFamily");
        else
        {
            Text(Loc.Get("Token_PinChangeHelpEpass"), "TokenPinHelpEpass");
            Text(Loc.Get("Token_PinChangeHelpSafenet"), "TokenPinHelpSafenet");
        }
        if (identity?.Family != "epass2003") Text(Loc.Get("Token_PinChangeHelpLinked"), "TokenPinHelpLinked");
        Text(Loc.Get("Token_PinChangeHelpSaved"), "TokenPinHelpSaved");
        var dialog = new ContentDialog
        {
            XamlRoot = anchor.XamlRoot, RequestedTheme = anchor.ActualTheme,
            Title = Loc.Get("Token_PinChangeHelpTitle"),
            Content = new ScrollViewer { Content = body, MaxHeight = 360,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            CloseButtonText = Loc.Get("saved_close"), PrimaryButtonText = Loc.Get("Token_ManageSavedPins"),
            DefaultButton = ContentDialogButton.Close
        };
        AutomationProperties.SetAutomationId(dialog, "TokenPinHelp");
        return dialog;
    }
}
