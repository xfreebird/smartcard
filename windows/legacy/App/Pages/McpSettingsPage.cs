using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using MoldSign.Desktop.Mcp;
using Forms = System.Windows.Forms;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Manage the local PDF folder, listener and independently revocable clients.</summary>
internal static class McpSettingsPage
{
    internal static void Show(Window owner, AppMcpService service)
    {
        var window = Dialog(owner, "automation_mcp_title", "McpSettingsDialog");
        var content = new StackPanel();
        var notice = Ui.Text("", 13);
        AutomationProperties.SetAutomationId(notice, "McpStatusMessage");
        notice.Visibility = Visibility.Collapsed;
        var close = Button("saved_close", "McpClose", window.Close);
        close.IsCancel = true;
        window.Content = Layout(Ui.Stack(notice, content), close);
        var changing = false;

        void Message(string? text, bool error = true)
        {
            notice.Foreground = error ? Ui.Danger : Ui.Success;
            notice.Text = text ?? "";
            notice.Visibility = text == null ? Visibility.Collapsed : Visibility.Visible;
            if (text != null) notice.BringIntoView();
        }

        async Task Change(Action action)
        {
            if (changing) return;
            changing = true;
            content.IsEnabled = false;
            Message(null);
            try { await Task.Run(action); }
            catch (Exception) { Message(Get("automation_mcp_folder_error")); }
            finally
            {
                changing = false;
                content.IsEnabled = true;
                if (window.IsVisible) Refresh();
            }
        }

        bool Confirm(string question, bool folder = false) =>
            MessageBox.Show(window, folder ? question + "\n\n" + Get("automation_mcp_folder_warning") : question,
                Get("automation_mcp_title"), MessageBoxButton.YesNo, MessageBoxImage.Question,
                MessageBoxResult.No) == MessageBoxResult.Yes;

        async void ChooseFolder()
        {
            if (service.HasFolder && !Confirm(Get("automation_mcp_replace_question"), folder: true)) return;
            try
            {
                using var picker = new Forms.FolderBrowserDialog
                {
                    Description = Get("automation_mcp_folder"), ShowNewFolderButton = true,
                    SelectedPath = service.FolderPath ?? ""
                };
                if (picker.ShowDialog(new Owner(window)) != Forms.DialogResult.OK) return;
                var path = picker.SelectedPath;
                await Change(() => service.ChooseFolder(path));
            }
            catch (Exception) { Message(Get("automation_mcp_folder_error")); }
        }

        void AddClient()
        {
            var setup = ChooseClient(window, service);
            if (setup == null) return;
            AppMcpClient? issued = null;
            try
            {
                var (client, token) = service.CreateClient(setup.Value.Name);
                issued = client;
                var preset = setup.Value.Preset;
                // Do not hand out a bearer for a loopback port another program may hold.
                if (service.Status != AppMcpStatus.Running || !Secret.Copy(owner, preset.Snippet(token)))
                {
                    service.Revoke(client.Id);
                    Message(Get("automation_mcp_create_error"));
                    return;
                }
                var manual = preset.Destination == null;
                Message(Get(manual ? "automation_mcp_header_copied" : "automation_mcp_copied") + "\n" +
                    Get(manual ? "automation_mcp_manual_paste" : "automation_mcp_paste_hint"), error: false);
            }
            catch (Exception)
            {
                // A failed handoff must never leave behind an inaccessible credential.
                if (issued != null) service.Revoke(issued.Id);
                Message(Get("automation_mcp_create_error"));
            }
        }

        void Refresh()
        {
            content.Children.Clear();
            var hasFolder = service.HasFolder;
            var folder = service.FolderPath;
            var enabled = service.Enabled;
            var status = service.Status;
            var cards = new StackPanel();
            void Add(UIElement child)
            {
                var card = Ui.Card(child);
                if (cards.Children.Count != 0) card.Margin = new Thickness(0, 12, 0, 0);
                cards.Children.Add(card);
            }
            if (hasFolder)
            {
                var enable = new CheckBox
                {
                    Content = Ui.Text(Get("automation_mcp_enable"), bold: true),
                    IsChecked = enabled, IsEnabled = enabled || folder != null,
                    VerticalContentAlignment = VerticalAlignment.Center, Padding = new Thickness(6, 0, 0, 0)
                };
                AutomationProperties.SetAutomationId(enable, "McpEnable");
                AutomationProperties.SetName(enable, Get("automation_mcp_enable"));
                enable.Click += async (_, _) =>
                {
                    var requested = enable.IsChecked == true;
                    await Change(() => service.SetEnabled(requested));
                    if (requested && !service.Enabled) Message(Get("automation_mcp_unavailable"));
                };
                var state = Ui.Text(Get(status switch
                {
                    AppMcpStatus.Running => "automation_mcp_running",
                    AppMcpStatus.Starting => "automation_mcp_starting",
                    AppMcpStatus.Unavailable => "automation_mcp_unavailable",
                    _ => "automation_mcp_off"
                }), 13, status == AppMcpStatus.Running ? Ui.Success : Ui.Muted);
                AutomationProperties.SetAutomationId(state, "McpState");
                var server = Ui.Stack(Ui.Row(enable, state));
                if (status == AppMcpStatus.Running) server.Children.Add(Code(AppMcpPreset.Endpoint, "McpEndpoint"));
                if (status == AppMcpStatus.Unavailable && folder != null)
                    server.Children.Add(Ui.Text(Get("automation_mcp_retry"), 13, Ui.Warning));
                Add(server);
            }
            var actions = new WrapPanel();
            var choose = hasFolder
                ? Button("automation_mcp_replace_action", "McpChangeFolder", ChooseFolder)
                : Button("store_choose_folder", "McpChooseFolder", ChooseFolder, primary: true);
            choose.Margin = new Thickness(0, 0, 8, 4);
            actions.Children.Add(choose);
            if (hasFolder)
                actions.Children.Add(Button("automation_mcp_forget", "McpForgetFolder", async () =>
                {
                    if (Confirm(Get("automation_mcp_forget_question"), folder: true)) await Change(service.ForgetFolder);
                }));
            var location = folder == null
                ? Ui.Text(Get(hasFolder ? "automation_mcp_folder_error" : "automation_mcp_folder"),
                    15, hasFolder ? Ui.Warning : Ui.Ink, bold: true)
                : (FrameworkElement)Code(CardDetailsView.Display(folder), "McpFolder");
            Add(Ui.Stack(location, Ui.Text(Get("automation_mcp_folder_hint"), 13, Ui.Muted), actions));
            if (hasFolder)
            {
                var clients = service.Clients;
                var full = clients.Count >= AppMcpService.MaxClients;
                var add = Button("automation_mcp_add", "McpAddClient", AddClient, primary: true);
                add.IsEnabled = !full && enabled && status == AppMcpStatus.Running && folder != null;
                var rows = Ui.Stack(Ui.Row(Ui.Text(Get("automation_mcp_clients"), 15, bold: true), add),
                    Ui.Text(Get(full ? "automation_mcp_limit" : "automation_mcp_add_hint"), 13, Ui.Muted));
                foreach (var client in clients)
                {
                    var name = Ui.Text("");
                    name.Text = client.Name;
                    var revoke = Button("automation_mcp_revoke", "McpRevoke", async () =>
                    {
                        if (Confirm(Format("automation_mcp_revoke_question", client.Name)))
                            await Change(() => service.Revoke(client.Id));
                    });
                    AutomationProperties.SetName(revoke, Format("automation_mcp_revoke_client", client.Name));
                    var row = Ui.Row(name, revoke);
                    row.Margin = new Thickness(0, 8, 0, 0);
                    rows.Children.Add(row);
                }
                Add(rows);
            }
            content.Children.Add(Ui.Stack(cards, Ui.Text(Get("automation_mcp_scope"), 13, Ui.Muted)));
        }

        void Changed()
        {
            if (window.Dispatcher.HasShutdownStarted) return;
            window.Dispatcher.BeginInvoke(new Action(() =>
            {
                if (window.IsVisible && !changing) Refresh();
            }));
        }
        service.Changed += Changed;
        try { Refresh(); window.ShowDialog(); }
        finally { service.Changed -= Changed; }
    }

    private static (AppMcpPreset Preset, string Name)? ChooseClient(Window owner, AppMcpService service)
    {
        var window = Dialog(owner, "automation_mcp_add_title", "McpAddDialog");
        var picker = Ui.Selector(Get("automation_mcp_format"));
        AutomationProperties.SetAutomationId(picker, "McpClientApp");
        foreach (var preset in AppMcpPreset.All)
            picker.Items.Add(preset == AppMcpPreset.Other ? Get("automation_mcp_other") : preset.Title);
        var name = Ui.Field(Get("automation_mcp_name"));
        AutomationProperties.SetAutomationId(name, "McpClientName");
        name.MaxLength = AppMcpClient.MaxNameLength;
        var hint = Ui.Text("", 13, Ui.Muted);
        var setup = Ui.Text("");
        var destination = Code("", "McpDestination");
        var cancel = Button("Action_Cancel", "McpAddCancel", window.Close);
        cancel.IsCancel = true;
        var create = Button("automation_mcp_create_copy", "McpCreateCopy", () => window.DialogResult = true, primary: true);
        var suggestion = "";
        void Validate()
        {
            var valid = service.AvailableClientName(name.Text) != null;
            create.IsEnabled = valid && service.Enabled && service.Status == AppMcpStatus.Running;
            var warn = !valid && name.Text.Length != 0;
            hint.Text = Get(warn ? "automation_mcp_invalid_name" : "automation_mcp_name_hint");
            hint.Foreground = warn ? Ui.Danger : Ui.Muted;
        }
        name.TextChanged += (_, _) => Validate();
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex < 0) return;
            var chosen = AppMcpPreset.All[picker.SelectedIndex];
            var suggest = name.Text.Length == 0 || name.Text == suggestion;
            suggestion = service.SuggestedClientName(chosen);
            if (suggest) name.Text = suggestion;
            setup.Text = chosen.Destination == null ? Get("automation_mcp_manual_setup")
                : Format("automation_mcp_destination", chosen.Format ?? "");
            destination.Text = chosen.Destination ?? AppMcpPreset.Endpoint;
            Validate();
        };
        picker.SelectedIndex = 0;
        window.Content = Layout(Ui.Stack(
            Ui.Card(Ui.Stack(Ui.Text(Get("automation_mcp_format")), picker, Ui.Text(Get("automation_mcp_name")), name, hint)),
            Ui.Card(Ui.Stack(setup, destination, Ui.Text(Get("automation_mcp_secret"), 13, Ui.Warning))),
            Ui.Text(Get("automation_mcp_scope"), 13, Ui.Muted)), cancel, create);
        if (window.ShowDialog() != true || !service.Enabled || service.Status != AppMcpStatus.Running || picker.SelectedIndex < 0 ||
            service.AvailableClientName(name.Text) is not { } validName) return null;
        return (AppMcpPreset.All[picker.SelectedIndex], validName);
    }

    private sealed class Owner(Window window) : Forms.IWin32Window
    {
        public IntPtr Handle => new WindowInteropHelper(window).Handle;
    }

    private static Window Dialog(Window owner, string title, string id)
    {
        var area = SystemParameters.WorkArea;
        var window = new Window
        {
            Owner = owner, Icon = owner.Icon, ShowInTaskbar = false,
            Title = "eSemnBun · " + Get(title), WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Width = Math.Min(580, area.Width), Height = Math.Min(660, area.Height),
            MinWidth = Math.Min(420, area.Width), MinHeight = Math.Min(320, area.Height),
            FontFamily = owner.FontFamily, FontSize = 14, UseLayoutRounding = true,
            Background = Ui.Canvas, Foreground = Ui.Ink
        };
        AutomationProperties.SetAutomationId(window, id);
        return window;
    }

    private static DockPanel Layout(UIElement content, params Button[] buttons)
    {
        var footer = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        foreach (var button in buttons) { button.Margin = new Thickness(8, 12, 0, 0); footer.Children.Add(button); }
        DockPanel.SetDock(footer, Dock.Bottom);
        var viewport = new ScrollViewer
        {
            Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        return new DockPanel { Margin = new Thickness(20), Children = { footer, viewport } };
    }

    private static Button Button(string key, string id, Action action, bool primary = false)
    {
        var button = Ui.Button(Get(key), action, primary);
        AutomationProperties.SetAutomationId(button, id);
        return button;
    }

    private static TextBox Code(string value, string id)
    {
        var text = Ui.Field(value);
        text.IsReadOnly = true;
        text.FontFamily = new FontFamily("Consolas");
        text.TextWrapping = TextWrapping.Wrap;
        text.Text = value;
        AutomationProperties.SetAutomationId(text, id);
        return text;
    }

    // Publish only on Create and Copy. Hold the clipboard lock across the ownership
    // check and removal so that expiry never erases a newer copy from another app.
    private static class Secret
    {
        internal static bool Copy(Window owner, string snippet)
        {
            if (snippet.Length == 0) return false;
            var handle = new WindowInteropHelper(owner).Handle;
            var exclude = RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing");
            if (handle == IntPtr.Zero || exclude == 0 || !OpenClipboard(handle)) return false;
            uint sequence;
            try
            {
                if (!EmptyClipboard() || !Put(exclude, "") || !Put(13 /* CF_UNICODETEXT */, snippet)) return false;
                sequence = GetClipboardSequenceNumber();
                if (sequence == 0) { EmptyClipboard(); return false; }
            }
            finally { CloseClipboard(); }
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
            void Expire(object? sender, EventArgs args)
            {
                if (!OpenClipboard(IntPtr.Zero)) { timer.Interval = TimeSpan.FromSeconds(1); return; }
                try
                {
                    if (GetClipboardSequenceNumber() == sequence && !EmptyClipboard())
                    {
                        timer.Interval = TimeSpan.FromSeconds(1);
                        return;
                    }
                }
                finally { CloseClipboard(); }
                timer.Stop();
                owner.Closed -= Expire;
            }
            owner.Closed += Expire;
            timer.Tick += Expire;
            timer.Start();
            return true;
        }

        private static bool Put(uint format, string text)
        {
            var memory = GlobalAlloc(0x42 /* movable, zero initialized */, new UIntPtr((uint)(text.Length + 1) * 2));
            if (memory == IntPtr.Zero) return false;
            try
            {
                var pointer = GlobalLock(memory);
                if (pointer == IntPtr.Zero) return false;
                try { for (var i = 0; i < text.Length; i++) Marshal.WriteInt16(pointer, i * 2, (short)text[i]); }
                finally { GlobalUnlock(memory); }
                if (SetClipboardData(format, memory) == IntPtr.Zero) return false;
                memory = IntPtr.Zero; // Ownership has passed to Windows.
                return true;
            }
            finally { if (memory != IntPtr.Zero) GlobalFree(memory); }
        }

        [DllImport("user32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
        private static extern uint RegisterClipboardFormatW(string format);
        [DllImport("user32.dll")] private static extern bool OpenClipboard(IntPtr owner);
        [DllImport("user32.dll")] private static extern bool CloseClipboard();
        [DllImport("user32.dll")] private static extern bool EmptyClipboard();
        [DllImport("user32.dll")] private static extern uint GetClipboardSequenceNumber();
        [DllImport("user32.dll")] private static extern IntPtr SetClipboardData(uint format, IntPtr value);
        [DllImport("kernel32.dll")] private static extern IntPtr GlobalAlloc(uint flags, UIntPtr size);
        [DllImport("kernel32.dll")] private static extern IntPtr GlobalLock(IntPtr memory);
        [DllImport("kernel32.dll")] private static extern bool GlobalUnlock(IntPtr memory);
        [DllImport("kernel32.dll")] private static extern IntPtr GlobalFree(IntPtr memory);
    }
}
