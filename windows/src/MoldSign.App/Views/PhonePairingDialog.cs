using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Controls;
using MoldSign.App.Services;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Views;

/// <summary>
/// "Connect your phone" (spec/phone-signer.md §3, PS-10): a code the phone's camera scans, then six digits the
/// owner types on the phone. Nothing is typed on the computer. Closing the dialog ends the pairing attempt.
/// </summary>
internal sealed partial class PhonePairingDialog : ContentDialog
{
    private const double CodeSide = 196;

    private readonly PhoneSignerComputer _phone;
    private readonly PhonePairingView? _preview;
    private readonly StackPanel _body = new() { Spacing = 16, Width = 440 };
    private string? _renderedUrl;
    private ImageSource? _code;

    private PhonePairingDialog(PhoneSignerComputer phone, PhonePairingView? preview)
    {
        _phone = phone;
        _preview = preview;
        Content = _body;
        CloseButtonText = Loc.Get("Action_Cancel");
        DefaultButton = ContentDialogButton.Primary;
        AutomationProperties.SetAutomationId(this, "PhonePairingDialog");
        Opened += (_, _) =>
        {
            if (_preview is not null)
            {
                Render();
                return;
            }
            _phone.Changed += Render;
            _phone.BeginPairing();
        };
        Closed += (_, _) =>
        {
            if (_preview is not null) return;
            _phone.Changed -= Render;
            _phone.EndPairing();
        };
        PrimaryButtonClick += (_, args) =>
        {
            // "New code": stay open with a fresh code.
            args.Cancel = true;
            if (_preview is null) _phone.BeginPairing();
        };
    }

    /// <param name="preview">A fixed state for UI validation: no key, no Bluetooth.</param>
    public static async Task ShowAsync(FrameworkElement owner, PhoneSignerComputer phone, PhonePairingView? preview = null)
    {
        // ContentDialog is hosted in a popup, so explicitly follow the window's selected theme.
        var dialog = new PhonePairingDialog(phone, preview) { XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme };
        await dialog.ShowAsync();
    }

    private void Render()
    {
        var view = _preview ?? PhonePairingView.From(_phone);
        if (view is null or { Kind: PhonePairingKind.Done })
        {
            Hide();
            return;
        }
        _body.Children.Clear();
        Title = view.Kind == PhonePairingKind.Code ? Loc.Format("phone_pair_code_title", view.Phone) : Loc.Get("phone_pair_title");
        PrimaryButtonText = view.Kind is PhonePairingKind.Expired or PhonePairingKind.Failed ? Loc.Get("phone_pair_new_code") : "";
        switch (view.Kind)
        {
            case PhonePairingKind.Scan:
                Scan(view);
                break;
            case PhonePairingKind.Code:
                Code(view);
                break;
            case PhonePairingKind.Expired:
                Notice("", Loc.Get("phone_pair_expired"), Loc.Get("phone_pair_privacy"));
                break;
            case PhonePairingKind.Failed:
                Notice("", Loc.Get("phone_pair_failed"), Loc.Get("phone_status_searching_hint"));
                break;
            case PhonePairingKind.Unavailable:
                Notice("", Loc.Get("phone_pair_unavailable"), "");
                break;
            case PhonePairingKind.BluetoothOff:
                Notice("", Loc.Get("phone_bluetooth_off"), Loc.Get("phone_bluetooth_off_hint"), "ms-settings:bluetooth");
                break;
            case PhonePairingKind.BluetoothDenied:
                Notice("", Loc.Get("phone_bluetooth_denied"), Loc.Get("phone_bluetooth_denied_hint"), "ms-settings:privacy-radios");
                break;
            default:
                Notice("", Loc.Get("phone_bluetooth_missing"), Loc.Get("phone_bluetooth_missing_hint"));
                break;
        }
    }

    private void Scan(PhonePairingView view)
    {
        if (view.Url != _renderedUrl)
        {
            _renderedUrl = view.Url;
            _code = view.Url is { } url ? QrCodeImage.Create(url) : null;
        }
        var layout = new Grid { ColumnSpacing = 20 };
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var picture = new Image { Source = _code, Width = CodeSide, Height = CodeSide, Stretch = Stretch.Uniform };
        AutomationProperties.SetAutomationId(picture, "PhonePairingQr");
        AutomationProperties.SetName(picture, Loc.Get("phone_pair_qr_label"));
        // White whatever the theme: the camera needs the contrast and the quiet zone.
        layout.Children.Add(new Border
        {
            Background = new SolidColorBrush(Microsoft.UI.Colors.White), CornerRadius = new CornerRadius(12), Padding = new Thickness(6),
            BorderBrush = WindowHelpers.ThemeBrush("CardStrokeColorDefaultBrush"), BorderThickness = new Thickness(1),
            VerticalAlignment = VerticalAlignment.Top, Child = picture,
        });
        var steps = new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center };
        steps.Children.Add(Step(1, Loc.Get("phone_pair_step_camera")));
        steps.Children.Add(Step(2, Loc.Get("phone_pair_step_scan")));
        steps.Children.Add(Step(3, Loc.Get("phone_pair_step_confirm")));
        Grid.SetColumn(steps, 1);
        layout.Children.Add(steps);
        _body.Children.Add(layout);

        var waiting = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        waiting.Children.Add(new ProgressRing { Width = 16, Height = 16, IsActive = true, VerticalAlignment = VerticalAlignment.Center });
        waiting.Children.Add(new TextBlock { Text = Loc.Get("phone_pair_waiting"), VerticalAlignment = VerticalAlignment.Center });
        _body.Children.Add(waiting);
        _body.Children.Add(Caption(Loc.Get("phone_pair_privacy")));
    }

    private static Grid Step(int number, string text)
    {
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new Border
        {
            Width = 24, Height = 24, CornerRadius = new CornerRadius(12), VerticalAlignment = VerticalAlignment.Top,
            Background = WindowHelpers.ThemeBrush("BrandSoftBrush"),
            Child = new TextBlock
            {
                Text = number.ToString(System.Globalization.CultureInfo.CurrentCulture), FontSize = 12,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = WindowHelpers.ThemeBrush("BrandBrush"),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            },
        });
        var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(label, 1);
        row.Children.Add(label);
        return row;
    }

    private void Code(PhonePairingView view)
    {
        var digits = new TextBlock
        {
            Text = view.SpacedCode, FontSize = 52, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, CharacterSpacing = 80,
            FontFamily = new FontFamily("Segoe UI Variable Display, Segoe UI"), HorizontalAlignment = HorizontalAlignment.Center,
            IsTextSelectionEnabled = false,
        };
        Microsoft.UI.Xaml.Documents.Typography.SetNumeralAlignment(digits, FontNumeralAlignment.Tabular);
        AutomationProperties.SetAutomationId(digits, "PhonePairingCode");
        // Read digit by digit, not as one number.
        AutomationProperties.SetName(digits, string.Join(' ', view.Code.ToCharArray()));
        AutomationProperties.SetLiveSetting(digits, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
        _body.Children.Add(new Border
        {
            Background = WindowHelpers.ThemeBrush("CardBackgroundFillColorDefaultBrush"), CornerRadius = new CornerRadius(12),
            BorderBrush = WindowHelpers.ThemeBrush("CardStrokeColorDefaultBrush"), BorderThickness = new Thickness(1),
            Padding = new Thickness(16, 20, 16, 24), Child = digits,
        });
        _body.Children.Add(new TextBlock { Text = Loc.Get("phone_pair_code_body"), TextWrapping = TextWrapping.Wrap });
        if (view.AttemptsLeft is { } left)
        {
            var wrong = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            wrong.Children.Add(new FontIcon { Glyph = "", FontSize = 16, Foreground = WindowHelpers.ThemeBrush("WarningBrush") });
            var text = new TextBlock
            {
                Text = Loc.Format("phone_pair_code_wrong", left), Foreground = WindowHelpers.ThemeBrush("WarningBrush"),
                TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center,
            };
            AutomationProperties.SetAutomationId(text, "PhonePairingWrongCode");
            AutomationProperties.SetLiveSetting(text, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Assertive);
            wrong.Children.Add(text);
            _body.Children.Add(wrong);
        }
    }

    private void Notice(string glyph, string title, string hint, string? settings = null)
    {
        var row = new Grid { ColumnSpacing = 16, Margin = new Thickness(0, 4, 0, 4) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new Border
        {
            Width = 48, Height = 48, CornerRadius = new CornerRadius(24), VerticalAlignment = VerticalAlignment.Top,
            Background = WindowHelpers.ThemeBrush("BrandSoftBrush"),
            Child = new FontIcon { Glyph = glyph, FontSize = 22, Foreground = WindowHelpers.ThemeBrush("BrandBrush") },
        });
        var text = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        var heading = new TextBlock { Text = title, FontSize = 16, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(heading, "PhonePairingNotice");
        text.Children.Add(heading);
        if (hint.Length > 0) text.Children.Add(Caption(hint));
        if (settings is not null)
        {
            var open = new HyperlinkButton { Content = Loc.Get("phone_open_settings"), Padding = new Thickness(0), Margin = new Thickness(0, 4, 0, 0) };
            open.Click += async (_, _) => await Windows.System.Launcher.LaunchUriAsync(new Uri(settings));
            text.Children.Add(open);
        }
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        _body.Children.Add(row);
    }

    private static TextBlock Caption(string text) => new()
    {
        Text = text, Style = (Style)Application.Current.Resources["MsCaptionTextStyle"], TextWrapping = TextWrapping.Wrap,
    };
}
