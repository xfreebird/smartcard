using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using MoldSign.Core;
using Forms = System.Windows.Forms;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

// A local path grants access to this running bridge only, independently of MCP.
internal sealed class BridgeNativePanel : StackPanel
{
    private readonly LegacyBridgeHost _host;
    private readonly TextBlock _error = Ui.Text("", 13, Ui.Danger);
    private static string Title => T("Aplicații locale", "Local applications", "Локальные приложения");

    internal BridgeNativePanel(LegacyBridgeHost host)
    {
        _host = host;
        Render();
    }

    private void Render()
    {
        Children.Clear();
        var folder = _host.NativeFolder;
        var action = folder is null ? T("Alege dosarul", "Choose folder", "Выбрать папку")
            : T("Revocă", "Revoke", "Отозвать");
        var button = Ui.Button(action, () =>
        {
            if (folder is null) ChooseFolder();
            else { _host.RevokeNativeFolder(); Render(); }
        });
        AutomationProperties.SetAutomationId(button, "BridgeNativeAccess");
        var card = Ui.Stack(Ui.Row(Ui.Text(Title, bold: true), button), Ui.Text(T(
            "Aplicațiile locale pot cere câte un fișier din acest dosar până când oprești conexiunea. Confirmi fiecare citire și fiecare semnătură. Fișierele semnate primesc nume noi.",
            "Local applications can request one file at a time from this folder until you stop the connection. Confirm each read and each signature. Signed files get new names.",
            "Локальные приложения могут запрашивать по одному файлу из этой папки до отключения. Подтверждайте каждое чтение и подпись. Подписанные файлы получают новые имена."), 13, Ui.Muted));
        if (folder != null) card.Children.Add(Ui.Text(folder, 13, Ui.Ink, true));
        Children.Add(Ui.Card(card));
        _error.Visibility = Visibility.Collapsed;
        Children.Add(_error);
    }

    private sealed class Owner(Window window) : Forms.IWin32Window
    {
        public IntPtr Handle => new WindowInteropHelper(window).Handle;
    }

    private void ChooseFolder()
    {
        var owner = Window.GetWindow(this);
        if (owner is null || !_host.IsRunning) return;
        try
        {
            using var picker = new Forms.FolderBrowserDialog { Description = Title, ShowNewFolderButton = true };
            if (picker.ShowDialog(new Owner(owner)) != Forms.DialogResult.OK) return;
            var text = T(
                "Permiți aplicațiilor locale să solicite semnarea fișierelor din acest dosar? Vei confirma fiecare cerere. Această permisiune nu este partajată cu MCP sau site-urile web.",
                "Allow local applications to request signatures for files in this folder? You will confirm every request. This permission is separate from MCP and websites.",
                "Разрешить локальным приложениям запрашивать подпись файлов в этой папке? Подтверждайте каждый запрос. Разрешение не распространяется на MCP или сайты.");
            if (MessageBox.Show(owner, text + "\n\n" + picker.SelectedPath, Title, MessageBoxButton.YesNo,
                MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
            _host.AllowNativeFolder(picker.SelectedPath, path => ConfirmRead(owner, path));
            Render();
        }
        catch (Exception)
        {
            _error.Text = T("Alege un dosar local în care poți salva fișiere.",
                "Choose a writable local folder.", "Выберите локальную папку с доступом для записи.");
            _error.Visibility = Visibility.Visible;
        }
    }

    private static bool ConfirmRead(Window owner, string path)
    {
        if (owner.Dispatcher.HasShutdownStarted) return false;
        return owner.Dispatcher.Invoke(() =>
        {
            if (!owner.IsLoaded || !owner.IsEnabled || owner.OwnedWindows.Count != 0 || ComponentDispatcher.IsThreadModal)
                return false;
            var title = T("Permiți citirea acestui fișier?", "Allow this file to be read?", "Разрешить чтение файла?");
            var note = T(
                "O aplicație locală solicită fișierul de mai jos. Identitatea aplicației nu poate fi verificată. Continuă doar dacă ai inițiat cererea. Semnarea se confirmă separat.",
                "A local application requested this file. Its identity cannot be verified. Continue only if you initiated the request. Signing requires a separate approval.",
                "Локальное приложение запросило этот файл. Установить подлинность приложения невозможно. Продолжайте, только если сами отправили запрос. Подпись подтверждается отдельно.");
            return MessageBox.Show(owner, note + "\n\n" + path, title, MessageBoxButton.YesNo,
                MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes;
        });
    }
}
