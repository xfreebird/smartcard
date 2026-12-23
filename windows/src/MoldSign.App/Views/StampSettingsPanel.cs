using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;
using Windows.Data.Pdf;
using Windows.Storage.Streams;

namespace MoldSign.App.Views;

/// <summary>
/// Settings, "Stamp": what every new stamp starts with, seen on a sample drawn by the signing code. No card and no
/// document is needed; every choice is saved as it is made. The reason is also written into PDFs signed without a stamp.
/// </summary>
internal sealed class StampSettingsPanel : StackPanel
{
    private readonly StampPreferences _stamps = App.Current.Services.Stamps;
    private readonly Image _sample = new() { Width = 270, Height = 108, Stretch = Stretch.Uniform };
    private readonly DropDownButton _picture = new() { HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left };
    private readonly TextBlock _refused = Caption("Stamp_PictureInvalid");
    private int _drawing;

    internal StampSettingsPanel()
    {
        Spacing = 16;
        var paper = new Border
        {
            Background = new SolidColorBrush(Colors.White), CornerRadius = new CornerRadius(8), Padding = new Thickness(16),
            HorizontalAlignment = HorizontalAlignment.Center, Child = _sample,
        };
        AutomationProperties.SetAutomationId(_sample, "StampSample");
        AutomationProperties.SetName(_sample, Loc.Get("stamp_sample"));
        Children.Add(paper);

        AutomationProperties.SetAutomationId(_picture, "SettingsStampPicture");
        AutomationProperties.SetLiveSetting(_refused, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(_refused, "SettingsStampPictureInvalid");
        _refused.Visibility = Visibility.Collapsed;
        var picture = new StackPanel { Spacing = 8 };
        picture.Children.Add(new TextBlock { Text = Loc.Get("Stamp_Picture") });
        picture.Children.Add(_picture);
        picture.Children.Add(_refused);
        Children.Add(picture);

        var reason = new SignatureReasonPicker(_stamps.Reason, Loc.Get("Stamp_Reason"), "SettingsReasonKind");
        reason.Changed += value => { _stamps.Reason = value; Changed(); };
        Children.Add(reason.Kind);
        Children.Add(reason.OwnWords);
        Children.Add(Toggle("Stamp_AppLine", "SettingsStampAppLine", _stamps.ShowsAppName, on => _stamps.ShowsAppName = on));
        var settings = App.Current.Services.Settings;
        Children.Add(Toggle("Stamp_Browser", "SettingsStampBrowser", settings.BrowserStampsEnabled, on => settings.BrowserStampsEnabled = on));
        Children.Add(Caption("Stamp_BatchHint"));
        Children.Add(Caption("Reason_SettingDetail"));
        ShowPicture();
        _ = DrawAsync();
    }

    private static TextBlock Caption(string key) =>
        new() { Text = Loc.Get(key), Style = (Style)Application.Current.Resources["MsCaptionTextStyle"], TextWrapping = TextWrapping.Wrap };

    private ToggleSwitch Toggle(string key, string automationId, bool on, Action<bool> set)
    {
        var toggle = new ToggleSwitch { Header = Loc.Get(key), IsOn = on, OnContent = Loc.Get("toggle_on"), OffContent = Loc.Get("toggle_off") };
        AutomationProperties.SetAutomationId(toggle, automationId);
        toggle.Toggled += (_, _) => { set(toggle.IsOn); Changed(); };
        return toggle;
    }

    private void Changed()
    {
        App.Current.Services.Settings.Save();
        _ = DrawAsync();
    }

    private void Choose(PdfStampEmblem emblem)
    {
        _refused.Visibility = Visibility.Collapsed;
        _stamps.Emblem = emblem;
        ShowPicture();
        Changed();
    }

    private void ShowPicture()
    {
        var current = _stamps.Emblem;
        var custom = _stamps.CustomPicture;
        static string Name(PdfStampEmblem emblem) => Loc.Get(emblem.Kind switch
        {
            PdfStampEmblemKind.None => "Stamp_PictureNone", PdfStampEmblemKind.Svg or PdfStampEmblemKind.Raster => "Stamp_PictureFile",
            _ => "Stamp_PictureArms",
        });
        _picture.Content = Name(current);
        AutomationProperties.SetName(_picture, $"{Loc.Get("Stamp_Picture")}: {Name(current)}");
        var menu = new MenuFlyout();
        foreach (var emblem in (PdfStampEmblem?[])[PdfStampEmblem.CoatOfArms, PdfStampEmblem.None, custom])
        {
            if (emblem is null) continue;
            var item = new RadioMenuFlyoutItem { Text = Name(emblem), IsChecked = emblem.Kind == current.Kind, GroupName = "picture" };
            item.Click += (_, _) => Choose(emblem);
            menu.Items.Add(item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        var choose = new MenuFlyoutItem { Text = Loc.Get("Stamp_PictureChoose"), Icon = new FontIcon { Glyph = "\uE8E5" } };
        AutomationProperties.SetAutomationId(choose, "SettingsStampChoose");
        choose.Click += async (_, _) => await ChooseFileAsync();
        menu.Items.Add(choose);
        if (custom is not null)
        {
            var remove = new MenuFlyoutItem { Text = Loc.Get("stamp_picture_remove"), Icon = new FontIcon { Glyph = "\uE74D" } };
            AutomationProperties.SetAutomationId(remove, "SettingsStampRemove");
            remove.Click += (_, _) => { _stamps.RemoveCustomPicture(); ShowPicture(); Changed(); };
            menu.Items.Add(remove);
        }
        _picture.Flyout = menu;
    }

    private async Task ChooseFileAsync()
    {
        _picture.IsEnabled = false;
        try
        {
            if (await WindowHelpers.PickFileAsync(XamlRoot.ContentIslandEnvironment.AppWindowId, StampPictureImport.Extensions) is not { } file) return;
            if (await StampPictureImport.ReadAsync(file) is { } emblem) Choose(emblem);
            else _refused.Visibility = Visibility.Visible;
        }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or InvalidOperationException)
        {
            AppLog.Error(error);
        }
        finally { _picture.IsEnabled = true; }
    }

    private async Task DrawAsync()
    {
        var version = ++_drawing;
        var language = Microsoft.Windows.Globalization.ApplicationLanguages.Languages.FirstOrDefault() ?? "ro";
        var stamp = _stamps.NewStamp() with { Language = PdfStampText.FromLocale(language) };
        var signer = Loc.Get("stamp_sample_signer");
        try
        {
            var bitmap = await StampPreview.RenderAsync(stamp, signer);
            if (version == _drawing) _sample.Source = bitmap;
        }
        catch (Exception error) { AppLog.Error(error); }
    }
}

/// <summary>The stamp as the signing code draws it: four pixels per point, transparent where the stamp is.</summary>
internal static class StampPreview
{
    internal static async Task<BitmapImage> RenderAsync(PdfStampPlacement stamp, string holder)
    {
        var pdf = await Task.Run(() => stamp.Preview(holder));
        using var data = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(data.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(pdf);
            await writer.StoreAsync();
            await writer.FlushAsync();
        }
        data.Seek(0);
        var document = await PdfDocument.LoadFromStreamAsync(data);
        using var page = document.GetPage(0);
        using var rendered = new InMemoryRandomAccessStream();
        await page.RenderToStreamAsync(rendered, new PdfPageRenderOptions { DestinationWidth = 960, DestinationHeight = 384, BackgroundColor = Colors.Transparent });
        var bitmap = new BitmapImage();
        await bitmap.SetSourceAsync(rendered);
        return bitmap;
    }
}
