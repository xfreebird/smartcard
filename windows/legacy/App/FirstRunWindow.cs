using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Asks once how the app stays available: at sign-in, and when a card or token is connected. Both start off,
/// nothing changes before the button, and Settings has the same two choices.</summary>
internal static class FirstRunWindow
{
    internal static void Show(Window owner, AppPreferences preferences, bool preview = false)
    {
        var work = SystemParameters.WorkArea;
        var window = new Window { Owner = owner, Title = "eSemnBun", Width = Math.Min(540, work.Width), MaxHeight = work.Height,
            SizeToContent = SizeToContent.Height, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            ShowInTaskbar = false, ResizeMode = ResizeMode.NoResize, Background = Ui.Canvas, Foreground = Ui.Ink,
            FontFamily = new FontFamily("Segoe UI"), FontSize = 14 };
        AutomationProperties.SetAutomationId(window, "FirstRun");
        var body = new StackPanel { Margin = new Thickness(28, 24, 28, 24) };
        void Add(FrameworkElement element, double above)
        {
            element.Margin = new Thickness(0, above, 0, 0);
            body.Children.Add(element);
        }
        CheckBox Choice(string id, string title, string detail, bool on, bool available)
        {
            var box = new CheckBox { Content = Ui.Text(title, 14, bold: true), IsChecked = on, IsEnabled = available,
                Foreground = Ui.Ink, VerticalContentAlignment = VerticalAlignment.Center, Padding = new Thickness(6, 0, 0, 0) };
            AutomationProperties.SetAutomationId(box, id);
            AutomationProperties.SetName(box, title);
            AutomationProperties.SetHelpText(box, detail);
            var note = Ui.Text(detail, 13, Ui.Muted);
            note.Margin = new Thickness(20, 5, 0, 0);
            Add(Ui.Card(new StackPanel { Children = { box, note } }), 8);
            return box;
        }

        Add(Ui.Text(Get("Onboarding_Title"), 22, bold: true), 0);
        Add(Ui.Text(Get("Onboarding_Body"), 14, Ui.Muted), 6);
        Add(Ui.Text(Get("Onboarding_Choices"), 15, bold: true), 22);
        var taken = T("O altă instalare eSemnBun folosește deja această opțiune.",
            "Another eSemnBun installation already uses this option.", "Эту настройку уже использует другая установка eSemnBun.");
        var mode = preview ? StartupRegistration.Mode.Off : StartupRegistration.Read();
        var startup = Choice("FirstRunStartAtLogin", Get("Onboarding_StartAtLogin"), mode switch
            {
                StartupRegistration.Mode.Conflict => taken,
                StartupRegistration.Mode.Managed => Get("Settings_StartupManaged"),
                _ => Get("Onboarding_StartupDetail")
            }, mode is StartupRegistration.Mode.On or StartupRegistration.Mode.Managed,
            mode is StartupRegistration.Mode.On or StartupRegistration.Mode.Off);
        var free = preview || BackgroundCardMonitor.Available;
        var insertion = Choice("FirstRunOpenOnCard",
            T("Deschide eSemnBun când introduc cardul sau conectez tokenul", "Open eSemnBun when I insert a card or connect a token",
                "Открывать eSemnBun, когда я вставляю карту или подключаю токен"),
            free ? T("Un program mic urmărește cititorul și când aplicația este închisă. Nu citește PIN-ul și nu semnează.",
                "A small helper watches the reader while the app is closed. It does not read the PIN or sign.",
                "Небольшая программа следит за считывателем, когда приложение закрыто. Она не читает PIN и не подписывает.") : taken,
            !preview && preferences.OpenOnCard && BackgroundCardMonitor.Registered, free);
        Add(Ui.Text(Get("Onboarding_ChangeLater"), 13, Ui.Muted), 14);
        var status = Ui.Text("", 13, Ui.Danger);
        status.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(status, "FirstRunStatus");
        Add(status, 10);

        var busy = false;
        var start = Ui.Button(Get("Onboarding_GetStarted"), () => { }, primary: true);
        start.IsDefault = true;
        start.MinWidth = 140;
        start.HorizontalAlignment = HorizontalAlignment.Right;
        AutomationProperties.SetAutomationId(start, "FirstRunStart");
        start.Click += async (_, _) =>
        {
            if (busy) return;
            if (preview) { window.Close(); return; }
            busy = true;
            body.IsEnabled = false;
            var done = true;
            var wanted = startup.IsChecked == true;
            if (startup.IsEnabled && wanted != (StartupRegistration.Read() == StartupRegistration.Mode.On) &&
                !StartupRegistration.Set(wanted))
            {
                done = false;
                startup.IsChecked = !wanted;
            }
            wanted = insertion.IsChecked == true;
            if (free && wanted != (preferences.OpenOnCard && BackgroundCardMonitor.Registered) &&
                !(await BackgroundCardMonitor.ChangeAsync(preferences, wanted)).Success)
            {
                done = false;
                insertion.IsChecked = !wanted;
            }
            busy = false;
            body.IsEnabled = true;
            if (done) { window.Close(); return; }
            status.Text = T("Windows nu a permis această opțiune. Poți continua și încerca din nou în Setări.",
                "Windows did not allow this option. You can continue and try again in Settings.",
                "Windows не разрешила эту настройку. Можно продолжить и повторить попытку в настройках.");
            status.Visibility = Visibility.Visible;
            AutomationProperties.SetHelpText(start, status.Text);
        };
        window.Closing += (_, e) => e.Cancel = busy;
        Add(start, 18);
        window.Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        window.ShowDialog();
        if (preview) return;
        preferences.FirstRunDone = true;
        preferences.Save();
    }
}
