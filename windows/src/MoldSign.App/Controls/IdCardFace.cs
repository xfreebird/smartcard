using System.Globalization;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.UI;
using Path = Microsoft.UI.Xaml.Shapes.Path;

namespace MoldSign.App.Controls;

/// <summary>
/// One wallet slot drawn at width W (docs/10 §0.2b, UX-09): the stylized Moldovan identity card (pastel paper,
/// guilloche waves and a rosette, bilingual headings, a NEUTRAL shield outline (never the coat of arms), the chip,
/// a grey portrait frame with a silhouette, the certificate's fields, a status strip), or a dashed empty-state card.
/// It shows data from the signing certificate, and the photo while the person has the card's details open: no document
/// number, no MRZ, no IDNP.
/// All geometry is relative to W (H = W / 1.61803398875) so the face scales from the flyout to the Card page.
/// Raw for UI Automation: <see cref="CardWallet"/> is the one accessible element.
/// </summary>
internal sealed class IdCardFace : Grid
{
    public const double AspectRatio = 1.61803398875;
    private static readonly CultureInfo s_ro = CultureInfo.GetCultureInfo("ro-RO");

    /// <param name="item">The slot to draw.</param>
    /// <param name="width">W in effective pixels.</param>
    public IdCardFace(IdentityCardContent item, double width)
    {
        var height = width / AspectRatio;
        Width = width;
        Height = height;
        AutomationProperties.SetAccessibilityView(this, AccessibilityView.Raw);
        if (item.IsCard) BuildCard(item, width, height);
        else BuildPlaceholder(item, width);
    }

    // MARK: - ID card

    private void BuildCard(IdentityCardContent item, double w, double h)
    {
        var canvas = new Canvas { Width = w, Height = h, Clip = new RectangleGeometry { Rect = new Rect(0, 0, w, h) } };
        var romanian = item.IsRomanian;
        Children.Add(new Border
        {
            CornerRadius = new CornerRadius(0.045 * w),
            BorderBrush = Solid(CardArt.Hairline),
            BorderThickness = new Thickness(1),
            Background = romanian
                ? Gradient(new Point(0, 0), new Point(1, 1), Color.FromArgb(255, 239, 247, 250), Color.FromArgb(255, 213, 231, 243))
                : Gradient(new Point(0, 0), new Point(1, 1), CardArt.PaperStart, CardArt.PaperMiddle, CardArt.PaperEnd),
            Child = canvas,
        });

        if (romanian)
        {
            for (var i = 0; i < 7; i++)
            {
                var radius = w * (0.15 + 0.045 * i);
                Place(canvas, new Ellipse { Width = 2 * radius, Height = 2 * radius,
                    Stroke = Solid(Color.FromArgb(46, 71, 150, 183)), StrokeThickness = 0.8 },
                    w * 0.93 - radius, h * 0.77 - radius);
            }
            Place(canvas, new Rectangle { Width = w, Height = h * 0.235, Fill = Solid(Color.FromArgb(255, 18, 54, 102)) }, 0, 0);
            Color[] stripes = [Color.FromArgb(255, 29, 93, 179), Color.FromArgb(255, 248, 209, 66), Color.FromArgb(255, 212, 53, 66)];
            for (var i = 0; i < stripes.Length; i++)
                Place(canvas, new Rectangle { Width = w * 0.015, Height = h * 0.098, Fill = Solid(stripes[i]) },
                    w * (0.39 + i * 0.015), h * 0.065);
        }
        else
        {
            AddGuilloche(canvas, w, h, item.HueOffset);
            var shieldHeight = 0.07 * w;
            Place(canvas, Shield(shieldHeight), 0.48 * w - shieldHeight * 0.41, 0.06 * h);
        }
        var white = Microsoft.UI.Colors.White;
        Place(canvas, Heading(item.Labels.CountryPrimary, item.Labels.CountrySecondary, romanian ? white : CardArt.Navy,
            w, (romanian ? 0.32 : 0.37) * w), 0.045 * w, 0.06 * h);
        Place(canvas, Heading(item.Labels.TypePrimary, item.Labels.TypeSecondary, romanian ? white : CardArt.Burgundy,
            w, (romanian ? 0.36 : 0.32) * w), 0.52 * w, 0.06 * h);
        Place(canvas, Chip(w), 0.855 * w, 0.50 * h - 0.0375 * w);
        // Portrait frame is 3:5; head/body are drawn independently without stretching to the frame.
        var portraitWidth = 0.20 * w;
        Place(canvas, Portrait(portraitWidth, portraitWidth * 5 / 3, 0.02 * w, item.Portrait), 0.045 * w, 0.30 * h);

        // Fields (certificate data only). Before the read finishes: placeholder bars instead of values.
        // With the disclosure button on the card, values stop at 0.88 W so they never run under it.
        var x = 0.28 * w;
        var right = 0.82 * w; // reserve the right-centre chip area for both name rows
        AddField(canvas, w, item.Labels.Surname, item.Surname, x, 0.30 * h, right - x, 0.42);
        AddField(canvas, w, item.Labels.GivenNames, item.GivenNames, x, 0.47 * h, right - x, 0.32);
        AddField(canvas, w, item.Labels.ValidUntil, item.ValidUntil, x, 0.64 * h, 0.33 * w, 0.22);
        AddField(canvas, w, item.Labels.Issuer, item.Issuer, 0.66 * w, 0.64 * h, 0.955 * w - 0.66 * w, 0.2);

        AddStatusStrip(canvas, item, w, h, x);
    }

    /// <summary>12 sine waves alternating rose/blue at 35 %, and a gold rosette of 8 ellipses at 25 %.</summary>
    private static void AddGuilloche(Canvas canvas, double w, double h, double hueOffset)
    {
        var rose = new PathGeometry();
        var blue = new PathGeometry();
        var amplitude = 0.04 * h;
        var period = 0.55 * w;
        var step = Math.Max(1.5, w / 160);
        for (var i = 0; i < 12; i++)
        {
            var baseline = h * (i + 0.5) / 12;
            var phase = i * 0.35;
            var figure = new PathFigure { StartPoint = new Point(0, baseline + amplitude * Math.Sin(phase)), IsFilled = false };
            var line = new PolyLineSegment();
            for (var px = step; px <= w + step; px += step)
                line.Points.Add(new Point(px, baseline + amplitude * Math.Sin(2 * Math.PI * px / period + phase)));
            figure.Segments.Add(line);
            (i % 2 == 0 ? rose : blue).Figures.Add(figure);
        }
        canvas.Children.Add(new Path
        {
            Data = rose, Stroke = Solid(CardArt.RotateHue(CardArt.GuillocheRose, hueOffset)), StrokeThickness = 0.7, Opacity = 0.35,
        });
        canvas.Children.Add(new Path
        {
            Data = blue, Stroke = Solid(CardArt.RotateHue(CardArt.GuillocheBlue, hueOffset)), StrokeThickness = 0.7, Opacity = 0.35,
        });

        var center = new Point(0.78 * w, 0.62 * h);
        // Separate paths avoid WinUI's null geometry in GeometryGroup's stroke-mask renderer on Windows 10.
        for (var i = 0; i < 8; i++)
        {
            canvas.Children.Add(new Path
            {
                Data = new EllipseGeometry { Center = center, RadiusX = 0.22 * w, RadiusY = 0.07 * w },
                RenderTransform = new RotateTransform { Angle = i * 22.5, CenterX = center.X, CenterY = center.Y },
                Stroke = Solid(CardArt.RosetteGold),
                StrokeThickness = 0.8,
                Opacity = 0.25,
            });
        }
    }

    /// <summary>Bold letter-spaced first line + regular second line, a 1 px rule under each; shrinks to fit.</summary>
    private static FrameworkElement Heading(string first, string second, Color color, double w, double maxWidth)
    {
        var panel = new StackPanel { Spacing = 0.006 * w };
        panel.Children.Add(Ruled(new TextBlock
        {
            Text = first, FontSize = 0.036 * w, FontWeight = FontWeights.Bold, CharacterSpacing = 40, Foreground = Solid(color),
        }, color));
        panel.Children.Add(Ruled(new TextBlock { Text = second, FontSize = 0.026 * w, Foreground = Solid(color) }, color));
        return new Viewbox
        {
            MaxWidth = maxWidth, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, Child = panel,
        };
    }

    private static Border Ruled(TextBlock text, Color color) => new()
    {
        BorderBrush = Solid(color), BorderThickness = new Thickness(0, 0, 0, 1), Padding = new Thickness(0, 0, 0, 1), Child = text,
    };

    /// <summary>A plain heater-shield outline in bronze: a neutral emblem, deliberately not the state coat of arms.</summary>
    private static Path Shield(double height)
    {
        var width = height * 0.82;
        var figure = new PathFigure { StartPoint = new Point(0, 0), IsClosed = true, IsFilled = true };
        figure.Segments.Add(new LineSegment { Point = new Point(width, 0) });
        figure.Segments.Add(new LineSegment { Point = new Point(width, height * 0.42) });
        figure.Segments.Add(new BezierSegment
        {
            Point1 = new Point(width, height * 0.78), Point2 = new Point(width * 0.62, height * 0.92), Point3 = new Point(width * 0.5, height),
        });
        figure.Segments.Add(new BezierSegment
        {
            Point1 = new Point(width * 0.38, height * 0.92), Point2 = new Point(0, height * 0.78), Point3 = new Point(0, height * 0.42),
        });
        var geometry = new PathGeometry();
        geometry.Figures.Add(figure);
        return new Path { Width = width, Height = height, Stretch = Stretch.None, Data = geometry, Stroke = Solid(CardArt.ShieldStroke), StrokeThickness = 1, Fill = Solid(CardArt.ShieldFill) };
    }

    /// <summary>The gold contact chip, 0.10 W × 0.075 W, with its contact lines.</summary>
    private static Border Chip(double w)
    {
        var chipWidth = 0.10 * w;
        var chipHeight = 0.075 * w;
        var lines = new Canvas { Width = chipWidth, Height = chipHeight };
        // Eight contacts: three on each side and two in the middle; rails have no extra island boundary.
        var ink = Solid(CardArt.ChipLine);
        foreach (var fraction in new[] { 0.32, 0.68 })
            Place(lines, new Rectangle { Width = 0.65, Height = chipHeight, Fill = ink }, chipWidth * fraction, 0);
        foreach (var row in new[] { 1.0 / 3, 2.0 / 3 })
        {
            Place(lines, new Rectangle { Width = chipWidth * 0.32, Height = 0.65, Fill = ink }, 0, chipHeight * row);
            Place(lines, new Rectangle { Width = chipWidth * 0.32, Height = 0.65, Fill = ink }, chipWidth * 0.68, chipHeight * row);
        }
        Place(lines, new Rectangle { Width = chipWidth * 0.36, Height = 0.65, Fill = ink }, chipWidth * 0.32, chipHeight * 0.5);
        return new Border
        {
            Width = chipWidth,
            Height = chipHeight,
            CornerRadius = new CornerRadius(0.012 * w),
            Background = Gradient(new Point(0, 0), new Point(1, 1), CardArt.ChipLight, CardArt.ChipDark),
            BorderBrush = Solid(CardArt.ChipLine),
            BorderThickness = new Thickness(0.5),
            Child = lines,
        };
    }

    /// <summary>Grey portrait frame with a neutral head-and-shoulders silhouette, or the photo while it is open and the window in use.</summary>
    private static Border Portrait(double width, double height, double radius, ImageSource? photo)
    {
        var silhouette = new Canvas { Width = width, Height = height, Clip = new RectangleGeometry { Rect = new Rect(0, 0, width, height) } };
        // Natural bust in width units, independent of the taller 3:5 frame.
        // Match the Linux portrait: a 0.46-width head and a shallow curved bust.
        var headCenter = 0.34 * height;
        var headDiameter = 0.46 * width;
        Place(silhouette, new Ellipse { Width = headDiameter, Height = headDiameter, Fill = Solid(CardArt.Silhouette) },
            0.27 * width, headCenter - headDiameter / 2);
        var shoulderTop = headCenter + 0.31 * width;
        var shoulderBase = shoulderTop + 0.36 * width;
        var torso = new PathFigure { StartPoint = new Point(0.04 * width, shoulderBase), IsClosed = true, IsFilled = true };
        torso.Segments.Add(new BezierSegment
        {
            Point1 = new Point(0.06 * width, shoulderTop + 0.11 * width), Point2 = new Point(0.27 * width, shoulderTop),
            Point3 = new Point(0.50 * width, shoulderTop),
        });
        torso.Segments.Add(new BezierSegment
        {
            Point1 = new Point(0.73 * width, shoulderTop), Point2 = new Point(0.94 * width, shoulderTop + 0.11 * width),
            Point3 = new Point(0.96 * width, shoulderBase),
        });
        var geometry = new PathGeometry(); geometry.Figures.Add(torso);
        Place(silhouette, new Path { Width = width, Height = height, Stretch = Stretch.None, Data = geometry,
            Fill = Solid(CardArt.Silhouette) }, 0, 0);
        var frame = new Border
        {
            Width = width,
            Height = height,
            CornerRadius = new CornerRadius(radius),
            Background = Gradient(new Point(0, 0), new Point(0, 1), CardArt.PortraitTop, CardArt.PortraitBottom),
            Child = silhouette,
        };
        if (photo is null) return frame;
        var picture = new Border { Background = new ImageBrush { ImageSource = photo, Stretch = Stretch.UniformToFill }, CornerRadius = new CornerRadius(radius) };
        void Show() => frame.Child = Services.WindowPrivacy.CanShowPortrait ? picture : silhouette;
        frame.Loaded += (_, _) => { Services.WindowPrivacy.Changed += Show; Show(); };
        frame.Unloaded += (_, _) => Services.WindowPrivacy.Changed -= Show;
        Show();
        return frame;
    }

    /// <summary>Bilingual label + UPPERCASE value (diacritics kept); a grey bar while the certificate is being read.</summary>
    private static void AddField(Canvas canvas, double w, string label, string? value, double x, double y, double width,
                                 double barFraction)
    {
        var labelSize = Math.Max(0.024 * w, 7);
        var valueSize = Math.Max(0.046 * w, 11);
        Place(canvas, new TextBlock
        {
            Text = label, FontSize = labelSize, Foreground = Solid(CardArt.Label), MaxWidth = width, TextTrimming = TextTrimming.CharacterEllipsis,
        }, x, y);
        var valueTop = y + labelSize * 1.3;
        if (value is null)
        {
            Place(canvas, new Rectangle
            {
                Width = barFraction * w, Height = valueSize * 0.62, RadiusX = 2, RadiusY = 2, Fill = Solid(CardArt.PlaceholderBar),
            }, x, valueTop + valueSize * 0.3);
            return;
        }
        Place(canvas, new TextBlock
        {
            Text = value.ToUpper(s_ro),
            FontSize = valueSize,
            FontWeight = FontWeights.SemiBold,
            Foreground = Solid(CardArt.Value),
            MaxWidth = width,
            TextTrimming = TextTrimming.CharacterEllipsis,
            TextWrapping = TextWrapping.NoWrap,
        }, x, valueTop);
    }

    /// <summary>
    /// Status strip: dot + one line (ready / reading / signing / the problem), the reader on large sizes. The selected
    /// card of the expanded list shows the check badge "✓ Folosit pentru semnare" instead of "Pregătit pentru semnare".
    /// </summary>
    private static void AddStatusStrip(Canvas canvas, IdentityCardContent item, double w, double h, double x)
    {
        var usedForSigning = item.UsedForSigning;
        var ready = item.Tone == CardStatusTone.Ready;
        var dot = item.Tone switch
        {
            CardStatusTone.Error => CardArt.StatusProblem,
            CardStatusTone.Busy => CardArt.StatusBusy,
            CardStatusTone.Reading => CardArt.StatusReading,
            _ => CardArt.StatusReady,
        };
        var text = item.StatusText;
        var textColor = item.Tone == CardStatusTone.Error ? CardArt.StatusProblem : CardArt.Value;

        // The selected-card caption uses the full bottom edge, below the portrait.
        // This keeps longer translations readable in the compact tray card.
        var belowPortrait = ready && (usedForSigning || item.DisclosureWidth > 0);
        if (belowPortrait) x = 0.045 * w;
        var top = (belowPortrait ? 0.86 : 0.84) * h;
        var textSize = Math.Max(0.034 * w, 10);
        var dotSize = Math.Max(0.022 * w, 7);
        var textX = x + dotSize + 0.015 * w;
        var right = 0.955 * w - item.DisclosureWidth;
        if (item.Tone == CardStatusTone.Saved)
        {
            textX = x + textSize + 0.015 * w;
            Place(canvas, new FontIcon { Glyph = "\uE72E", FontSize = textSize, Foreground = Solid(textColor) },
                x, top + textSize * 0.15);
        }
        else if (ready && usedForSigning)
        {
            // Check badge: a green disc with a white check mark, in place of the status dot.
            var badge = Math.Max(0.034 * w, 11);
            textX = x + badge + 0.015 * w;
            Place(canvas, new Grid
            {
                Width = badge,
                Height = badge,
                Children =
                {
                    new Ellipse { Fill = Solid(dot) },
                    new FontIcon { Glyph = "\uE73E", FontSize = badge * 0.62, Foreground = Solid(Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF)) },
                },
            }, x, top + (textSize * 1.33 - badge) / 2);
        }
        else
        {
            Place(canvas, new Ellipse { Width = dotSize, Height = dotSize, Fill = Solid(dot) }, x, top + (textSize * 1.33 - dotSize) / 2);
        }
        Place(canvas, new TextBlock
        {
            Text = text,
            FontSize = textSize,
            FontWeight = FontWeights.SemiBold,
            Foreground = Solid(textColor),
            MaxWidth = right - textX,
            TextTrimming = TextTrimming.CharacterEllipsis,
        }, textX, top);
        if (w >= 360 && !usedForSigning && item.Reader is { } reader)
        {
            Place(canvas, new TextBlock
            {
                Text = reader, FontSize = Math.Max(0.026 * w, 9), Foreground = Solid(CardArt.Label), MaxWidth = right - textX,
                TextTrimming = TextTrimming.CharacterEllipsis,
            }, textX, top + textSize * 1.35);
        }
    }

    // MARK: - Empty states (theme colors: they are not the physical card)

    private void BuildPlaceholder(IdentityCardContent item, double w)
    {
        var radius = 0.045 * w;
        // Resolve from the element's active theme; Application resources can be in the light scope.
        var title = new TextBlock
        {
            Text = item.PlaceholderTitle, FontSize = 15, FontWeight = FontWeights.SemiBold,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        Rectangle? outline = null;
        if (item.IsErrorPlaceholder)
        {
            Children.Add(new Border
            {
                CornerRadius = new CornerRadius(radius),
                Background = ControlTheme.Brush("DangerSoftBrush"),
                BorderBrush = ControlTheme.Brush("DangerBrush"),
                BorderThickness = new Thickness(1.5),
            });
        }
        else
        {
            outline = new Rectangle
            {
                RadiusX = radius, RadiusY = radius, StrokeDashArray = [4, 3],
                StrokeThickness = 1.5, Opacity = 0.55,
            };
            Children.Add(outline);
        }
        var content = new StackPanel { Padding = new Thickness(16), Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var icon = new FontIcon
        {
            Glyph = item.PlaceholderGlyph, FontSize = 28, HorizontalAlignment = HorizontalAlignment.Center, Opacity = 0.7,
        };
        content.Children.Add(icon);
        content.Children.Add(title);
        var message = new TextBlock
        {
            Text = item.PlaceholderMessage, FontSize = 12, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap,
            HorizontalAlignment = HorizontalAlignment.Center, Opacity = 0.7,
        };
        content.Children.Add(message);
        void ApplyTheme()
        {
            var brush = Solid(title.ActualTheme == ElementTheme.Dark ? Microsoft.UI.Colors.White : Microsoft.UI.Colors.Black);
            title.Foreground = brush;
            icon.Foreground = brush;
            message.Foreground = brush;
            if (outline is not null) outline.Stroke = brush;
        }
        title.Loaded += (_, _) => ApplyTheme();
        title.ActualThemeChanged += (_, _) => ApplyTheme();
        Children.Add(content);
    }

    // MARK: - Helpers

    private static void Place(Canvas canvas, UIElement element, double x, double y)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        canvas.Children.Add(element);
    }

    private static SolidColorBrush Solid(Color color) => new(color);

    private static LinearGradientBrush Gradient(Point start, Point end, params Color[] colors)
    {
        var brush = new LinearGradientBrush { StartPoint = start, EndPoint = end };
        for (var i = 0; i < colors.Length; i++)
            brush.GradientStops.Add(new GradientStop { Color = colors[i], Offset = colors.Length == 1 ? 0 : (double)i / (colors.Length - 1) });
        return brush;
    }
}
