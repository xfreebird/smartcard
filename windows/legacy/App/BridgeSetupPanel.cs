using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Microsoft.Win32;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

// The DNS lookup and identity import are explicit actions. Opening this page
// checks only the local identity and never opens a site or changes a trust store.
internal sealed class BridgeSetupPanel : StackPanel
{
    private readonly TextBlock _status = Ui.Text("", bold: true);
    private readonly TextBlock _note = Ui.Text("", 13, Ui.Muted);
    private readonly TextBlock _resolution = Ui.Text("", 13, Ui.Muted);
    private readonly Button _check;
    private readonly Button _import;
    private readonly Action _refresh;

    internal BridgeSetupPanel(bool active, Action refresh, Action? start = null)
    {
        _refresh = refresh;
        _import = Ui.Button(T("Importă .p12", "Import .p12", "Импорт .p12"), Import);
        _check = Ui.Button(T("Verifică DNS", "Check DNS", "Проверить DNS"), CheckName);
        AutomationProperties.SetAutomationId(_import, "BrowserImportIdentity");
        AutomationProperties.SetAutomationId(_check, "BrowserCheckDns");
        AutomationProperties.SetAutomationId(_status, "BrowserServiceStatus");
        AutomationProperties.SetAutomationId(_resolution, "BrowserDnsStatus");
        _resolution.Visibility = Visibility.Collapsed;
        var identity = Ui.Text("", 13, bold: true);
        AutomationProperties.SetAutomationId(identity, "BrowserIdentityStatus");
        var summary = new StackPanel { Children = { identity, _note } };
        _note.Margin = new Thickness(0, 4, 12, 0);
        var scope = Ui.Text(T("localhost.cts.md trebuie să indice 127.0.0.1.",
            "localhost.cts.md must resolve to 127.0.0.1.",
            "Адрес localhost.cts.md должен указывать на 127.0.0.1."), 13, Ui.Muted);
        scope.Margin = new Thickness(0, 0, 12, 0);
        var technical = new Expander
        {
            Header = T("Certificat HTTPS și DNS", "HTTPS certificate and DNS", "Сертификат HTTPS и DNS"), Foreground = Ui.Ink,
            Margin = new Thickness(0, 10, 0, 0),
            Content = new StackPanel { Margin = new Thickness(0, 10, 0, 0),
                Children = { Ui.Row(summary, _import), Ui.Row(scope, _check), _resolution } }
        };
        AutomationProperties.SetAutomationId(technical, "BrowserConnectionDetails");
        var service = new StackPanel { Children = { _status }, Margin = new Thickness(0, 0, 12, 0) };
        var heading = new Grid { ColumnDefinitions = { new ColumnDefinition(), new ColumnDefinition { Width = GridLength.Auto } } };
        heading.Children.Add(service);
        if (!active && start != null)
        {
            var body = Ui.Text(Get("browser_service_off_body"), 13, Ui.Muted);
            body.Margin = new Thickness(0, 4, 0, 0);
            service.Children.Add(body);
            var begin = Ui.Button(Get("browser_start"), start, primary: true);
            begin.VerticalAlignment = VerticalAlignment.Center;
            begin.MinWidth = 96;
            AutomationProperties.SetAutomationId(begin, "BrowserStartService");
            Grid.SetColumn(begin, 1);
            heading.Children.Add(begin);
        }
        // Settings has its own line with the state and the button.
        var content = new StackPanel();
        if (start != null) content.Children.Add(heading);
        else technical.Margin = new Thickness(0);
        content.Children.Add(technical);
        Children.Add(Ui.Card(content));
        if (active)
        {
            _status.Text = Get("Bridge_On");
            _status.Foreground = Ui.Success;
            _import.Visibility = identity.Visibility = Visibility.Collapsed;
            _note.Text = T("Conexiune locală HTTPS pe portul 18443.",
                "Local HTTPS connection on port 18443.",
                "Локальное подключение HTTPS через порт 18443.");
        }
        else
        {
            _status.Text = Get("browser_service_off_title");
            _status.Foreground = Ui.Warning;
            identity.Text = T("Identitate HTTPS", "HTTPS identity", "Сертификат HTTPS");
            Loaded += async (_, _) =>
            {
                var available = await Task.Run(() => LegacyBridgeHost.IdentityAvailable);
                if (!IsLoaded) return;
                identity.Text = available
                    ? T("Identitate HTTPS disponibilă", "HTTPS identity available", "Сертификат HTTPS доступен")
                    : T("Este necesară identitatea HTTPS", "HTTPS identity required", "Нужен сертификат HTTPS");
                // Start cannot work without it: show where to import it.
                if (!available) { identity.Foreground = Ui.Warning; technical.IsExpanded = true; }
                _note.Text = T("Folosește localhost.p12 furnizat pentru MoldSign. Nu importa certificatul personal.",
                    "Use the localhost.p12 supplied for MoldSign. Do not import your personal certificate.",
                    "Используйте файл localhost.p12 для MoldSign. Не импортируйте личный сертификат.");
            };
        }
    }

    private async void CheckName()
    {
        _check.IsEnabled = false;
        _resolution.Visibility = Visibility.Visible;
        _resolution.Text = T("Se verifică numele local…", "Checking the local name…", "Проверка локального имени…");
        var ok = await LegacyBridgeHost.ResolveNameAsync();
        _resolution.Foreground = ok ? Ui.Success : Ui.Warning;
        _resolution.Text = ok
            ? T("Windows a găsit adresa locală. Browserul poate folosi alte setări DNS.",
                "Windows found the local address. Your browser may use different DNS settings.",
                "Windows нашла локальный адрес. В браузере могут быть другие настройки DNS.")
            : T("Windows nu găsește adresa locală. Protecția DNS Rebind a routerului poate bloca numele. Cere administratorului să verifice localhost.cts.md.",
                "Windows could not resolve the local address. The router’s DNS rebind protection may block it. Ask your administrator to check localhost.cts.md.",
                "Windows не нашла локальный адрес. Защита маршрутизатора от DNS Rebind может блокировать имя. Попросите администратора проверить localhost.cts.md.");
        _check.IsEnabled = true;
    }

    private async void Import()
    {
        var owner = Window.GetWindow(this);
        var picker = new OpenFileDialog
        {
            Title = T("Importă identitatea HTTPS", "Import HTTPS identity", "Импорт сертификата HTTPS"),
            Filter = "PKCS #12 (*.p12, *.pfx)|*.p12;*.pfx",
            CheckFileExists = true,
            Multiselect = false
        };
        try
        {
            if (picker.ShowDialog(owner) != true) return;
            if (MessageBox.Show(owner, T(
                "Folosește acest fișier pentru localhost.cts.md? Acesta va înlocui copia locală a acestei versiuni de eSemnBun.",
                "Use this file for localhost.cts.md? This replaces the local copy for this version of eSemnBun.",
                "Использовать этот файл для localhost.cts.md? Он заменит локальную копию этой версии eSemnBun."),
                picker.Title, MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes)
                return;
            _import.IsEnabled = false;
            var path = picker.FileName;
            await Task.Run(() => LegacyBridgeHost.ImportIdentity(path));
            if (IsLoaded) _refresh();
        }
        catch (Exception error)
        {
            _note.Foreground = Ui.Danger;
            _note.Text = error is InvalidOperationException
                ? T("MSIGN_TLS_P12 stabilește identitatea. Verifică această setare.",
                    "MSIGN_TLS_P12 sets the identity. Check that setting.",
                    "Сертификат задан в MSIGN_TLS_P12. Проверьте эту настройку.")
                : T("Import nereușit. Verifică fișierul localhost.p12 și perioada de valabilitate.",
                    "Import failed. Check the localhost.p12 file and its validity period.",
                    "Не удалось импортировать. Проверьте файл localhost.p12 и срок его действия.");
        }
        finally { _import.IsEnabled = true; }
    }
}
