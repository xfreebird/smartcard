using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>
/// Shows what is typed in a <see cref="PasswordBox"/> while the person asks for it. The digits are only painted: no text
/// control holds them, so UI Automation, the clipboard and drag and drop never see a PIN.
/// </summary>
internal sealed class PinField : Grid
{
    private readonly Painter _painter;

    internal PasswordBox Box { get; }

    internal PinField(PasswordBox box)
    {
        Box = box;
        Margin = box.Margin;
        box.Margin = new Thickness(0);
        _painter = new Painter(box) { Visibility = Visibility.Collapsed, IsHitTestVisible = false };
        Children.Add(box);
        Children.Add(_painter);
        box.PasswordChanged += (_, _) => _painter.InvalidateVisual();
        box.GotKeyboardFocus += (_, _) => _painter.InvalidateVisual();
        box.LostKeyboardFocus += (_, _) => _painter.InvalidateVisual();
    }

    internal void Reveal(bool on)
    {
        _painter.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        _painter.InvalidateVisual();
    }

    /// <summary>One Show/Hide button for all <paramref name="fields"/>, hidden at first.</summary>
    internal static (Button Button, Action Hide) Toggle(params PinField[] fields)
    {
        var shown = false;
        Button button = null!;
        void Set(bool on)
        {
            shown = on;
            button.Content = Get(on ? "Pin_Hide" : "Pin_Show");
            AutomationProperties.SetName(button, Get(on ? "Pin_Hide" : "Pin_Show"));
            foreach (var field in fields) field.Reveal(on);
        }
        button = Ui.Button(Get("Pin_Show"), () => Set(!shown));
        button.HorizontalAlignment = HorizontalAlignment.Left;
        AutomationProperties.SetAutomationId(button, "PinReveal");
        return (button, () => Set(false));
    }

    private sealed class Painter(PasswordBox box) : FrameworkElement
    {
        protected override void OnRender(DrawingContext context)
        {
            if (ActualWidth < 4 || ActualHeight < 4) return;
            // Covers the dots inside the border of the box.
            var inside = new Rect(2, 2, ActualWidth - 4, ActualHeight - 4);
            context.PushClip(new RectangleGeometry(inside));
            context.DrawRectangle(Ui.Surface, null, inside);
            var text = new FormattedText(box.Password, CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
                new Typeface(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal),
                box.FontSize, Ui.Ink);
            var room = ActualWidth - box.Padding.Left - box.Padding.Right - 4;
            var x = box.HorizontalContentAlignment == HorizontalAlignment.Center && text.WidthIncludingTrailingWhitespace < room
                ? (ActualWidth - text.WidthIncludingTrailingWhitespace) / 2
                // A long entry keeps its end in view, where the person types.
                : box.Padding.Left + 2 - Math.Max(0, text.WidthIncludingTrailingWhitespace - room);
            var y = (ActualHeight - text.Height) / 2;
            context.DrawText(text, new Point(x, y));
            if (box.IsKeyboardFocused)
                context.DrawRectangle(Ui.Ink, null, new Rect(x + text.WidthIncludingTrailingWhitespace + 1, y + 1, 1, Math.Max(1, text.Height - 2)));
            context.Pop();
        }
    }
}

/// <summary>Which token: its picture, product, holder and reader, the same in dialogs, prompts and lists.</summary>
internal static class TokenHeader
{
    internal static string Product(Core.TokenFamily? family) => family switch
    {
        Core.TokenFamily.EPass2003 => "ePass2003", Core.TokenFamily.CryptoMate64 => "CryptoMate64", _ => "SafeNet eToken",
    };

    internal static UIElement Picture(Core.TokenFamily? family)
    {
        var name = family switch
        {
            Core.TokenFamily.EPass2003 => "CardArt.EPass2003.png",
            Core.TokenFamily.IdPrime or Core.TokenFamily.SafeNetJava => "CardArt.SafeNet.png", _ => null,
        };
        using var stream = name == null ? null : typeof(TokenHeader).Assembly.GetManifestResourceStream(name);
        if (stream == null) return Ui.Icon(family == null ? "card" : "usb", 32, Ui.Brand);
        var picture = new System.Windows.Media.Imaging.BitmapImage();
        picture.BeginInit();
        picture.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad;
        picture.StreamSource = stream;
        picture.EndInit();
        picture.Freeze();
        var image = new Image { Source = picture, Width = 72, Height = 48, Stretch = Stretch.Uniform, VerticalAlignment = VerticalAlignment.Center };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        return image;
    }

    internal static DockPanel Create(Core.TokenFamily? family, string holder, params string[] details)
    {
        var words = new StackPanel { Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        if (family != null) words.Children.Add(Ui.Text(Product(family), 15, bold: true));
        var name = Ui.Text("", family == null ? 15 : 14, bold: family == null);
        name.Text = CardDetailsView.Display(holder); // never through the translation table
        AutomationProperties.SetAutomationId(name, "TokenHeaderHolder");
        words.Children.Add(name);
        foreach (var detail in details)
        {
            var line = Ui.Text("", 12, Ui.Muted);
            line.Text = CardDetailsView.Display(detail);
            words.Children.Add(line);
        }
        return new DockPanel { Children = { Picture(family), words } };
    }
}
