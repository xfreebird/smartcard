using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>The one menu of a USB token, for the Sign page, the Card page and the tray.</summary>
internal static class TokenFaceMenu
{
    /// <param name="run">Opens a dialog of the chosen action. A page inside a dialog closes that dialog first.</param>
    internal static MenuFlyout? Create(string? reader, Action<Func<FrameworkElement, Task>> run, Action? showDetails = null)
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
        void Add(string text, string id, Action action, bool enabled = true, string? reason = null)
        {
            var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
            AutomationProperties.SetAutomationId(item, id);
            if (reason is not null) AutomationProperties.SetHelpText(item, reason);
            item.Click += (_, _) => { if (Current()) action(); };
            menu.Items.Add(item);
        }

        foreach (var item in services.TokenPinMenuItems(selected, certificate))
        {
            Add(Loc.Get(item.TextKey), item.AutomationId, () => run(owner => TokenPinActions.RunAsync(owner, item.Action, selected, certificate)),
                item.Enabled, item.ReasonKey is { } reason ? Loc.Get(reason) : null);
            // A disabled entry says why in words: tooltips do not open on it.
            if (!item.Enabled && item.ReasonKey is { } shown)
                menu.Items.Add(new MenuFlyoutItem { Text = Loc.Get(shown), IsEnabled = false, FontSize = 12 });
        }
        if (menu.Items.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
        Add(Loc.Get("cert_label_certificate_details"), "TokenFaceCertificateDetails", () =>
        {
            if (showDetails is not null) showDetails();
            else run(owner => TokenPinActions.ShowCertificateAsync(owner, certificate));
        });
        Add(Loc.Get("Wallet_Reread"), "TokenFaceReread", () => services.RereadCards(reader));
        return menu;
    }
}

/// <summary>What the PIN actions of a token do, for its menu and its row in Settings.</summary>
internal static class TokenPinActions
{
    /// <summary>From the tray: its small window cannot hold a dialog, so the main window opens for it.</summary>
    internal static async void RunOnMainWindow(Func<FrameworkElement, Task> action)
    {
        try
        {
            var root = (FrameworkElement)App.Current.EnsureMainWindow(activate: true).Content;
            if (!root.IsLoaded)
            {
                var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                void OnLoaded(object sender, RoutedEventArgs e) => loaded.TrySetResult();
                root.Loaded += OnLoaded;
                try { await loaded.Task; }
                finally { root.Loaded -= OnLoaded; }
            }
            await action(root);
        }
        // Another dialog may already be open in the main window.
        catch (Exception error) { AppLog.Error(error); }
    }

    internal static async void Run(FrameworkElement owner, Func<FrameworkElement, Task> action)
    {
        try { await action(owner); }
        catch (Exception error) { AppLog.Error(error); }
    }

    internal static async Task RunAsync(FrameworkElement owner, TokenPinAction action, WalletCard card, CertificateSummary certificate)
    {
        var services = App.Current.Services;
        switch (action)
        {
            case TokenPinAction.Change:
                if (CardPinChangeTarget.CaptureToken(card, certificate, services.UsePhone, services.IsDemo) is { } target)
                    await ChangePinAsync(owner, target);
                break;
            case TokenPinAction.ChangeSaved:
                if (services.IsDemo) await Views.SavedPinDialog.ChangeAsync(owner, DemoMode.IdentityOf(certificate), certificate);
                else if (TokenPinIdentity.FromCertificate(certificate) is { } kept) await Views.SavedPinDialog.ChangeAsync(owner, kept, certificate);
                break;
            case TokenPinAction.Save:
                await SayAsync(owner, "Token_ActionSavePin", Loc.Get("Token_SaveExplain"), "TokenPinSaveExplanation");
                services.Consent.OfferToRemember(certificate);
                break;
            case TokenPinAction.Delete:
                if (TokenPinIdentity.FromCertificate(certificate) is { } identity) await DeleteAsync(owner, identity, certificate);
                break;
            case TokenPinAction.Help:
                if (await TokenPinHelpDialog.ShowAsync(owner, services.IsDemo ? null : certificate))
                    App.Current.EnsureMainWindow(activate: true).ShowTokenSettings();
                break;
        }
    }

    internal static Task ChangePinAsync(FrameworkElement owner, CardPinChangeTarget target) => Views.ChangePinDialog.ShowAsync(owner, target);

    internal static Task ShowCertificateAsync(FrameworkElement owner, CertificateSummary certificate) =>
        SayAsync(owner, "cert_label_certificate_details", $"{certificate.SigningLabel}\n{certificate.IssuerName}\n{CertificateFingerprint.Labelled(certificate.Sha256)}",
            "TokenCertificateDetails");

    private static async Task SayAsync(FrameworkElement owner, string title, string text, string id)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, Title = Loc.Get(title).TrimEnd('…'), CloseButtonText = Loc.Get("saved_close"),
            Content = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
        };
        AutomationProperties.SetAutomationId(dialog, id);
        await dialog.ShowAsync();
    }

    /// <summary>Asks first, then removes the PIN from this computer. The token is not touched.</summary>
    internal static async Task<bool> DeleteAsync(FrameworkElement owner, TokenPinIdentity identity, CertificateSummary? certificate)
    {
        var services = App.Current.Services;
        if (services.IsDemo) return false;
        var dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, Title = Loc.Get("card_remove_pin_question"),
            Content = new TextBlock
            {
                Text = $"{certificate?.CommonName ?? identity.Product}\n{identity.Product} · {Loc.Get(identity.RoleKey)}\n\n{Loc.Get("card_remove_pin_info")}",
                TextWrapping = TextWrapping.Wrap,
            },
            PrimaryButtonText = Loc.Get("ui_delete"), CloseButtonText = Loc.Get("Action_Cancel"), DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "SavedCardsConfirmation");
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return true;
        bool removed;
        try { removed = services.TokenPins.Forget(identity); }
        catch (Exception error) { AppLog.Error(error); removed = false; }
        if (!removed) await SayAsync(owner, "Token_ActionDeletePin", Loc.Get("Error_Generic"), "TokenPinDeleteFailed");
        services.RaiseDetailsChanged();
        return removed;
    }
}
