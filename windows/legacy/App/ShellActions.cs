using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Shell;
using Microsoft.Win32;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Fixed tasks and classic Explorer verbs. No document history is sent to the shell.</summary>
internal static class ShellActions
{
    private static string Executable => typeof(ShellActions).Assembly.Location;
    private const string Root = @"Software\Classes\*\shell";
    private const string Owner = "eSemnBunOwner";
    private static readonly string[] Verbs = ["eSemnBun", "eSemnBunVerify"];

    internal static void InstallJumpList()
    {
        if (Application.Current is not { } application) return;
        try
        {
            var list = new JumpList { ShowFrequentCategory = false, ShowRecentCategory = false };
            void Action(string argument, string title)
            {
                list.JumpItems.Add(new JumpTask
                {
                    ApplicationPath = Executable, Arguments = argument,
                    IconResourcePath = Executable, IconResourceIndex = 0,
                    WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory,
                    Title = Get(title), Description = Get(title)
                });
            }
            Action("--sign", "NavSign.Content");
            Action("--verify", "NavVerify.Content");
            Action("--documents", "NavActivity.Content");
            Action("--browser", "ui_browser");
            Action("--settings", "SettingsPageTitle.Text");
            JumpList.SetJumpList(application, list);
            list.Apply();
        }
        catch (Exception error) when (Unavailable(error))
        {
            // Explorer may disable task lists by policy. Commands remain available in the window.
        }
    }

    private static string Command(string verb) =>
        $"\"{Executable}\" {(verb == Verbs[0] ? "--sign" : "--verify")} \"%1\"";

    private static string Label(string verb) => verb == Verbs[0]
        ? T("Semnează cu eSemnBun", "Sign with eSemnBun", "Подписать с eSemnBun")
        : T("Verifică cu eSemnBun", "Verify with eSemnBun", "Проверить с eSemnBun");

    private static bool Owned(RegistryKey key) =>
        string.Equals(key.GetValue(Owner) as string, Executable, StringComparison.OrdinalIgnoreCase);

    private static bool Matches(RegistryKey? key, string verb)
    {
        if (key == null || !Owned(key)) return false;
        using var command = key.OpenSubKey("command");
        return string.Equals(command?.GetValue("") as string, Command(verb), StringComparison.OrdinalIgnoreCase);
    }

    internal static bool ExplorerEnabled
    {
        get
        {
            try
            {
                using var root = Registry.CurrentUser.OpenSubKey(Root);
                foreach (var verb in Verbs)
                {
                    using var key = root?.OpenSubKey(verb);
                    if (!Matches(key, verb)) return false;
                }
                return true;
            }
            catch (Exception error) when (Unavailable(error)) { return false; }
        }
    }

    // Do not shadow an installer, change an unrelated verb, or recursively remove
    // a subtree. A different executable path is another installation.
    private static bool CanChange(RegistryKey? root, string verb, bool enable)
    {
        using var key = root?.OpenSubKey(verb);
        if (key == null)
        {
            if (!enable) return true;
            using var machine = Registry.LocalMachine.OpenSubKey(Root + "\\" + verb);
            return machine == null;
        }
        if (!Owned(key) ||
            key.GetSubKeyNames().Any(name => !name.Equals("command", StringComparison.OrdinalIgnoreCase)) ||
            key.GetValueNames().Any(name => name is not ("" or "Icon" or "MUIVerb" or Owner))) return false;
        using var command = key.OpenSubKey("command");
        return command == null || (command.SubKeyCount == 0 && command.GetValueNames().All(name => name == "") &&
            (command.ValueCount == 0 || Matches(key, verb)));
    }

    private static void Remove(RegistryKey root, string verb)
    {
        if (!CanChange(root, verb, false)) return;
        using (var key = root.OpenSubKey(verb, writable: true))
        {
            if (key == null || !Owned(key)) return;
            key.DeleteSubKey("command", throwOnMissingSubKey: false);
        }
        root.DeleteSubKey(verb, throwOnMissingSubKey: false);
    }

    internal static bool SetExplorer(bool enabled)
    {
        try
        {
            using var root = enabled ? Registry.CurrentUser.CreateSubKey(Root)
                : Registry.CurrentUser.OpenSubKey(Root, writable: true);
            if (root == null) return !enabled;
            if (Verbs.Any(verb => !CanChange(root, verb, enabled))) return false;
            var created = new List<string>();
            try
            {
                foreach (var verb in Verbs)
                {
                    if (!enabled) { Remove(root, verb); continue; }
                    using var key = root.CreateSubKey(verb);
                    if (key == null) throw new IOException();
                    if (key.ValueCount == 0 && key.SubKeyCount == 0)
                    {
                        key.SetValue(Owner, Executable);
                        created.Add(verb);
                    }
                    if (!Owned(key)) throw new IOException();
                    key.SetValue("", Label(verb));
                    key.SetValue("MUIVerb", Label(verb));
                    key.SetValue("Icon", $"\"{Executable}\",0");
                    using var command = key.CreateSubKey("command");
                    if (command == null) throw new IOException();
                    command.SetValue("", Command(verb));
                }
            }
            catch
            {
                foreach (var verb in created) Remove(root, verb);
                throw;
            }
            SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero); // SHCNE_ASSOCCHANGED
            return ExplorerEnabled == enabled;
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private static bool Unavailable(Exception error) => error is IOException or UnauthorizedAccessException or
        System.Security.SecurityException or ExternalException or ArgumentException or InvalidOperationException or
        NotSupportedException or DllNotFoundException or EntryPointNotFoundException;

    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern void SHChangeNotify(uint eventId, uint flags, IntPtr item1, IntPtr item2);
}
