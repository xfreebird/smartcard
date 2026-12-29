using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace MoldSign.App.Services;

/// <summary>Local, read-only token actions shared by the Card page and tray. Never changes a token PIN.</summary>
internal static class TokenFaceMenu
{
    internal static MenuFlyout? Create(string? reader, Action? showDetails = null, Action? showPinSettings = null)
    {
        var services = App.Current.Services;
        var selected = AppState.Current.SelectedCard;
        var certificate = selected?.Certificate;
        if (reader is null || selected?.Reader != reader || certificate?.IsUsbToken != true || services.UsePhone || services.IsOperationActive)
            return null;
        bool Current() => ReferenceEquals(services, App.Current.Services) && !services.UsePhone && !services.IsOperationActive &&
            ReferenceEquals(selected, AppState.Current.SelectedCard) && AppState.Current.Certificate is { } live &&
            live.Der.AsSpan().SequenceEqual(certificate.Der) && live.UsesSignaturePin == certificate.UsesSignaturePin;
        var menu = new MenuFlyout();
        var details = new MenuFlyoutItem { Text = Loc.Get("cert_label_certificate_details") };
        AutomationProperties.SetAutomationId(details, "TokenFaceCertificateDetails");
        details.Click += (_, _) =>
        {
            if (!Current()) return;
            if (showDetails is not null) showDetails();
            else App.Current.EnsureMainWindow(activate: true).ShowSection("card");
        };
        menu.Items.Add(details);
        var unsupported = new MenuFlyoutItem { Text = Loc.Get("Token_PinChangeNotImplemented"), IsEnabled = false };
        AutomationProperties.SetAutomationId(unsupported, "TokenChangePinNotImplemented");
        menu.Items.Add(unsupported);
        var help = new MenuFlyoutItem { Text = Loc.Get("Token_ManageSavedPins") };
        AutomationProperties.SetAutomationId(help, "TokenFaceSavedPins");
        help.Click += (_, _) =>
        {
            if (!Current()) return;
            if (showPinSettings is not null) showPinSettings();
            else App.Current.EnsureMainWindow(activate: true).ShowTokenSettings();
        };
        menu.Items.Add(help);
        var reread = new MenuFlyoutItem { Text = Loc.Get("Wallet_Reread") };
        reread.Click += (_, _) => { if (Current()) services.RereadCards(reader); };
        menu.Items.Add(reread);
        return menu;
    }
}
