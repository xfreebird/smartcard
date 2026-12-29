using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;

namespace MoldSign.Legacy;

/// <summary>Desktop navigation and status chrome. Pages own their commands and document state.</summary>
internal sealed class DesktopShell : Grid
{
    private sealed class Section(string title, FrameworkElement body, FrameworkElement? footer,
        FrameworkElement? action, RadioButton item, TextBlock label, Border indicator)
    {
        internal readonly string Title = title;
        internal readonly FrameworkElement Body = body;
        internal readonly FrameworkElement? Footer = footer;
        internal readonly FrameworkElement? Action = action;
        internal readonly RadioButton Item = item;
        internal readonly TextBlock Label = label;
        internal readonly Border Indicator = indicator;
    }

    private readonly Dictionary<string, Section> _sections = new(StringComparer.Ordinal);
    private readonly ColumnDefinition _rail = new() { Width = new GridLength(220) };
    private readonly StackPanel _items = new();
    private readonly DockPanel _side = new() { Width = 220, HorizontalAlignment = HorizontalAlignment.Left, Background = Ui.Pane };
    private readonly Border _shade = new() { Background = new SolidColorBrush(Color.FromArgb(28, 0, 0, 0)), Visibility = Visibility.Collapsed };
    private readonly Ellipse _dot = new() { Width = 8, Height = 8, VerticalAlignment = VerticalAlignment.Top,
        Margin = new Thickness(0, 5, 6, 0), Visibility = Visibility.Collapsed };
    private readonly TextBlock _status = Ui.Text("", 12, Ui.Muted);
    private readonly ProgressBar _progress = new()
    {
        Height = 4, Width = 80, Margin = new Thickness(16, 0, 0, 0), IsIndeterminate = true,
        VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed
    };
    private readonly Border _notice = new() { Visibility = Visibility.Collapsed };
    private readonly TextBlock _message = Ui.Text("");
    private readonly Grid _page = new();
    private readonly TextBlock _title = Ui.Text("", 22, bold: true);
    private readonly Border _headerAction = new();
    private readonly Border _body = new();
    private readonly ScrollViewer _scroll = new()
    {
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalContentAlignment = HorizontalAlignment.Stretch,
        IsTabStop = false
    };
    private readonly Border _footer = new()
    {
        Background = Ui.Canvas, BorderBrush = Ui.Stroke, BorderThickness = new Thickness(0, 1, 0, 0),
        Visibility = Visibility.Collapsed
    };
    private readonly Grid _heading;
    private bool _collapsed;
    private bool _overlay;

    internal string Current { get; private set; } = "";
    internal event Action<string>? Navigated;

    internal DesktopShell()
    {
        Background = Ui.Pane;
        UseLayoutRounding = true;
        TextElement.SetFontFamily(this, new FontFamily("Segoe UI"));
        TextElement.SetFontSize(this, 14);
        TextElement.SetForeground(this, Ui.Ink);
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        ColumnDefinitions.Add(_rail);
        ColumnDefinitions.Add(new ColumnDefinition());
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
        RowDefinitions.Add(new RowDefinition());

        var top = new Grid { Margin = new Thickness(16, 0, 16, 0), VerticalAlignment = VerticalAlignment.Center };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new ColumnDefinition());
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var mark = new Border { Child = Ui.Logo(), Margin = new Thickness(0, 0, 10, 0) };
        Loaded += (_, _) =>
        {
            if (Window.GetWindow(this)?.Icon is { } icon)
                mark.Child = new Image { Source = icon, Width = 16, Height = 16 };
        };
        var brand = Ui.Text("eSemnBun", 12);
        brand.Margin = new Thickness(0, 0, 16, 0);
        top.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center,
            Children = { mark, brand } });
        var status = new Grid { VerticalAlignment = VerticalAlignment.Center };
        status.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        status.ColumnDefinitions.Add(new ColumnDefinition());
        status.Children.Add(_dot);
        SetColumn(_status, 1);
        status.Children.Add(_status);
        SetColumn(status, 1);
        top.Children.Add(status);
        SetColumn(_progress, 2);
        top.Children.Add(_progress);
        _status.TextWrapping = TextWrapping.Wrap;
        _status.LineHeight = 18;
        _status.MaxHeight = 36;
        _status.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        _status.TextTrimming = TextTrimming.CharacterEllipsis;
        AutomationProperties.SetAutomationId(_status, "ReaderStatus");
        SetColumnSpan(top, 2);
        Children.Add(top);

        var dismiss = Ui.IconButton("close", "Închide mesajul", () => ShowMessage(""));
        _notice.Padding = new Thickness(14, 4, 4, 4);
        _notice.CornerRadius = new CornerRadius(8);
        _notice.Child = Ui.Row(_message, dismiss);

        // The sign action stays below the scroll viewer, including on a 768-line display.
        _heading = Ui.Row(_title, _headerAction);
        _scroll.Content = _body;
        _page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _page.RowDefinitions.Add(new RowDefinition());
        _page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        SetRow(_heading, 1);
        SetRow(_scroll, 2);
        SetRow(_footer, 3);
        _page.Children.Add(_notice);
        _page.Children.Add(_heading);
        _page.Children.Add(_scroll);
        _page.Children.Add(_footer);
        var surface = new Border
        {
            Background = Ui.Canvas, BorderBrush = Ui.Stroke, BorderThickness = new Thickness(1, 1, 0, 0),
            CornerRadius = new CornerRadius(8, 0, 0, 0), Child = _page
        };
        SetRow(surface, 1);
        SetColumn(surface, 1);
        Children.Add(surface);

        SetColumnSpan(_shade, 2);
        SetRow(_shade, 1);
        _shade.MouseLeftButtonDown += (_, _) => SetOverlay(false);
        Children.Add(_shade);
        var menu = Ui.IconButton("menu", "Meniu", ToggleMenu);
        menu.Margin = new Thickness(10, 0, 0, 6);
        DockPanel.SetDock(menu, Dock.Top);
        _side.Children.Add(menu);
        DockPanel.SetDock(_items, Dock.Top);
        _side.Children.Add(_items);
        _side.LastChildFill = false;
        SetRow(_side, 1);
        SetColumnSpan(_side, 2);
        Children.Add(_side);
        SizeChanged += (_, _) => ArrangePane();
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape || !_overlay) return;
            SetOverlay(false);
            menu.Focus();
            e.Handled = true;
        };
        ArrangePane();
    }

    internal void AddPage(string key, string title, FrameworkElement content,
        FrameworkElement? footer = null, FrameworkElement? headerAction = null)
    {
        var label = Ui.Text(title);
        var stripe = new Border
        {
            Background = Ui.Brand, Width = 3, Height = 17, CornerRadius = new CornerRadius(2),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
            Visibility = Visibility.Collapsed
        };
        var icon = new Border { Width = 40, Child = Ui.Icon(key) };
        var row = new DockPanel { Children = { icon, label } };
        var item = new RadioButton
        {
            GroupName = "Sections", Template = Ui.Standard, MinHeight = 38,
            Background = Brushes.Transparent, BorderThickness = new Thickness(0), Padding = new Thickness(0),
            HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Center,
            Margin = new Thickness(8, 2, 8, key == "settings" ? 10 : 2), ToolTip = label.Text,
            Content = new Grid { Children = { row, stripe } }
        };
        AutomationProperties.SetName(item, label.Text);
        AutomationProperties.SetAutomationId(item, "Nav" + char.ToUpperInvariant(key[0]) + key.Substring(1));
        _sections.Add(key, new Section(label.Text, content, footer, headerAction, item, label, stripe));
        item.Checked += (_, _) => { if (Current != key) Navigate(key); };
        item.Click += (_, _) => SetOverlay(false);
        if (key == "settings")
        {
            DockPanel.SetDock(item, Dock.Bottom);
            _side.Children.Add(item);
        }
        else _items.Children.Add(item);
        ArrangePane();
        if (Current.Length == 0) Navigate(key);
    }

    internal void Navigate(string key)
    {
        var section = _sections[key];
        SetOverlay(false);
        if (Current == key) return;
        Current = key;
        foreach (var entry in _sections.Values)
        {
            var selected = section == entry;
            entry.Item.IsChecked = selected;
            entry.Item.Background = selected ? Ui.Selected : Brushes.Transparent;
            entry.Indicator.Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
        }
        ShowMessage("");
        _title.Text = section.Title;
        AutomationProperties.SetAutomationId(_title, char.ToUpperInvariant(key[0]) + key.Substring(1) + "PageTitle");
        _page.MaxWidth = key == "settings" ? 868 : key == "browser" ? 904 : double.PositiveInfinity;
        _headerAction.Child = section.Action;
        _body.Child = section.Body;
        _footer.Child = section.Footer;
        if (section.Footer == null)
            _footer.Visibility = Visibility.Collapsed;
        else
            _footer.SetBinding(VisibilityProperty, new Binding("Visibility") { Source = section.Footer, Mode = BindingMode.OneWay });
        _scroll.ScrollToTop();
        Navigated?.Invoke(key);
    }

    internal void SetStatus(string text, Brush? dot = null)
    {
        _status.Text = Ui.Translate(text);
        _status.ToolTip = _status.Text;
        _dot.Fill = dot;
        _dot.Visibility = dot == null ? Visibility.Collapsed : Visibility.Visible;
    }

    internal void SetBusy(bool busy)
    {
        // The footer hosts Cancel while signing. Never disable its ancestor.
        _side.IsEnabled = _body.IsEnabled = _headerAction.IsEnabled = !busy;
        _progress.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
    }

    internal void ShowMessage(string text, Brush? color = null)
    {
        _notice.Visibility = string.IsNullOrWhiteSpace(text) ? Visibility.Collapsed : Visibility.Visible;
        _message.Text = Ui.Translate(text);
        _message.Foreground = color ?? Ui.Ink;
        _notice.Background = Ui.MessageBackground(color);
    }

    private bool Narrow => ActualWidth > 0 && ActualWidth < 900;

    private void ToggleMenu()
    {
        if (Narrow) SetOverlay(!_overlay);
        else { _collapsed = !_collapsed; ArrangePane(); }
    }

    private void SetOverlay(bool visible)
    {
        _overlay = visible;
        ArrangePane();
    }

    private void ArrangePane()
    {
        if (!Narrow) _overlay = false;
        var compact = Narrow || _collapsed;
        _rail.Width = new GridLength(compact ? 56 : 220);
        _side.Width = compact && !_overlay ? 56 : 220;
        _shade.Visibility = _overlay ? Visibility.Visible : Visibility.Collapsed;
        foreach (var section in _sections.Values)
            section.Label.Visibility = compact && !_overlay ? Visibility.Collapsed : Visibility.Visible;
        var padding = ActualWidth > 0 && ActualWidth < 720 ? 16 : 32;
        _notice.Margin = new Thickness(padding, 16, padding, 0);
        _heading.Margin = new Thickness(padding, padding == 16 ? 16 : 24, padding, 16);
        _body.Padding = new Thickness(padding, 0, padding, 24);
        _footer.Padding = new Thickness(padding, 16, padding, 16);
    }
}
