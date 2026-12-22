using System.Reflection;

namespace MoldSign.App.Services;

/// <summary>
/// Public product name (docs/10 §0.2b, UX-12): what users see in window titles, the tray tooltip, About, installers.
/// The codename MoldSign stays in code (namespaces, IDs, %LOCALAPPDATA%\MoldSign, credential names, MSIGN_PIN), and
/// vendor references stay "MoldSign" (the STISC Java suite, the bridge protocol).
/// </summary>
internal static class AppInfo
{
    public const string ProductName = "eSemnBun";

    /// <summary>The CLI command (installed as bin\esemnbun.exe: it differs from eSemnBun.exe only by case).</summary>
    public const string CliName = "esemnbun";

    /// <summary>The version as built (0.2.20, or 0.2.20+commit): what the diagnostic log and a device report name.</summary>
    public static string Version { get; } = Short(
        typeof(AppInfo).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? typeof(AppInfo).Assembly.GetName().Version?.ToString() ?? "0");

    /// <summary>The commit after "+" is kept to twelve characters.</summary>
    private static string Short(string version)
    {
        var commit = version.IndexOf('+') + 1;
        return commit == 0 || version.Length - commit <= 12 ? version : version[..(commit + 12)];
    }
}
