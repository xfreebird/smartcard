using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MoldSign.App.Controls;

/// <summary>
/// Where the three details stand on the front of the card. A schematic with made-up examples that never change to a
/// person's data; a click on a number goes to its field. Hidden from screen readers: the fields say the same.
/// </summary>
internal sealed partial class PrintedCardGuide : Canvas
{
    private static readonly Color s_ink = Color.FromArgb(255, 0x27, 0x3A, 0x70), s_blue = Color.FromArgb(255, 0x21, 0x4C, 0xCD);

    internal PrintedCardGuide(Action<int> select)
    {
        const double w = 252, h = w / 1.586;
        (Width, Height) = (w, h);
        AutomationProperties.SetAccessibilityView(this, AccessibilityView.Raw);
        Add(new Rectangle
        {
            Width = w, Height = h, RadiusX = 14, RadiusY = 14, StrokeThickness = 1, Stroke = Brush(s_ink, 46),
            Fill = new LinearGradientBrush
            {
                EndPoint = new Windows.Foundation.Point(1, 1),
                GradientStops =
                {
                    new GradientStop { Color = Color.FromArgb(255, 0xF6, 0xEA, 0xF1) },
                    new GradientStop { Color = Color.FromArgb(255, 0xE6, 0xED, 0xFC), Offset = 0.5 },
                    new GradientStop { Color = Color.FromArgb(255, 0xF8, 0xF4, 0xE9), Offset = 1 },
                },
            },
        }, 0, 0);
        Add(Caption("REPUBLICA MOLDOVA"), 0.06 * w, 0.08 * h);
        Add(Caption("CARTE DE IDENTITATE"), 0.56 * w, 0.08 * h);
        Add(new Border
        {
            Width = 0.23 * w, Height = 0.46 * h, CornerRadius = new CornerRadius(6), Background = Brush(s_ink, 26),
            Child = new FontIcon { Glyph = "\uE77B", FontSize = 34, Foreground = Brush(s_ink, 107) },
        }, 0.07 * w, 0.26 * h);
        foreach (var (x, y, width) in new[] { (0.36, 0.26, 0.32), (0.36, 0.38, 0.25), (0.36, 0.52, 0.055), (0.48, 0.52, 0.11) })
            Add(new Rectangle { Width = width * w, Height = 5, RadiusX = 2.5, RadiusY = 2.5, Fill = Brush(s_ink, 66) }, x * w, y * h);
        foreach (var (index, example, x, y) in new[] { (0, "E12345678", 0.35, 0.60), (1, "14 06 1990", 0.64, 0.42), (2, "25 11 2035", 0.35, 0.79) })
        {
            var marker = new Border
            {
                Width = 88, Height = 24, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1),
                BorderBrush = Brush(s_blue), Background = Brush(Colors.White),
                Child = new TextBlock
                {
                    Text = $"{index + 1}  {example}", FontSize = 11, FontWeight = FontWeights.SemiBold, FontFamily = new FontFamily("Consolas"),
                    Foreground = Brush(s_blue), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                },
            };
            marker.Tapped += (_, _) => select(index);
            Add(marker, x * w, y * h);
        }
    }

    private static SolidColorBrush Brush(Color color, byte alpha = 255) => new(Color.FromArgb(alpha, color.R, color.G, color.B));

    private static TextBlock Caption(string text) => new() { Text = text, FontSize = 8.5, FontWeight = FontWeights.Bold, Foreground = Brush(s_ink) };

    private void Add(UIElement element, double x, double y)
    {
        SetLeft(element, x);
        SetTop(element, y);
        Children.Add(element);
    }
}
