using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

public sealed partial class SettingsPage : Page
{
    /// <summary>The phones this computer signs through (spec/phone-signer.md): forget one, or connect another.</summary>
    private async void OnPhoneSettingsClick(object sender, RoutedEventArgs e)
    {
        var phone = App.Current.Services.Phone;
        var list = new StackPanel { Spacing = 8, Width = 400 };
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("phone_settings_title"), Content = list,
            CloseButtonText = Loc.Get("saved_close"), DefaultButton = ContentDialogButton.Close,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(dialog, "SettingsPhoneDialog");
        void Fill()
        {
            list.Children.Clear();
            dialog.PrimaryButtonText = Loc.Get(phone.Phones.Count == 0 ? "phone_connect_action" : "phone_menu_another");
            if (phone.Phones.Count == 0)
            {
                list.Children.Add(new TextBlock { Text = Loc.Get("phone_settings_none"), FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
                list.Children.Add(new TextBlock { Text = Loc.Get("phone_intro_body"), Style = (Style)Application.Current.Resources["MsCaptionTextStyle"], TextWrapping = TextWrapping.Wrap });
                return;
            }
            foreach (var paired in phone.Phones)
            {
                var row = new Grid { ColumnSpacing = 12, MinHeight = 44 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(new FontIcon { Glyph = "\uE8EA", FontSize = 20, VerticalAlignment = VerticalAlignment.Center });
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(new TextBlock { Text = paired.Name, TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock
                {
                    Text = Loc.Format("phone_settings_paired", paired.PairedAt.ToLocalTime().ToString("d", System.Globalization.CultureInfo.CurrentCulture)),
                    Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
                });
                Grid.SetColumn(text, 1);
                row.Children.Add(text);
                var forget = new Button { Content = new FontIcon { Glyph = "\uE74D", FontSize = 16 }, VerticalAlignment = VerticalAlignment.Center };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(forget, "SettingsPhoneForget");
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(forget, Loc.Format("phone_menu_forget", paired.Name));
                ToolTipService.SetToolTip(forget, Loc.Format("phone_menu_forget", paired.Name));
                forget.Click += (_, _) => { phone.Forget(paired); Fill(); };
                Grid.SetColumn(forget, 2);
                row.Children.Add(forget);
                list.Children.Add(row);
            }
        }
        Fill();
        // One ContentDialog at a time: the connection dialog opens after this one has closed.
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) await PhonePairingDialog.ShowAsync(this, phone);
    }

    private async void OnCardDetailsClick(object sender, RoutedEventArgs e)
    {
        var card = new CardPage { MaxHeight = 480 };
        var dialog = new ContentDialog {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("settings_card_reader"),
            Content = card, CloseButtonText = Loc.Get("saved_close")
        };
        // Only one ContentDialog can be open at a time. Close the card page before opening the chosen action.
        var connect = false;
        Func<FrameworkElement, Task>? tokenAction = null;
        CardPinChangeTarget? changePin = null;
        CardDetailsTarget? details = null;
        card.TokenActionRequested += action => { tokenAction = action; dialog.Hide(); };
        card.ConnectPhoneRequested += (_, _) => { connect = true; dialog.Hide(); };
        card.ChangePinRequested += (_, target) => { changePin = target; dialog.Hide(); };
        card.DetailsRequested += (_, target) => { details = target; dialog.Hide(); };
        await dialog.ShowAsync();
        if (tokenAction is not null) await tokenAction(this);
        else if (details is not null) await CardDetailsDialog.ShowAsync(this, details);
        else if (connect) await PhonePairingDialog.ShowAsync(this, App.Current.Services.Phone);
        else if (changePin is not null) await ChangePinDialog.ShowAsync(this, changePin);
    }

    private bool _loadingStartup;
    private bool _loadingPreferences = true;
    private string? _category;

    public SettingsPage()
    {
        InitializeComponent();
        SigningHeading.Text = Loc.Get("settings_signing");
        GeneralCategoryLabel.Text = Loc.Get("Settings_General");
        DevicesCategoryLabel.Text = Loc.Get("settings_card_reader");
        CardDetailsLabel.Text = Loc.Get("Settings_ConnectedDevices");
        CardsCategoryLabel.Text = Loc.Get("card_saved_identities_title");
        TokensCategoryLabel.Text = Loc.Get("Token_NativeTitle");
        TokensCategoryDetail.Text = Loc.Get("Token_SettingsDetail");
        TokenSupportHeading.Text = Loc.Get("Token_SupportSection");
        TokenPinHelpButton.Content = Loc.Get("Token_PinChangeHelpTitle");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(TokenPinHelpButton, Loc.Get("Token_PinChangeHelpTitle"));
        ToolTipService.SetToolTip(TokenPinHelpButton, Loc.Get("Token_PinChangeHelpSettingsDetail"));
        TokenClientsExpander.Header = Loc.Get("Token_InstalledClientsSection");
        DownloadSafeNetLabel.Text = Loc.Get("Token_DownloadSafeNet");
        DownloadCryptoMateLabel.Text = Loc.Get("Token_DownloadCryptoMate");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(DownloadSafeNet, DownloadSafeNetLabel.Text);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(DownloadCryptoMate, DownloadCryptoMateLabel.Text);
        PhoneSettingsLabel.Text = Loc.Get("phone_settings_title");
        // Fictional cards have no phone to sign on (PS-15).
        PhoneSettingsButton.Visibility = App.Current.Services.IsDemo ? Visibility.Collapsed : Visibility.Visible;
        StampCategoryLabel.Text = Loc.Get("settings_stamp");
        DiagnosticsCategoryLabel.Text = Loc.Get("Diag_Title");
        DiagnosticLogHeading.Text = Loc.Get("Diag_Log");
        DiagnosticDeviceHeading.Text = Loc.Get("settings_card_reader");
        DiagnosticLogToggle.Header = Loc.Get("Diag_Log");
        DiagnosticLogDetail.Text = Loc.Get("Diag_LogDetail");
        DiagnosticSaveLabel.Text = Loc.Get("Diag_Save");
        DiagnosticCopyLabel.Text = Loc.Get("Diag_Copy");
        DiagnosticDeleteLabel.Text = Loc.Get("Diag_Delete");
        DiagnosticEmpty.Text = Loc.Get("Diag_Empty");
        DeviceReportLabel.Text = Loc.Get("Diag_Probe");
        // A button whose content is an icon and a text has no name of its own for a screen reader.
        foreach (var (button, label) in new[] { (DiagnosticSaveButton, DiagnosticSaveLabel), (DiagnosticCopyButton, DiagnosticCopyLabel),
            (DiagnosticDeleteButton, DiagnosticDeleteLabel), (DeviceReportButton, DeviceReportLabel) })
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, label.Text);
        // Fictional cards have no device to read.
        DeviceReportButton.Visibility = App.Current.Services.IsDemo ? Visibility.Collapsed : Visibility.Visible;
        BrowserCategoryLabel.Text = Loc.Get("BridgeLabel/Text");
        AutomationCategoryLabel.Text = Loc.Get("automation_title");
        BrowserAdvanced.Header = Loc.Get("SignAdvanced/Header");
        AboutCategoryLabel.Text = Loc.Get("about_app_title");
        // WinUI's built-in state text follows the OS resources, which may differ from the app language.
        foreach (var toggle in new[] { RomanianIdToggle, DemoModeToggle, StartAtLoginToggle, ShowWindowAtLaunchToggle, ToastsToggle,
            OpenOnInsertionToggle, OpenOnReaderInsertionToggle, RememberPinToggle,
            BridgeToggle, LegacyClientToggle, NativeTokensToggle, SafeNetClientToggle, MpassSacToggle,
            CryptoMateClientToggle, DiagnosticLogToggle })
        {
            toggle.OnContent = Loc.Get("toggle_on");
            toggle.OffContent = Loc.Get("toggle_off");
        }
        ShowCategory(null);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(SettingsBack, Loc.Get("SettingsPageTitle/Text"));
        var settings = App.Current.Services.Settings;
        RomanianIdToggle.Header = Loc.Get("ro_feature_enabled");
        CardCountryPicker.Header = Loc.Get("card_country");
        ((ComboBoxItem)CardCountryPicker.Items[0]).Content = Loc.Get("card_country_md");
        ((ComboBoxItem)CardCountryPicker.Items[1]).Content = Loc.Get("card_country_ro");
        RomanianScope.Text = Loc.Get("ro_pdf_only");
        RefreshCardCountry();
        DemoModeToggle.Header = Loc.Get("demo_mode_title");
        DemoModeToggle.IsOn = App.Current.Services.IsDemo;
        DemoModeToggle.IsEnabled = DemoMode.PreviewScenario is null;
        DemoModeDescription.Text = Loc.Get("demo_mode_description");
        RememberPinToggle.IsEnabled = !App.Current.Services.IsDemo;
        ShowWindowAtLaunchToggle.Header = Loc.Get("Settings_ShowWindowAtLaunch");
        ShowWindowAtLaunchDetail.Text = Loc.Get("Settings_ShowWindowAtLaunchDetail");
        ShowWindowAtLaunchToggle.IsOn = settings.ShowWindowAtLaunch;
        DiagnosticLogToggle.IsOn = settings.DiagnosticLogEnabled;
        ToastsToggle.IsOn = settings.ReaderToasts;
        OpenOnInsertionToggle.IsOn = settings.OpenOnCardInsertion;
        OpenOnReaderInsertionToggle.IsOn = settings.OpenOnReaderInsertion;
        RememberPinToggle.IsOn = settings.RememberPin;
        LanguagePicker.SelectedIndex = settings.Language switch { "ro-RO" => 1, "en-US" => 2, "ru-RU" => 3, _ => 0 };
        ThemePicker.SelectedItem = ThemePicker.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == settings.Theme);
        NativeTokensToggle.Header = Loc.Get("Token_NativeTitle");
        NativeTokensToggle.IsOn = settings.NativeTokensEnabled && !App.Current.Services.IsDemo;
        NativeTokensToggle.IsEnabled = !App.Current.Services.IsDemo;
        NativeTokensDescription.Text = Loc.Get("Token_NativeDetail");
        SafeNetClientToggle.Header = Loc.Get("Token_SafenetClientTitle");
        SafeNetClientDescription.Text = Loc.Get("Token_SafenetClientDetail");
        CryptoMateClientToggle.Header = Loc.Get("Token_CryptoMateClientTitle");
        CryptoMateClientDescription.Text = Loc.Get("Token_CryptoMateClientDetail");
        UpdateTokenClientToggles();
        LegacyClientToggle.Header = Loc.Get("Legacy_ClientTitle");
        LegacyClientDescription.Text = Loc.Get("Legacy_ClientDescription");
        LegacyClientToggle.IsOn = settings.LegacyDesktopClientEnabled && !StartupRegistration.IsPackaged;
        LegacyClientToggle.Visibility = StartupRegistration.IsPackaged ? Visibility.Collapsed : Visibility.Visible;
        LegacyClientDescription.Visibility = LegacyClientToggle.Visibility;
        CheckUpdatesButton.Content = Loc.Get("Update_Check");
        CheckUpdatesButton.Visibility = App.Current.Services.Updates.Available ? Visibility.Visible : Visibility.Collapsed;
        _loadingPreferences = false;
        Loaded += async (_, _) => ShowStartup(await StartupRegistration.GetAsync());
        AllowedSitesText.Text = Loc.Format("Settings_AllowedSites", BridgeOriginPolicy.Default.Patterns.Count);
        VersionText.Text = $"{AppInfo.ProductName} {typeof(App).Assembly.GetName().Version} · .NET {Environment.Version}";
        AboutLegalTitle.Text = Loc.Get("about_legal_title");
        AboutDisclaimerBody.Text = Loc.Get("about_disclaimer_body");
        var language = App.Current.Services.Settings.Language;
        if (string.IsNullOrEmpty(language)) language = System.Globalization.CultureInfo.CurrentUICulture.Name;
        var legalBase = "https://esemnbun.md" + (language.StartsWith("ro") ? "/ro" : language.StartsWith("ru") ? "/ru" : "");
        AboutTermsLink.Content = Loc.Get("about_terms");
        AboutTermsLink.NavigateUri = new Uri(legalBase + "/terms/");
        AboutPrivacyLink.Content = Loc.Get("about_privacy");
        AboutPrivacyLink.NavigateUri = new Uri(legalBase + "/privacy/");
        AboutDisclaimerLink.Content = Loc.Get("about_disclaimer");
        AboutDisclaimerLink.NavigateUri = new Uri(legalBase + "/terms/");
        AboutDeveloper.Text = $"{Loc.Get("about_developer")}: Nicolae Ghimbovschi";
        ResolveBridgeButton.Content = Loc.Get("Bridge_Resolve");
        BridgeNameNotice.Title = Loc.Get("BridgeName_Blocked");
        BridgeNameExplanation.Text = Loc.Get("BridgeName_Explanation");
        BridgeNameFixRouter.Text = Loc.Get("BridgeName_FixRouter");
        BridgeNameFixHosts.Text = Loc.Get("BridgeName_FixHosts");
        BridgeNameLine.Text = BridgeNameCheck.HostsLine;
        BridgeNameFixBrowser.Text = Loc.Get("BridgeName_FixBrowser");
        BridgeNameCopyButton.Content = Loc.Get("BridgeName_CopyLine");
        BridgeNameCheckButton.Content = Loc.Get("BridgeName_CheckAgain");
        ShowRequestedCategory();
    }

    /// <summary>A category to open instead of the list when the page is shown next ("browser" from the tray).</summary>
    public static string? RequestedCategory { get; set; }

    internal void ShowSavedTokenPins()
    {
        if (_category != "tokens") ShowCategory("tokens");
        SettingsScroll.UpdateLayout();
        TokenPinsHost.StartBringIntoView(new BringIntoViewOptions { AnimationDesired = false });
    }

    private async void OnTokenPinHelpClick(object sender, RoutedEventArgs e)
    {
        if (await TokenPinHelpDialog.ShowAsync(this)) ShowSavedTokenPins();
    }

    public void ShowRequestedCategory()
    {
        if (RequestedCategory is not { } requested) return;
        RequestedCategory = null;
        ShowCategory(requested);
    }

    private void OnBridgeNameCopyClick(object sender, RoutedEventArgs e)
    {
        var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
        data.SetText(BridgeNameCheck.HostsLine);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
    }

    private async void OnBridgeNameCheckClick(object sender, RoutedEventArgs e)
    {
        BridgeNameCheckButton.IsEnabled = false;
        try { await App.Current.Services.CheckBridgeNameAsync(); }
        finally { BridgeNameCheckButton.IsEnabled = true; }
    }


    private async void OnCheckUpdatesClick(object sender, RoutedEventArgs e)
    {
        CheckUpdatesButton.IsEnabled = false;
        try { UpdateStatus.Text = await App.Current.Services.Updates.CheckAsync(automatic: false) ?? ""; }
        finally { CheckUpdatesButton.IsEnabled = true; }
    }

    private void UpdateTokenClientToggles()
    {
        var settings = App.Current.Services.Settings;
        var enabled = !App.Current.Services.IsDemo;
        SafeNetClientToggle.IsEnabled = enabled;
        CryptoMateClientToggle.IsEnabled = enabled;
        SafeNetClientToggle.IsOn = enabled && settings.SafeNetClientEnabled;
        MpassSacToggle.Header = Loc.Get("Token_MpassSacTitle");
        MpassSacDescription.Text = Loc.Get("Token_MpassSacDetail");
        MpassSacToggle.IsEnabled = enabled;
        MpassSacToggle.IsOn = settings.NativeSafeNetMpass;
        CryptoMateClientToggle.IsOn = enabled && settings.CryptoMateClientEnabled;
    }

    private bool _changingCountry;

    private void RefreshCardCountry()
    {
        var services = App.Current.Services;
        var settings = services.Settings;
        RomanianIdToggle.IsEnabled = CardCountryPicker.IsEnabled = !services.IsDemo && !services.IsOperationActive;
        RomanianIdToggle.IsOn = settings.RomanianIdEnabled;
        CardCountryPicker.Visibility = settings.RomanianIdEnabled ? Visibility.Visible : Visibility.Collapsed;
        CardCountryPicker.SelectedIndex = settings.UsesRomanianCEI ? 1 : 0;
        RomanianScope.Visibility = settings.UsesRomanianCEI ? Visibility.Visible : Visibility.Collapsed;
        BridgeToggle.IsEnabled = !settings.UsesRomanianCEI;
        CardDetailsButton.IsEnabled = !settings.UsesRomanianCEI;
        PhoneSettingsButton.IsEnabled = !settings.UsesRomanianCEI;
    }

    private async void OnCardCountryChanged(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences || _changingCountry) return;
        _changingCountry = true;
        RomanianIdToggle.IsEnabled = CardCountryPicker.IsEnabled = false;
        try
        {
            await App.Current.Services.SetCardCountryAsync(RomanianIdToggle.IsOn, CardCountryPicker.SelectedIndex == 1 ? "RO" : "MD");
        }
        finally
        {
            RefreshCardCountry();
            _changingCountry = false;
        }
    }

    private void OnNativeTokensToggled(object sender, RoutedEventArgs e)
    {
        if (!_loadingPreferences) App.Current.Services.SetNativeTokens(NativeTokensToggle.IsOn);
    }

    private void OnSafeNetClientToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        App.Current.Services.SetSafeNetClient(SafeNetClientToggle.IsOn);
    }

    private void OnMpassSacToggled(object sender, RoutedEventArgs e)
    {
        if (!_loadingPreferences) App.Current.Services.SetSafeNetMpass(MpassSacToggle.IsOn);
    }

    private void OnCryptoMateClientToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        App.Current.Services.SetCryptoMateClient(CryptoMateClientToggle.IsOn);
    }

    private void OnLegacyClientToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences || StartupRegistration.IsPackaged) return;
        var services = App.Current.Services;
        services.Settings.LegacyDesktopClientEnabled = LegacyClientToggle.IsOn;
        services.Settings.Save();
        services.Bridge.AllowsLegacyDesktopClient = LegacyClientToggle.IsOn;
    }

    /// <summary>Save, copy and delete are offered while there is a log; else the page says that it is empty.</summary>
    private void ShowDiagnostics(string status = "")
    {
        var has = App.Current.Services.Diagnostics.HasContent;
        DiagnosticLogActions.Visibility = has ? Visibility.Visible : Visibility.Collapsed;
        DiagnosticEmpty.Visibility = has ? Visibility.Collapsed : Visibility.Visible;
        DiagnosticStatus.Text = status;
        DiagnosticStatus.Visibility = status.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    private void OnDiagnosticLogToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        var services = App.Current.Services;
        // A file that cannot be written leaves the log off.
        var enabled = services.Diagnostics.SetEnabled(DiagnosticLogToggle.IsOn) && DiagnosticLogToggle.IsOn;
        services.Settings.DiagnosticLogEnabled = enabled;
        services.Settings.Save();
        if (enabled != DiagnosticLogToggle.IsOn)
        {
            _loadingPreferences = true;
            DiagnosticLogToggle.IsOn = enabled;
            _loadingPreferences = false;
        }
        ShowDiagnostics();
    }

    private async void OnDiagnosticSaveClick(object sender, RoutedEventArgs e)
    {
        var content = App.Current.Services.Diagnostics.Read();
        if (content.Length == 0) { ShowDiagnostics(); return; }
        DiagnosticSaveButton.IsEnabled = false;
        var status = "";
        try { await WindowHelpers.SaveFileAsync(XamlRoot, AppDiagnostics.FileName, content); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
        {
            AppLog.Error(error);
            status = Loc.Get("Diag_SaveFailed");
        }
        finally { DiagnosticSaveButton.IsEnabled = true; }
        ShowDiagnostics(status);
    }

    private void OnDiagnosticCopyClick(object sender, RoutedEventArgs e)
    {
        var content = App.Current.Services.Diagnostics.Read();
        if (content.Length > 0)
        {
            var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
            data.SetText(System.Text.Encoding.UTF8.GetString(content));
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
        }
        ShowDiagnostics();
    }

    private void OnDiagnosticDeleteClick(object sender, RoutedEventArgs e)
    {
        var services = App.Current.Services;
        services.Diagnostics.Delete(services.Settings.DiagnosticLogEnabled);
        ShowDiagnostics();
    }

    private async void OnDeviceReportClick(object sender, RoutedEventArgs e)
    {
        DeviceReportButton.IsEnabled = false;
        try { await DeviceReportDialog.ShowAsync(this); }
        finally { DeviceReportButton.IsEnabled = true; }
    }

    public AppState State => AppState.Current;

    private async void OnCategoryClick(object sender, RoutedEventArgs e)
    {
        var category = (sender as Button)?.Tag as string;
        if (category == "about") await ShowDetailsAsync(AboutContent, AboutCategoryLabel.Text, "SettingsAboutDialog");
        else ShowCategory(category);
    }

    private async Task ShowDetailsAsync(FrameworkElement content, string title, string automationId)
    {
        // Focused tasks return to the same Settings position when dismissed.
        var index = SectionHost.Children.IndexOf(content);
        SectionHost.Children.Remove(content);
        content.Visibility = Visibility.Visible;
        var previousWidth = content.Width;
        if (content == AboutContent) content.Width = Math.Max(200, Math.Min(480, XamlRoot.Size.Width - 96));
        var scroll = new ScrollViewer {
            Width = content.Width,
            Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, HorizontalScrollMode = ScrollMode.Disabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            MaxHeight = Math.Max(200, XamlRoot.Size.Height - 220)
        };
        var dialog = new ContentDialog {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = title, Content = scroll, CloseButtonText = Loc.Get("saved_close")
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(dialog, automationId);
        try { await dialog.ShowAsync(); }
        finally
        {
            scroll.Content = null;
            content.Width = previousWidth;
            content.Visibility = Visibility.Collapsed;
            SectionHost.Children.Insert(index, content);
        }
    }
    private void OnSettingsBack(object sender, RoutedEventArgs e) =>
        ShowCategory(_category is "tokens" or "cards" ? "devices" : null);

    /// <summary>A page filled in code is made when it is opened and dropped when it is left.</summary>
    private static void Fill(FrameworkElement section, Panel host, bool shown, Func<UIElement> create)
    {
        host.Children.Clear();
        if (shown) host.Children.Add(create());
        section.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ShowCategory(string? category)
    {
        _category = category;
        SettingsRows.Visibility = category is null ? Visibility.Visible : Visibility.Collapsed;
        DemoCard.Visibility = DemoMode.ScreenshotCapture ? Visibility.Collapsed : SettingsRows.Visibility;
        SettingsBack.Visibility = category is null ? Visibility.Collapsed : Visibility.Visible;
        GeneralSection.Visibility = category == "general" ? Visibility.Visible : Visibility.Collapsed;
        DevicesSection.Visibility = category == "devices" ? Visibility.Visible : Visibility.Collapsed;
        Fill(CardsSection, CardsHost, category == "cards", () => new SavedCardsPanel());
        Fill(TokensSection, TokenPinsHost, category == "tokens", () => new SavedCardsPanel(tokensOnly: true));
        Fill(StampSection, StampSection, category == "stamp", () => new StampSettingsPanel());
        Fill(AutomationSection, AutomationSection, category == "automation", () => new McpSettingsPanel());
        BrowserSection.Visibility = category == "browser" ? Visibility.Visible : Visibility.Collapsed;
        DiagnosticsSection.Visibility = category == "diagnostics" ? Visibility.Visible : Visibility.Collapsed;
        if (category == "diagnostics") ShowDiagnostics();
        AboutContent.Visibility = category == "about" ? Visibility.Visible : Visibility.Collapsed;
        CategoryTitle.Text = category switch {
            "general" => GeneralCategoryLabel.Text, "devices" => DevicesCategoryLabel.Text,
            "cards" => CardsCategoryLabel.Text, "tokens" => TokensCategoryLabel.Text, "stamp" => StampCategoryLabel.Text,
            "browser" => BrowserCategoryLabel.Text, "automation" => Loc.Get("automation_mcp_title"),
            "diagnostics" => DiagnosticsCategoryLabel.Text,
            "about" => AboutCategoryLabel.Text, _ => Loc.Get("SettingsPageTitle/Text")
        };
        SettingsScroll.UpdateLayout();
        // The selected row is now hidden. Move focus out of that scroll content before
        // resetting its offset, so WinUI does not bring the old focused row back into view.
        if (category is not null) SettingsBack.Focus(FocusState.Programmatic);
        SettingsScroll.ChangeView(null, 0, null, disableAnimation: true);
    }

    private async void OnDemoModeToggled(object sender, RoutedEventArgs args)
    {
        if (_loadingPreferences) return;
        var enabled = DemoModeToggle.IsOn;
        if (enabled)
        {
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("demo_enable_title"), Content = Loc.Get("demo_mode_confirm"),
                PrimaryButtonText = Loc.Get("demo_mode_enable"), CloseButtonText = Loc.Get("Action_Cancel"),
                DefaultButton = ContentDialogButton.Close,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(dialog, "DemoModeConfirmation");
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) { RestoreDemoToggle(); return; }
        }
        try
        {
            if (!await App.Current.SetDemoModeAsync(enabled))
            {
                DemoModeStatus.Text = Loc.Get("demo_switch_busy"); RestoreDemoToggle();
            }
        }
        catch (Exception error) { AppLog.Error(error); DemoModeStatus.Text = Loc.Get("Error_Generic"); RestoreDemoToggle(); }
    }
    private void RestoreDemoToggle()
    {
        _loadingPreferences = true;
        DemoModeToggle.IsOn = App.Current.Services.IsDemo;
        _loadingPreferences = false;
    }

    private async void OnBridgeToggled(object sender, RoutedEventArgs e)
    {
        if (BridgeToggle.IsOn == State.BridgeEnabled) return; // echo of the OneWay binding
        await App.Current.Services.SetBridgeEnabledAsync(BridgeToggle.IsOn);
    }

    private async void OnResolveBridgeClick(object sender, RoutedEventArgs e)
    {
        if (App.Current.Services.IsDemo || XamlRoot is null) return;
        ResolveBridgeButton.IsEnabled = false;
        try
        {
            var owners = await PortConflictProcesses.FindAsync();
            if (owners.Count == 0)
            {
                await App.Current.Services.SetBridgeEnabledAsync(true);
                return;
            }
            var vendorOwners = owners.Where(PortConflictProcesses.IsVendor).ToArray();
            if (vendorOwners.Length == 0) { State.BridgeStatus = Loc.Get("Bridge_ResolveNone"); return; }
            var details = string.Join("\n", vendorOwners.Select(owner => $"{owner.Path} (PID {owner.Id})"));
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("Bridge_ResolveTitle"),
                Content = new TextBlock { Text = $"{Loc.Get("Bridge_ResolveBody")}\n\n{details}", TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
                PrimaryButtonText = Loc.Get("Bridge_CloseAndRetry"), CloseButtonText = Loc.Get("Action_Cancel"),
                DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            if (!await PortConflictProcesses.StopAsync(vendorOwners)) { State.BridgeStatus = Loc.Get("Bridge_ResolveFailed"); return; }
            await App.Current.Services.SetBridgeEnabledAsync(true);
        }
        catch (Exception error) { AppLog.Error(error); State.BridgeStatus = Loc.Get("Bridge_ResolveFailed"); }
        finally { ResolveBridgeButton.IsEnabled = true; }
    }

    private async void OnImportIdentityClick(object sender, RoutedEventArgs e)
    {
        try
        {
            if (XamlRoot is null) return;
            var paths = await WindowHelpers.PickFilesAsync(XamlRoot, ".p12", ".pfx");
            if (paths.Count > 0) await App.Current.Services.ImportBridgeIdentityAsync(paths[0]);
        }
        catch (Exception error)
        {
            AppLog.Error(error);
            State.BridgeStatus = Loc.Format("Error_FileSelection", error.Message);
        }
    }

    private async void OnStartAtLoginToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingStartup || _loadingPreferences || App.Current.Services.IsDemo) return;
        var mode = await StartupRegistration.SetAsync(StartAtLoginToggle.IsOn);
        var settings = App.Current.Services.Settings;
        settings.StartAtLogin = mode is StartupMode.On or StartupMode.Managed or StartupMode.PolicyOn;
        settings.Save();
        ShowStartup(mode);
    }

    private void ShowStartup(StartupMode mode)
    {
        _loadingStartup = true;
        StartAtLoginToggle.IsOn = mode is StartupMode.On or StartupMode.Managed or StartupMode.PolicyOn;
        StartAtLoginToggle.IsEnabled = mode is StartupMode.On or StartupMode.Off;
        _loadingStartup = false;
        StartAtLoginNote.Text = mode switch
        {
            StartupMode.Managed => Loc.Get("Settings_StartupManaged"),
            StartupMode.PolicyOn or StartupMode.PolicyOff => Loc.Get("Settings_StartupPolicy"),
            StartupMode.DisabledByUser => Loc.Get("Settings_StartupDisabledByUser"),
            _ => "",
        };
        StartAtLoginNote.Visibility = StartAtLoginNote.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnShowWindowAtLaunchToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        var settings = App.Current.Services.Settings;
        settings.ShowWindowAtLaunch = ShowWindowAtLaunchToggle.IsOn;
        settings.Save();
    }

    private void OnToastsToggled(object sender, RoutedEventArgs e)
    {
        var settings = App.Current.Services.Settings;
        if (settings.ReaderToasts == ToastsToggle.IsOn) return;
        settings.ReaderToasts = ToastsToggle.IsOn;
        settings.Save();
    }
    private async void OnOpenOnInsertionToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        App.Current.Services.Settings.OpenOnCardInsertion = OpenOnInsertionToggle.IsOn;
        App.Current.Services.Settings.Save();
        await ConfigureInsertionHelperAsync();
    }

    private async void OnOpenOnReaderInsertionToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences) return;
        App.Current.Services.Settings.OpenOnReaderInsertion = OpenOnReaderInsertionToggle.IsOn;
        App.Current.Services.Settings.Save();
        await ConfigureInsertionHelperAsync();
    }

    private async Task ConfigureInsertionHelperAsync()
    {
        try { InsertionHelperStatus.Text = await InsertionHelperRegistration.ConfigureAsync(App.Current.Services.Settings); }
        catch (Exception error) { AppLog.Error(error); InsertionHelperStatus.Text = Loc.Get("Error_Generic"); }
    }

    private void OnLanguageChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loadingPreferences || LanguagePicker.SelectedItem is not ComboBoxItem item) return;
        App.Current.Services.Settings.Language = item.Tag as string ?? "";
        App.Current.Services.Settings.Save();
        DispatcherQueue.TryEnqueue(() => App.Current.ApplyLanguage());
    }

    private void OnThemeChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loadingPreferences || ThemePicker.SelectedItem is not ComboBoxItem item) return;
        App.Current.Services.Settings.Theme = (string)item.Tag;
        App.Current.Services.Settings.Save();
        App.Current.ApplyTheme();
    }

    private void OnRememberPinToggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPreferences || App.Current.Services.IsDemo) return;
        App.Current.Services.Settings.RememberPin = RememberPinToggle.IsOn;
        App.Current.Services.Settings.Save();
    }
}
