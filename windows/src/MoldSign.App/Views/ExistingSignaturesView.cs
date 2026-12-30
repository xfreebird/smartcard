using System.ComponentModel;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.Core;

namespace MoldSign.App.Views;

/// <summary>
/// Who already signed the PDF that is about to be signed: one row for each signature, under the choices for the new
/// one. A row opens the details of that signature.
/// </summary>
public sealed partial class ExistingSignaturesView : StackPanel
{
    private FileRow? _file;

    public ExistingSignaturesView()
    {
        Spacing = 2;
        ActualThemeChanged += (_, _) => Render();
    }

    public FileRow? File
    {
        get => _file;
        set
        {
            if (ReferenceEquals(_file, value)) return;
            if (_file is not null) _file.PropertyChanged -= OnChanged;
            _file = value;
            if (_file is not null) _file.PropertyChanged += OnChanged;
            Render();
        }
    }

    private void OnChanged(object? sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName is nameof(FileRow.Reports) or nameof(FileRow.Signer)) Render();
    }

    private void Render()
    {
        Children.Clear();
        if (_file is not { Reports: { } reports } file) return;
        Children.Add(new Border { Height = 1, Margin = new Thickness(0, 6, 0, 6), Background = WindowHelpers.ThemeBrush("DividerStrokeColorDefaultBrush") });
        if (reports.Count == 0)
        {
            Children.Add(Named(Caption(Loc.Get("file_no_signature")), "SignExistingSignatures"));
            return;
        }
        var title = Caption(Loc.Get("file_signatures_existing"));
        title.FontWeight = FontWeights.SemiBold;
        AutomationProperties.SetHeadingLevel(title, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level3);
        var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { Named(title, "SignExistingSignatures") } };
        if (reports.Count > 1)
        {
            AutomationProperties.SetName(title, $"{title.Text} {reports.Count}");
            header.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(8), Padding = new Thickness(6, 0, 6, 1), Background = WindowHelpers.ThemeBrush("SystemFillColorNeutralBackgroundBrush"),
                Child = Caption(reports.Count.ToString(System.Globalization.CultureInfo.CurrentCulture)),
            });
        }
        Children.Add(header);
        foreach (var index in ExistingSigners.Visible(reports, file.ShowsAllSignatures)) Children.Add(Row(file, reports[index], index));
        if (!file.ShowsAllSignatures && reports.Count > ExistingSigners.ShownAtFirst)
        {
            var all = new HyperlinkButton { Content = Loc.Format("file_signatures_all", reports.Count), Padding = new Thickness(6, 4, 6, 4) };
            all.Click += (_, _) => { file.ShowsAllSignatures = true; Render(); };
            Children.Add(Named(all, "SignExistingAll"));
        }
        if (ExistingSigners.Includes(file.Signer, reports))
        {
            var you = Caption(Loc.Get("file_signed_by_you"));
            var note = new Grid { ColumnSpacing = 8, Margin = new Thickness(6, 4, 0, 0) };
            note.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            note.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            note.Children.Add(new FontIcon { Glyph = "\uE946", FontSize = 14, Foreground = WindowHelpers.ThemeBrush("TextFillColorSecondaryBrush") });
            Grid.SetColumn(you, 1);
            note.Children.Add(Named(you, "SignExistingYou"));
            Children.Add(note);
        }
    }

    private Button Row(FileRow file, VerificationReport report, int index)
    {
        var (glyph, brush, key) = ExistingSigners.Status(report) switch
        {
            Verdict.Valid => ("\uE73E", "SuccessBrush", "Verdict_Valid"),
            Verdict.Invalid => ("\uE783", "DangerBrush", "Verdict_Invalid"),
            _ => ("\uE7BA", "WarningBrush", "Verdict_Unknown"),
        };
        var tint = WindowHelpers.ThemeBrush(brush);
        var name = new TextBlock
        {
            Text = ExistingSigners.Name(report) ?? Loc.Format("Verify_Signature", index + 1), FontWeight = FontWeights.Medium, TextWrapping = TextWrapping.Wrap,
        };
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center, Children = { name } };
        if (key != "Verdict_Valid")
        {
            var problem = Caption(Loc.Get(key));
            problem.Foreground = tint;
            words.Children.Add(problem);
        }
        if (ExistingSigners.Company(report) is { } company) words.Children.Add(Caption(company));
        words.Children.Add(Caption(VerifyPage.FormatTime(ExistingSigners.Time(report))));
        var content = new Grid { ColumnSpacing = 10 };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.Children.Add(new FontIcon { Glyph = glyph, FontSize = 18, Foreground = tint });
        Grid.SetColumn(words, 1);
        content.Children.Add(words);
        var chevron = new FontIcon { Glyph = "\uE76C", FontSize = 12, Foreground = WindowHelpers.ThemeBrush("TextFillColorSecondaryBrush") };
        Grid.SetColumn(chevron, 2);
        content.Children.Add(chevron);
        var row = new Button
        {
            Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            Padding = new Thickness(6), MinHeight = 40, CornerRadius = new CornerRadius(4),
        };
        AutomationProperties.SetName(row, string.Join(" · ", new[] { Loc.Get(key) }.Concat(words.Children.OfType<TextBlock>().Select(line => line.Text)).Distinct()));
        row.Click += async (_, _) =>
        {
            try { await SignatureDetails.ShowAsync(XamlRoot, ActualTheme, file.Path, report, index + 1); }
            catch (Exception error) { AppLog.Error(error); }
        };
        return Named(row, $"SignExistingSigner{index + 1}");
    }

    private static T Named<T>(T element, string id) where T : FrameworkElement
    {
        AutomationProperties.SetAutomationId(element, id);
        return element;
    }

    private static TextBlock Caption(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
    };
}
