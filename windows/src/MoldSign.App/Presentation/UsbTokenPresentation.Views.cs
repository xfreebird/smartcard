using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.App.Services;
using MoldSign.Core;

namespace MoldSign.App.Presentation;

internal static partial class UsbTokenPresentation
{
    /// <summary>The token's picture beside its words, the same in dialogs, prompts and lists.</summary>
    internal static Grid Row(string? image, UIElement words, UIElement? end = null)
    {
        var row = new Grid { ColumnSpacing = 14 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        FrameworkElement art = image is null ? new FontIcon { Glyph = "\uE88E", FontSize = 28 }
            : new Image { Source = new BitmapImage { DecodePixelType = DecodePixelType.Logical, DecodePixelWidth = 96, UriSource = new Uri(image) }, Stretch = Microsoft.UI.Xaml.Media.Stretch.Uniform };
        (art.Width, art.Height, art.VerticalAlignment) = (64, 48, VerticalAlignment.Center);
        AutomationProperties.SetAccessibilityView(art, AccessibilityView.Raw);
        row.Children.Add(art);
        Grid.SetColumn((FrameworkElement)words, 1);
        row.Children.Add(words);
        if (end is not null)
        {
            Grid.SetColumn((FrameworkElement)end, 2);
            row.Children.Add(end);
        }
        return row;
    }

    internal static string? Image(string family) => family switch
    {
        "epass2003" => "ms-appx:///Assets/EPass2003.png", "cryptomate-client" => null, _ => "ms-appx:///Assets/SafeNet.png",
    };

    internal static string Holder(CertificateSummary certificate) =>
        string.IsNullOrEmpty(certificate.OrganizationName) ? certificate.CommonName : $"{certificate.CommonName} · {certificate.OrganizationName}";

    /// <summary>Which token: picture, product, holder and where it is connected.</summary>
    internal static Grid Header(CertificateSummary certificate, string? reader = null)
    {
        var (_, product, image) = Family(certificate);
        var words = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var title = new TextBlock { Text = product, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(title, "TokenHeader");
        words.Children.Add(title);
        words.Children.Add(new TextBlock { Text = Holder(certificate), TextWrapping = TextWrapping.Wrap });
        // The date tells a renewed certificate from the old one; the full identity is under its details.
        words.Children.Add(new TextBlock
        {
            Text = $"{Loc.Get("Card_LabelValidUntil")} {Expiry(certificate)}" + (string.IsNullOrEmpty(reader) ? "" : $" · {reader}"), TextWrapping = TextWrapping.Wrap, Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
        });
        return Row(image, words);
    }
}
