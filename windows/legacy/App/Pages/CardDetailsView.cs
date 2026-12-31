using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using MoldSign.Core;

namespace MoldSign.Legacy;

/// <summary>Public certificate details for a live selection or a disconnected registration.</summary>
internal sealed class CardDetailsView : StackPanel
{
    private readonly TextBlock _notice = Ui.Text("", 13);

    internal CardDetailsView(LegacyCardDetails details, bool connected, Action? save = null, Action? forget = null,
        Action? managePin = null)
    {
        var state = connected ? Ui.Translate("Card conectat") : Ui.Translate("Card înregistrat");
        var fields = new StackPanel();
        fields.Children.Add(Ui.Row(Ui.Text("Detalii certificat", 16, bold: true), Ui.Chip(state)));
        fields.Children.Add(Field("Titular", details.Holder));
        if (details.Organization is { } company) fields.Children.Add(Field(TextCatalog.Get("cert_label_organization"), company));
        fields.Children.Add(Field("Emitent", details.Issuer));
        var dates = string.Format(CultureInfo.InvariantCulture, "{0:dd MM yyyy} – {1:dd MM yyyy}",
            details.NotBefore, details.NotAfter);
        var issue = ValidityIssue(details);
        fields.Children.Add(Field("Valabil", issue == null ? dates : dates + " · " + issue,
            color: issue == null ? Ui.Ink : Ui.Danger));
        fields.Children.Add(Field("Număr de serie", details.SerialNumber, mono: true));
        fields.Children.Add(Field("SHA-256", MoldSign.Desktop.CertificateFingerprint.Full(details.Sha256), mono: true));
        fields.Children.Add(Field("SHA-1", details.Sha1, mono: true));
        var subject = Local("Subiect", "Subject", "Субъект");
        fields.Children.Add(new Expander
        {
            Header = Ui.Text(subject, 13, Ui.Muted),
            Foreground = Ui.Ink, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Margin = new Thickness(0, 8, 0, 0), Content = Value(subject, details.Subject, false, Ui.Ink)
        });
        var actions = new WrapPanel { Margin = new Thickness(0, 6, 0, 0) };
        void AddAction(string title, string id, Action click)
        {
            var button = Ui.Button(title, click);
            button.Margin = new Thickness(0, 6, 8, 0);
            AutomationProperties.SetAutomationId(button, id);
            actions.Children.Add(button);
        }
        AddAction(Local("Exportă certificatul", "Export certificate", "Экспорт сертификата"),
            "ExportCertificate", () => Export(details));
        if (connected && managePin != null) AddAction(TextCatalog.Get("PinChange_Title"), "ChangePinButton", managePin);
        if (connected && managePin != null)
        {
            AddAction(TextCatalog.Get(MoldSign.Desktop.TokenPinMenu.NewWithPuk.TextKey), "NewPinPukButton", () => { });
            ((Button)actions.Children[actions.Children.Count - 1]).IsEnabled = false;
        }
        if (connected && save != null)
            AddAction(Local("Salvează cardul", "Save card", "Сохранить карту"), "SaveCard", save);
        if (forget != null) AddAction("Uită cardul", "ForgetCard", forget);
        fields.Children.Add(actions);
        _notice.Margin = new Thickness(0, 8, 0, 0);
        _notice.Visibility = Visibility.Collapsed;
        fields.Children.Add(_notice);
        Children.Add(Ui.Card(fields));
    }

    private static string Local(string ro, string en, string ru) => TextCatalog.T(ro, en, ru);

    internal static string? ValidityIssue(LegacyCardDetails details) =>
        details.IsExpired ? Local("Certificat expirat", "Certificate expired", "Сертификат истёк")
        : details.IsNotYetValid ? Local("Certificat încă nevalabil", "Not yet valid", "Сертификат ещё не действует")
        : null;

    // Names and reader labels are external text. Never translate them or honor
    // embedded control characters that could obscure the next field.
    internal static string Display(string text) => string.Concat(text.Select(c =>
        char.IsControl(c) || char.GetUnicodeCategory(c) == UnicodeCategory.Format ? $"\\u{(int)c:X4}" : c.ToString()));

    private static Grid Field(string label, string value, bool mono = false, Brush? color = null)
    {
        var row = new Grid { Margin = new Thickness(0, 10, 0, 0) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) });
        var title = Ui.Text(label, 13, Ui.Muted);
        title.VerticalAlignment = VerticalAlignment.Top;
        title.Margin = new Thickness(0, 1, 10, 0);
        var content = Value(Ui.Translate(label), value, mono, color ?? Ui.Ink);
        Grid.SetColumn(content, 1);
        row.Children.Add(title);
        row.Children.Add(content);
        return row;
    }

    private static TextBox Value(string label, string value, bool mono, Brush color)
    {
        var field = new TextBox
        {
            Text = Display(value), IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
            Padding = new Thickness(0), BorderThickness = new Thickness(0), Background = Brushes.Transparent,
            Foreground = color, FontSize = 13, CaretBrush = Ui.Ink
        };
        if (mono) field.FontFamily = new FontFamily("Consolas");
        AutomationProperties.SetName(field, label);
        return field;
    }

    private void Export(LegacyCardDetails details)
    {
        _notice.Visibility = Visibility.Collapsed;
        var dialog = new SaveFileDialog
        {
            Title = Local("Exportă certificatul public", "Export public certificate", "Экспорт открытого сертификата"),
            FileName = "eSemnBun.cer", Filter = "X.509 DER (*.cer)|*.cer|X.509 DER (*.der)|*.der",
            AddExtension = true, CheckPathExists = true, OverwritePrompt = false
        };
        try
        {
            if (dialog.ShowDialog(Window.GetWindow(this)) != true) return;
            var der = details.ExportDer();
            using (var file = new FileStream(dialog.FileName, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                file.Write(der, 0, der.Length);
            _notice.Foreground = Ui.Success;
            _notice.Text = Local("Certificatul a fost exportat.", "Certificate exported.", "Сертификат экспортирован.");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or
            System.Security.SecurityException or ArgumentException or System.Runtime.InteropServices.ExternalException)
        {
            _notice.Foreground = Ui.Danger;
            _notice.Text = Local("Alege un nume nou într-un dosar în care poți salva fișiere.",
                "Choose a new name in a writable folder.", "Выберите новое имя в папке, доступной для записи.");
        }
        _notice.Visibility = Visibility.Visible;
    }
}
