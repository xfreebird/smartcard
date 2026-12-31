using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.Identity;
using MoldSign.Desktop.PhoneSigner;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Only the dedicated button can ask a phone for its saved portrait and document details.</summary>
internal static class PhoneIdentityWindow
{
    internal static void Show(Window owner, PhoneSignerComputer computer, LegacyPhoneSigner signer)
    {
        var preview = computer.Preview;
        var selected = preview.Selected;
        var dialog = PhoneController.WindowFor(owner, Get("cert_label_certificate_details"), "PhoneCertificateDialog", 640);
        var close = Ui.Button(Get("saved_close"), dialog.Close);
        close.IsCancel = true;
        var panel = new Border();
        var status = Ui.Text(Get("phone_preview_hint"), 13, Ui.Muted);
        Action? requestImport = null;
        var import = Ui.Button(Get("phone_preview_get"), () => requestImport?.Invoke());
        AutomationProperties.SetAutomationId(import, "PhonePreviewImport");
        var disclosure = Ui.Card(Ui.Stack(status, import));
        var details = new CardDetailsView(signer.Details, true);
        var body = Ui.Stack(panel, details);
        using var stop = new CancellationTokenSource();
        var open = true;

        bool Live() => open && !stop.IsCancellationRequested &&
            ReferenceEquals(selected, preview.Selected) && signer.IsSameSession(LegacyPhoneSigner.Capture(computer));

        if (selected?.SupportsImport == true) panel.Child = disclosure;
        else if (computer.Token == null) panel.Child = Ui.Text(Get("card_phone_no_import"), 13, Ui.Muted);
        PhoneController.Content(dialog, body, close);

        void Changed()
        {
            if (open && !Live()) dialog.Close();
        }
        void Hide()
        {
            if (!open) return;
            open = false;
            computer.Changed -= Changed;
            preview.Changed -= Changed;
            stop.Cancel();
            panel.Child = null;
            preview.Clear();
            body.Children.Clear();
        }

        requestImport = async () =>
        {
            if (selected == null || !selected.SupportsImport || !Live() || preview.Busy ||
                !ReferenceEquals(signer.Session, computer.SessionFor(selected))) return;
            import.IsEnabled = false;
            details.IsEnabled = false;
            status.Foreground = Ui.Brand;
            status.Text = Get("phone_preview_wait");
            try
            {
                await computer.ImportPreviewAsync(selected, stop.Token);
                if (!Live() || preview.Document is not { } document) return;
                var portrait = new Border
                {
                    Width = 138, Height = 178, Background = Ui.Canvas, VerticalAlignment = VerticalAlignment.Top,
                    Margin = new Thickness(0, 0, 16, 0), Child = Ui.Text(Get("phone_preview_wait"), 12, Ui.Muted)
                };
                var fields = new DockPanel { Children = { portrait, Fields(document) } };
                panel.Child = Ui.Card(Ui.Stack(Ui.Text(Get("phone_preview_source"), 16, bold: true), fields,
                    Ui.Text(T("Datele sunt afișate temporar. Închide fereastra pentru a le ascunde.",
                        "These details are temporary. Close the window to hide them.",
                        "Данные показаны временно. Закройте окно, чтобы скрыть их."), 13, Ui.Muted)));
                await preview.DecodePortraitAsync<BitmapSource>(value => Task.Run(() => Decode(value)), image =>
                {
                    if (!Live() || !ReferenceEquals(document, preview.Document)) return;
                    portrait.Child = image == null ? Ui.Text(Get("identity_photo_unavailable"), 13, Ui.Muted)
                        : new Image { Source = image, Stretch = Stretch.Uniform };
                });
            }
            catch (Exception error)
            {
                if (!Live()) return;
                preview.Clear();
                details.IsEnabled = true;
                status.Foreground = Ui.Danger;
                status.Text = Get(error switch
                {
                    PhoneSignerException { Code: PhoneSignerFailureCode.Declined or PhoneSignerFailureCode.Cancelled }
                        or OperationCanceledException => "phone_preview_declined",
                    PhoneSignerException { Code: PhoneSignerFailureCode.Busy } => "phone_preview_busy",
                    PhoneSignerException { Code: PhoneSignerFailureCode.NoCard } => "phone_preview_missing",
                    PhoneSignerException { Code: PhoneSignerFailureCode.CardChanged } => "phone_preview_mismatch",
                    _ => "phone_preview_failed"
                });
                panel.Child = disclosure;
            }
            finally { if (open) import.IsEnabled = true; }
        };

        computer.Changed += Changed;
        preview.Changed += Changed;
        dialog.Deactivated += (_, _) =>
        {
            if (open && (preview.Busy || preview.Document != null)) dialog.Close();
        };
        dialog.Closing += (_, _) => Hide();
        try { if (Live()) dialog.ShowDialog(); }
        finally { Hide(); }
    }

    internal static StackPanel Fields(IdentityDocument document)
    {
        var fields = new StackPanel();
        void Field(string key, string? raw)
        {
            if (raw == null || string.IsNullOrWhiteSpace(raw)) return;
            var label = Ui.Text(Get(key), 12, Ui.Muted);
            if (fields.Children.Count > 0) label.Margin = new Thickness(0, 8, 0, 0);
            var value = Ui.Text("", 14, bold: true);
            value.Text = CardDetailsView.Display(raw);
            fields.Children.Add(label);
            fields.Children.Add(value);
        }
        Field("identity_name", document.FullName ?? (document.Surname + " " + document.GivenNames).Trim());
        Field("identity_personal", document.PersonalNumber);
        Field("identity_number", document.DocumentNumber);
        Field("identity_birth", Printed(document.FullBirthDate ?? document.BirthDate, false));
        Field("identity_expiry", Printed(document.ExpiryDate, true));
        Field("identity_nationality", document.Nationality);
        Field("identity_state", document.IssuingState);
        if (document.Sex is "M" or "F") Field("identity_sex", document.Sex);
        Field("identity_place", document.BirthPlace);
        Field("identity_address", document.Address);
        return fields;
    }

    // Same century rule as the desktop IdentityDates helper, without DateOnly.
    private static string Printed(string date, bool expiry)
    {
        if (date.Length is not (6 or 8) || date.Any(ch => ch < '0' || ch > '9')) return date;
        var month = date.Substring(date.Length - 4, 2);
        var day = date.Substring(date.Length - 2);
        var year = date.Substring(0, date.Length - 4);
        if (date.Length == 6)
        {
            var today = DateTime.Today;
            var candidate = (expiry ? 2000 : today.Year / 100 * 100) + int.Parse(year, CultureInfo.InvariantCulture);
            if (!expiry && string.CompareOrdinal(candidate.ToString("D4", CultureInfo.InvariantCulture) + month + day,
                    today.ToString("yyyyMMdd", CultureInfo.InvariantCulture)) > 0) candidate -= 100;
            year = candidate.ToString("D4", CultureInfo.InvariantCulture);
        }
        return $"{day} {month} {year}";
    }

    internal static BitmapSource? Decode(IdentityDocument document)
    {
        byte[]? data = null;
        try
        {
            if (document.PortraitIsJpeg2000)
            {
                data = PortraitPage.Of(document);
                return data == null ? null : PdfRenderer.Render(data, 0).Image;
            }
            data = document.Portrait.ToArray();
            using var stream = new MemoryStream(data, writable: false);
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
            image.DecodePixelWidth = Math.Min(document.PortraitSize.Width, 320);
            image.StreamSource = stream;
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (Exception) { return null; }
        finally { if (data != null) Array.Clear(data, 0, data.Length); }
    }
}
