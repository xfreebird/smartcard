using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.UI;

namespace MoldSign.App.Controls;

/// <summary>A USB token takes the same carousel space as a card. The wallet button owns its accessible name.</summary>
internal sealed class UsbTokenFace : Grid
{
    private const double DesignWidth = 400;
    private const double DesignHeight = DesignWidth / IdCardFace.AspectRatio;
    private const double PaddingSize = 22;
    private const double ContentWidth = DesignWidth - 2 * PaddingSize;
    private const uint Secondary = 0xE2ECFF;
    private const uint White = 0xFFFFFF;

    public UsbTokenFace(IdentityCardContent item, UsbTokenContent token, double width)
    {
        Width = width;
        Height = width / IdCardFace.AspectRatio;
        AutomationProperties.SetAccessibilityView(this, AccessibilityView.Raw);

        // Draw once in the same coordinate space at every size. Keep secondary text readable in the tray.
        var small = Math.Clamp(11 * DesignWidth / width, 14, 18);
        var body = new Grid { Margin = new Thickness(PaddingSize) };
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(60) });
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(56) });
        body.Children.Add(Header(token, small));
        var details = token.Holder is null ? Count(token) : Holder(token, small);
        details.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetRow(details, 1);
        body.Children.Add(details);
        var footer = Footer(item, token, small);
        Grid.SetRow(footer, 2);
        body.Children.Add(footer);

        var surface = new Grid
        {
            Width = DesignWidth, Height = DesignHeight, CornerRadius = new CornerRadius(18),
            Background = new LinearGradientBrush
            {
                StartPoint = new Point(0, 1), EndPoint = new Point(1, 0),
                GradientStops =
                {
                    new GradientStop { Color = Ink(0x142751), Offset = 0 },
                    new GradientStop { Color = Ink(0x1A4198), Offset = 0.5 },
                    new GradientStop { Color = Ink(0x245CD3), Offset = 1 },
                },
            },
            Children =
            {
                Rings(), body,
                new Border
                {
                    CornerRadius = new CornerRadius(18), BorderThickness = new Thickness(1),
                    BorderBrush = new SolidColorBrush(Ink(White, 46)),
                },
            },
        };
        Children.Add(new Viewbox { Stretch = Stretch.Uniform, Child = surface });
    }

    private static Canvas Rings()
    {
        var canvas = new Canvas { Clip = new RectangleGeometry { Rect = new Rect(0, 0, DesignWidth, DesignHeight) } };
        var stroke = new LinearGradientBrush
        {
            StartPoint = new Point(0, 1), EndPoint = new Point(1, 0),
            GradientStops =
            {
                new GradientStop { Color = Ink(White, 0), Offset = 0 },
                new GradientStop { Color = Ink(White, 50), Offset = 1 },
            },
        };
        for (var index = 0; index < 17; index++)
        {
            var radius = 42 + 9 * index;
            var ring = new Ellipse { Width = 2 * radius, Height = 2 * radius, StrokeThickness = 0.7, Stroke = stroke };
            Canvas.SetLeft(ring, 0.89 * DesignWidth - radius);
            Canvas.SetTop(ring, 0.13 * DesignHeight - radius);
            canvas.Children.Add(ring);
        }
        return canvas;
    }

    private static Grid Header(UsbTokenContent token, double small)
    {
        var brand = Text(token.Brand, Math.Max(12, small - 1.5), Secondary, bold: true);
        brand.CharacterSpacing = 150;
        var product = Text(token.Product, 26);
        product.FontWeight = FontWeights.Bold;
        FrameworkElement artwork = token.ImagePath is { } path
            ? new Image
            {
                // Decoded at the size it is shown: a 600-pixel picture shrunk while drawing gets jagged edges.
                Source = new BitmapImage { DecodePixelType = DecodePixelType.Logical, DecodePixelWidth = 132, UriSource = new Uri(path) },
                Width = 132, Height = 52, Stretch = Stretch.Uniform,
                Margin = new Thickness(0, 0, 2, 0),
                RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform { Angle = -10 },
            }
            : new FontIcon
            {
                Glyph = "\uE88E", FontSize = 48, Foreground = new SolidColorBrush(Ink(White)),
                Margin = new Thickness(0, 0, 18, 0),
            };
        artwork.HorizontalAlignment = HorizontalAlignment.Right;
        return new Grid
        {
            Children =
            {
                new Viewbox
                {
                    // Clear space before the picture, also for "SafeNet eToken" and the picture turned.
                    HorizontalAlignment = HorizontalAlignment.Left, MaxWidth = 172, StretchDirection = StretchDirection.DownOnly,
                    Child = new StackPanel { Children = { brand, product } },
                },
                artwork,
            },
        };
    }

    private static FrameworkElement Count(UsbTokenContent token)
    {
        var heading = Text($"{token.CountLabel}\u00A0({token.CertificateCount})", 21, bold: true);
        heading.MaxWidth = ContentWidth;
        heading.TextWrapping = TextWrapping.Wrap;
        heading.MaxLines = 2;
        return heading;
    }

    private static FrameworkElement Holder(UsbTokenContent token, double small)
    {
        var name = Text(token.Holder!, 24, bold: true);
        name.TextWrapping = TextWrapping.Wrap;
        name.MaxLines = 2;
        ToolTipService.SetToolTip(name, token.Holder);
        var issuer = Text(token.Issuer ?? "", small, bold: true);
        ToolTipService.SetToolTip(issuer, token.Issuer);
        var label = Text(token.IssuerLabel, small, Secondary);
        issuer.MaxWidth = Math.Max(1, ContentWidth - NaturalWidth(label) - 6);
        var group = new StackPanel { Width = ContentWidth, Spacing = 4 };
        group.Children.Add(name);
        if (!string.IsNullOrWhiteSpace(token.Organization))
        {
            var organization = Text(token.Organization, small, bold: true);
            ToolTipService.SetToolTip(organization, token.Organization);
            group.Children.Add(organization);
        }
        group.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { label, issuer } });
        // A company is its own line. Bound the full group so two holder lines never collide with the footer.
        return new Viewbox { MaxWidth = ContentWidth, MaxHeight = 86, Stretch = Stretch.Uniform,
            StretchDirection = StretchDirection.DownOnly, Child = group };
    }

    private static Border Footer(IdentityCardContent item, UsbTokenContent token, double small)
    {
        var row = new Grid { VerticalAlignment = VerticalAlignment.Center, RowSpacing = 4, Margin = new Thickness(0, 0, 48, 0) };
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var pending = token.ExpiryDate is null && item.Tone != CardStatusTone.Error;
        var status = Text(pending ? item.Reader ?? "" : item.StatusText, small, bold: !pending);
        status.TextWrapping = pending ? TextWrapping.Wrap : TextWrapping.NoWrap;
        status.MaxLines = pending ? 2 : 1;
        ToolTipService.SetToolTip(status, status.Text);
        var left = new Grid { ColumnSpacing = 8 };
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        left.Children.Add(pending ? new FontIcon { Glyph = "\uE88E", FontSize = small, Foreground = status.Foreground,
                VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) }
            : new Ellipse
            {
                Width = 9, Height = 9, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 4, 0, 0),
                Fill = new SolidColorBrush(Ink(item.Tone switch
                {
                    CardStatusTone.Error => 0xFFACAC, CardStatusTone.Busy or CardStatusTone.Reading => 0xFFD16B, _ => 0x65EDBE,
                })),
            });
        Grid.SetColumn(status, 1);
        left.Children.Add(status);
        row.Children.Add(left);

        if (token.ExpiryDate is { } date)
        {
            var full = Text($"{token.ValidUntilLabel} {date}", small, Secondary);
            ToolTipService.SetToolTip(full, full.Text);
            Grid.SetRow(full, 1);
            row.Children.Add(full);
        }
        return new Border
        {
            BorderBrush = new SolidColorBrush(Ink(White, 56)), BorderThickness = new Thickness(0, 1, 0, 0),
            Padding = new Thickness(0, 6, 0, 0), Child = row,
        };
    }

    private static TextBlock Text(string text, double size, uint color = White, bool bold = false) => new()
    {
        Text = text, FontSize = size, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        Foreground = new SolidColorBrush(Ink(color)), VerticalAlignment = VerticalAlignment.Center,
        TextTrimming = TextTrimming.CharacterEllipsis,
    };

    private static double NaturalWidth(FrameworkElement element)
    {
        element.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        return element.DesiredSize.Width;
    }

    private static Color Ink(uint rgb, byte alpha = 255) =>
        Color.FromArgb(alpha, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);
}
