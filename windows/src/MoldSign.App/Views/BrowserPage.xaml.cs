using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Web.WebView2.Core;
using MoldSign.App.Services;
using MoldSign.Desktop;
using MoldSign.Core;
using Windows.System;

namespace MoldSign.App.Views;

public sealed partial class BrowserPage : Page
{
    private BrowserBookmarks? _bookmarks;
    private WebView2? _web;
    private bool _opening;
    private int _columns;
    private string _committedAddress = "";
    private AppServices Services => App.Current.Services;
    private static string T(string key) => Loc.Get(key);
    private Uri? CurrentAddress => WebHost.Visibility == Visibility.Visible
        ? BrowserBookmarks.ParseAddress(_web?.CoreWebView2?.Source) : null;

    public BrowserPage()
    {
        InitializeComponent();
        BookmarksHeading.Text = T("browser_bookmarks");
        Empty.Text = T("browser_bookmark_empty");
        Embedded.Text = T("browser_in_app");
        External.Text = T("browser_external");
        Destination.SelectedItem = Services.Settings.BrowserOpenExternal ? External : Embedded;
        Destination.SelectionChanged += (_, _) =>
        {
            if (Services.IsDemo) return;
            Services.Settings.BrowserOpenExternal = External.IsSelected;
            Services.Settings.Save();
            DrawTiles();
        };
        Address.PlaceholderText = T("browser_enter_address");
        Label(Go, "browser_go");
        Label(Address, "browser_address");
        Label(Bookmarks, "browser_bookmarks");
        Label(Home, "browser_home");
        Label(Back, "browser_back");
        Label(Forward, "browser_forward");
        Label(Reload, "browser_reload");
        if (Services.IsDemo)
        {
            // Keep the explanation in the launcher. No bookmark store, address entry or web view in the sandbox.
            Address.IsEnabled = Go.IsEnabled = Bookmarks.IsEnabled = false;
            Destination.Visibility = Visibility.Collapsed;
            BookmarksHeading.Text = T("demo_browser_title");
            Empty.Text = T("demo_browser_description");
            Empty.TextWrapping = TextWrapping.Wrap;
            Empty.Visibility = Visibility.Visible;
            return;
        }
        ServiceOff.Title = T("browser_service_off_title");
        StartService.Content = T("browser_start");
        HubLogin.Content = T("hub_cei_login");
        Loaded += (_, _) => { AppState.Current.WalletChanged += WalletForHub; Services.Phone.Changed += HubPhoneChanged; DrawTiles(); };
        Unloaded += (_, _) =>
        {
            AppState.Current.WalletChanged -= WalletForHub;
            Services.Phone.Changed -= HubPhoneChanged;
            CancelHub();
        };
        Loaded += (_, _) => { AppState.Current.PropertyChanged += OnStateChanged; ShowService(); };
        Unloaded += (_, _) => AppState.Current.PropertyChanged -= OnStateChanged;
        try
        {
            var file = Path.Combine(Path.GetDirectoryName(AppSettings.PreferencesPath)!, "browser-bookmarks.json");
            _bookmarks = new BrowserBookmarks(file);
            DrawTiles();
        }
        catch (Exception error) { Report(error); Bookmarks.IsEnabled = false; }
        Unloaded += (_, _) => CloseWeb();
    }

    private void OnStateChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AppState.BridgeStatus) or nameof(AppState.BridgeEnabled)) DispatcherQueue.TryEnqueue(ShowService);
    }

    /// <summary>Asked to run and still not serving: the reason (a busy port, a missing identity) in place of the general line.</summary>
    private void ShowService()
    {
        ServiceOff.IsOpen = !Services.IsDemo && !Services.Bridge.HasTls && !(_loadedHub != null && HasHub);
        var reason = Services.Settings.BridgeEnabled ? AppState.Current.BridgeStatus : "";
        ServiceOff.Message = string.IsNullOrEmpty(reason) ? T("browser_service_off_body") : reason;
    }

    private async void OnStartService(object sender, RoutedEventArgs e)
    {
        StartService.IsEnabled = false;
        try { await Services.SetBridgeEnabledAsync(true); }
        catch (Exception error) { Report(error); }
        finally { StartService.IsEnabled = true; ShowService(); }
    }

    private void CloseWeb()
    {
        CancelHub();
        _loadedHub = null;
        HubLogin.Visibility = Visibility.Collapsed;
        var web = _web;
        _web = null;
        WebHost.Children.Clear();
        web?.Close();
    }

    private static void Label(FrameworkElement element, string key)
    {
        AutomationProperties.SetName(element, T(key));
        ToolTipService.SetToolTip(element, T(key));
    }

    private void Report(Exception error)
    {
        AppLog.Error(error);
        ShowError(T("Error_Generic"));
    }

    private void ShowError(string text)
    {
        Notice.Message = text;
        Notice.IsOpen = true;
    }

    private void OnTileWidthChanged(object sender, SizeChangedEventArgs args)
    {
        if (_columns != Columns) DrawTiles();
    }

    private int Columns => Tiles.ActualWidth >= 440 ? 2 : 1;

    private void DrawTiles()
    {
        if (_bookmarks is null) return;
        _columns = Columns;
        Tiles.Children.Clear();
        Tiles.ColumnDefinitions.Clear();
        Tiles.RowDefinitions.Clear();
        for (int column = 0; column < _columns; column++) Tiles.ColumnDefinitions.Add(new ColumnDefinition());
        var items = _bookmarks.Items.ToList();
        if (!External.IsSelected && HasHub && !items.Any(item => item.Url == RomanianHub.LoginPage))
            items.Add(new BrowserBookmark("hub-mai", "HUB MAI", RomanianHub.LoginPage, "person"));
        for (int index = 0; index < items.Count; index++)
        {
            var mark = items[index];
            if (index % _columns == 0) Tiles.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var lines = new StackPanel();
            lines.Children.Add(new TextBlock { Text = mark.Title, TextTrimming = TextTrimming.CharacterEllipsis });
            lines.Children.Add(new TextBlock { Text = new Uri(mark.Url).Host, Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"] });
            var iconRow = Row();
            iconRow.Children.Add(Icon(mark.Icon, 30));
            iconRow.Children.Add(lines);
            var tile = new Button { Content = iconRow, MinHeight = 64, HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left, IsEnabled = !Services.IsDemo };
            AutomationProperties.SetName(tile, $"{mark.Title}, {new Uri(mark.Url).Host}");
            AutomationProperties.SetAutomationId(tile, $"BrowserTile_{mark.Id}");
            tile.Click += async (_, _) => await OpenAsync(mark.Url, External.IsSelected);
            Grid.SetRow(tile, index / _columns);
            Grid.SetColumn(tile, index % _columns);
            Tiles.Children.Add(tile);
        }
        Empty.Visibility = items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private static StackPanel Row() => new() { Orientation = Orientation.Horizontal, Spacing = 9, VerticalAlignment = VerticalAlignment.Center };

    private static string Glyph(string icon) => icon switch
    {
        "bookmark" => "\uE8A4", "document" => "\uE8A5", "person" => "\uE77B",
        "building" => "\uE80F", "star" => "\uE734", _ => "\uE774",
    };

    private static FrameworkElement Icon(string icon, int size)
    {
        if (BrowserBookmarks.IsSiteIcon(icon))
            return new Image { Source = new BitmapImage(new Uri($"ms-appx:///Assets/Browser/{icon}.png")),
                Width = size, Height = size, Stretch = Stretch.Uniform };
        return new FontIcon { Glyph = Glyph(icon), FontSize = size * .75, Width = size, Height = size };
    }

    private async void OnAddressKey(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter) return;
        e.Handled = true;
        await OpenAddressAsync();
    }

    private void OnFocusAddress(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        if (!Address.IsEnabled) return;
        args.Handled = true;
        Address.Focus(FocusState.Programmatic);
        Address.SelectAll();
    }

    private Task OpenAddressAsync() =>
        OpenAsync(Address.Text, WebHost.Visibility != Visibility.Visible && External.IsSelected);

    private async void OnGo(object sender, RoutedEventArgs e) => await OpenAddressAsync();

    private async Task OpenAsync(string input, bool external)
    {
        var uri = BrowserBookmarks.ParseAddress(input);
        if (uri is null) { ShowError(T("browser_invalid_address")); return; }
        if (_opening || Services.IsDemo) return;
        _opening = true;
        Notice.IsOpen = false;
        try
        {
            if (!Services.Bridge.HasTls && !(HasHub && RomanianHub.OffersLogin(uri.AbsoluteUri) && !external))
            {
                var prompt = Dialog("browser_start_service");
                prompt.PrimaryButtonText = T("browser_start_and_open");
                prompt.CloseButtonText = T("Action_Cancel");
                if (await prompt.ShowAsync() != ContentDialogResult.Primary || !IsLoaded) return;
                await Services.SetBridgeEnabledAsync(true);
                if (!IsLoaded) return;
                if (!Services.Bridge.HasTls) { ShowError(AppState.Current.BridgeStatus); return; }
            }
            if (external)
            {
                if (!await Windows.System.Launcher.LaunchUriAsync(uri)) ShowError(T("browser_load_error"));
                return;
            }
            if (_web is null)
            {
                var web = new WebView2();
                _web = web;
                WebHost.Children.Add(web);
                var directory = Path.Combine(Path.GetDirectoryName(AppSettings.PreferencesPath)!, "BrowserProfile");
                // Pages reach the bridge by its name even where the network does not resolve it.
                var options = new CoreWebView2EnvironmentOptions { AdditionalBrowserArguments = MoldSign.Core.BridgeProtocol.BrowserHostResolverArgument };
                var environment = await CoreWebView2Environment.CreateWithOptionsAsync(null, directory, options);
                if (web != _web || !IsLoaded) return;
                await web.EnsureCoreWebView2Async(environment);
                if (web != _web || !IsLoaded) return;
                var core = web.CoreWebView2;
                core.Settings.AreHostObjectsAllowed = false;
                core.Settings.IsWebMessageEnabled = false;
                core.NavigationStarting += (_, args) =>
                {
                    CancelHub();
                    _loadedHub = null;
                    HubLogin.Visibility = Visibility.Collapsed;
                    args.Cancel = BrowserBookmarks.ParseAddress(args.Uri) is null;
                };
                core.NewWindowRequested += (_, args) =>
                {
                    args.Handled = true;
                    if (args.IsUserInitiated && BrowserBookmarks.ParseAddress(args.Uri) is { } target) core.Navigate(target.AbsoluteUri);
                };
                core.DocumentTitleChanged += (_, _) => AutomationProperties.SetHelpText(Address, core.DocumentTitle);
                core.SourceChanged += (_, _) =>
                {
                    if (_loadedHub != core.Source) { CancelHub(); _loadedHub = null; HubLogin.Visibility = Visibility.Collapsed; }
                    UpdateLocation();
                };
                core.HistoryChanged += (_, _) => UpdateHistory();
                core.NavigationCompleted += (_, args) =>
                {
                    UpdateHistory();
                    _loadedHub = args.IsSuccess && RomanianHub.OffersLogin(core.Source) ? core.Source : null;
                    RefreshHub();
                    if (!args.IsSuccess && args.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled) ShowError(T("browser_load_error"));
                };
            }
            SetPageVisible(true);
            _committedAddress = Address.Text;
            _web.CoreWebView2.Navigate(uri.AbsoluteUri);
        }
        catch (Exception error)
        {
            AppLog.Error(error);
            if (_web is { CoreWebView2: null } failed)
            {
                WebHost.Children.Remove(failed);
                _web = null;
                failed.Close();
            }
            if (IsLoaded) ShowError(T("browser_load_error"));
        }
        finally { _opening = false; }
    }

    private void SetPageVisible(bool visible)
    {
        if (!visible) CloseWeb();
        var page = visible ? Visibility.Visible : Visibility.Collapsed;
        var home = visible ? Visibility.Collapsed : Visibility.Visible;
        Launcher.Visibility = home;
        Home.Visibility = WebHost.Visibility = page;
        Reload.IsEnabled = visible;
        if (!visible)
        {
            _committedAddress = Address.Text = "";
            AutomationProperties.SetHelpText(Address, "");
            Back.IsEnabled = Forward.IsEnabled = false;
        }
    }

    private void UpdateLocation()
    {
        if (_web?.CoreWebView2 is not { } core) return;
        var location = BrowserBookmarks.ParseAddress(core.Source)?.AbsoluteUri ?? "";
        if (Address.Text == _committedAddress) Address.Text = location;
        _committedAddress = location;
    }

    private void UpdateHistory()
    {
        if (_web?.CoreWebView2 is not { } core) return;
        Back.IsEnabled = core.CanGoBack;
        Forward.IsEnabled = core.CanGoForward;
    }

    private void OnBack(object sender, RoutedEventArgs e)
    {
        if (_web?.CanGoBack != true) return;
        Address.Text = _committedAddress;
        _web.GoBack();
    }
    private void OnForward(object sender, RoutedEventArgs e)
    {
        if (_web?.CanGoForward != true) return;
        Address.Text = _committedAddress;
        _web.GoForward();
    }
    private void OnReload(object sender, RoutedEventArgs e) => _web?.Reload();
    private void OnHome(object sender, RoutedEventArgs e)
    {
        Notice.IsOpen = false;
        SetPageVisible(false);
    }

    private ContentDialog Dialog(string key) => new()
    {
        XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = T(key), CloseButtonText = T("saved_close"),
    };

    private void OnBookmarks(object sender, RoutedEventArgs e)
    {
        if (_bookmarks is null) return;
        var flyout = new MenuFlyout();
        void Action(string key, string id, Func<Task> action)
        {
            var item = new MenuFlyoutItem { Text = T(key) };
            AutomationProperties.SetAutomationId(item, id);
            item.Click += async (_, _) => { try { await action(); } catch (Exception error) { Report(error); } };
            flyout.Items.Add(item);
        }
        var current = CurrentAddress;
        if (current is null)
            Action("browser_bookmark_add", "BrowserAdd", () => EditAsync(null));
        else if (_bookmarks.Find(current) is { } existing)
            Action("browser_edit_current", "BrowserEditCurrent", () => EditAsync(existing));
        else
            Action("browser_save_page", "BrowserSavePage", () => EditAsync(null, _web?.CoreWebView2.DocumentTitle, current));
        if (_bookmarks.Items.Count > 0) flyout.Items.Add(new MenuFlyoutSeparator());
        foreach (var mark in _bookmarks.Items)
        {
            var item = new MenuFlyoutItem { Text = mark.Title, IsEnabled = !Services.IsDemo };
            item.Icon = BrowserBookmarks.IsSiteIcon(mark.Icon)
                ? new BitmapIcon { UriSource = new Uri($"ms-appx:///Assets/Browser/{mark.Icon}.png"), ShowAsMonochrome = false }
                : new FontIcon { Glyph = Glyph(mark.Icon) };
            item.Click += async (_, _) => await OpenAsync(mark.Url, current is null && External.IsSelected);
            flyout.Items.Add(item);
        }
        flyout.Items.Add(new MenuFlyoutSeparator());
        Action("browser_bookmark_manage", "BrowserManage", ManageAsync);
        if (current is not null)
            Action("browser_home", "BrowserMenuHome", () => { SetPageVisible(false); return Task.CompletedTask; });
        flyout.ShowAt(Bookmarks);
    }

    private async Task ManageAsync()
    {
        while (IsLoaded && _bookmarks is not null)
        {
            var manager = Dialog("browser_bookmark_manage");
            manager.PrimaryButtonText = T("browser_bookmark_add");
            BrowserBookmark? selected = null;
            var list = new StackPanel { Spacing = 6 };
            if (_bookmarks.Items.Count == 0) list.Children.Add(new TextBlock { Text = T("browser_bookmark_empty") });
            foreach (var mark in _bookmarks.Items)
            {
                var line = Row();
                line.Children.Add(Icon(mark.Icon, 24));
                var labels = new StackPanel();
                labels.Children.Add(new TextBlock { Text = mark.Title });
                labels.Children.Add(new TextBlock { Text = new Uri(mark.Url).Host, Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"] });
                line.Children.Add(labels);
                line.Children.Add(new TextBlock { Text = T("ui_edit"), VerticalAlignment = VerticalAlignment.Center });
                var edit = new Button { Content = line, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left };
                AutomationProperties.SetAutomationId(edit, $"BrowserEdit_{mark.Id}");
                AutomationProperties.SetName(edit, $"{T("ui_edit")} {mark.Title}");
                edit.Click += (_, _) => { selected = mark; manager.Hide(); };
                list.Children.Add(edit);
            }
            manager.Content = new ScrollViewer { Content = list, MaxHeight = 370 };
            var result = await manager.ShowAsync();
            if (result != ContentDialogResult.Primary && selected is null) return;
            await EditAsync(selected);
        }
    }

    private async Task EditAsync(BrowserBookmark? existing, string? title = null, Uri? address = null)
    {
        if (_bookmarks is null) return;
        var editor = Dialog(existing is null ? "browser_bookmark_add" : "browser_bookmark_edit");
        editor.PrimaryButtonText = T("browser_bookmark_save");
        editor.CloseButtonText = T("Action_Cancel");
        if (existing is not null) editor.SecondaryButtonText = T("ui_remove");
        var name = new TextBox { Header = T("browser_bookmark_title"), Text = existing?.Title ?? (string.IsNullOrWhiteSpace(title) ? address?.Host ?? "" : title) };
        var url = new TextBox { Header = T("browser_address"), Text = existing?.Url ?? address?.AbsoluteUri ?? "" };
        AutomationProperties.SetAutomationId(name, "BookmarkTitle");
        AutomationProperties.SetAutomationId(url, "BookmarkAddress");
        var icons = new ComboBox { Header = T("browser_bookmark_icon") };
        var keys = BrowserBookmarks.PersonalIcons.ToList();
        if (existing is not null && BrowserBookmarks.IsSiteIcon(existing.Icon)) keys.Insert(0, existing.Icon);
        foreach (var key in keys)
        {
            var row = Row();
            row.Children.Add(Icon(key, 20));
            string label = BrowserBookmarks.IsSiteIcon(key) ? existing!.Title : T("browser_bookmark_icon_" + key);
            row.Children.Add(new TextBlock { Text = label });
            icons.Items.Add(new ComboBoxItem { Content = row, Tag = key });
        }
        icons.SelectedIndex = Math.Max(0, keys.IndexOf(existing?.Icon ?? "globe"));
        var error = new TextBlock { TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        var fields = new StackPanel { Spacing = 8 };
        fields.Children.Add(name); fields.Children.Add(url); fields.Children.Add(icons); fields.Children.Add(error);
        editor.Content = fields;
        editor.PrimaryButtonClick += (_, args) =>
        {
            var uri = BrowserBookmarks.ParseAddress(url.Text);
            string? problem = null;
            try
            {
                if (uri is null || string.IsNullOrWhiteSpace(name.Text)) problem = T("browser_bookmark_invalid");
                else if (!_bookmarks.Save(existing?.Id, name.Text, uri, (string)((ComboBoxItem)icons.SelectedItem).Tag))
                    problem = T("browser_bookmark_duplicate");
            }
            catch (Exception ex) { AppLog.Error(ex); problem = T("Error_Generic"); }
            if (problem is null) return;
            args.Cancel = true;
            error.Text = problem;
            error.Visibility = Visibility.Visible;
        };
        while (await editor.ShowAsync() == ContentDialogResult.Secondary && existing is not null)
        {
            var confirm = Dialog("browser_remove_bookmark");
            confirm.Content = $"{existing.Title}\n{T("browser_remove_confirm")}";
            confirm.PrimaryButtonText = T("ui_remove");
            confirm.CloseButtonText = T("Action_Cancel");
            if (await confirm.ShowAsync() != ContentDialogResult.Primary) continue;
            _bookmarks.Remove(existing.Id);
            break;
        }
        DrawTiles();
    }
}
