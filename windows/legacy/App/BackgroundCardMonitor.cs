using System.Diagnostics;
using System.Reflection;
using System.Security.AccessControl;
using Microsoft.Win32;
using MoldSign.Core;

namespace MoldSign.Legacy;

/// <summary>
/// Per-user companion. Its logon entry is independent of the main tray app. Quit
/// and the settings switch signal it to stop. No service account or watchdog.
/// </summary>
internal static class BackgroundCardMonitor
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "MoldSign.CardMonitor";
    private static string Executable => Assembly.GetExecutingAssembly().Location;
    private static string Command => $"\"{Executable}\" --monitor";
    private static string StopName => @"Local\" + ActivationSession.Key + ".Stop";
    private static string ReadyName => @"Local\" + ActivationSession.Key + ".Ready";

    private static bool LocalExecutable => Path.IsPathRooted(Executable) && !Executable.StartsWith(@"\\", StringComparison.Ordinal);
    private static object? Read(RegistryKey? key) =>
        key?.GetValue(ValueName, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
    private static bool Owns(RegistryKey? key) => Read(key) is string entry &&
        string.Equals(entry, Command, StringComparison.OrdinalIgnoreCase) &&
        key!.GetValueKind(ValueName) == RegistryValueKind.String;

    internal static bool Registered
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey);
                return LocalExecutable && Owns(key);
            }
            catch (Exception) { return false; }
        }
    }

    // Explicit settings changes only. Never replace another copy's command, write
    // a machine-wide key, or attempt to defeat Windows startup restrictions.
    internal static bool Register(bool enabled)
    {
        try
        {
            if (enabled)
            {
                if (!LocalExecutable || Command.Length > 260) return false;
                using var machine = Registry.LocalMachine.OpenSubKey(RunKey);
                if (Read(machine) != null) return false;
            }
            using var key = enabled ? Registry.CurrentUser.CreateSubKey(RunKey) :
                Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            if (key == null) return !enabled;
            if (Read(key) == null)
            {
                if (enabled) key.SetValue(ValueName, Command, RegistryValueKind.String);
            }
            else if (!Owns(key)) return false;
            else if (!enabled) key.DeleteValue(ValueName, throwOnMissingValue: false);
            return enabled ? Owns(key) : Read(key) == null;
        }
        catch (Exception) { return false; }
    }

    /// <summary>No other installation holds the sign-in entry.</summary>
    internal static bool Available
    {
        get
        {
            try
            {
                using var machine = Registry.LocalMachine.OpenSubKey(RunKey);
                using var user = Registry.CurrentUser.OpenSubKey(RunKey);
                return LocalExecutable && Read(machine) == null && (Read(user) == null || Owns(user));
            }
            catch (Exception) { return false; }
        }
    }

    /// <summary>Turns detection on or off for this user, or puts everything back as it was.</summary>
    internal static async Task<(bool Success, bool Restored)> ChangeAsync(AppPreferences preferences, bool enabled)
    {
        var before = preferences.OpenOnCard;
        var owned = Registered;
        var saved = false;
        var success = false;
        var restored = true;
        try
        {
            // The stop event is user-wide. Never signal another copy's companion.
            if (!owned && (!enabled || Running)) return (false, true);
            preferences.OpenOnCard = enabled;
            saved = preferences.Save();
            if (saved && Register(enabled))
                success = await Task.Run(() => enabled ? Start() : owned && Stop());
        }
        finally
        {
            if (!success)
            {
                preferences.OpenOnCard = before;
                if (saved)
                {
                    restored = preferences.Save();
                    if (owned != Registered) restored &= Register(owned);
                }
            }
        }
        return (success, restored);
    }

    private static EventWaitHandle Control(string name, out bool created)
    {
        var security = new EventWaitHandleSecurity();
        security.SetAccessRuleProtection(true, false);
        security.AddAccessRule(new EventWaitHandleAccessRule(ActivationSession.User,
            EventWaitHandleRights.FullControl, AccessControlType.Allow));
        return new EventWaitHandle(false, EventResetMode.ManualReset, name, out created, security);
    }

    internal static bool Running
    {
        get
        {
            try
            {
                if (!EventWaitHandle.TryOpenExisting(StopName, out var stop)) return false;
                using (stop)
                {
                    if (!EventWaitHandle.TryOpenExisting(ReadyName, out var ready)) return false;
                    using (ready) return ready.WaitOne(0) && !stop.WaitOne(0);
                }
            }
            catch (Exception) { return false; }
        }
    }

    internal static bool Enabled => Registered && AppPreferences.Load().OpenOnCard && Running;

    internal static bool Start()
    {
        try
        {
            if (!Registered || !AppPreferences.Load().OpenOnCard) return false;
            using var stop = Control(StopName, out var start);
            if (stop.WaitOne(0)) return false;
            using var ready = Control(ReadyName, out _);
            // The two logon commands can arrive in any order. An existing companion
            // holds both events and only one process may take the monitor mutex.
            if (start && !Launch("--monitor-start")) return false;
            // CLR 4 startup and protected preference loading can exceed three
            // seconds on older systems. Keep a bounded wait and signal stop on failure.
            if (ready.WaitOne(15000) && !stop.WaitOne(0)) return true;
            if (start) stop.Set();
        }
        catch (Exception) { }
        return false;
    }

    internal static bool Stop()
    {
        try
        {
            if (!EventWaitHandle.TryOpenExisting(StopName, out var stop)) return true;
            using (stop) return stop.Set();
        }
        catch (Exception) { return false; }
    }

    private static bool Launch(string argument)
    {
        if (!LocalExecutable) return false;
        using var child = Process.Start(new ProcessStartInfo(Executable, argument)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory
        });
        return child != null;
    }

    // A registered logon launch can start without any UI process. A live start
    // must acquire the events passed by Start(), so a delayed launch after a
    // timeout or Quit cannot silently restart the companion.
    internal static void Run(bool atLogin)
    {
        if (!Registered || !AppPreferences.Load().OpenOnCard || ActivationSession.Session == 0) return;
        using var lifetime = ActivationSession.Lifetime(".Monitor", out var created);
        if (!created) return;
        using var stop = atLogin ? Control(StopName, out _) : EventWaitHandle.OpenExisting(StopName);
        using var ready = atLogin ? Control(ReadyName, out _) : EventWaitHandle.OpenExisting(ReadyName);
        if (stop.WaitOne(0)) return;
        var presence = new MonitorPresence();
        ready.Set();
        do
        {
            try
            {
                // SCardListReadersW + SCardGetStatusChangeW, timeout 0. The high
                // word records insertions between snapshots. No shared connection,
                // ATR inspection, APDU, certificate read, PIN or device recovery.
                var inserted = presence.Update(WinSCardTransport.GetReaderStates());
                if (inserted && !stop.WaitOne(0))
                {
                    if (!Registered || !AppPreferences.Load().OpenOnCard) return;
                    // The same executable forwards to the tray window or becomes
                    // the primary if the UI is absent. No file or reader arguments.
                    if (!stop.WaitOne(0)) Launch("--card");
                }
            }
            catch (CardException) { } // A PC/SC outage cannot cause a retry of an insertion.
            catch (System.ComponentModel.Win32Exception) { } // A failed launch consumes this edge.
        }
        while (!stop.WaitOne(1000));
    }
}
