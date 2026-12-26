using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>The phone reads the one-time offer and submits its answer. Nothing is typed on the PC.</summary>
internal static class PhonePairingWindow
{
    internal static bool Show(Window owner, PhoneSignerComputer phone, string radioHint)
    {
        var dialog = PhoneController.WindowFor(owner, Get("phone_pair_title"), "PhonePairingDialog", 580);
        var paired = false;
        dialog.SizeChanged += (_, _) =>
        {
            if (!dialog.IsVisible) return;
            var work = SystemParameters.WorkArea;
            dialog.Top = Math.Max(work.Top, Math.Min(work.Bottom - dialog.ActualHeight,
                owner.Top + (owner.ActualHeight - dialog.ActualHeight) / 2));
        };
        var body = new StackPanel();
        var close = Ui.Button(Get("Action_Cancel"), dialog.Close);
        close.IsCancel = true;
        Action? begin = null;
        var renew = Ui.Button(Get("phone_pair_new_code"), () => begin?.Invoke(), true);
        renew.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(renew, "PhonePairingRenew");
        PhoneController.Content(dialog, body, close, renew);

        begin = () =>
        {
            try { phone.BeginPairing(); }
            catch (Exception) { Failure(); }
        };
        void Failure()
        {
            body.Children.Clear();
            body.Children.Add(Ui.Text(Get("phone_pair_unavailable"), 16, Ui.Danger, true));
            renew.Visibility = Visibility.Collapsed;
        }
        void Refresh()
        {
            if (!dialog.IsVisible) return;
            body.Children.Clear();
            var state = PhonePairingView.From(phone);
            if (state == null || state.Kind == PhonePairingKind.Done)
            {
                paired = state?.Kind == PhonePairingKind.Done;
                dialog.Close();
                return;
            }
            renew.Visibility = state.Kind is PhonePairingKind.Expired or PhonePairingKind.Failed
                ? Visibility.Visible : Visibility.Collapsed;
            var title = state.Kind == PhonePairingKind.Code
                ? Format("phone_pair_code_title", CardDetailsView.Display(state.Phone))
                : Get("phone_pair_title");
            body.Children.Add(Ui.Text(title, 20, bold: true));
            FrameworkElement content;
            if (state.Kind == PhonePairingKind.Scan && state.Url != null)
            {
                var picture = CodeImage(state.Url);
                if (picture == null) { Failure(); return; }
                var instructions = Ui.Stack(Step(1, "phone_pair_step_camera"), Step(2, "phone_pair_step_scan"),
                    Step(3, "phone_pair_step_confirm"));
                instructions.VerticalAlignment = VerticalAlignment.Center;
                picture.Margin = new Thickness(0, 0, 18, 0);
                var scan = new DockPanel { Children = { picture, instructions } };
                content = Ui.Stack(scan, Ui.Text(Get("phone_pair_waiting"), 14, Ui.Brand, true),
                    Ui.Text(Get("phone_pair_privacy"), 13, Ui.Muted));
            }
            else if (state.Kind == PhonePairingKind.Code)
            {
                var digits = Ui.Text(state.SpacedCode, 50, Ui.Brand, true);
                digits.FontFamily = new FontFamily("Consolas");
                digits.HorizontalAlignment = HorizontalAlignment.Center;
                AutomationProperties.SetAutomationId(digits, "PhonePairingCode");
                AutomationProperties.SetName(digits, string.Join(" ", state.Code.Select(c => c.ToString())));
                var code = Ui.Stack(Ui.Card(digits), Ui.Text(Get("phone_pair_code_body")));
                if (state.AttemptsLeft is int left)
                {
                    var warning = Ui.Text(Format("phone_pair_code_wrong", left), 14, Ui.Warning);
                    warning.Margin = new Thickness(0, 10, 0, 0);
                    AutomationProperties.SetAutomationId(warning, "PhonePairingWrongCode");
                    code.Children.Add(warning);
                }
                content = code;
            }
            else
            {
                var reason = state.Kind switch
                {
                    PhonePairingKind.Expired => Get("phone_pair_expired"),
                    PhonePairingKind.Failed => Get("phone_pair_failed"),
                    PhonePairingKind.Unavailable => Get("phone_pair_unavailable"),
                    PhonePairingKind.BluetoothOff => Get("phone_bluetooth_off"),
                    PhonePairingKind.BluetoothDenied => Get("phone_bluetooth_denied"),
                    _ => T("Adaptor indisponibil", "Adapter unavailable", "Адаптер недоступен")
                };
                var text = Ui.Text(reason, 16, Ui.Warning, true);
                AutomationProperties.SetAutomationId(text, "PhonePairingNotice");
                var detail = state.Kind == PhonePairingKind.Expired ? Get("phone_pair_privacy") : radioHint;
                content = Ui.Stack(text, Ui.Text(detail, 14, Ui.Muted));
            }
            content.Margin = new Thickness(0, 18, 0, 0);
            body.Children.Add(content);
        }

        dialog.Loaded += (_, _) => begin?.Invoke();
        phone.Changed += Refresh;
        try { dialog.ShowDialog(); }
        finally
        {
            phone.Changed -= Refresh;
            body.Children.Clear();
            phone.EndPairing();
        }
        return paired;
    }

    private static DockPanel Step(int index, string key)
    {
        var number = Ui.Chip(index.ToString());
        number.VerticalAlignment = VerticalAlignment.Top;
        number.Margin = new Thickness(0, 0, 10, 0);
        return new DockPanel { Children = { number, Ui.Text(Get(key)) } };
    }

    private static Image? CodeImage(string offer)
    {
        if (QrCode.Create(offer) is not { } qr) return null;
        // Keep a white quiet zone even in dark mode. No file, URI navigation or clipboard.
        const int pad = QrCode.QuietZone;
        var side = qr.Size + 2 * pad;
        var pixels = new byte[side * side];
        for (var y = 0; y < side; y++)
            for (var x = 0; x < side; x++)
                pixels[y * side + x] = x >= pad && y >= pad && x < side - pad && y < side - pad &&
                    qr[x - pad, y - pad] ? (byte)0 : (byte)255;
        var code = BitmapSource.Create(side, side, 96, 96, PixelFormats.Gray8, null, pixels, side);
        code.Freeze();
        var size = side * Math.Max(1, 220 / side);
        var image = new Image { Width = size, Height = size, Source = code, SnapsToDevicePixels = true };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.NearestNeighbor);
        AutomationProperties.SetAutomationId(image, "PhonePairingQr");
        AutomationProperties.SetName(image, Get("phone_pair_qr_label"));
        return image;
    }
}
