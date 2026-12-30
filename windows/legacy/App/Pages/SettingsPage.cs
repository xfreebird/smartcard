using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;
using MoldSign.Core;
using Forms = System.Windows.Forms;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Settings uses only the current selection. Opening it must not contact a reader.</summary>
internal sealed class SettingsPage : StackPanel
{
    private readonly AppPreferences _preferences;
    private readonly LegacySigningService _service;
    private readonly LegacyCardStore _cards;
    private readonly Func<LegacyCertificate?> _selected;
    private readonly Action<string> _notify;
    private readonly Action _appearanceChanged;
    private readonly Action<LegacyCardDetails, bool> _showCard;
    private readonly bool _preview;
    private string _category = "";
    private bool _monitorBusy;

    internal SettingsPage(AppPreferences preferences, LegacySigningService service, LegacyCardStore cards,
        Func<LegacyCertificate?> selected, Action<string> notify, Action appearanceChanged,
        Action<LegacyCardDetails, bool> showCard, bool preview = false)
    {
        _preferences = preferences;
        _service = service;
        _cards = cards;
        _selected = selected;
        _notify = notify;
        _appearanceChanged = appearanceChanged;
        _showCard = showCard;
        _preview = preview;
        Refresh();
    }

    internal Action? TokenSettingsChanged { get; set; }
    internal Action<LegacyCertificate>? ManagePin { get; set; }
    internal Func<bool>? BridgeActive { get; set; }
    internal Func<LegacyBridgeHost?>? BridgeHost { get; set; }
    internal Func<bool>? StartBridge { get; set; }
    internal Action? StopBridge { get; set; }
    internal Action? PhoneSettings { get; set; }
    internal Action? McpSettings { get; set; }
    internal LegacyPinVault? PinVault { get; set; }

    public void ShowDiagnostics() => Open("Diag_Title");
    internal void ShowGeneral() => Open("Settings_General");
    internal void ShowUsbTokens() => Open("Token_NativeTitle");
    internal void ShowUsbTokenPins() { ShowUsbTokens(); ShowSavedTokenPins(); }
    private FrameworkElement? _tokenPins;

    private void ShowSavedTokenPins()
    {
        if (_category != "Token_NativeTitle") ShowUsbTokens();
        UpdateLayout();
        _tokenPins?.BringIntoView();
        _tokenPins?.Focus();
    }

    private void Open(string category)
    {
        _category = category;
        Refresh();
        for (var parent = VisualTreeHelper.GetParent(this); parent != null; parent = VisualTreeHelper.GetParent(parent))
        {
            if (parent is not ScrollViewer scroll) continue;
            scroll.ScrollToTop();
            break;
        }
    }

    public void Refresh()
    {
        AutomationProperties.SetAutomationId(this, _category == "Token_NativeTitle" ? "UsbTokenSettingsPage" : "SettingsPage");
        Children.Clear();
        if (_category.Length == 0)
        {
            Categories();
            return;
        }

        var parent = _category is "Token_NativeTitle" or "Settings_ConnectedDevices" or "card_saved_identities_title" or "SettingsPins.Text"
            ? "settings_card_reader" : "";
        var back = Ui.IconButton("back", T("Înapoi", "Back", "Назад"), () => Open(parent));
        AutomationProperties.SetAutomationId(back, "SettingsBack");
        back.Margin = new Thickness(0, 0, 8, 0);
        if (_category == "SettingsPins.Text" && !_preview && PinVault is { } vault)
        {
            // SavedPinsPage owns its heading. Keep the shared back action alongside it.
            back.VerticalAlignment = VerticalAlignment.Top;
            var pins = new SavedPinsPage(vault, _notify, details => _showCard(details, false), changeSaved: entry => ChangeSavedPin?.Invoke(entry))
                { Margin = new Thickness(0, 6, 0, 0) };
            Add(new DockPanel { Children = { back, pins } });
            return;
        }
        Add(new DockPanel { Children = { back, Ui.Text(Get(_category), 18, bold: true) } });
        switch (_category)
        {
            case "settings_card_reader": CardsAndDevices(); break;
            case "Settings_ConnectedDevices": SelectedCard(); break;
            case "Token_NativeTitle": UsbTokens(); break;
            case "card_saved_identities_title": SavedCards(); break;
            case "settings_stamp": Stamp(); break;
            case "Settings_General": General(); break;
            case "BridgeLabel.Text": BrowserConnection(); break;
            case "Diag_Title": Diagnostics(); break;
            case "about_app_title": About(); break;
        }
    }

    private void Add(FrameworkElement item, double space = 8)
    {
        item.Margin = new Thickness(0, Children.Count == 0 ? 0 : space, 0, 0);
        Children.Add(item);
    }

    private void Note(string message) => Add(Ui.Card(Ui.Text(message, 14, Ui.Muted)));

    private void Category(string id, string icon, string key, double space = 8, Action? activate = null, string detail = "")
    {
        var row = Ui.Setting(icon, Get(key), detail, () =>
        {
            if (activate == null) Open(key);
            else if (!_preview) activate();
        });
        row.IsEnabled = !_preview || activate == null;
        AutomationProperties.SetAutomationId(row, id);
        Add(row, space);
    }

    private void Categories()
    {
        if (_preview)
            Add(Ui.Card(Ui.Stack(Ui.Text(Get("demo_mode_title"), bold: true),
                Ui.Text(Get("demo_mode_description"), 13, Ui.Muted))));
        Add(Ui.Text(Get("settings_signing"), 14, bold: true), 16);
        Category("SettingsCardsAndDevices", "card", "settings_card_reader");
        Category("SettingsPhone", "phone", "phone_settings_title", activate: () => PhoneSettings?.Invoke());
        Category("SettingsStamp", "stamp", "settings_stamp");
        Category("SettingsGeneral", "settings", "Settings_General", 24);
        Category("SettingsBrowser", "browser", "BridgeLabel.Text");
        Category("SettingsAutomation", "menu", "automation_title", activate: () => McpSettings?.Invoke());
        Category("SettingsDiagnostics", "usb", "Diag_Title");
        Category("SettingsAbout", "info", "about_app_title");
    }

    private void CardsAndDevices()
    {
        Category("SettingsCardDetails", "card", "Settings_ConnectedDevices");
        Category("SettingsSavedCards", "person", "card_saved_identities_title");
        Category("SettingsSavedPins", "lock", "SettingsPins.Text", activate: () =>
        {
            if (PinVault != null) Open("SettingsPins.Text");
            else _notify(T("PIN-urile salvate nu sunt disponibile.", "Saved PINs are unavailable.",
                "Сохранённые PIN-коды недоступны."));
        });
        Category("SettingsUsbTokens", "key", "Token_NativeTitle", detail: Get("Token_SettingsDetail"));
    }

    private void Save(bool appearance = false)
    {
        var saved = _preview || _preferences.Save();
        if (appearance) _appearanceChanged();
        if (!saved) _notify(T("Modificările se aplică acum, dar nu au putut fi salvate. Verifică setările la următoarea pornire.",
            "Changes apply now but could not be saved. Check your settings at the next launch.",
            "Изменения действуют сейчас, но сохранить их не удалось. Проверьте настройки при следующем запуске."));
    }

    private void Choice(string id, string label, string selected, Action<string> change,
        params (string Value, string Label)[] values)
    {
        var options = Ui.Selector(label);
        AutomationProperties.SetAutomationId(options, id);
        foreach (var pair in values) options.Items.Add(pair.Label);
        options.SelectedIndex = Math.Max(0, Array.FindIndex(values, item => item.Value == selected));
        options.SelectionChanged += (_, _) =>
        {
            if (options.SelectedIndex >= 0) change(values[options.SelectedIndex].Value);
        };
        options.Margin = new Thickness(0, 6, 0, 0);
        Add(Ui.Card(new StackPanel { Children = { Ui.Text(label), options } }));
    }

    private void LanguageChoice(string id, string selected, Action<string> change) =>
        Choice(id, Get("SettingsLanguage.Header"), selected, change,
            ("ro", "Română"), ("en", "English"), ("ru", "Русский"));

    private CheckBox Toggle(string id, string label, bool enabled, Action<bool> change, string? hint = null)
    {
        var box = new CheckBox
        {
            Content = Ui.Text(label), IsChecked = enabled, Foreground = Ui.Ink,
            VerticalContentAlignment = VerticalAlignment.Center, Padding = new Thickness(6, 0, 0, 0)
        };
        AutomationProperties.SetAutomationId(box, id);
        AutomationProperties.SetName(box, label);
        // Loading the form and clearing a dependent check box are not user input.
        box.Click += (_, _) => change(box.IsChecked == true);
        var panel = new StackPanel { Children = { box } };
        if (hint != null)
        {
            var description = Ui.Text(hint, 13, Ui.Muted);
            description.Margin = new Thickness(20, 5, 0, 0);
            panel.Children.Add(description);
            AutomationProperties.SetHelpText(box, hint);
        }
        Add(Ui.Card(panel));
        return box;
    }

    private void General()
    {
        StartupChoices();
        DesktopActions();
        LanguageChoice("SettingsLanguage", _preferences.Language, value =>
        {
            _preferences.Language = value;
            Save(appearance: true);
        });
        Choice("SettingsTheme", Get("SettingsTheme.Header"), _preferences.Theme, value =>
        {
            _preferences.Theme = value;
            Save(appearance: true);
        }, ("system", Get("SettingsThemeSystem.Content")), ("light", Get("SettingsThemeLight.Content")),
            ("dark", Get("SettingsThemeDark.Content")));

        var folderLabel = T("Dosarul pentru documente semnate", "Signed documents folder", "Папка для подписанных документов");
        var location = Ui.Text("", 13, Ui.Muted);
        location.Text = _preview ? Get("demo_mode_title") : CardDetailsView.Display(_preferences.OutputDirectory);
        var browse = Ui.Button(T("Alege dosarul…", "Choose folder…", "Выбрать папку…"), () =>
        {
            if (_preview) return;
            try
            {
                using var picker = new Forms.FolderBrowserDialog
                {
                    Description = folderLabel, SelectedPath = _preferences.OutputDirectory, ShowNewFolderButton = true
                };
                if (picker.ShowDialog(new Owner(Window.GetWindow(this))) != Forms.DialogResult.OK) return;
                _preferences.OutputDirectory = picker.SelectedPath;
                location.Text = CardDetailsView.Display(picker.SelectedPath);
                Save();
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or
                System.Security.SecurityException or System.Runtime.InteropServices.ExternalException or ArgumentException)
            {
                _notify(T("Nu am putut selecta dosarul.", "Could not select the folder.", "Не удалось выбрать папку."));
            }
        });
        AutomationProperties.SetAutomationId(browse, "SettingsOutputFolder");
        browse.IsEnabled = !_preview;
        Add(Ui.Card(Ui.Stack(Ui.Text(folderLabel), location, browse)));
        Choice("SettingsXml", T("Semnătură XML", "XML signature", "Подпись XML"),
            _preferences.EnvelopingXml ? "enveloping" : "detached", value =>
            {
                _preferences.EnvelopingXml = value == "enveloping";
                Save();
            }, ("detached", Get("Packaging_Detached")), ("enveloping", Get("Packaging_Enveloping")));
    }

    private void StartupChoices()
    {
        var state = _preview ? StartupRegistration.Mode.Off : StartupRegistration.Read();
        var registered = state is StartupRegistration.Mode.On or StartupRegistration.Mode.Managed;
        var unavailable = T("Windows nu permite modificarea pornirii automate pentru acest cont.",
            "Windows could not change sign-in startup for this account.",
            "Не удалось изменить автозапуск Windows для этой учётной записи.");
        var hint = state switch
        {
            StartupRegistration.Mode.Managed => Get("Settings_StartupManaged"),
            StartupRegistration.Mode.Conflict => T("O altă instalare are deja o înregistrare de pornire. Dezactiveaz-o în acea aplicație înainte de a continua.",
                "Another installation already has a startup entry. Disable it in that application first.",
                "Другая установка уже использует автозапуск. Сначала отключите его в том приложении."),
            StartupRegistration.Mode.Unavailable => unavailable,
            _ => null
        };
        var start = Toggle("StartAtLoginToggle", Get("SettingsStartAtLogin.Header"), registered, value =>
        {
            if (_preview) return;
            if (!StartupRegistration.Set(value)) _notify(unavailable);
            Refresh();
        }, hint);
        start.IsEnabled = !_preview && state is StartupRegistration.Mode.Off or StartupRegistration.Mode.On;
        var show = Toggle("ShowWindowAtLoginToggle", T("Arată fereastra la autentificare",
            "Show the window at sign-in", "Показывать окно при входе в систему"),
            _preferences.ShowWindowAtLogin, value =>
            {
                if (_preview || !registered) return;
                var before = _preferences.ShowWindowAtLogin;
                _preferences.ShowWindowAtLogin = value;
                if (_preferences.Save()) return;
                _preferences.ShowWindowAtLogin = before;
                _notify(T("Nu am putut salva opțiunea de pornire.", "Could not save the startup preference.",
                    "Не удалось сохранить настройку запуска."));
                Refresh();
            }, T("Dacă opțiunea este oprită, deschide eSemnBun din zona de notificare după autentificare.",
                "When this is off, open eSemnBun from the notification area after sign-in.",
                "Если этот параметр отключён, после входа откройте eSemnBun из области уведомлений."));
        show.IsEnabled = !_preview && registered;
    }

    private void DesktopActions()
    {
        var monitor = Toggle("OpenOnCardToggle", Get("SettingsOpenOnInsertion.Header"),
            !_preview && _preferences.OpenOnCard && BackgroundCardMonitor.Registered, ChangeMonitor,
            T("Un program pornește la autentificare și detectează introducerea cardului sau conectarea tokenului USB fără a citi certificatul. Se oprește când alegi Ieșire.",
                "A helper starts at sign-in and detects card insertion or USB token connection without reading the certificate. It stops when you choose Quit.",
                "При входе запускается помощник, который замечает вставку карты или подключение USB-токена без чтения сертификата. Он останавливается при выборе команды «Выход»."));
        monitor.IsEnabled = !_preview && !_monitorBusy;
        var explorer = Toggle("ExplorerToggle", T("Comenzi în Windows Explorer", "Windows Explorer commands",
            "Команды в Проводнике Windows"), !_preview && ShellActions.ExplorerEnabled, value =>
        {
            if (_preview || ShellActions.SetExplorer(value)) return;
            Refresh();
            _notify(T("Nu am putut modifica meniul Windows Explorer. Verifică dacă o altă instalare folosește deja comenzile.",
                "Could not change the Windows Explorer menu. Check whether another installation uses these commands.",
                "Не удалось изменить меню Проводника Windows. Проверьте, не использует ли эти команды другая установка."));
        }, T("Adaugă opțiunile Semnează și Verifică în meniul de clic dreapta al fișierelor pentru contul tău Windows.",
            "Add Sign and Verify to the file right-click menu for your Windows account.",
            "Добавить команды «Подписать» и «Проверить» в контекстное меню файлов для вашей учётной записи Windows."));
        explorer.IsEnabled = !_preview;
    }

    private async void ChangeMonitor(bool value)
    {
        if (_preview || _monitorBusy) return;
        _monitorBusy = true;
        // Keep language/theme changes from rebuilding the page mid-transaction.
        IsEnabled = false;
        var before = _preferences.OpenOnCard;
        var owned = BackgroundCardMonitor.Registered;
        var saved = false;
        var success = false;
        try
        {
            // The stop event is user-wide. Never signal another copy's companion.
            if (!owned && (!value || BackgroundCardMonitor.Running)) return;
            _preferences.OpenOnCard = value;
            saved = _preferences.Save();
            if (!saved || !BackgroundCardMonitor.Register(value)) return;
            success = await Task.Run(() => value ? BackgroundCardMonitor.Start()
                : owned && BackgroundCardMonitor.Stop());
        }
        finally
        {
            var restored = true;
            if (!success)
            {
                _preferences.OpenOnCard = before;
                if (saved)
                {
                    restored = _preferences.Save();
                    if (owned != BackgroundCardMonitor.Registered)
                        restored &= BackgroundCardMonitor.Register(owned);
                }
            }
            _monitorBusy = false;
            IsEnabled = true;
            if (_category == "Settings_General") Refresh();
            if (!success) _notify(restored
                ? T("Nu am putut modifica detectarea cardului. Verifică opțiunile de pornire din Windows și celelalte instalări.",
                    "Could not change card detection. Check Windows startup settings and other installations.",
                    "Не удалось изменить обнаружение карты. Проверьте настройки автозапуска Windows и другие установки.")
                : T("Nu am putut restabili toate opțiunile. Verifică detectarea cardului și pornirea automată în Windows.",
                    "Some settings could not be restored. Check card detection and Windows startup settings.",
                    "Не удалось восстановить все параметры. Проверьте обнаружение карты и автозапуск Windows."));
        }
    }

    private void BrowserConnection()
    {
        if (_preview)
        {
            Note(T("Site-urile și conexiunea browser sunt dezactivate în modul demonstrativ.",
                "Websites and browser signing are disabled in this preview.",
                "В деморежиме открытие сайтов и подключение браузера отключены."));
            return;
        }
        var active = BridgeActive?.Invoke() == true;
        var action = active ? T("Oprește", "Stop", "Остановить") : T("Pornește", "Start", "Запустить");
        var button = Ui.Button(action, () =>
        {
            if (active) StopBridge?.Invoke();
            else StartBridge?.Invoke();
            Refresh();
        }, primary: !active);
        AutomationProperties.SetAutomationId(button, "SettingsBridgeToggle");
        Add(Ui.Card(Ui.Row(Ui.Text(Get(active ? "Bridge_On" : "Bridge_Off"), 14, bold: true), button)));
        Add(new BridgeSetupPanel(active, Refresh));
        Note(T("Site-urile se deschid în browserul implicit Windows. Cât timp conexiunea este activă, site-urile permise îți pot cere o semnătură. Verifică site-ul și documentul la fiecare cerere.",
            "Sites open in your default Windows browser. While the connection is active, approved sites can request a signature. Check the site and document for each request.",
            "Сайты открываются в браузере Windows по умолчанию. Пока подключение активно, разрешённые сайты могут запрашивать подпись. Проверяйте сайт и документ при каждом запросе."));
        if (active && BridgeHost?.Invoke() is { IsRunning: true } host) Add(new BridgeNativePanel(host), 16);
    }

    private sealed class Owner(Window window) : Forms.IWin32Window
    {
        public IntPtr Handle => new WindowInteropHelper(window).Handle;
    }

    private void Stamp()
    {
        Toggle("StampVisible", Get("Stamp_Visible"), _preferences.VisibleStamp, value =>
        {
            _preferences.VisibleStamp = value;
            Save();
        });
        Choice("StampPicture", Get("Stamp_Picture"), _preferences.StampEmblem, value =>
        {
            _preferences.StampEmblem = value;
            Save();
        }, ("coat-of-arms", Get("Stamp_PictureArms")), ("none", Get("Stamp_PictureNone")));
        LanguageChoice("StampLanguage", _preferences.StampLanguage, value =>
        {
            _preferences.StampLanguage = value;
            Save();
        });
        Toggle("StampAppLine", Get("Stamp_AppLine"), _preferences.ShowAppName, value =>
        {
            _preferences.ShowAppName = value;
            Save();
        });
    }

    internal Func<IReadOnlyList<LegacyCertificate>>? ConnectedCards { get; set; }
    internal Action<LegacyCertificate>? ManageTokenPin { get; set; }
    internal Action<LegacySavedPin>? ChangeSavedPin { get; set; }

    internal void RefreshCard()
    {
        if (_category == "Token_NativeTitle") (_tokenPins as SavedPinsPage)?.Refresh();
        if (_category is "Settings_ConnectedDevices" or "SettingsPins.Text") Refresh();
    }

    private void SelectedCard()
    {
        var selected = _selected();
        if (selected == null)
            Note(T("Alege un certificat în Semnează pentru a vedea aici cardul și cititorul.",
                "Select a certificate in Sign to see the card and reader here.",
                "Чтобы увидеть карту и считыватель, выберите сертификат в разделе «Подписать»."));
        else
            Certificate(selected.Details, selected);
    }

    private void SavedCards()
    {
        var saved = _preview ? Array.Empty<LegacyCardDetails>() : _cards.SavedCards();
        if (saved.Count == 0) Note(Get("card_saved_empty"));
        else foreach (var entry in saved) Certificate(entry, null);
    }

    private void Certificate(LegacyCardDetails entry, LegacyCertificate? current)
    {
        var holder = Ui.Text("", 16, bold: true);
        holder.Text = CardDetailsView.Display(entry.Holder);
        var reader = Ui.Text("", 13, Ui.Muted);
        reader.Text = CardDetailsView.Display(current?.Reader ?? entry.IssuerName);
        var validity = CardDetailsView.ValidityIssue(entry);
        var expiry = validity ?? T("Valabil până la ", "Valid until ", "Действует до ") + entry.NotAfter.ToString("d");
        var fields = Ui.Stack(holder, reader, Ui.Text(expiry, 13, validity == null ? Ui.Muted : Ui.Danger),
            Ui.Fingerprint(entry.Sha256, "SettingsFingerprint"));
        var actions = new WrapPanel();
        void ActionButton(string label, string id, Action click)
        {
            var button = Ui.Button(label, click);
            AutomationProperties.SetAutomationId(button, id);
            button.Margin = new Thickness(0, 0, 8, 6);
            actions.Children.Add(button);
        }

        ActionButton(T("Detalii certificat", "Certificate details", "Сведения о сертификате"),
            "SettingsViewCertificate", () => _showCard(entry, current != null));
        if (!_preview && current != null && LegacySigningService.CanManagePin(current))
            ActionButton(Get("PinChange_Title"), "ChangePinButton", () => ManagePin?.Invoke(current));
        if (current == null && !_preview)
            ActionButton(Get("card_forget"), "SettingsForgetCard", () => Forget(entry));
        else if (!_preview && current != null && current.Family == null && !_cards.Contains(entry.Sha256))
            ActionButton(T("Salvează cardul", "Save card", "Сохранить карту"), "SettingsSaveCard", () =>
            {
                if (!_cards.Save(current))
                    _notify(T("Cardul nu a putut fi salvat.", "Could not save the card.", "Не удалось сохранить карту."));
                else
                {
                    Refresh();
                    _notify(T("Card salvat.", "Card saved.", "Карта сохранена."));
                }
            });
        Add(Ui.Card(Ui.Stack(fields, actions)));
    }

    private void Forget(LegacyCardDetails entry)
    {
        if (_preview) return;
        var question = Get("card_forget_question") + "\n\n" + CardDetailsView.Display(entry.Holder) +
            "\n" + MoldSign.Desktop.CertificateFingerprint.Labelled(entry.Sha256);
        if (MessageBox.Show(Window.GetWindow(this), question, Get("card_forget"), MessageBoxButton.YesNo,
            MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        if (_cards.Forget(entry.Sha256)) Refresh();
        else _notify(T("Cardul nu a putut fi eliminat.", "Could not remove the card.", "Не удалось удалить карту."));
    }

    private static string Architecture => Environment.Is64BitProcess ? "x64" : "x86";

    private void UsbTokens()
    {
        Add(Ui.Text(Get("Token_SupportSection"), 16, bold: true), 16);
        Toggle("SettingsNativeTokens", Get("Token_NativeTitle"), !_preview && _preferences.NativeTokensEnabled, value =>
        {
            _preferences.NativeTokensEnabled = _service.NativeTokensEnabled = value;
            TokenChange();
        }, Get("Token_NativeDetail")).IsEnabled = !_preview;
        Toggle("SettingsMpassSac", Get("Token_MpassSacTitle"), !_preview && _preferences.NativeSafeNetMpass, value =>
        {
            _preferences.NativeSafeNetMpass = _service.SafeNetMpassEnabled = value;
            TokenChange();
        }, Get("Token_MpassSacDetail")).IsEnabled = !_preview;
        var help = Ui.Button(Get("Token_PinChangeHelpTitle"), () =>
        {
            if (Window.GetWindow(this) is { } owner && TokenPinHelpWindow.Show(owner)) ShowSavedTokenPins();
        });
        AutomationProperties.SetAutomationId(help, "SettingsTokenPinHelp");
        help.ToolTip = Get("Token_PinChangeHelpSettingsDetail");
        Add(help, 4);
        _tokenPins = null;
        if (!_preview && PinVault is { } vault)
        {
            _tokenPins = new SavedPinsPage(vault, _notify, details => _showCard(details, false), tokensOnly: true,
                connected: () => ConnectedCards?.Invoke() ?? [], changePin: card => ManageTokenPin?.Invoke(card),
                changeSaved: entry => ChangeSavedPin?.Invoke(entry)) { Focusable = true };
            AutomationProperties.SetName(_tokenPins, Get("Token_SavedPinsTitle"));
            Add(_tokenPins, 20);
        }
        else
        {
            Add(Ui.Text(Get("Token_SavedPinsTitle"), 16, bold: true), 20);
            Note(Get("Token_SavedPinsEmpty"));
        }
        Add(Ui.Text(Get("Token_InstalledClientsSection"), 16, bold: true), 20);
        Add(Ui.Text(T($"Pentru eToken 5110 Java sau CryptoMate64, clientul instalat ({Architecture}) primește PIN-ul la semnare. eSemnBun nu trece automat la altă metodă.",
            $"For an eToken 5110 Java or CryptoMate64, the installed client ({Architecture}) receives the PIN when signing. eSemnBun never switches methods automatically.",
            $"Для eToken 5110 Java и CryptoMate64 установленный клиент ({Architecture}) получает PIN при подписании. eSemnBun не переключает способ автоматически."), 13, Ui.Muted), 16);
        Toggle("SettingsSafeNetClient", Get("Token_SafenetClientTitle"), !_preview && _preferences.SafeNetClient, value =>
        {
            _preferences.ExperimentalTokens = _service.ExperimentalTokens = true;
            _preferences.SafeNetClient = _service.SafeNetClientEnabled = value;
            TokenChange();
        }, Get("Token_SafenetClientDetail")).IsEnabled = !_preview;
        ClientDownload("Token_DownloadSafeNet", "TokenDownloadSafeNet",
            "https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers");
        Toggle("SettingsCryptoMateClient", Get("Token_CryptoMateClientTitle"), !_preview && _preferences.CryptoMateClient, value =>
        {
            _preferences.ExperimentalTokens = _service.ExperimentalTokens = true;
            _preferences.CryptoMateClient = _service.CryptoMateClientEnabled = value;
            TokenChange();
        }, Get("Token_CryptoMateClientDetail")).IsEnabled = !_preview;
        ClientDownload("Token_DownloadCryptoMate", "TokenDownloadCryptoMate", "https://semnatura.md/productsdownloads");
    }

    private void ClientDownload(string key, string id, string url)
    {
        var link = new Hyperlink(new Run(Get(key))) { NavigateUri = new Uri(url), ToolTip = url };
        AutomationProperties.SetAutomationId(link, id);
        AutomationProperties.SetName(link, Get(key));
        link.RequestNavigate += (_, e) =>
        {
            e.Handled = true;
            try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
            catch (Exception error) when (error is System.ComponentModel.Win32Exception or InvalidOperationException or System.Security.SecurityException)
            { _notify(T("Nu am putut deschide browserul.", "Could not open the browser.", "Не удалось открыть браузер.")); }
        };
        var text = new TextBlock { TextWrapping = TextWrapping.Wrap, IsEnabled = !_preview };
        text.Inlines.Add(link);
        Add(text, 4);
    }

    private void Diagnostics()
    {
        Add(Ui.Text(Get("Diag_Log"), bold: true), 20);
        Note(T("eSemnBun nu scrie în jurnale PIN-uri, numele titularilor sau conținutul documentelor.",
            "eSemnBun does not log PINs, certificate holder names or document contents.",
            "eSemnBun не записывает в журналы PIN, имена владельцев сертификатов и содержимое документов."));
    }

    private void TokenChange()
    {
        TokenSettingsChanged?.Invoke();
        Save();
    }

    private void About()
    {
        var logo = Ui.Logo();
        logo.Width = logo.Height = 52;
        logo.Margin = new Thickness(0, 0, 16, 0);
        var version = typeof(SettingsPage).Assembly.GetName().Version;
        var product = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
            Children = { Ui.Text("eSemnBun", 20, bold: true), Ui.Text($"{version} · Windows {Architecture}", 13, Ui.Muted) }
        };
        Add(Ui.Card(Ui.Stack(new DockPanel { Children = { logo, product } },
            Ui.Text(Get("about_developer") + " · Nicolae Ghimbovschi", 14))));
        Add(Ui.Text(Get("about_legal_title"), bold: true), 20);
        Note(Get("about_disclaimer_body"));
        if (_preview) return;
        var links = new WrapPanel();
        void Link(string label, string path)
        {
            var prefix = LanguageCode == "en" ? "" : "/" + LanguageCode;
            var url = "https://esemnbun.md" + prefix + path;
            var button = Ui.Button(Get(label), () =>
            {
                try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
                catch (Exception error) when (error is System.ComponentModel.Win32Exception or
                    InvalidOperationException or System.Security.SecurityException)
                {
                    _notify(T("Nu am putut deschide browserul.", "Could not open the browser.", "Не удалось открыть браузер."));
                }
            });
            button.ToolTip = url;
            button.Margin = new Thickness(0, 0, 8, 8);
            links.Children.Add(button);
        }
        Link("about_terms", "/terms/");
        Link("about_privacy", "/privacy/");
        Add(links);
    }
}

/// <summary>Unpackaged eSemnBun uses the same sign-in argument and Run value as the desktop app.</summary>
internal static class StartupRegistration
{
    internal const string Argument = "--autostart";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "MoldSign";
    private static string Command => $"\"{typeof(MainWindow).Assembly.Location}\" {Argument}";

    internal enum Mode { Off, On, Managed, Conflict, Unavailable }

    private static Mode Entry(RegistryKey? key, Mode active)
    {
        var value = key?.GetValue(ValueName, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
        if (value == null) return Mode.Off;
        return value is string command && string.Equals(command, Command, StringComparison.OrdinalIgnoreCase)
            ? active : Mode.Conflict;
    }

    internal static Mode Read()
    {
        try
        {
            using var machine = Registry.LocalMachine.OpenSubKey(RunKey);
            var managed = Entry(machine, Mode.Managed);
            if (managed != Mode.Off) return managed;
            using var user = Registry.CurrentUser.OpenSubKey(RunKey);
            return Entry(user, Mode.On);
        }
        catch (Exception error) when (Unavailable(error)) { return Mode.Unavailable; }
    }

    // Called only by an explicit user click. Do not claim or remove a Run value
    // belonging to another copy, even if the other executable has the same name.
    internal static bool Set(bool enabled)
    {
        try
        {
            if (Read() is not (Mode.On or Mode.Off)) return false;
            using var user = enabled ? Registry.CurrentUser.CreateSubKey(RunKey)
                : Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            if (user == null) return !enabled;
            var existing = Entry(user, Mode.On);
            if (existing == Mode.Conflict) return false;
            if (enabled && existing == Mode.Off) user.SetValue(ValueName, Command, RegistryValueKind.String);
            else if (!enabled && existing == Mode.On) user.DeleteValue(ValueName, throwOnMissingValue: false);
            return Entry(user, Mode.On) == (enabled ? Mode.On : Mode.Off);
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private static bool Unavailable(Exception error) => error is IOException or UnauthorizedAccessException or
        System.Security.SecurityException or ArgumentException or NotSupportedException;
}
