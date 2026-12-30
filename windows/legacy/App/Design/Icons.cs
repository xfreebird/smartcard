using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using VectorPath = System.Windows.Shapes.Path;

namespace MoldSign.Legacy;

internal static partial class Ui
{
    // Windows 7 lacks Segoe MDL2 Assets. Keep the same symbols without relying on private-use glyphs.
    internal static FrameworkElement Icon(string name, double size = 18, Brush? color = null)
    {
        var path = name switch
        {
            "sign" or "edit" or "pen" => "M4 16 L16 4 Q18 2 20 4 Q22 6 20 8 L8 20 3 21 Z M14 6 L18 10",
            "verify" or "check" or "success" => "M3 12 L9 18 21 5",
            "folder" or "documents" or "activity" => "M2 6 Q2 4 4 4 H9 L12 7 H20 Q22 7 22 9 V18 Q22 20 20 20 H4 Q2 20 2 18 Z M2 10 H22",
            "browser" or "web" or "globe" => "M12 2 A10 10 0 1 1 11.99 2 Z M2 12 H22 M12 2 C6 6 6 18 12 22 C18 18 18 6 12 2",
            "settings" or "gear" =>
                "M10 2 H14 L15 5 17 6 20 5 22 9 20 11 V13 L22 15 20 19 17 18 15 19 14 22 H10 L9 19 7 18 4 19 2 15 4 13 V11 L2 9 4 5 7 6 9 5 Z " +
                "M12 8 A4 4 0 1 1 11.99 8 Z",
            "menu" => "M3 6 H21 M3 12 H21 M3 18 H21",
            "upload" or "drop" => "M12 16 V3 M6 9 L12 3 18 9 M3 15 V19 Q3 21 5 21 H19 Q21 21 21 19 V15",
            "download" or "save" => "M12 3 V16 M6 10 L12 16 18 10 M3 16 V19 Q3 21 5 21 H19 Q21 21 21 19 V16",
            "card" or "cards" or "reader" => "M2 6 Q2 4 4 4 H20 Q22 4 22 6 V18 Q22 20 20 20 H4 Q2 20 2 18 Z M2 9 H22 M6 14 H10 V16 H6 Z",
            "usb" => "M12 20 V3 M9 6 L12 3 15 6 M12 16 L6 12 V9 M12 13 L18 10 V8 M12 18 A2 2 0 1 1 11.99 18 Z M18 5 V7",
            "refresh" or "reload" => "M21 11 A9 9 0 1 0 20 16 M21 5 V11 H15",
            "back" or "left" or "previous" => "M15 4 L7 12 15 20",
            "next" or "right" or "forward" => "M9 4 L17 12 9 20",
            "down" => "M4 9 L12 17 20 9",
            "plus" or "add" => "M4 12 H20 M12 4 V20",
            "more" => "M4 12 H5 M11.5 12 H12.5 M19 12 H20",
            "close" or "cancel" or "remove" => "M5 5 L19 19 M19 5 L5 19",
            "delete" or "trash" => "M3 6 H21 M9 6 V3 H15 V6 M5 6 L6 21 H18 L19 6 M10 10 V17 M14 10 V17",
            "time" or "history" or "clock" => "M12 2 A10 10 0 1 1 11.99 2 Z M12 6 V12 L16 14",
            "open" or "external" => "M10 5 H4 V20 H19 V14 M10 14 L21 3 M13 3 H21 V11",
            "key" => "M12 2 A5 5 0 1 1 11.99 2 Z M12 12 V22 M12 16 H16 M12 20 H15",
            "lock" => "M5 10 H19 V21 H5 Z M8 10 V7 A4 4 0 0 1 16 7 V10 M12 14 V17",
            "warning" => "M12 2 L23 21 H1 Z M12 9 V14 M12 17 V17.5",
            "person" or "user" => "M12 3 A4.5 4.5 0 1 1 11.99 3 Z M3 21 C4 12 20 12 21 21",
            "search" => "M10 3 A7 7 0 1 1 9.99 3 Z M15 15 L21 21",
            "phone" => "M7 2 H17 Q18 2 18 4 V20 Q18 22 17 22 H7 Q6 22 6 20 V4 Q6 2 7 2 Z M11 19 H13",
            "info" or "about" => "M12 2 A10 10 0 1 1 11.99 2 Z M12 11 V17 M12 7 V7.5",
            "star" => "M12 2 L15 9 22 9 16.5 14 18.5 21 12 17 5.5 21 7.5 14 2 9 9 9 Z",
            "bookmark" => "M5 3 H19 V22 L12 16 5 22 Z",
            "building" => "M3 22 H21 M5 22 V3 H19 V22 M9 7 H10 M14 7 H15 M9 11 H10 M14 11 H15 M10 22 V16 H14 V22",
            "home" => "M2 11 L12 2 22 11 M5 9 V21 H10 V15 H14 V21 H19 V9",
            "copy" => "M8 8 H21 V21 H8 Z M4 16 H3 V3 H16 V4",
            "stamp" => "M5 16 H19 V13 H15 L16 7 A4 4 0 1 0 8 7 L9 13 H5 Z M4 20 H20",
            _ => "M5 2 H14 L20 8 V22 H5 Z M14 2 V8 H20 M9 12 H16 M9 16 H16"
        };
        var drawing = new System.Windows.Controls.Canvas { Width = 24, Height = 24 };
        drawing.Children.Add(new VectorPath
        {
            Data = Geometry.Parse(path), Stroke = color ?? Ink, StrokeThickness = name == "more" ? 3 : 1.65,
            StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round
        });
        return new Viewbox
        {
            Width = size, Height = size, Child = drawing, IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
        };
    }

    // Vector fallback for a host without an explicit Window.Icon, from windows/design/icons/app.svg.
    internal static FrameworkElement Logo()
    {
        var artwork = new System.Windows.Controls.Canvas { Width = 256, Height = 256 };
        var plate = new LinearGradientBrush(Color.FromRgb(63, 110, 245), Color.FromRgb(26, 57, 166), 45);
        artwork.Children.Add(new Rectangle { Width = 256, Height = 256, RadiusX = 56, RadiusY = 56, Fill = plate });
        artwork.Children.Add(new Ellipse { Width = 176, Height = 176, Margin = new Thickness(40), Fill = Brushes.White });
        artwork.Children.Add(new VectorPath
        {
            Data = Geometry.Parse("M6 11.5l3.5 3.5M9.5 11.5L6 15 M12 16.5C12.5 11 14 6.5 16.5 7.2C18.6 7.8 15.6 14 15 16.4C14.6 18 18 12.5 19.6 13.2C20.6 13.6 20.2 15.4 22.6 14.6 M6 20.5H19"),
            RenderTransform = new MatrixTransform(6.4, 0, 0, 6.4, 36.5, 41.6),
            Stroke = Brand, StrokeThickness = 2.2, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round
        });
        return new Viewbox { Child = artwork, Width = 16, Height = 16 };
    }
}
