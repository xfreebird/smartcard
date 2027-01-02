using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Presentation;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Desktop.Identity;

namespace MoldSign.App.Views;

/// <summary>
/// Settings, "Saved cards": every ID card this computer knows, what is kept for each, and how to remove it. USB tokens
/// are listed on their own page only (<c>tokensOnly</c>), also disconnected ones and those of an installed client. A card of an
/// earlier version is known only by its PIN until it is inserted again. Nothing here touches a card or tries a PIN.
/// </summary>
internal sealed class SavedCardsPanel : StackPanel
{
    private readonly AppServices _services = App.Current.Services;
    private readonly StackPanel _cards = new() { Spacing = 8 };
    private readonly InfoBar _status = new() { IsClosable = true };
    private readonly HashSet<string> _open = [];
    private bool _busy;
    private readonly bool _tokensOnly;

    internal SavedCardsPanel(bool tokensOnly = false)
    {
        _tokensOnly = tokensOnly;
        Spacing = 16;
        AutomationProperties.SetAutomationId(this, tokensOnly ? "SavedTokenPinsPanel" : "SavedCardsPanel");
        AutomationProperties.SetAutomationId(_status, "SavedCardsStatus");
        var heading = Text(Loc.Get(tokensOnly ? "Token_SavedPinsTitle" : "card_on_pc"), caption: true);
        AutomationProperties.SetHeadingLevel(heading, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
        Children.Add(heading);
        Children.Add(_status);
        Children.Add(_cards);
        if (!tokensOnly)
        {
            Children.Add(AddButton());
            Children.Add(UnlockTime());
        }
        Loaded += (_, _) =>
        {
            _services.DetailsChanged += Show;
            AppState.Current.WalletChanged += OnWalletChanged;
            Show();
        };
        Unloaded += (_, _) =>
        {
            _services.DetailsChanged -= Show;
            AppState.Current.WalletChanged -= OnWalletChanged;
        };
    }

    private static TextBlock Text(string text, bool caption = false) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = caption ? (Style)Application.Current.Resources["MsCaptionTextStyle"] : null,
    };

    private void OnWalletChanged(object? sender, EventArgs args) => Show();

    private void Show()
    {
        _cards.Children.Clear();
        // The fictional cards stand for saved ones; a person's own are not shown beside them.
        IReadOnlyList<SavedCard> cards = _tokensOnly ? [] : _services.IsDemo
            ? [.. DemoCertificates().Select(found => new SavedCard(found.Sha1, null, HasPin: DemoMode.SavedPins, HasDetails: true))] : _services.Cards.List();
        IReadOnlyList<SavedTokenRow> tokens = !_tokensOnly ? [] : _services.IsDemo ? DemoMode.TokenRows(AppState.Current.WalletCards)
            : SavedTokenRow.List(_services.TokenPins.List(), AppState.Current.WalletCards);
        if (cards.Count == 0 && tokens.Count == 0)
        {
            var empty = Text(Loc.Get(_tokensOnly ? "Token_SavedPinsEmpty" : "card_saved_empty"));
            AutomationProperties.SetAutomationId(empty, _tokensOnly ? "SavedTokenPinsEmpty" : "SavedCardsEmpty");
            _cards.Children.Add(empty);
            return;
        }
        foreach (var card in cards) _cards.Children.Add(Row(card));
        foreach (var token in tokens) _cards.Children.Add(TokenRow(token));
        if (!_tokensOnly && cards.Count(card => card.HasPin) > 1)
        {
            var all = new Button { Content = Loc.Get("ui_delete_all_pins"), Margin = new Thickness(0, 8, 0, 0) };
            AutomationProperties.SetAutomationId(all, "SavedCardsDeleteAllPins");
            all.Click += async (_, _) => await RemoveAsync("ui_delete_all_pins", "card_remove_all_pins_info", "ui_delete_all_pins", () =>
            {
                return _services.TokenPins.ForgetAll();
            }, "Error_Generic");
            _cards.Children.Add(all);
        }
    }

    private Border TokenRow(SavedTokenRow token)
    {
        var identity = token.Identity;
        var role = Loc.Get(identity.RoleKey);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var title = Text(token.Certificate is { } known ? UsbTokenPresentation.Holder(known) : identity.Product);
        title.FontWeight = FontWeights.SemiBold;
        words.Children.Add(title);
        words.Children.Add(Text($"{identity.Product} · {role}", caption: true));
        if (token.Certificate is { } dated)
            words.Children.Add(Text($"{Loc.Get("Card_LabelValidUntil")} {UsbTokenPresentation.Expiry(dated)}", caption: true));
        var state = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right };
        if (token.IsConnected) state.Children.Add(Badge("Token_ConnectedLabel", "SuccessBrush"));
        state.Children.Add(Badge(token.HasPin ? "Token_PinSavedLabel" : "Token_PinNotSavedLabel", token.HasPin ? "BrandBrush" : "TextFillColorSecondaryBrush"));

        var name = $"{token.Certificate?.CommonName ?? identity.Product} · {role}";
        var header = UsbTokenPresentation.Row(UsbTokenPresentation.Image(identity.Family), words, state);
        header.Margin = new Thickness(16, 14, 16, 14);
        // One group: which token, then its actions as full-width rows.
        var content = new StackPanel { Children = { header } };
        void Add(string glyph, string key, string detail, string id, bool enabled, Func<Task> action, bool destructive = false)
        {
            content.Children.Add(Divider());
            var button = ActionRow(glyph, Loc.Get(key), detail, destructive && enabled);
            button.IsEnabled = enabled;
            AutomationProperties.SetAutomationId(button, id);
            AutomationProperties.SetName(button, $"{Loc.Get(key)} · {name}");
            AutomationProperties.SetHelpText(button, detail);
            button.Click += async (_, _) =>
            {
                try { await action(); }
                catch (Exception error) { AppLog.Error(error); }
                Show();
            };
            content.Children.Add(button);
        }
        if (!identity.IsProvider)
        {
            var target = CardPinChangeTarget.CaptureToken(token.Card, token.Card?.Certificates.Append(token.Card.Certificate).OfType<CertificateSummary>()
                .FirstOrDefault(found => _services.IsDemo || TokenPinIdentity.FromCertificate(found) == identity), _services.UsePhone, _services.IsDemo);
            var change = token.UsesUserPin && target is not null && !_services.IsOperationActive && (_services.IsDemo || _services.Settings.NativeTokensEnabled);
            // A row that cannot be used says why in its second line.
            Add("\uE8D7", "Token_ActionChangePin", Loc.Get(!token.UsesUserPin ? "Token_SignaturePinNoChange"
                : token.IsConnected ? "Token_ActionChangePinDetail" : "Token_ConnectToChange"), "SavedTokenPinChange", change,
                () => target is null ? Task.CompletedTask : ChangePinDialog.ShowAsync(this, target));
            if (token.HasPin) Add("\uE70F", "Token_ActionChangeSavedPin", Loc.Get("Token_ActionChangeSavedPinDetail"), "SavedTokenPinChangeSaved",
                !_services.IsOperationActive, () => SavedPinDialog.ChangeAsync(this, identity, token.Certificate));
        }
        if (token.HasPin) Add("\uE74D", "Token_ActionDeletePin", Loc.Get("Token_SavedPin"), "SavedTokenPinDelete", true,
            async () => await TokenPinActions.DeleteAsync(this, identity, token.Certificate), destructive: true);

        var technical = new StackPanel { Spacing = 10 };
        var reference = Text(Loc.Format("Token_SavedPinReference", CertificateFingerprint.Full(identity.CertificateSha256)), caption: true);
        reference.IsTextSelectionEnabled = true;
        AutomationProperties.SetAutomationId(reference, "SavedTokenFingerprint");
        technical.Children.Add(reference);
        if (token.Certificate is { } certificate) technical.Children.Add(Certificate(certificate));
        var more = new Expander { Header = RowContent("\uE946", Loc.Get("Token_MoreDetails"), null), Content = technical,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Margin = new Thickness(4) };
        var clear = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        foreach (var part in new[] { "ExpanderHeaderBackground", "ExpanderContentBackground", "ExpanderHeaderBorderBrush", "ExpanderContentBorderBrush" })
            more.Resources[part] = clear;
        more.Resources["ExpanderHeaderPadding"] = new Thickness(12, 0, 0, 0);
        AutomationProperties.SetAutomationId(more, "SavedTokenPinDetails");
        AutomationProperties.SetName(more, $"{Loc.Get("Token_MoreDetails")} · {name}");
        content.Children.Add(Divider());
        content.Children.Add(more);
        var row = new Border
        {
            Child = content, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
            BorderBrush = WindowHelpers.ThemeBrush("CardStrokeColorDefaultBrush"), Background = WindowHelpers.ThemeBrush("CardBackgroundFillColorDefaultBrush"),
        };
        // Panels have no automation element of their own: the title names the row.
        AutomationProperties.SetAutomationId(title, "SavedTokenPin");
        AutomationProperties.SetName(title, name);
        return row;
    }

    private static Border Divider() => new() { Height = 1, Background = WindowHelpers.ThemeBrush("DividerStrokeColorDefaultBrush") };

    /// <summary>A whole-width row: icon, title and one line under it.</summary>
    private static Button ActionRow(string glyph, string title, string detail, bool destructive)
    {
        var button = new Button
        {
            Content = RowContent(glyph, title, detail), HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(12, 8, 12, 8), Margin = new Thickness(4), MinHeight = 52,
            BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(4),
            Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        button.Resources["ButtonBackgroundDisabled"] = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        if (!destructive) return button;
        var danger = WindowHelpers.ThemeBrush("DangerBrush");
        button.Foreground = danger;
        button.Resources["ButtonForegroundPointerOver"] = button.Resources["ButtonForegroundPressed"] = danger;
        return button;
    }

    private static Grid RowContent(string glyph, string title, string? detail)
    {
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new FontIcon { Glyph = glyph, FontSize = 16 });
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center, Children = { Text(title) } };
        if (detail is not null) words.Children.Add(Text(detail, caption: true));
        Grid.SetColumn(words, 1);
        row.Children.Add(words);
        return row;
    }

    private static TextBlock Badge(string key, string brush) => new()
    {
        Text = Loc.Get(key), FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = WindowHelpers.ThemeBrush(brush),
        HorizontalAlignment = HorizontalAlignment.Right,
    };

    private static IEnumerable<CertificateSummary> DemoCertificates() =>
        AppState.Current.WalletItems.Select(item => item.Certificate).OfType<CertificateSummary>()
            .Where(found => !found.IsUsbToken && DemoIdentity.Person(found) is not null); // tokens have their own page

    private CertificateSummary? Summary(SavedCard card)
    {
        if (_services.IsDemo) return DemoCertificates().FirstOrDefault(found => found.Sha1 == card.Id);
        try { return card.CertificateDer is { } der ? CertificateSummary.FromDer(der) : null; }
        catch (Exception error) when (error is System.Security.Cryptography.CryptographicException or CardException or FormatException) { return null; }
    }

    private Expander Row(SavedCard card)
    {
        var certificate = Summary(card);
        var name = certificate?.CommonName ?? Loc.Format("card_reference", card.Reference);
        var header = new Grid { ColumnSpacing = 14, Padding = new Thickness(0, 12, 0, 12) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.Children.Add(new FontIcon { Glyph = "\uE779", FontSize = 22 });
        var titles = new StackPanel { Spacing = 2 };
        var title = Text(name);
        title.FontWeight = FontWeights.SemiBold;
        titles.Children.Add(title);
        titles.Children.Add(Text(Loc.Get(_services.IsDemo ? "demo_card_source" : (card.HasPin, card.HasDetails) switch
        {
            (true, true) => "card_pin_and_photo", (true, false) => "card_saved_no_photo", (false, true) => "card_photo_no_pin", _ => "card_registered",
        }), caption: true));
        Grid.SetColumn(titles, 1);
        header.Children.Add(titles);

        var content = new StackPanel { Spacing = 14 };
        content.Children.Add(DetailsRow(card, certificate));
        content.Children.Add(PinRow(card, certificate));
        var pinTarget = CardPinChangeTarget.Capture(AppState.Current.SelectedCard, _services.UsePhone, _services.IsDemo);
        if (pinTarget is not null && certificate is not null && string.Equals(pinTarget.Certificate.Sha1, card.Id, StringComparison.OrdinalIgnoreCase) &&
            pinTarget.Certificate.Der.AsSpan().SequenceEqual(certificate.Der))
        {
            var change = new Button { Content = Loc.Get("PinChange_Title"), IsEnabled = !_services.IsOperationActive };
            AutomationProperties.SetAutomationId(change, "SavedCardChangePin");
            change.Click += async (_, _) => { await ChangePinDialog.ShowAsync(this, pinTarget); Show(); };
            content.Children.Add(change);
            var puk = new Button { Content = Loc.Get(TokenPinMenu.NewWithPuk.TextKey), IsEnabled = false };
            AutomationProperties.SetAutomationId(puk, "SavedCardNewPinPuk");
            content.Children.Add(puk);
        }
        if (certificate is not null) content.Children.Add(Certificate(certificate));
        else content.Children.Add(Text(Loc.Get("card_insert_same"), caption: true));
        var menu = new MenuFlyout();
        if (card.HasDetails) menu.Items.Add(Item("card_delete_details", "SavedCardDeleteDetails", () => RemoveAsync("card_delete_details", "card_delete_details_info",
            "ui_delete", () => _services.DeleteDetails(card.Id), "identity_access_delete_failed")));
        if (card.HasPin) menu.Items.Add(Item("Token_ActionChangeSavedPin", "SavedCardChangeSavedPin", () => ChangeSavedPinAsync(card)));
        if (card.HasPin) menu.Items.Add(Item("card_pin_remove", "SavedCardDeletePin", () => DeletePinAsync(card)));
        menu.Items.Add(Item("card_forget", "SavedCardForget", () => RemoveAsync("card_forget_question", "identity_forget_hint", "card_forget",
            () => _services.ForgetCard(card.Id), "identity_access_delete_failed")));
        var actions = new DropDownButton { Content = Loc.Get("card_actions"), Flyout = menu };
        AutomationProperties.SetAutomationId(actions, "SavedCardActions");
        actions.IsEnabled = !_services.IsDemo;
        content.Children.Add(actions);

        var row = new Expander
        {
            Header = header, Content = content, IsExpanded = _open.Contains(card.Id),
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        row.Expanding += (_, _) => _open.Add(card.Id);
        row.Collapsed += (_, _) => _open.Remove(card.Id);
        AutomationProperties.SetName(row, name);
        AutomationProperties.SetAutomationId(row, "SavedCard");
        return row;
    }

    private static MenuFlyoutItem Item(string key, string automationId, Func<Task> action)
    {
        var item = new MenuFlyoutItem { Text = Loc.Get(key) };
        AutomationProperties.SetAutomationId(item, automationId);
        item.Click += async (_, _) => await action();
        return item;
    }

    private static Grid Line(string title, string? detail, params Button[] buttons)
    {
        var line = new Grid { ColumnSpacing = 12 };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var texts = new StackPanel { Spacing = 2 };
        texts.Children.Add(Text(title));
        if (detail is not null) texts.Children.Add(Text(detail, caption: true));
        line.Children.Add(texts);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        foreach (var button in buttons) actions.Children.Add(button);
        Grid.SetColumn(actions, 1);
        line.Children.Add(actions);
        return line;
    }

    private Grid DetailsRow(SavedCard card, CertificateSummary? certificate)
    {
        var reader = _services.ReaderHolding(card.Id);
        var phone = _services.PhoneHolding(card.Id);
        var button = new Button { Content = Loc.Get(card.HasDetails ? "card_preview" : "card_add_details") };
        AutomationProperties.SetAutomationId(button, card.HasDetails ? "SavedCardPreview" : "SavedCardAddDetails");
        button.IsEnabled = certificate is not null && (card.HasDetails || reader is not null || phone is { SupportsImport: true });
        button.Click += async (_, _) =>
        {
            if (certificate is null) return;
            await CardDetailsDialog.ShowAsync(this, card.HasDetails ? new CardDetailsTarget(certificate, Saved: card)
                : reader is not null ? new CardDetailsTarget(certificate, Reader: reader) : new CardDetailsTarget(certificate, Phone: phone));
            Show();
        };
        // The demo header already identifies this sample. No saved copy exists.
        var detail = card.HasDetails ? "identity_preview_ready" : button.IsEnabled ? "identity_preview_explain" : "card_insert_same";
        return Line(Loc.Get("card_photo_details"), _services.IsDemo ? null : Loc.Get(detail), button);
    }

    private Grid PinRow(SavedCard card, CertificateSummary? certificate)
    {
        if (card.HasPin)
        {
            var delete = new Button { Content = Loc.Get("ui_delete") };
            AutomationProperties.SetName(delete, Loc.Get("card_pin_remove"));
            AutomationProperties.SetAutomationId(delete, "SavedCardPinDelete");
            delete.Click += async (_, _) => await DeletePinAsync(card);
            var change = new Button { Content = Loc.Get("Token_ActionChangeSavedPin"), IsEnabled = !_services.IsOperationActive };
            AutomationProperties.SetAutomationId(change, "SavedCardPinChangeSaved");
            change.Click += async (_, _) => await ChangeSavedPinAsync(card);
            return Line(Loc.Get("card_signing_pin"), Loc.Get("card_pin_saved"), change, delete);
        }
        var save = new Button { Content = Loc.Get("card_pin_save"), IsEnabled = certificate is not null && !_services.IsDemo };
        AutomationProperties.SetAutomationId(save, "SavedCardPinSave");
        save.Click += async (_, _) => await SavePinAsync(card);
        return Line(Loc.Get("card_signing_pin"), Loc.Get("card_pin_not_saved"), save);
    }

    private static Expander Certificate(CertificateSummary certificate)
    {
        var rows = new StackPanel { Spacing = 8 };
        foreach (var (key, value) in new[]
        {
            ("CardIssuer/Text", certificate.Issuer),
            ("identity_certificate", certificate.NotAfter.ToLocalTime().ToString("dd MM yyyy", CultureInfo.InvariantCulture)),
            ("CardSerial/Text", certificate.SerialNumber), ("CardSha1/Text", certificate.Sha1),
        })
        {
            rows.Children.Add(Text(Loc.Get(key), caption: true));
            var shown = Text(value);
            shown.IsTextSelectionEnabled = true;
            rows.Children.Add(shown);
        }
        return new Expander { Header = Loc.Get("ui_signing_certificate"), Content = rows, HorizontalAlignment = HorizontalAlignment.Stretch };
    }

    private DropDownButton AddButton()
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var known = _services.Cards.List().Where(card => card.CertificateDer is not null).Select(card => card.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
            var found = AppState.Current.WalletItems.Select(item => (item.Certificate, Glyph: "\uE8D4"));
            if (_services.Phone.Preview.Selected is { } phone) found = found.Append((phone.Certificate, "\uE8EA"));
            foreach (var (certificate, glyph) in found)
            {
                // ID-card registration is separate from USB-token saved PIN management.
                if (certificate is not { Der.Length: > 0, IsUsbToken: false } || !known.Add(certificate.Sha1)) continue;
                var item = new MenuFlyoutItem { Text = certificate.CommonName, Icon = new FontIcon { Glyph = glyph } };
                item.Click += (_, _) =>
                {
                    if (!_services.Cards.Remember(certificate.Der)) Say("card_phone_failed", InfoBarSeverity.Warning);
                    _open.Add(certificate.Sha1);
                    Show();
                };
                menu.Items.Add(item);
            }
            if (menu.Items.Count == 0) menu.Items.Add(new MenuFlyoutItem { Text = Loc.Get("card_sources_hint"), IsEnabled = false });
        };
        // A flyout without items never opens, so never asks for them.
        menu.Items.Add(new MenuFlyoutItem { Text = Loc.Get("card_sources_hint"), IsEnabled = false });
        var add = new DropDownButton { Content = Loc.Get("card_add"), Flyout = menu, IsEnabled = !_services.IsDemo };
        AutomationProperties.SetAutomationId(add, "SavedCardsAdd");
        return add;
    }

    private StackPanel UnlockTime()
    {
        var panel = new StackPanel { Spacing = 8, Margin = new Thickness(0, 8, 0, 0) };
        var picker = new ComboBox { Header = Loc.Get("card_keep_unlocked"), IsEnabled = !_services.IsDemo, MinWidth = 260 };
        AutomationProperties.SetAutomationId(picker, "SavedCardsUnlockTime");
        int[] choices = [0, 1, 5, 15, 30, 60, -1];
        foreach (var minutes in choices)
            picker.Items.Add(minutes switch
            {
                0 => Loc.Get("identity_unlock_every_time"), -1 => Loc.Get("identity_unlock_until_lock"), _ => Loc.Format("identity_unlock_minutes", minutes),
            });
        var hint = Text("", caption: true);
        void Explain(int minutes) => hint.Text = Loc.Get(minutes switch
        {
            0 => "identity_unlock_every_time_hint", -1 => "identity_unlock_until_lock_hint", _ => "identity_unlock_hint",
        });
        var current = IdentityUnlockSession.Duration(_services.Settings.DetailsUnlockMinutes);
        picker.SelectedIndex = Array.IndexOf(choices, current);
        Explain(current);
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex < 0) return;
            _services.SetDetailsUnlockMinutes(choices[picker.SelectedIndex]);
            Explain(choices[picker.SelectedIndex]);
        };
        var now = new Button { Content = Loc.Get("identity_lock_now"), IsEnabled = !_services.IsDemo };
        AutomationProperties.SetAutomationId(now, "SavedCardsLockNow");
        now.Click += (_, _) => _services.LockDetails();
        panel.Children.Add(picker);
        panel.Children.Add(hint);
        panel.Children.Add(now);
        return panel;
    }

    // MARK: - Changes

    private void Say(string key, InfoBarSeverity severity)
    {
        (_status.Severity, _status.Message, _status.IsOpen) = (severity, Loc.Get(key), true);
    }

    private Task DeletePinAsync(SavedCard card) => RemoveAsync("card_remove_pin_question", "card_remove_pin_info", "ui_delete",
        () => _services.Cards.DeletePin(card.Id), "Error_Generic");

    private async Task RemoveAsync(string title, string explanation, string action, Func<bool> remove, string failure,
        string? context = null)
    {
        if (_busy || _services.IsDemo) return;
        _busy = true;
        try
        {
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get(title),
                Content = Text(context is null ? Loc.Get(explanation) : context + "\n\n" + Loc.Get(explanation)),
                PrimaryButtonText = Loc.Get(action), CloseButtonText = Loc.Get("Action_Cancel"), DefaultButton = ContentDialogButton.Close,
            };
            AutomationProperties.SetAutomationId(dialog, "SavedCardsConfirmation");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            _status.IsOpen = false;
            bool removed;
            try { removed = remove(); }
            catch (Exception error) { AppLog.Error(error); removed = false; }
            if (!removed) Say(failure, InfoBarSeverity.Warning);
            Show();
        }
        finally { _busy = false; }
    }

    private Task SavePinAsync(SavedCard card) => _services.IsDemo ? Task.CompletedTask
        : FormAsync(() => SavedPinDialog.SaveAsync(this, card, romanian: Summary(card)?.IsRomanianCEI == true));

    private Task ChangeSavedPinAsync(SavedCard card)
    {
        var certificate = Summary(card);
        return FormAsync(() => SavedPinDialog.ChangeAsync(this, card.Id, certificate?.CommonName, romanian: certificate?.IsRomanianCEI == true));
    }

    /// <summary>The panel owns the form: the row it was opened from may disappear meanwhile.</summary>
    private async Task FormAsync(Func<Task> form)
    {
        if (_busy) return;
        _busy = true;
        try
        {
            _status.IsOpen = false;
            await form();
        }
        catch (Exception error) { AppLog.Error(error); }
        finally { _busy = false; }
        Show();
    }
}
