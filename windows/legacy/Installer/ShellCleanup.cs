// Embedded MSI commit action, run under the installing user's account on final
// removal only. Compile with Framework's csc.exe. No app, config or data access.
using System;
using System.IO;
using Microsoft.Win32;

internal static class ShellCleanup
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Shell = @"Software\Classes\*\shell";
    private const string Owner = "eSemnBunOwner";

    private static bool Matches(RegistryKey key, string name, string expected)
    {
        return key != null && string.Equals(
            key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string,
            expected, StringComparison.OrdinalIgnoreCase) && key.GetValueKind(name) == RegistryValueKind.String;
    }

    private static void RemoveStartup(string exe)
    {
        using (var run = Registry.CurrentUser.OpenSubKey(Run, true))
        {
            if (Matches(run, "MoldSign", "\"" + exe + "\" --autostart"))
                run.DeleteValue("MoldSign", false);
            if (Matches(run, "MoldSign.CardMonitor", "\"" + exe + "\" --monitor"))
                run.DeleteValue("MoldSign.CardMonitor", false);
        }
    }

    private static void RemoveVerb(string exe, string name, string action)
    {
        using (var shell = Registry.CurrentUser.OpenSubKey(Shell, true))
        {
            if (shell == null) return;
            using (var verb = shell.OpenSubKey(name, true))
            {
                if (!Matches(verb, Owner, exe) || verb.SubKeyCount != 1 ||
                    !Matches(verb, "Icon", "\"" + exe + "\",0")) return;
                foreach (var value in verb.GetValueNames())
                    if (value != "" && value != "Icon" && value != "MUIVerb" && value != Owner) return;
                using (var command = verb.OpenSubKey("command", true))
                {
                    if (!Matches(command, "", "\"" + exe + "\" " + action + " \"%1\"") ||
                        command.ValueCount != 1 || command.SubKeyCount != 0) return;
                    command.DeleteValue("", false);
                    if (command.ValueCount != 0 || command.SubKeyCount != 0) return;
                }
                verb.DeleteSubKey("command", false);
                foreach (var value in new[] { "", "Icon", "MUIVerb", Owner }) verb.DeleteValue(value, false);
                if (verb.ValueCount != 0 || verb.SubKeyCount != 0) return;
            }
            shell.DeleteSubKey(name, false);
        }
    }

    public static void Main()
    {
        try
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!Path.IsPathRooted(local) || local.StartsWith(@"\\", StringComparison.Ordinal)) return;
            var exe = Path.Combine(local, @"Programs\eSemnBun Compatibility\eSemnBun.exe");
            RemoveStartup(exe);
            RemoveVerb(exe, "eSemnBun", "--sign");
            RemoveVerb(exe, "eSemnBunVerify", "--verify");
        }
        catch (Exception)
        {
            // A policy-protected or concurrently changed key must not block removal.
        }
    }
}
