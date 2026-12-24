using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Services;
using MoldSign.Desktop.Mcp;

namespace MoldSign.App.Views;

/// <summary>
/// Settings, "Local automation": the app's own MCP server. One folder, a switch, and a credential for each client that
/// the person can revoke. A new token is copied once and never shown.
/// </summary>
internal sealed class McpSettingsPanel : StackPanel
{
    private readonly AppServices _services = App.Current.Services;
    private readonly InfoBar _status = new() { IsClosable = true };
    private readonly StackPanel _content = new() { Spacing = 16 };
    private bool _adding;
    private bool _showing;

    internal McpSettingsPanel()
    {
        Spacing = 16;
        AutomationProperties.SetAutomationId(_status, "McpStatusMessage");
        Children.Add(_status);
        Children.Add(_content);
        Loaded += (_, _) => { _services.Mcp.Changed += OnChanged; Show(); };
        Unloaded += (_, _) => _services.Mcp.Changed -= OnChanged;
    }

    private void OnChanged() => DispatcherQueue.TryEnqueue(() => { if (!_adding) Show(); });

    private static TextBlock Text(string text, bool caption = false) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = caption ? (Style)Application.Current.Resources["MsCaptionTextStyle"] : null,
    };

    private static Button Button(string key, string automationId, Func<Task> action)
    {
        var button = new Button { Content = Loc.Get(key) };
        AutomationProperties.SetAutomationId(button, automationId);
        button.Click += async (_, _) => await action();
        return button;
    }

    private void Show()
    {
        var mcp = _services.Mcp;
        // Store pictures come from the demo, whose server never runs: they show an example instead.
        var sample = _services.IsDemo && DemoMode.ScreenshotCapture;
        var (status, enabled, folderPath, connected) = sample
            ? (AppMcpStatus.Running, true, @"C:\Users\Ion\Documents\PDF", [AppMcpClient.Issue("Codex").Client, AppMcpClient.Issue("Claude Code").Client])
            : (mcp.Status, mcp.Enabled, mcp.FolderPath ?? "", mcp.Clients);
        _showing = true;
        _content.Children.Clear();
        if (_services.IsDemo && !sample)
        {
            _content.Children.Add(Text(Loc.Get("demo_mcp_unavailable")));
            _showing = false;
            return;
        }
        if (!sample && !mcp.HasFolder)
        {
            var title = Text(Loc.Get("automation_mcp_folder"));
            title.FontWeight = FontWeights.SemiBold;
            _content.Children.Add(title);
            _content.Children.Add(Text(Loc.Get("automation_mcp_folder_hint")));
            _content.Children.Add(Button("store_choose_folder", "McpChooseFolder", ChooseFolderAsync));
            _content.Children.Add(Text(Loc.Get("automation_mcp_scope"), caption: true));
            _showing = false;
            return;
        }

        var enable = new ToggleSwitch
        {
            Header = Loc.Get("automation_mcp_enable"), IsOn = enabled, OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off"),
        };
        AutomationProperties.SetAutomationId(enable, "McpEnable");
        enable.Toggled += (_, _) => { if (!_showing && !sample) mcp.SetEnabled(enable.IsOn); };
        _content.Children.Add(enable);
        var state = Text(Loc.Get(status switch
        {
            AppMcpStatus.Running => "automation_mcp_running", AppMcpStatus.Starting => "automation_mcp_starting",
            AppMcpStatus.Unavailable => "automation_mcp_unavailable", _ => "automation_mcp_off",
        }), caption: true);
        AutomationProperties.SetAutomationId(state, "McpState");
        _content.Children.Add(state);
        if (status == AppMcpStatus.Unavailable) _content.Children.Add(Text(Loc.Get("automation_mcp_retry"), caption: true));
        if (status == AppMcpStatus.Running) _content.Children.Add(Code(AppMcpPreset.Endpoint, "McpEndpoint"));

        var folder = new StackPanel { Spacing = 8 };
        folder.Children.Add(Code(folderPath, "McpFolder"));
        var folderActions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        folderActions.Children.Add(Button("automation_mcp_replace_action", "McpChangeFolder", ChooseFolderAsync));
        folderActions.Children.Add(Button("automation_mcp_forget", "McpForgetFolder", ForgetFolderAsync));
        folder.Children.Add(folderActions);
        folder.Children.Add(Text(Loc.Get("automation_mcp_folder_hint"), caption: true));
        _content.Children.Add(folder);

        var clients = new StackPanel { Spacing = 8 };
        clients.Children.Add(new TextBlock { Text = Loc.Get("automation_mcp_clients"), Style = (Style)Application.Current.Resources["MsSectionHeaderTextStyle"] });
        foreach (var client in connected)
        {
            var row = new Grid { ColumnSpacing = 12, MinHeight = 40 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(new TextBlock { Text = client.Name, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
            var revoke = Button("automation_mcp_revoke", "McpRevoke", () => RevokeAsync(client));
            AutomationProperties.SetName(revoke, Loc.Format("automation_mcp_revoke_client", client.Name));
            Grid.SetColumn(revoke, 1);
            row.Children.Add(revoke);
            clients.Children.Add(row);
        }
        var full = connected.Count >= AppMcpService.MaxClients;
        var add = Button("automation_mcp_add", "McpAddClient", AddAsync);
        add.IsEnabled = !full && enabled;
        clients.Children.Add(add);
        clients.Children.Add(Text(Loc.Get(full ? "automation_mcp_limit" : "automation_mcp_add_hint"), caption: true));
        _content.Children.Add(clients);
        _content.Children.Add(Text(Loc.Get("automation_mcp_scope"), caption: true));
        if (_services.McpNotice is { } notice) _content.Children.Add(new InfoBar { Severity = InfoBarSeverity.Informational, IsOpen = true, IsClosable = false, Message = notice });
        _content.IsHitTestVisible = !sample;
        _showing = false;
    }

    private static TextBlock Code(string text, string automationId)
    {
        var block = new TextBlock { Text = text, FontFamily = new FontFamily("Consolas"), IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(block, automationId);
        return block;
    }

    private void Say(string message, InfoBarSeverity severity) => (_status.Severity, _status.Message, _status.IsOpen) = (severity, message, true);

    private async Task<bool> ConfirmAsync(string title, string? explanation, string action)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = title, Content = explanation is null ? null : Text(explanation),
            PrimaryButtonText = action, CloseButtonText = Loc.Get("Action_Cancel"), DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "McpConfirmation");
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    private async Task ChooseFolderAsync()
    {
        var mcp = _services.Mcp;
        if (mcp.HasFolder && !await ConfirmAsync(Loc.Get("automation_mcp_replace_question"), Loc.Get("automation_mcp_folder_warning"), Loc.Get("automation_mcp_replace_action"))) return;
        try
        {
            if (await WindowHelpers.PickFolderAsync(XamlRoot) is not { } path) return;
            await Task.Run(() => mcp.ChooseFolder(path));
            _status.IsOpen = false;
        }
        catch (Exception error)
        {
            AppLog.Error(error);
            Say(Loc.Get("automation_mcp_folder_error"), InfoBarSeverity.Warning);
        }
        Show();
    }

    private async Task ForgetFolderAsync()
    {
        if (!await ConfirmAsync(Loc.Get("automation_mcp_forget_question"), Loc.Get("automation_mcp_folder_warning"), Loc.Get("automation_mcp_forget_action"))) return;
        await Task.Run(_services.Mcp.ForgetFolder);
        Show();
    }

    private async Task RevokeAsync(AppMcpClient client)
    {
        if (!await ConfirmAsync(Loc.Format("automation_mcp_revoke_question", client.Name), null, Loc.Get("automation_mcp_revoke_action"))) return;
        await Task.Run(() => _services.Mcp.Revoke(client.Id));
        Show();
    }

    private async Task AddAsync()
    {
        var mcp = _services.Mcp;
        _adding = true;
        try
        {
            static string Title(AppMcpPreset preset) => preset == AppMcpPreset.Other ? Loc.Get("automation_mcp_other") : preset.Title;
            var picker = new ComboBox { Header = Loc.Get("automation_mcp_format"), HorizontalAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetAutomationId(picker, "McpClientApp");
            foreach (var preset in AppMcpPreset.All) picker.Items.Add(new ComboBoxItem { Content = Title(preset), Tag = preset });
            var name = new TextBox { Header = Loc.Get("automation_mcp_name"), MaxLength = AppMcpClient.MaxNameLength };
            AutomationProperties.SetAutomationId(name, "McpClientName");
            var invalid = Text("", caption: true);
            var setup = Text("");
            var destination = Code("", "McpDestination");
            var content = new StackPanel { Spacing = 12, Width = 420 };
            foreach (var element in new UIElement[] { picker, name, invalid, setup, destination, Text(Loc.Get("automation_mcp_secret"), caption: true) }) content.Children.Add(element);
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = Loc.Get("automation_mcp_add_title"),
                Content = new ScrollViewer { Content = content, MaxHeight = Math.Max(200, XamlRoot.Size.Height - 220) },
                PrimaryButtonText = Loc.Get("automation_mcp_create_copy"), CloseButtonText = Loc.Get("Action_Cancel"), DefaultButton = ContentDialogButton.Primary,
            };
            AutomationProperties.SetAutomationId(dialog, "McpAddDialog");
            AppMcpPreset Chosen() => (AppMcpPreset)((ComboBoxItem)picker.SelectedItem).Tag;
            void Check()
            {
                var usable = mcp.AvailableClientName(name.Text) is not null;
                dialog.IsPrimaryButtonEnabled = usable;
                invalid.Text = Loc.Get(usable || name.Text.Length == 0 ? "automation_mcp_name_hint" : "automation_mcp_invalid_name");
            }
            picker.SelectionChanged += (_, _) =>
            {
                var preset = Chosen();
                name.Text = mcp.SuggestedClientName(preset);
                setup.Text = preset.Destination is null ? Loc.Get("automation_mcp_manual_setup") : Loc.Format("automation_mcp_destination", preset.Format ?? "");
                destination.Text = preset.Destination ?? AppMcpPreset.Endpoint;
                Check();
            };
            name.TextChanged += (_, _) => Check();
            picker.SelectedIndex = 0;
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var selected = Chosen();
            try
            {
                var (client, token) = mcp.CreateClient(name.Text);
                if (!SecretClipboard.CopyForAMinute(selected.Snippet(token)))
                {
                    // Nobody has the token: a client that can never connect must not stay in the list.
                    mcp.Revoke(client.Id);
                    Say(Loc.Get("automation_mcp_create_error"), InfoBarSeverity.Warning);
                    return;
                }
                var manual = selected.Destination is null;
                _status.Title = Loc.Get(manual ? "automation_mcp_header_copied" : "automation_mcp_copied");
                Say(Loc.Get(manual ? "automation_mcp_manual_paste" : "automation_mcp_paste_hint"), InfoBarSeverity.Success);
            }
            catch (Exception error)
            {
                AppLog.Error(error);
                Say(Loc.Get("automation_mcp_create_error"), InfoBarSeverity.Warning);
            }
        }
        finally
        {
            _adding = false;
            Show();
        }
    }
}
