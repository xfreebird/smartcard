using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Shapes;

namespace MoldSign.Legacy;

// The dimensions and colours follow MoldSign.App/Themes/Tokens.xaml. Use WPF primitives
// throughout, so keyboard focus, automation and the desktop's DPI scale remain native.
internal static partial class Ui
{
    internal static string Translate(string text) => TextCatalog.Translate(text);

    internal static bool IsDark { get; private set; }
    internal static Brush Brand { get; private set; } = null!;
    internal static Brush BrandSoft { get; private set; } = null!;
    internal static Brush OnBrand { get; private set; } = null!;
    internal static Brush Ink { get; private set; } = null!;
    internal static Brush Muted { get; private set; } = null!;
    internal static Brush Surface { get; private set; } = null!;
    internal static Brush Canvas { get; private set; } = null!;
    internal static Brush Pane { get; private set; } = null!;
    internal static Brush Stroke { get; private set; } = null!;
    internal static Brush Success { get; private set; } = null!;
    internal static Brush Warning { get; private set; } = null!;
    internal static Brush Danger { get; private set; } = null!;
    internal static Brush Selected { get; private set; } = null!;
    /// <summary>The edge of a field or drop zone, seen without its text: 3:1 at least.</summary>
    internal static Brush Outline { get; private set; } = null!;
    internal static Brush Hover { get; private set; } = null!;
    private static Brush Disabled = null!;
    private static ControlTemplate Primary = null!;
    internal static ControlTemplate Standard { get; private set; } = null!;

    static Ui()
    {
        ApplyTheme();
        // Dialogs too: letters drawn on whole pixels are darker and sharper than WPF's default.
        EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent, new RoutedEventHandler((window, _) =>
            TextOptions.SetTextFormattingMode((Window)window, TextFormattingMode.Display)));
    }

    // Rebuild the shell and pages after changing the palette. Legacy Windows exposes
    // system window colours even where no separate app mode preference is available.
    internal static void ApplyTheme(bool? dark = null)
    {
        IsDark = dark ?? (SystemColors.WindowColor.R * 3 +
            SystemColors.WindowColor.G * 6 + SystemColors.WindowColor.B < 1280);
        Brand = Paint(0x2350D8, 0x7C9BFF, SystemColors.HighlightBrush);
        BrandSoft = Paint(0xE8EEFF, 0x1C2547, SystemColors.WindowBrush);
        OnBrand = Paint(0xFFFFFF, 0x0B1020, SystemColors.HighlightTextBrush);
        Ink = Paint(0x1A1A1A, 0xF5F5F5, SystemColors.WindowTextBrush);
        // Darker than the WinUI greys: this text is small and Windows 7 draws it thinner. Every text colour here
        // keeps at least 4.5:1 on every background of the app (checked by the foundations test).
        Muted = Paint(0x454952, 0xD0D2D8, SystemColors.WindowTextBrush);
        Surface = Paint(0xFFFFFF, 0x1E1F24, SystemColors.WindowBrush);
        Canvas = Paint(0xF9F9F9, 0x191A1F, SystemColors.WindowBrush);
        Pane = Paint(0xF1F3F7, 0x131418, SystemColors.WindowBrush);
        Stroke = Paint(0xDDDFE4, 0x393A3F, SystemColors.WindowTextBrush);
        Disabled = Paint(0x5F636B, 0xBEBFC4, SystemColors.GrayTextBrush);
        Outline = Paint(0x7D838E, 0x8E929B, SystemColors.WindowTextBrush);
        Success = Paint(0x11662F, 0x4ADE80, SystemColors.WindowTextBrush);
        Warning = Paint(0x8F4005, 0xFBBF24, SystemColors.WindowTextBrush);
        Danger = Paint(0xB01F1F, 0xFF8A8A, SystemColors.WindowTextBrush);
        Selected = Paint(0xE4E7ED, 0x303139, SystemColors.WindowBrush);
        Hover = Paint(0xECEFF4, 0x282A32, SystemColors.WindowBrush);
        Primary = ButtonTemplate(true);
        Standard = ButtonTemplate(false);
    }

    internal static Brush MessageBackground(Brush? color) =>
        color == Danger ? Paint(0xFDECEC, 0x331616, SystemColors.WindowBrush) :
        color == Warning ? Paint(0xFEF5E7, 0x2E2410, SystemColors.WindowBrush) :
        color == Success ? Paint(0xEDF7F0, 0x12291B, SystemColors.WindowBrush) : BrandSoft;

    private static Brush Paint(int light, int dark, Brush accessible)
    {
        if (SystemParameters.HighContrast) return accessible;
        var rgb = IsDark ? dark : light;
        var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)((rgb >> 8) & 255), (byte)(rgb & 255)));
        brush.Freeze();
        return brush;
    }

    internal static TextBlock Text(string text, double size = 14, Brush? color = null, bool bold = false) => new()
    {
        Text = Translate(text), Foreground = color ?? Ink, FontSize = size,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center
    };

    /// <summary>The complete SHA-256 of a certificate: it wraps and can be selected.</summary>
    internal static TextBox Fingerprint(string sha256, string id)
    {
        var text = new TextBox
        {
            Text = MoldSign.Desktop.CertificateFingerprint.Labelled(sha256), IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
            Padding = new Thickness(0), BorderThickness = new Thickness(0), Background = Brushes.Transparent, Foreground = Muted,
            FontFamily = new FontFamily("Consolas"), FontSize = 12, CaretBrush = Ink
        };
        AutomationProperties.SetAutomationId(text, id);
        AutomationProperties.SetName(text, "SHA-256");
        return text;
    }

    internal static StackPanel Stack(params UIElement[] children)
    {
        var panel = new StackPanel();
        foreach (var child in children)
        {
            if (panel.Children.Count != 0 && child is FrameworkElement item)
            {
                var margin = item.Margin;
                item.Margin = new Thickness(margin.Left, margin.Top + 16, margin.Right, margin.Bottom);
            }
            panel.Children.Add(child);
        }
        return panel;
    }

    internal static Grid Row(UIElement left, UIElement right)
    {
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition());
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var trailing = new Border { Margin = new Thickness(12, 0, 0, 0), Child = right, VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(trailing, 1);
        row.Children.Add(left);
        row.Children.Add(trailing);
        return row;
    }

    internal static Border Card(UIElement content) => new()
    {
        Child = content, Background = Surface, BorderBrush = Stroke, BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(14), Padding = new Thickness(16, 12, 16, 12)
    };

    internal static Border Chip(string text) => new()
    {
        Child = Text(text, 12, Brand), Background = BrandSoft, CornerRadius = new CornerRadius(6),
        Padding = new Thickness(6, 3, 6, 3), HorizontalAlignment = HorizontalAlignment.Left,
        VerticalAlignment = VerticalAlignment.Center
    };

    // TemplateBinding keeps the same button template usable for text, icons, and full-width settings rows.
    private static ControlTemplate ButtonTemplate(bool primary)
    {
        const string name = "Surface";
        var frame = new FrameworkElementFactory(typeof(Border), name);
        frame.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
        frame.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        frame.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));
        frame.SetValue(Border.BorderThicknessProperty, new TemplateBindingExtension(Control.BorderThicknessProperty));
        frame.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        var presenter = new FrameworkElementFactory(typeof(ContentPresenter), "Label");
        presenter.SetValue(ContentPresenter.ContentProperty, new TemplateBindingExtension(ContentControl.ContentProperty));
        presenter.SetValue(ContentPresenter.ContentTemplateProperty, new TemplateBindingExtension(ContentControl.ContentTemplateProperty));
        presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty, new TemplateBindingExtension(Control.HorizontalContentAlignmentProperty));
        presenter.SetValue(FrameworkElement.VerticalAlignmentProperty, new TemplateBindingExtension(Control.VerticalContentAlignmentProperty));
        frame.AppendChild(presenter);
        var template = new ControlTemplate(typeof(ButtonBase)) { VisualTree = frame };
        void State(DependencyProperty property, Brush brush)
        {
            var trigger = new Trigger { Property = property, Value = true };
            trigger.Setters.Add(new Setter(Border.BackgroundProperty, brush, name));
            template.Triggers.Add(trigger);
        }
        State(UIElement.IsMouseOverProperty, primary ? Paint(0x2F5CE3, 0x91ABFF, SystemColors.HighlightBrush) : Hover);
        State(ButtonBase.IsPressedProperty, primary ? Paint(0x1C42B5, 0x6A8BF0, SystemColors.HighlightBrush) : Selected);
        var disabled = new Trigger { Property = UIElement.IsEnabledProperty, Value = false };
        disabled.Setters.Add(new Setter(Border.BackgroundProperty, Pane, name));
        disabled.Setters.Add(new Setter(TextElement.ForegroundProperty, Disabled, "Label"));
        template.Triggers.Add(disabled);
        return template;
    }

    internal static Button Button(string label, Action click, bool primary = false)
    {
        var button = new Button
        {
            Content = Translate(label), Template = primary ? Primary : Standard,
            Background = primary ? Brand : Surface, Foreground = primary ? OnBrand : Ink,
            BorderBrush = primary ? Brushes.Transparent : Stroke, BorderThickness = new Thickness(1),
            VerticalContentAlignment = VerticalAlignment.Center, HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
            MinHeight = 34, FontSize = 14, Padding = new Thickness(14, 6, 14, 6)
        };
        button.Click += (_, _) => click();
        return button;
    }

    internal static Button IconButton(string name, string tooltip, Action click)
    {
        var button = Button(tooltip, click);
        button.Content = Icon(name, 16);
        button.ToolTip = Translate(tooltip);
        AutomationProperties.SetName(button, Translate(tooltip));
        button.MinWidth = button.MinHeight = 36;
        button.Padding = new Thickness(8);
        button.Background = Brushes.Transparent;
        button.BorderThickness = new Thickness(0);
        return button;
    }

    internal static Button Setting(string icon, string title, string hint, Action click)
    {
        var button = Button(title, click);
        button.HorizontalAlignment = button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Padding = new Thickness(20, 14, 20, 14);
        button.MinHeight = 64;
        var mark = Icon(icon, 20);
        mark.Margin = new Thickness(0, 0, 18, 0);
        var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        labels.Children.Add(Text(title));
        if (!string.IsNullOrWhiteSpace(hint)) labels.Children.Add(Text(hint, 12, Muted));
        button.Content = Row(new DockPanel { Children = { mark, labels } }, Icon("next", 14, Muted));
        AutomationProperties.SetName(button, Translate(title));
        AutomationProperties.SetHelpText(button, Translate(hint));
        return button;
    }

    /// <summary>One action of a list entry, as wide as its card: icon, title and one line under it.</summary>
    internal static Button ActionRow(string icon, string title, string detail, Action click, bool destructive = false)
    {
        var button = Button(title, click);
        button.HorizontalAlignment = button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.Background = Brushes.Transparent;
        button.BorderThickness = new Thickness(0);
        button.Padding = new Thickness(16, 9, 16, 9);
        button.MinHeight = 52;
        button.Content = ActionContent(icon, title, detail, destructive ? Danger : null);
        AutomationProperties.SetHelpText(button, detail);
        return button;
    }

    internal static DockPanel ActionContent(string icon, string title, string detail, Brush? color = null)
    {
        var mark = Icon(icon, 16, color);
        mark.Margin = new Thickness(0, 0, 14, 0);
        mark.VerticalAlignment = VerticalAlignment.Center;
        var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { Text(title, 14, color) } };
        if (detail.Length > 0) labels.Children.Add(Text(detail, 12, Muted));
        return new DockPanel { Children = { mark, labels } };
    }

    internal static Border Line() => new() { Height = 1, Background = Stroke };

    internal static TextBox Field(string accessibleName)
    {
        var field = new TextBox
        {
            MinHeight = 34, FontSize = 14, Background = Surface, Foreground = Ink,
            CaretBrush = Ink, BorderBrush = Outline, BorderThickness = new Thickness(1), Padding = new Thickness(8, 4, 8, 4),
            VerticalContentAlignment = VerticalAlignment.Center
        };
        var frame = new FrameworkElementFactory(typeof(Border), "Field");
        frame.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
        frame.SetValue(Border.BorderThicknessProperty, new TemplateBindingExtension(Control.BorderThicknessProperty));
        frame.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        frame.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));
        frame.AppendChild(new FrameworkElementFactory(typeof(ScrollViewer), "PART_ContentHost"));
        var template = new ControlTemplate(typeof(TextBox)) { VisualTree = frame };
        var focus = new Trigger { Property = UIElement.IsKeyboardFocusWithinProperty, Value = true };
        focus.Setters.Add(new Setter(Border.BorderBrushProperty, Brand, "Field"));
        template.Triggers.Add(focus);
        field.Template = template;
        AutomationProperties.SetName(field, Translate(accessibleName));
        return field;
    }

    internal static ComboBox Selector(string accessibleName)
    {
        var selector = new ComboBox
        {
            MinHeight = 34, FontSize = 14, Padding = new Thickness(10, 5, 10, 5),
            Background = Surface, Foreground = Ink, BorderBrush = Outline,
            VerticalContentAlignment = VerticalAlignment.Center, HorizontalContentAlignment = HorizontalAlignment.Stretch
        };
        selector.Resources[SystemColors.WindowBrushKey] = Surface;
        selector.Resources[SystemColors.WindowTextBrushKey] = Ink;
        AutomationProperties.SetName(selector, Translate(accessibleName));
        return selector;
    }

    internal static Grid DropZone(string title, string hint, string buttonText, Action choose, Action<string[]> drop,
        bool compact = false)
    {
        var zone = new Grid { Background = Brushes.Transparent, MinHeight = compact ? 54 : 170, AllowDrop = true };
        var stroke = Outline;
        var dashes = new DoubleCollection { 5, 4 };
        var outline = new Rectangle
        {
            RadiusX = 14, RadiusY = 14, StrokeThickness = 1, Stroke = stroke, StrokeDashArray = dashes,
            Fill = Paint(0xF5F6F8, 0x212228, SystemColors.WindowBrush)
        };
        var normal = outline.Fill;
        zone.Children.Add(outline);
        var button = Button(buttonText, choose);
        button.HorizontalAlignment = HorizontalAlignment.Center;
        AutomationProperties.SetAutomationId(button, compact ? "ChooseMoreDocuments" : "ChooseDocuments");
        if (compact)
        {
            var mark = Icon("upload", 18, Brand);
            mark.Margin = new Thickness(0, 0, 12, 0);
            var row = Row(new DockPanel { Children = { mark, Text(title, 12, Muted) } }, button);
            row.Margin = new Thickness(16, 8, 16, 8);
            zone.Children.Add(row);
        }
        else
        {
            var box = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(16) };
            box.Children.Add(Icon("upload", 26, Brand));
            var label = Text(title, 15, bold: true);
            label.TextAlignment = TextAlignment.Center;
            label.Margin = new Thickness(0, 8, 0, 8);
            box.Children.Add(label);
            box.Children.Add(button);
            if (!string.IsNullOrWhiteSpace(hint))
            {
                var note = Text(hint, 12, Muted);
                note.TextAlignment = TextAlignment.Center;
                note.Margin = new Thickness(0, 8, 0, 0);
                box.Children.Add(note);
            }
            zone.Children.Add(box);
        }
        void Highlight(bool hot)
        {
            outline.Fill = hot ? BrandSoft : normal;
            outline.Stroke = hot ? Brand : stroke;
            outline.StrokeDashArray = hot ? null : dashes;
        }
        zone.PreviewDragOver += (_, e) =>
        {
            var files = e.Data.GetDataPresent(DataFormats.FileDrop, false) && (e.AllowedEffects & DragDropEffects.Copy) != 0;
            Highlight(files);
            e.Effects = files ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        };
        zone.DragLeave += (_, _) => Highlight(false);
        zone.PreviewDrop += (_, e) =>
        {
            Highlight(false);
            e.Handled = true;
            if (e.Data.GetData(DataFormats.FileDrop, false) is string[] { Length: > 0 } paths) drop(paths);
        };
        return zone;
    }
}
