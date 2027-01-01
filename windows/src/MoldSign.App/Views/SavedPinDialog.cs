using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Presentation;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

/// <summary>
/// The one form that keeps a typed PIN on this computer: "Save PIN" and "Change saved PIN". Typed twice; the card or
/// token is not asked, so a wrong PIN here costs no attempt. The page opens it: it outlives the row it was opened from.
/// </summary>
internal static class SavedPinDialog
{
    private const string Failure = "card_pin_save_failed";

    /// <summary>"Change saved PIN" of a token, connected or not.</summary>
    internal static Task ChangeAsync(FrameworkElement owner, TokenPinIdentity identity, CertificateSummary? certificate)
    {
        if (App.Current.Services.BeginSavedPinChange(identity) is not { } change) return Task.CompletedTask;
        FrameworkElement header = certificate is not null ? UsbTokenPresentation.Header(certificate)
            : UsbTokenPresentation.Row(UsbTokenPresentation.Image(identity.Family), new TextBlock { Text = identity.Product, VerticalAlignment = VerticalAlignment.Center });
        return ShowAsync(owner, "SavedPin_ChangeTitle", change.Kind, header, "Token_ActionChangeSavedPinDetail", change.Save, () => change.IsAvailable, change.Withdraw);
    }

    /// <summary>The same for an ID card. The card's certificate says which PIN it takes (<paramref name="romanian"/>).</summary>
    internal static Task ChangeAsync(FrameworkElement owner, string certificateSha1, string? holder, bool romanian)
    {
        if (App.Current.Services.BeginSavedPinChange(certificateSha1, romanian) is not { } change) return Task.CompletedTask;
        return ShowAsync(owner, "SavedPin_ChangeTitle", change.Kind, holder is null ? null : new TextBlock { Text = holder, TextWrapping = TextWrapping.Wrap },
            "card_pin_save_hint", change.Save, () => change.IsAvailable, change.Withdraw);
    }

    /// <summary>"Save PIN on device" of an ID card.</summary>
    /// <param name="romanian">A Romanian identity card: its signing PIN has 6 to 12 characters, letters and signs included.</param>
    internal static Task SaveAsync(FrameworkElement owner, SavedCard card, bool romanian)
    {
        var services = App.Current.Services;
        var withdrawn = false;
        var kind = romanian ? SavedPinKind.RomanianSigning : SavedPinKind.IdentityCard;
        return ShowAsync(owner, "card_pin_save", kind, null, "card_pin_save_hint", (pin, again) =>
        {
            if (!SavedPinForm.CanSave(kind, pin, again)) return SavedPinOutcome.Invalid;
            if (withdrawn) return SavedPinOutcome.Withdrawn;
            try
            {
                services.Pins.Save(pin, card.Id);
                return services.Pins.Contains(card.Id) ? SavedPinOutcome.Saved : SavedPinOutcome.Failed;
            }
            catch (Exception error) { AppLog.Error(error); return SavedPinOutcome.Failed; }
        }, () => !withdrawn, () => withdrawn = true);
    }

    private static async Task ShowAsync(FrameworkElement owner, string title, SavedPinKind kind, FrameworkElement? header, string hint,
        Func<string, string, SavedPinOutcome> save, Func<bool> available, Action withdraw)
    {
        var services = App.Current.Services;
        PasswordBox Box(string key, string id)
        {
            var box = new PasswordBox
            {
                Header = Loc.Get(key),
                MaxLength = kind switch { SavedPinKind.IdentityCard => 8, SavedPinKind.RomanianSigning => 12, _ => 16 },
            };
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }
        var pin = Box(SavedPinForm.LabelKey(kind), "SavedCardPin");
        var again = Box("card_pin_confirm", "SavedCardPinAgain");
        var problem = Caption("");
        AutomationProperties.SetAutomationId(problem, "SavedCardPinProblem");
        AutomationProperties.SetLiveSetting(problem, AutomationLiveSetting.Polite);
        var content = new StackPanel { Spacing = 12, Width = 360 };
        if (header is not null) content.Children.Add(header);
        foreach (var element in new UIElement[] { pin, again, problem, Caption(Loc.Get(hint)) }) content.Children.Add(element);
        var dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, Title = Loc.Get(title),
            Content = new ScrollViewer
            {
                Content = content, MaxHeight = Math.Max(200, owner.XamlRoot.Size.Height - 220), Padding = new Thickness(0, 0, 14, 0),
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            },
            PrimaryButtonText = Loc.Get("card_pin_save"), CloseButtonText = Loc.Get("Action_Cancel"), DefaultButton = ContentDialogButton.Primary,
            IsPrimaryButtonEnabled = false,
        };
        AutomationProperties.SetAutomationId(dialog, "SavedCardPinDialog");
        void Check()
        {
            problem.Text = SavedPinForm.ProblemKey(kind, pin.Password, again.Password) is { } key ? Loc.Get(key) : "";
            dialog.IsPrimaryButtonEnabled = SavedPinForm.CanSave(kind, pin.Password, again.Password);
        }
        void Clear() => pin.Password = again.Password = "";
        pin.PasswordChanged += (_, _) => Check();
        again.PasswordChanged += (_, _) => Check();
        Check();

        var outcome = SavedPinOutcome.Invalid;
        dialog.PrimaryButtonClick += (_, args) =>
        {
            args.Cancel = true;
            outcome = save(pin.Password, again.Password);
            Clear();
            if (outcome == SavedPinOutcome.Saved)
            {
                if (!services.IsDemo)
                {
                    services.Settings.RememberPin = true;
                    services.Settings.Save();
                }
                dialog.Hide();
            }
            else if (!available()) dialog.Hide();
            // Still the person's turn: typed again, never written again as it was.
            else if (outcome == SavedPinOutcome.Failed) (outcome, problem.Text) = (SavedPinOutcome.Invalid, Loc.Get(Failure));
        };
        void Locked()
        {
            withdraw();
            Clear();
            dialog.Hide();
        }
        // The saved PIN was deleted somewhere else, or a signature started.
        void Changed() { if (outcome != SavedPinOutcome.Saved && !available()) dialog.Hide(); }
        services.DetailsLocked += Locked;
        services.DetailsChanged += Changed;
        try { await dialog.ShowAsync(); }
        finally
        {
            services.DetailsLocked -= Locked;
            services.DetailsChanged -= Changed;
            withdraw();
            Clear();
        }
        if (outcome is SavedPinOutcome.Failed or SavedPinOutcome.Withdrawn && owner.XamlRoot is { } root)
        {
            var failed = new ContentDialog
            {
                XamlRoot = root, RequestedTheme = owner.ActualTheme, Title = Loc.Get(title), Content = Caption(Loc.Get(Failure)),
                CloseButtonText = Loc.Get("saved_close"),
            };
            AutomationProperties.SetAutomationId(failed, "SavedPinNotSaved");
            await failed.ShowAsync();
        }
        services.RaiseDetailsChanged();
    }

    private static TextBlock Caption(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
    };
}
