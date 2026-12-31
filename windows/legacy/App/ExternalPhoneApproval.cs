using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

internal static class ExternalPhoneApproval
{
    internal static bool Show(Window owner, LegacyCardDetails certificate, string requester,
        string description, LegacySigningOptions options, string destination, Func<bool> current)
    {
        var window = new Window
        {
            Owner = owner, Icon = owner.Icon,
            Title = "eSemnBun · " + T("Confirmă semnarea", "Approve signing", "Подтверждение подписи"),
            Width = Math.Min(620, SystemParameters.WorkArea.Width), MaxHeight = SystemParameters.WorkArea.Height,
            SizeToContent = SizeToContent.Height, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            ShowInTaskbar = false, Background = Ui.Canvas, Foreground = Ui.Ink,
            FontFamily = owner.FontFamily, FontSize = 14, UseLayoutRounding = true
        };
        var settled = ForegroundWindow.Present(window);
        AutomationProperties.SetAutomationId(window, "BrowserPhoneApproval");
        var cancel = Ui.Button(Get("Action_Cancel"), () => window.DialogResult = false);
        cancel.IsCancel = true;
        var accept = Ui.Button(T("Continuă pe telefon", "Continue on phone", "Продолжить на телефоне"),
            () => { if (settled()) window.DialogResult = current(); }, true);
        accept.IsDefault = true;
        var body = Ui.Stack(
            Ui.Text(T("Confirmă semnarea", "Approve signing", "Подтверждение подписи"), 22, bold: true),
            Ui.Text(CardDetailsView.Display(requester), 15, Ui.Brand),
            Ui.Card(Ui.Stack(Ui.Text(CardDetailsView.Display(description), 14, bold: true),
                Ui.Text(options.Format.ToString(), 13, Ui.Muted), Ui.Text(CardDetailsView.Display(destination), 13, Ui.Muted))),
            Ui.Card(new CardDetailsView(certificate, true)),
            Ui.Text(T("Aprobarea și PIN-ul cardului se cer pe telefon. PIN-ul nu ajunge pe acest computer.",
                "Approve and enter the card PIN on your phone. The PIN is never sent to this computer.",
                "Подтвердите запрос и введите PIN-код карты на телефоне. PIN-код не передаётся на этот компьютер."), 13, Ui.Muted));
        var footer = Ui.Row(cancel, accept);
        footer.Margin = new Thickness(0, 16, 0, 0);
        var panel = new DockPanel { Margin = new Thickness(24) };
        DockPanel.SetDock(footer, Dock.Bottom);
        panel.Children.Add(footer);
        panel.Children.Add(new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        window.Content = panel;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        timer.Tick += (_, _) => { if (window.IsVisible && !current()) window.DialogResult = false; };
        window.Loaded += (_, _) => timer.Start();
        window.Closed += (_, _) => timer.Stop();
        return current() && window.ShowDialog() == true;
    }
}
