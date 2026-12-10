using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using MoldSign.App.Controls;
using MoldSign.App.Presentation;
using MoldSign.App.Services;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Views;

/// <summary>
/// The Sign page with "Phone" chosen (spec/phone-signer.md, PS-10): the phone's card or one symbol, one status
/// line, one hint and at most one button. Render-only: the page decides what happens.
/// </summary>
public sealed partial class PhonePanel : UserControl
{
    private const string PhoneGlyph = "";
    private const string BluetoothGlyph = "";
    private const string MoreGlyph = "";
    private const double CardWidth = 288;

    private readonly StackPanel _root = new() { Spacing = 12, HorizontalAlignment = HorizontalAlignment.Center, MaxWidth = 440 };

    public PhonePanel()
    {
        Content = _root;
        HorizontalAlignment = HorizontalAlignment.Stretch;
        AutomationProperties.SetAutomationId(this, "PhonePanel");
    }

    /// <summary>"Connect a phone…" or "Connect another phone…".</summary>
    public event EventHandler? ConnectRequested;
    public event EventHandler<PhoneSignerPeer>? ForgetRequested;

    public void Show(PhonePanelState state, IReadOnlyList<PhoneSignerPeer> phones, bool busy)
    {
        _root.Children.Clear();
        var caption = (Style)Application.Current.Resources["MsCaptionTextStyle"];

        if (state.Certificate is { } card)
        {
            // The card the phone signs with; dimmed while the phone is away, so it does not read as ready.
            _root.Children.Add(new IdCardFace(CardWalletContentMapper.FromPhone(card, state.Phone, state.CanSign), CardWidth)
            {
                HorizontalAlignment = HorizontalAlignment.Center, Opacity = state.CanSign ? 1 : 0.55,
            });
        }
        else
        {
            var bluetooth = state.Kind is PhonePanelKind.BluetoothOff or PhonePanelKind.BluetoothDenied or PhonePanelKind.NoBluetooth;
            _root.Children.Add(new Border
            {
                Width = 72, Height = 72, CornerRadius = new CornerRadius(36), HorizontalAlignment = HorizontalAlignment.Center,
                Background = WindowHelpers.ThemeBrush("BrandSoftBrush"), Margin = new Thickness(0, 8, 0, 4),
                Child = new FontIcon
                {
                    Glyph = bluetooth ? BluetoothGlyph : PhoneGlyph, FontSize = 30, Foreground = WindowHelpers.ThemeBrush("BrandBrush"),
                },
            });
        }

        var (title, hint) = state.Kind switch
        {
            PhonePanelKind.Intro => (Loc.Get("phone_intro_title"), Loc.Get("phone_intro_body")),
            PhonePanelKind.Searching => (Loc.Format("phone_status_searching", state.Phone), Loc.Get("phone_status_searching_hint")),
            PhonePanelKind.ChooseCard => (Loc.Get("phone_status_no_card"), Loc.Get("phone_status_no_card_hint")),
            PhonePanelKind.Connected => (Loc.Format("phone_status_connected", state.Phone), ""),
            PhonePanelKind.BluetoothOff => (Loc.Get("phone_bluetooth_off"), Loc.Get("phone_bluetooth_off_hint")),
            PhonePanelKind.BluetoothDenied => (Loc.Get("phone_bluetooth_denied"), Loc.Get("phone_bluetooth_denied_hint")),
            _ => (Loc.Get("phone_bluetooth_missing"), Loc.Get("phone_bluetooth_missing_hint")),
        };

        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
        if (state.Kind == PhonePanelKind.Searching)
        {
            line.Children.Add(new ProgressRing { Width = 16, Height = 16, IsActive = true, VerticalAlignment = VerticalAlignment.Center });
        }
        else if (state.Kind is PhonePanelKind.Connected or PhonePanelKind.ChooseCard)
        {
            line.Children.Add(new Ellipse
            {
                Width = 8, Height = 8, VerticalAlignment = VerticalAlignment.Center,
                Fill = WindowHelpers.ThemeBrush(state.CanSign ? "SuccessBrush" : "WarningBrush"),
            });
        }
        var heading = new TextBlock
        {
            Text = title, FontSize = state.Kind == PhonePanelKind.Intro ? 18 : 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            MaxWidth = 340,
        };
        AutomationProperties.SetAutomationId(heading, "PhoneStatus");
        AutomationProperties.SetLiveSetting(heading, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        line.Children.Add(heading);
        if (phones.Count > 0) line.Children.Add(Options(phones, busy));
        _root.Children.Add(line);

        if (hint.Length > 0)
        {
            _root.Children.Add(new TextBlock
            {
                Text = hint, Style = caption, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center, MaxWidth = 400,
            });
        }

        if (state.Kind == PhonePanelKind.Intro)
        {
            var connect = new Button
            {
                Content = Loc.Get("phone_connect_action"), Style = WindowHelpers.ButtonStyle(accent: true), MinWidth = 200,
                HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0), IsEnabled = !busy,
            };
            AutomationProperties.SetAutomationId(connect, "PhoneConnect");
            connect.Click += (_, _) => ConnectRequested?.Invoke(this, EventArgs.Empty);
            _root.Children.Add(connect);
        }
        else if (state.Kind is PhonePanelKind.BluetoothOff or PhonePanelKind.BluetoothDenied)
        {
            var page = state.Kind == PhonePanelKind.BluetoothOff ? "ms-settings:bluetooth" : "ms-settings:privacy-radios";
            var settings = new HyperlinkButton { Content = Loc.Get("phone_open_settings"), HorizontalAlignment = HorizontalAlignment.Center };
            AutomationProperties.SetAutomationId(settings, "PhoneOpenSettings");
            settings.Click += async (_, _) => await Windows.System.Launcher.LaunchUriAsync(new Uri(page));
            _root.Children.Add(settings);
        }
    }

    private Button Options(IReadOnlyList<PhoneSignerPeer> phones, bool busy)
    {
        var menu = new MenuFlyout();
        var another = new MenuFlyoutItem { Text = Loc.Get("phone_menu_another"), Icon = new FontIcon { Glyph = PhoneGlyph } };
        AutomationProperties.SetAutomationId(another, "PhoneConnectAnother");
        another.Click += (_, _) => ConnectRequested?.Invoke(this, EventArgs.Empty);
        menu.Items.Add(another);
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var phone in phones)
        {
            var forget = new MenuFlyoutItem { Text = Loc.Format("phone_menu_forget", phone.Name), Icon = new SymbolIcon(Symbol.Delete) };
            AutomationProperties.SetAutomationId(forget, "PhoneForget");
            forget.Click += (_, _) => ForgetRequested?.Invoke(this, phone);
            menu.Items.Add(forget);
        }
        var button = new Button
        {
            Content = new FontIcon { Glyph = MoreGlyph, FontSize = 14 }, Flyout = menu, IsEnabled = !busy,
            Style = (Style)Application.Current.Resources["MsIconButtonStyle"], VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetAutomationId(button, "PhoneOptions");
        AutomationProperties.SetName(button, Loc.Get("phone_options"));
        ToolTipService.SetToolTip(button, Loc.Get("phone_options"));
        return button;
    }
}
