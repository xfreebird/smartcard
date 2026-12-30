using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Owns exactly one selected radio and the desktop pairing state on the WPF thread.</summary>
internal sealed class PhoneController : IDisposable
{
    private readonly Window _owner;
    private readonly Action _changed;
    private readonly Action<string> _notify;
    private readonly Func<LegacyPhoneAdapter, string?, PhoneSignerComputer>? _create;
    private PhoneSignerComputer? _computer;
    private bool _wanted, _disposed;
    // A language or palette change rebuilds the UI. Preserve the explicit adapter
    // for this process so rebuilding cannot silently switch Bluetooth stacks.
    private static LegacyPhoneAdapter _sessionAdapter = WindowsGatt ? LegacyPhoneAdapter.WindowsGatt : LegacyPhoneAdapter.None;
    private static string? _sessionPort;
    private LegacyPhoneAdapter _adapter = _sessionAdapter;
    private string? _port = _sessionPort;
    private static bool WindowsGatt => Environment.OSVersion.Version >= new Version(6, 2);
    private bool Configured => _adapter != LegacyPhoneAdapter.None &&
        (_adapter != LegacyPhoneAdapter.Bled112 || _port != null);

    internal Border Panel { get; } = new() { Margin = new Thickness(0, 8, 0, 0) };
    internal string Status { get; private set; } = Get("phone_settings_none");
    internal LegacyCardDetails? Current { get; private set; }

    internal PhoneController(Window owner, Action changed, Action<string> notify,
        Func<LegacyPhoneAdapter, string?, PhoneSignerComputer>? create = null)
    {
        _owner = owner;
        _changed = changed;
        _notify = notify;
        _create = create;
        AutomationProperties.SetAutomationId(Panel, "PhonePanel");
    }

    private bool Ensure()
    {
        if (_disposed) return false;
        if (_computer != null) return true;
        try
        {
            var port = _port;
            var adapter = _adapter;
            _computer = _create != null ? _create(adapter, port) :
                LegacyPhoneSigner.Create(() => LegacyPhoneRadio.Create(adapter, port),
                    new System.Windows.Threading.DispatcherSynchronizationContext(_owner.Dispatcher));
            _computer.Changed += Render;
            return true;
        }
        catch (Exception) { _notify(Get("phone_pair_unavailable")); return false; }
    }

    internal void SetWanted(bool wanted)
    {
        _wanted = wanted;
        if (!wanted && _computer == null) return;
        if (Ensure())
        {
            try { _computer!.SetWanted(wanted && Configured); }
            catch (Exception) { Release(); _notify(Get("phone_error_connection")); }
        }
        Render();
    }

    internal LegacyPhoneSigner? Capture()
    {
        if (!_wanted || _disposed || _computer?.CanSign != true || !Configured) return null;
        try { return LegacyPhoneSigner.Capture(_computer); }
        catch (Exception) { return null; }
    }

    private void Release()
    {
        var old = _computer;
        _computer = null;
        Current = null;
        if (old == null) return;
        old.Changed -= Render;
        old.SetWanted(false);
        if (old.Pairing != null) old.EndPairing();
    }

    public void Dispose()
    {
        _disposed = true;
        Release();
        Panel.Child = null;
    }

    /// <summary>What this Windows needs before a phone can connect at all; nothing on a later Windows.</summary>
    private static string? SystemNote => Environment.OSVersion.Version switch
    {
        { Major: 6, Minor: 1 } => Get("phone_windows7_note"),
        { Major: 6, Minor: 2 or 3 } => Get("phone_windows8_note"),
        _ => null
    };

    private string RadioHint => _adapter == LegacyPhoneAdapter.Bled112
        ? T($"Verifică adaptorul BLED112 pe {_port}, driverul și firmware-ul BGAPI 1.x.",
            $"Check the BLED112 on {_port}, its driver and BGAPI 1.x firmware.",
            $"Проверьте BLED112 на {_port}, драйвер и прошивку BGAPI 1.x.")
        : _adapter == LegacyPhoneAdapter.Broadcom
            ? T("Folosește un adaptor compatibil cu pachetul Bluetooth LE Broadcom instalat. Asociază telefonul în software-ul Broadcom și ține eSemnBun deschis pe telefon.",
                "Use an adapter supported by the installed Broadcom Bluetooth LE profile pack. Associate the phone in Broadcom software and keep eSemnBun open on the phone.",
                "Используйте адаптер, совместимый с установленным пакетом Bluetooth LE Broadcom. Выполните сопряжение телефона в программе Broadcom и оставьте eSemnBun открытым на телефоне.")
        : _adapter == LegacyPhoneAdapter.None
            ? T("Alege în opțiunile telefonului un adaptor și pachetul Bluetooth compatibil instalat.",
                "In phone options, select an adapter and its compatible installed Bluetooth stack.",
                "В параметрах телефона выберите адаптер и совместимый установленный пакет Bluetooth.")
            : T("Ține eSemnBun deschis pe telefon. Mai întâi asociază telefonul în Windows. Serviciul Bluetooth LE al aplicației trebuie să fie vizibil în Windows.",
                "Keep eSemnBun open on the phone. Pair the phone in Windows first. Windows must be able to see the app’s Bluetooth LE service.",
                "Оставьте eSemnBun открытым на телефоне. Сначала выполните сопряжение в Windows. Служба Bluetooth LE приложения должна быть видна в Windows.");

    internal static string Stage(PhoneSignerStage? stage, TokenFamily? token = null) => Get(stage switch
    {
        // A token stays plugged in: there is no card to hold to the phone.
        PhoneSignerStage.WaitingForCard or PhoneSignerStage.Signing when token != null => "phone_stage_token",
        PhoneSignerStage.WaitingForCard => "phone_stage_card",
        PhoneSignerStage.Signing => "phone_stage_signing",
        _ => "phone_stage_approval"
    });

    private void Render()
    {
        if (_disposed) return;
        Panel.Child = null;
        Current = null;
        if (!_wanted) return;
        var state = _computer == null ? new PhonePanelState(PhonePanelKind.Intro) : PhonePanelState.From(_computer);
        var kind = state.Kind;
        var light = PhoneStatusLight.From(state, _computer?.Stage);
        Status = light.Argument == null ? Get(light.TextKey) : Format(light.TextKey, CardDetailsView.Display(light.Argument));
        if (!Configured || kind == PhonePanelKind.NoBluetooth)
            Status = T("Verifică adaptorul Bluetooth", "Check the Bluetooth adapter", "Проверьте адаптер Bluetooth");
        var heading = kind == PhonePanelKind.Intro ? Get("phone_intro_title") : Status;
        var detail = kind switch
        {
            PhonePanelKind.Intro => Get("phone_intro_body"),
            PhonePanelKind.ChooseCard => Get("phone_status_no_card_hint"),
            PhonePanelKind.Connected => Get("phone_pin_on_phone"),
            _ => RadioHint
        };

        if (state.CanSign && Capture() is { } signer) Current = signer.Details;
        if (state.CanSign && Current == null)
        {
            var invalid = state.Certificate;
            heading = Status = invalid != null && invalid.NotAfter < DateTimeOffset.Now
                ? T("Certificat expirat", "Certificate expired", "Сертификат истёк")
                : invalid != null && invalid.NotBefore > DateTimeOffset.Now
                    ? T("Certificat încă nevalabil", "Not yet valid", "Сертификат ещё не действует")
                    : Get("phone_error_connection");
        }
        var content = new StackPanel { MaxWidth = 440, HorizontalAlignment = HorizontalAlignment.Center };
        if (state.Certificate is { } summary)
        {
            var card = LegacyCardDetails.FromDer(summary.Der);
            var active = Current != null;
            var label = active ? Get("Wallet_StatusReady") : Status;
            var face = new Viewbox
            {
                Width = 288, HorizontalAlignment = HorizontalAlignment.Center,
                Opacity = active ? 1 : .75, Child = state.Token is { } family
                    ? CardWalletView.TokenFace(family, LegacyCertificate.OnPhone(summary.Der, family), label, !active, false, 1)
                    : CardWalletView.IdentityFace(card, label, !active, false)
            };
            if (Current is { } shown)
            {
                var disclosure = Ui.Button(Get("cert_label_certificate_details"), () => Details(shown));
                disclosure.Content = face;
                disclosure.Background = Brushes.Transparent;
                disclosure.HorizontalAlignment = HorizontalAlignment.Center;
                disclosure.Padding = disclosure.BorderThickness = new Thickness(0);
                disclosure.ToolTip = Get("cert_label_certificate_details");
                AutomationProperties.SetName(disclosure, Get("cert_label_certificate_details"));
                AutomationProperties.SetAutomationId(disclosure, "SignPhoneDetails");
                content.Children.Add(disclosure);
            }
            else content.Children.Add(face);
        }
        else
        {
            content.Children.Add(new Border
            {
                Width = 72, Height = 72, CornerRadius = new CornerRadius(36),
                HorizontalAlignment = HorizontalAlignment.Center, Background = Ui.BrandSoft,
                Margin = new Thickness(0, 8, 0, 4), Child = Ui.Icon("phone", 30, Ui.Brand)
            });
        }

        var line = new StackPanel
        {
            Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center,
            Margin = new Thickness(0, 12, 0, 0)
        };
        if (kind == PhonePanelKind.Searching)
            line.Children.Add(new ProgressBar { Width = 22, Height = 4, IsIndeterminate = true,
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) });
        else if (kind is PhonePanelKind.Connected or PhonePanelKind.ChooseCard)
            line.Children.Add(new Border { Width = 8, Height = 8, CornerRadius = new CornerRadius(4),
                Background = Current == null ? Ui.Warning : Ui.Success, Margin = new Thickness(0, 0, 8, 0) });
        var title = Ui.Text(heading, kind == PhonePanelKind.Intro ? 18 : 15, bold: true);
        title.TextAlignment = TextAlignment.Center;
        title.MaxWidth = 340;
        AutomationProperties.SetAutomationId(title, "PhoneStatus");
        line.Children.Add(title);
        if (kind != PhonePanelKind.Intro)
        {
            var settings = Ui.IconButton("more", Get("phone_options"), ShowSettings);
            AutomationProperties.SetAutomationId(settings, "PhoneOptions");
            line.Children.Add(settings);
        }
        content.Children.Add(line);
        var hint = Ui.Text(detail, 13, Ui.Muted);
        hint.Margin = new Thickness(0, 10, 0, 0);
        hint.TextAlignment = TextAlignment.Center;
        hint.MaxWidth = 400;
        content.Children.Add(hint);
        if (SystemNote is { } note && (kind is PhonePanelKind.Intro or PhonePanelKind.NoBluetooth || !Configured))
        {
            var system = Ui.Text(note, 13);
            AutomationProperties.SetAutomationId(system, "PhoneSystemNote");
            var frame = Ui.Card(system);
            frame.Margin = new Thickness(0, 14, 0, 0);
            content.Children.Add(frame);
        }
        if (Current is { } live)
        {
            var open = Ui.Button(Get("cert_label_certificate_details"), () => Details(live));
            open.HorizontalAlignment = HorizontalAlignment.Center;
            open.Margin = new Thickness(0, 12, 0, 0);
            AutomationProperties.SetAutomationId(open, "PhoneCertificateDetails");
            content.Children.Add(open);
        }
        if (kind == PhonePanelKind.Intro || !Configured)
        {
            var connect = Ui.Button(Get("phone_connect_action"), ShowSettings, true);
            connect.Margin = new Thickness(0, 16, 0, 0);
            connect.MinWidth = 200;
            connect.HorizontalAlignment = HorizontalAlignment.Center;
            AutomationProperties.SetAutomationId(connect, "PhoneConnect");
            content.Children.Add(connect);
        }
        Panel.Child = content;
        _changed();
    }

    private void Details(LegacyCardDetails shown)
    {
        if (Capture() is not { } signer || signer.Details.Sha256 != shown.Sha256 || _computer == null)
        {
            Render();
            return;
        }
        PhoneIdentityWindow.Show(_owner, _computer, signer);
    }

    internal static Window WindowFor(Window owner, string title, string id, double width = 520)
    {
        var work = SystemParameters.WorkArea;
        var window = new Window
        {
            Title = "eSemnBun · " + title, Owner = owner, Icon = owner.Icon, ShowInTaskbar = false,
            Background = Ui.Canvas, Foreground = Ui.Ink, FontSize = 14, FontFamily = new FontFamily("Segoe UI"),
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Width = Math.Min(width, work.Width),
            MaxHeight = work.Height, ResizeMode = ResizeMode.NoResize, SizeToContent = SizeToContent.Height,
            UseLayoutRounding = true
        };
        AutomationProperties.SetAutomationId(window, id);
        return window;
    }

    internal static void Content(Window dialog, FrameworkElement body, params Button[] buttons)
    {
        var footer = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        foreach (var button in buttons)
        {
            button.Margin = new Thickness(8, 14, 0, 0);
            footer.Children.Add(button);
        }
        DockPanel.SetDock(footer, Dock.Bottom);
        var scroll = new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body
        };
        dialog.Content = new DockPanel { Margin = new Thickness(22), Children = { footer, scroll } };
    }

    private static string? ValidPort(string input)
    {
        input = input.Trim().ToUpperInvariant();
        return input.StartsWith("COM", StringComparison.Ordinal) &&
            int.TryParse(input.Substring(3), NumberStyles.None, CultureInfo.InvariantCulture, out var n) &&
            n is >= 1 and <= 256 && input == "COM" + n.ToString(CultureInfo.InvariantCulture) ? input : null;
    }

    internal void ShowSettings()
    {
        if (!Ensure()) return;
        var dialog = WindowFor(_owner, Get("phone_settings_title"), "SettingsPhoneDialog", 556);
        var saved = new StackPanel();
        var adapter = Ui.Selector(T("Adaptor Bluetooth", "Bluetooth adapter", "Адаптер Bluetooth"));
        AutomationProperties.SetAutomationId(adapter, "PhoneAdapter");
        void Choice(LegacyPhoneAdapter value, string title, bool enabled = true)
        {
            var item = new ComboBoxItem { Content = title, Tag = value, IsEnabled = enabled };
            adapter.Items.Add(item);
            if (_adapter == value) adapter.SelectedItem = item;
        }
        Choice(LegacyPhoneAdapter.None, T("Alege adaptorul", "Choose an adapter", "Выберите адаптер"));
        Choice(LegacyPhoneAdapter.WindowsGatt, "Bluetooth LE · Windows 8 / 8.1", WindowsGatt);
        Choice(LegacyPhoneAdapter.Broadcom, "Broadcom · WIDCOMM Bluetooth LE");
        Choice(LegacyPhoneAdapter.Bled112, "BLED112 · BGAPI 1.x");
        LegacyPhoneAdapter Selected() => adapter.SelectedItem is ComboBoxItem { Tag: LegacyPhoneAdapter value }
            ? value : LegacyPhoneAdapter.None;
        var port = Ui.Field(T("Port COM pentru BLED112", "BLED112 COM port", "COM-порт BLED112"));
        AutomationProperties.SetAutomationId(port, "PhonePort");
        port.Text = _port ?? "";
        var serial = Ui.Row(Ui.Text("BLED112 · COM1 – COM256"), port);
        port.Width = 112;
        var hint = Ui.Text("", 13, Ui.Muted);
        var notice = Ui.Text("", 13, Ui.Danger);
        notice.Visibility = Visibility.Collapsed;
        void Adapter()
        {
            var selected = Selected();
            var bled = selected == LegacyPhoneAdapter.Bled112;
            serial.Visibility = bled ? Visibility.Visible : Visibility.Collapsed;
            hint.Text = bled ? T("Conectează adaptorul BLED112 cu driverul instalat. Introdu portul din Manager dispozitive, de exemplu COM3. Alegerea este valabilă în această sesiune.",
                "Connect a BLED112 with its driver installed. Enter its port from Device Manager, for example COM3. This choice lasts for this session.",
                "Подключите BLED112 с установленным драйвером. Введите порт из диспетчера устройств, например COM3. Выбор действует в этом сеансе.")
                : selected == LegacyPhoneAdapter.Broadcom
                    ? T("Necesită un adaptor acceptat de pachetul Broadcom Bluetooth LE pentru Windows 7 (BTW 6.5.1). Instalează driverul producătorului și asociază telefonul în software-ul Broadcom, cu eSemnBun deschis. Nu instalăm sau schimbăm drivere.",
                        "Requires an adapter supported by the Broadcom Windows 7 Bluetooth LE profile pack (BTW 6.5.1). Install the manufacturer’s driver and associate the phone in Broadcom software with eSemnBun open. Drivers are managed separately.",
                        "Нужен адаптер, поддерживаемый пакетом Bluetooth LE Broadcom для Windows 7 (BTW 6.5.1). Установите драйвер производителя и выполните сопряжение в программе Broadcom с открытым eSemnBun. Драйверы устанавливаются отдельно.")
                : selected == LegacyPhoneAdapter.None
                    ? T("Alege pachetul instalat care controlează adaptorul. Alegerea este valabilă în această sesiune.",
                        "Select the installed stack that controls your adapter. This choice lasts for this session.",
                        "Выберите установленный пакет, управляющий адаптером. Выбор действует в этом сеансе.")
                : T("Asociază telefonul în Windows înainte de conectare. Ține eSemnBun deschis, cu serviciul Bluetooth LE vizibil în Windows.",
                    "Pair your phone in Windows before connecting. Keep eSemnBun open with the Bluetooth LE service visible to Windows.",
                    "Сначала выполните сопряжение телефона в Windows. Оставьте eSemnBun открытым, чтобы Windows видела службу Bluetooth LE.");
            notice.Visibility = Visibility.Collapsed;
        }
        adapter.SelectionChanged += (_, _) => Adapter();
        Adapter();

        bool Apply()
        {
            var choice = Selected();
            if (choice == LegacyPhoneAdapter.None || (choice == LegacyPhoneAdapter.WindowsGatt && !WindowsGatt))
            {
                notice.Text = T("Alege un adaptor compatibil.", "Select a compatible adapter.", "Выберите совместимый адаптер.");
                notice.Visibility = Visibility.Visible;
                adapter.Focus();
                return false;
            }
            var selected = choice == LegacyPhoneAdapter.Bled112 ? ValidPort(port.Text) : null;
            if (choice == LegacyPhoneAdapter.Bled112 && selected == null)
            {
                notice.Text = T("Introdu un port între COM1 și COM256.", "Enter a port from COM1 to COM256.",
                    "Введите порт от COM1 до COM256.");
                notice.Visibility = Visibility.Visible;
                port.Focus();
                return false;
            }
            if (choice != _adapter || selected != _port)
            {
                Release();
                _adapter = _sessionAdapter = choice;
                _port = _sessionPort = selected;
                SetWanted(_wanted);
            }
            return Ensure();
        }
        var close = Ui.Button(Get("saved_close"), dialog.Close);
        close.IsCancel = true;
        var apply = Ui.Button(Get("Stamp_Save"), () => { if (Apply()) dialog.Close(); });
        AutomationProperties.SetAutomationId(apply, "PhoneApplyAdapter");
        var pair = Ui.Button("", () => { if (Apply()) dialog.DialogResult = true; }, true);
        AutomationProperties.SetAutomationId(pair, "SettingsPhonePair");
        void Fill()
        {
            saved.Children.Clear();
            var phones = _computer!.Phones;
            pair.Content = Get(phones.Count == 0 ? "phone_connect_action" : "phone_menu_another");
            if (phones.Count == 0) saved.Children.Add(Ui.Text(Get("phone_settings_none"), 14, Ui.Muted));
            foreach (var phone in phones)
            {
                var title = Ui.Text("", 14, bold: true);
                title.Text = CardDetailsView.Display(phone.Name);
                var date = Ui.Text(Format("phone_settings_paired", phone.PairedAt.ToLocalTime().ToString("d")), 13, Ui.Muted);
                var forget = Ui.IconButton("trash", Format("phone_menu_forget", title.Text), () =>
                {
                    var question = T("Uiți această asociere?", "Forget this pairing?", "Забыть это сопряжение?");
                    if (MessageBox.Show(dialog, question + "\n\n" + title.Text + "\n" + date.Text, Get("phone_settings_title"),
                        MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                    try
                    {
                        _computer!.Forget(phone);
                        if (!LegacyPhoneSigner.IsForgotten(phone)) throw new IOException();
                        notice.Visibility = Visibility.Collapsed;
                        Fill();
                    }
                    catch (Exception)
                    {
                        notice.Text = T("Asocierea nu a putut fi ștearsă.", "Could not remove the pairing.",
                            "Не удалось удалить сопряжение.");
                        notice.Visibility = Visibility.Visible;
                    }
                });
                AutomationProperties.SetAutomationId(forget, "SettingsPhoneForget");
                var entry = Ui.Card(Ui.Row(new StackPanel { Children = { title, date } }, forget));
                entry.Margin = new Thickness(0, 0, 0, 8);
                saved.Children.Add(entry);
            }
        }
        Fill();
        var system = Ui.Text(SystemNote ?? "", 13);
        if (SystemNote == null) system.Visibility = Visibility.Collapsed;
        var body = Ui.Stack(Ui.Text(Get("phone_settings_title"), 20, bold: true), saved,
            Ui.Text(Get("phone_pin_on_phone"), 13, Ui.Muted), system, adapter, serial, hint, notice);
        Content(dialog, body, close, apply, pair);
        if (dialog.ShowDialog() == true && _computer != null)
        {
            try
            {
                if (PhonePairingWindow.Show(_owner, _computer, RadioHint) && !_wanted)
                    _notify(T("Telefon asociat. În Semnează, alege Telefon.",
                        "Phone paired. In Sign, select Phone.",
                        "Сопряжение выполнено. В разделе «Подписать» выберите телефон."));
            }
            catch (Exception) { _notify(Get("phone_pair_unavailable")); }
            Render();
        }
    }
}
