using System.ComponentModel;
using System.Diagnostics;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Open only the captured document path. No search, renamed-copy lookup or folder fallback.</summary>
internal static class DocumentFileActions
{
    internal static string UnavailableMessage(string path) =>
        T("Fișierul nu mai este disponibil la locația afișată: ",
            "The file is no longer available at the shown location: ",
            "Файл больше недоступен по указанному пути: ") + CardDetailsView.Display(path);

    internal static bool Available(string path, Action<string> notify)
    {
        try
        {
            if (Path.IsPathRooted(path) && path.IndexOf('"') < 0 &&
                (Path.GetExtension(path).ToLowerInvariant() is ".pdf" or ".xml") && File.Exists(path)) return true;
        }
        catch (Exception error) when (error is IOException or ArgumentException or NotSupportedException or
            System.Security.SecurityException) { }
        notify(UnavailableMessage(path));
        return false;
    }

    internal static void Open(string path, bool reveal, Action<string> notify)
    {
        if (!Available(path, notify)) return;
        try
        {
            var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            var start = reveal
                ? new ProcessStartInfo(Path.Combine(windows, "explorer.exe"),
                    "/select,\"" + path + "\"") { UseShellExecute = false }
                : new ProcessStartInfo(path) { UseShellExecute = true };
            start.WorkingDirectory = windows;
            Process.Start(start)?.Dispose();
        }
        catch (Exception error) when (error is IOException or Win32Exception or InvalidOperationException or
            UnauthorizedAccessException or System.Security.SecurityException or ArgumentException or NotSupportedException)
        {
            if (!File.Exists(path)) { notify(UnavailableMessage(path)); return; }
            notify(reveal
                ? T("Windows nu a putut arăta fișierul în Explorer. Locația sa este afișată în pagină.",
                    "Windows could not show the file in Explorer. Its location is shown on this page.",
                    "Windows не удалось показать файл в Проводнике. Его путь указан на этой странице.")
                : T("Windows nu a putut deschide documentul. Folosește «Arată în dosar» pentru a-l găsi.",
                    "Windows could not open the document. Use Show in Folder to locate it.",
                    "Windows не удалось открыть документ. Нажмите «Показать в папке», чтобы найти его."));
        }
    }
}
