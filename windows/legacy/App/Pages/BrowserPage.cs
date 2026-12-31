using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.Serialization;
using System.Security;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.Legacy;

/// <summary>Launch web addresses in the Windows default browser. Bookmarks grant no signing permissions.</summary>
internal sealed class BrowserPage : StackPanel
{
    private readonly TextBox _address = Ui.Field("Adresa site-ului");
    private readonly Grid _tiles = new();
    private readonly TextBlock _error = Ui.Text("", 13, Ui.Danger);
    private readonly Button _manage;
    private readonly BrowserBookmarks _bookmarks;
    private readonly Action<string>? _showMessage;
    private readonly Func<bool>? _startConnection;
    private readonly Func<bool>? _connectionActive, _startNow;
    private readonly ContentControl _setup = new() { IsTabStop = false };
    private readonly bool _preview;
    private bool _editing;
    private int _columns;

    private static string Manage => TextCatalog.T("Gestionează", "Manage", "Управление");

    internal BrowserPage(Action<string>? showMessage = null, Func<bool>? startConnection = null, bool preview = false,
        Func<bool>? connectionActive = null, Func<bool>? startNow = null)
    {
        MaxWidth = 840;
        _showMessage = showMessage;
        _startConnection = startConnection;
        _connectionActive = connectionActive;
        _startNow = startNow;
        _preview = preview;
        var writable = true;
        try
        {
            if (_preview) _bookmarks = new BrowserBookmarks(null);
            else
            {
                var folder = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (string.IsNullOrWhiteSpace(folder)) throw new IOException();
                _bookmarks = new BrowserBookmarks(Path.Combine(folder, "MoldSign", "Legacy", "browser-bookmarks.json"));
            }
        }
        catch (Exception ex) when (StorageError(ex))
        {
            // Preserve unreadable data. A new edit must never overwrite a damaged list with the defaults.
            _bookmarks = new BrowserBookmarks(null);
            writable = false;
        }

        var label = Ui.Row(Ui.Text("Adresa site-ului", 14, bold: true), Ui.Text("Ctrl+L", 12, Ui.Muted));
        label.Margin = new Thickness(0, 0, 0, 6);
        Children.Add(label);
        AutomationProperties.SetAutomationId(_address, "BrowserAddress");
        _address.ToolTip = Ui.Translate("Introdu sau lipește o adresă");
        _address.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            OpenAddress(_address.Text);
        };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.L || Keyboard.Modifiers != ModifierKeys.Control) return;
            e.Handled = true;
            FocusAddress();
        };
        var go = Ui.Button("Deschide", () => OpenAddress(_address.Text), primary: true);
        go.IsEnabled = !_preview;
        AutomationProperties.SetAutomationId(go, "BrowserGo");
        Children.Add(Ui.Row(_address, go));
        _error.Visibility = Visibility.Collapsed;
        _error.Margin = new Thickness(0, 8, 0, 0);
        Children.Add(_error);
        var external = Ui.Icon("external", 16, Ui.Muted);
        external.Margin = new Thickness(0, 0, 9, 0);
        var note = _preview ? TextCatalog.T("În modul demonstrativ, marcajele sunt temporare și site-urile nu se deschid.",
            "Demo bookmarks are temporary. Opening websites is disabled.",
            "В деморежиме закладки временные, открытие сайтов отключено.")
            : startConnection is null ? TextCatalog.T(
                "Site-urile se deschid în browserul implicit. Conexiunea de semnare nu este disponibilă.",
                "Sites open in your default browser. The signing connection is unavailable.",
                "Сайты открываются в браузере по умолчанию. Подключение для подписи недоступно.")
            : TextCatalog.T("Site-urile se deschid în browserul implicit. Păstrează eSemnBun deschis pentru a aproba fiecare semnătură.",
                "Sites open in your default browser. Keep eSemnBun open to approve each signature.",
                "Сайты открываются в браузере по умолчанию. Оставьте eSemnBun открытым для подтверждения каждой подписи.");
        Children.Add(new DockPanel
        {
            Margin = new Thickness(0, 10, 0, 24),
            Children = { external, Ui.Text(note, 13, Ui.Muted) }
        });
        // First on the page: without the connection no site finds the card.
        Children.Insert(0, _setup);
        IsVisibleChanged += (_, _) => RefreshConnection();

        var add = Ui.Button("Adaugă marcaj", () => Edit(null));
        _manage = Ui.Button(Manage, ToggleManagement);
        add.IsEnabled = _manage.IsEnabled = writable;
        AutomationProperties.SetAutomationId(add, "BrowserAdd");
        AutomationProperties.SetAutomationId(_manage, "BrowserManage");
        add.Margin = new Thickness(0, 0, 8, 0);
        var tools = new StackPanel { Orientation = Orientation.Horizontal, Children = { add, _manage } };
        Children.Add(Ui.Row(Ui.Text("Marcaje", 20, bold: true), tools));
        if (!writable)
            Children.Add(Ui.Text(TextCatalog.T("Lista salvată nu poate fi citită. Sunt afișate doar marcajele inițiale.",
                "Saved bookmarks are unavailable. Only the default sites are shown.",
                "Не удалось открыть сохранённые закладки. Показаны только исходные сайты."), 13, Ui.Warning));
        _tiles.Margin = new Thickness(0, 12, 0, 0);
        _tiles.SizeChanged += (_, e) =>
        {
            if (_columns != DesiredColumnCount) DrawTiles();
        };
        Children.Add(_tiles);
        DrawTiles();
    }

    private static bool StorageError(Exception ex) => ex is IOException or UnauthorizedAccessException or
        InvalidDataException or SecurityException or SerializationException or ArgumentException or System.Xml.XmlException;

    internal void RefreshConnection()
    {
        if (!_preview && IsVisible && _startConnection != null)
            _setup.Content = new BridgeSetupPanel(_connectionActive?.Invoke() == true, RefreshConnection,
                () => { if (_startNow?.Invoke() != true) RefreshConnection(); }) { Margin = new Thickness(0, 0, 0, 18) };
    }

    internal void FocusAddress()
    {
        _address.Focus();
        _address.SelectAll();
    }

    private void OpenAddress(string input)
    {
        if (_preview) return;
        _error.Visibility = Visibility.Collapsed;
        var uri = BrowserBookmarks.ParseAddress(input);
        if (uri is null)
        {
            _error.Text = Ui.Translate("Introdu o adresă HTTP sau HTTPS validă");
            _error.Visibility = Visibility.Visible;
            FocusAddress();
            return;
        }
        _address.Text = uri.AbsoluteUri;
        // Browsing is usable even when the optional local signing connection is unavailable.
        if (_startConnection != null &&
            BridgeOriginPolicy.Default.IsAllowed(uri.GetLeftPart(UriPartial.Authority), null))
        {
            _startConnection();
            RefreshConnection();
        }
        try
        {
            using var process = Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        }
        catch (Exception ex) when (ex is Win32Exception or InvalidOperationException or SecurityException or IOException)
        {
            _error.Text = TextCatalog.T("Nu am putut deschide adresa. Verifică browserul implicit din Windows.",
                "Could not open this address. Check your default browser in Windows.",
                "Не удалось открыть адрес. Проверьте настройки браузера по умолчанию в Windows.");
            _error.Visibility = Visibility.Visible;
        }
    }

    private void ToggleManagement()
    {
        _editing = !_editing;
        _manage.Content = _editing ? Ui.Translate("Gata") : Manage;
        DrawTiles();
    }

    private int DesiredColumnCount => _tiles.ActualWidth >= 440 ? 2 : 1;

    private void DrawTiles()
    {
        _columns = DesiredColumnCount;
        _tiles.Children.Clear();
        _tiles.ColumnDefinitions.Clear();
        _tiles.RowDefinitions.Clear();
        if (_bookmarks.Items.Count == 0)
        {
            _tiles.Children.Add(Ui.Text("Nu ai marcaje salvate.", 14, Ui.Muted));
            return;
        }
        for (var col = 0; col < _columns; col++) _tiles.ColumnDefinitions.Add(new ColumnDefinition());
        for (var i = 0; i < _bookmarks.Items.Count; i++)
        {
            var item = _bookmarks.Items[i];
            var col = i % _columns;
            if (col == 0) _tiles.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var host = new Uri(item.Url).Host;
            var tile = Ui.Button(item.Title, () =>
            {
                if (_editing) Edit(item);
                else OpenAddress(item.Url);
            });
            tile.HorizontalAlignment = tile.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            tile.IsEnabled = !_preview || _editing;
            tile.MinHeight = 64;
            tile.ToolTip = item.Url;
            tile.Margin = new Thickness(col == 0 ? 0 : 4, 0, col == _columns - 1 ? 0 : 4, 8);
            AutomationProperties.SetAutomationId(tile, (_editing ? "BrowserEdit_" : "BrowserTile_") + item.Id);
            AutomationProperties.SetName(tile, (_editing ? Ui.Translate("Editează") + " " : "") + item.Title + ", " + host);
            var lines = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            var name = Ui.Text("", bold: true);
            name.Text = item.Title; // User-entered titles are not localization keys.
            foreach (var line in new[] { name, Ui.Text(host, 12, Ui.Muted) })
            {
                line.TextWrapping = TextWrapping.NoWrap;
                line.TextTrimming = TextTrimming.CharacterEllipsis;
                lines.Children.Add(line);
            }
            var icon = Icon(item.Icon, 30);
            icon.Margin = new Thickness(0, 0, 12, 0);
            var content = new DockPanel { Children = { icon, lines } };
            tile.Content = _editing ? Ui.Row(content, Ui.Icon("edit", 16, Ui.Brand)) : content;
            Grid.SetColumn(tile, col);
            Grid.SetRow(tile, i / _columns);
            _tiles.Children.Add(tile);
        }
    }

    private static FrameworkElement Icon(string key, int size)
    {
        if (!BrowserBookmarks.IsSiteIcon(key)) return Ui.Icon(key, size, Ui.Brand);
        using var stream = typeof(BrowserPage).Assembly.GetManifestResourceStream($"BrowserIcons.{key}.png");
        if (stream is null) return Ui.Icon("globe", size, Ui.Brand);
        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.StreamSource = stream;
        image.EndInit();
        image.Freeze();
        return new Image { Source = image, Width = size, Height = size, Stretch = Stretch.Uniform };
    }

    private void Edit(BrowserBookmark? existing)
    {
        var editor = new Window
        {
            Title = Ui.Translate(existing is null ? "Adaugă marcaj" : "Editează marcajul"),
            Owner = Window.GetWindow(this), WindowStartupLocation = WindowStartupLocation.CenterOwner,
            SizeToContent = SizeToContent.Height, Width = 440, ResizeMode = ResizeMode.NoResize,
            Background = Ui.Canvas, FontFamily = new FontFamily("Segoe UI"), ShowInTaskbar = false
        };
        var title = Ui.Field("Titlu");
        title.MaxLength = 128;
        var address = Ui.Field("Adresa site-ului");
        var uri = BrowserBookmarks.ParseAddress(_address.Text);
        title.Text = existing?.Title ?? uri?.Host ?? "";
        address.Text = existing?.Url ?? uri?.AbsoluteUri ?? "";
        AutomationProperties.SetAutomationId(title, "BookmarkTitle");
        AutomationProperties.SetAutomationId(address, "BookmarkAddress");
        var icons = Ui.Selector("Pictogramă");
        AutomationProperties.SetAutomationId(icons, "BookmarkIcon");
        var keys = BrowserBookmarks.PersonalIcons.ToList();
        if (existing != null && BrowserBookmarks.IsSiteIcon(existing.Icon)) keys.Insert(0, existing.Icon);
        foreach (var key in keys)
        {
            var label = key switch
            {
                "globe" => "Glob", "bookmark" => "Marcaj", "document" => "Document",
                "person" => "Persoană", "building" => "Instituție", "star" => "Stea", _ => "Pictograma site-ului"
            };
            var icon = Icon(key, 20);
            icon.Margin = new Thickness(0, 0, 8, 0);
            var caption = new TextBlock { Text = Ui.Translate(label), VerticalAlignment = VerticalAlignment.Center };
            var option = new ComboBoxItem { Content = new DockPanel { Children = { icon, caption } } };
            AutomationProperties.SetName(option, Ui.Translate(label));
            icons.Items.Add(option);
        }
        icons.SelectedIndex = Math.Max(0, keys.IndexOf(existing?.Icon ?? "globe"));
        var problem = Ui.Text("", 13, Ui.Danger);
        problem.Visibility = Visibility.Collapsed;
        void Failed(string message)
        {
            problem.Text = Ui.Translate(message);
            problem.Visibility = Visibility.Visible;
        }
        var writeError = TextCatalog.T("Nu am putut salva lista de marcaje.", "Could not save bookmarks.",
            "Не удалось сохранить закладки.");
        var save = Ui.Button("Salvează", () =>
        {
            var target = BrowserBookmarks.ParseAddress(address.Text);
            if (target is null || string.IsNullOrWhiteSpace(title.Text) || icons.SelectedIndex < 0)
            {
                Failed("Introdu un titlu și o adresă HTTP sau HTTPS validă.");
                return;
            }
            try
            {
                if (!_bookmarks.Save(existing?.Id, title.Text, target, keys[icons.SelectedIndex]))
                {
                    Failed("Această adresă este deja în marcaje.");
                    return;
                }
                editor.DialogResult = true;
            }
            catch (Exception ex) when (StorageError(ex)) { Failed(writeError); }
        }, primary: true);
        save.IsDefault = true;
        var cancel = Ui.Button("Anulează", () => editor.DialogResult = false);
        cancel.IsCancel = true;
        cancel.Margin = new Thickness(0, 0, 8, 0);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Children = { cancel, save } };
        var remove = Ui.Button("Șterge", () =>
        {
            if (existing is null || MessageBox.Show(editor, existing.Title + "\n" + Ui.Translate("Marcajul va fi șters din lista ta."),
                Ui.Translate("Ștergi marcajul?"), MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            try
            {
                _bookmarks.Remove(existing.Id);
                editor.DialogResult = true;
            }
            catch (Exception ex) when (StorageError(ex)) { Failed(writeError); }
        });
        remove.Foreground = Ui.Danger;
        if (existing is null) remove.Visibility = Visibility.Collapsed;
        var fields = Ui.Stack(Field("Titlu", title), Field("Adresa site-ului", address),
            Field("Pictogramă", icons), problem, Ui.Row(remove, actions));
        fields.Margin = new Thickness(22);
        editor.Content = fields;
        editor.Loaded += (_, _) => { title.Focus(); title.SelectAll(); };
        if (editor.ShowDialog() != true) return;
        if (_editing && _bookmarks.Items.Count == 0) ToggleManagement();
        else DrawTiles();
        _showMessage?.Invoke(TextCatalog.T("Marcajele au fost actualizate.", "Bookmarks updated.", "Закладки обновлены."));
    }

    private static StackPanel Field(string label, Control control)
    {
        control.Margin = new Thickness(0, 5, 0, 0);
        return new StackPanel { Children = { Ui.Text(label, 13, bold: true), control } };
    }
}
