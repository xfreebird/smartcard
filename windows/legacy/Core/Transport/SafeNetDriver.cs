using System.Runtime.InteropServices;

namespace MoldSign.Core;

/// <summary>
/// Tells whether a SafeNet token is plugged in that Windows cannot use yet. A token whose reader works needs no
/// SafeNet software: the app has its own driver for it. Only device ids and their state are read.
/// </summary>
public static class SafeNetDriver
{
    public const string Downloads = "https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers";

    // No driver, not configured, reinstall needed, or a driver that does not load or start (cfg.h).
    private static readonly uint[] Broken = [1, 10, 18, 28, 31, 37, 39];

    /// <summary>The newest release for this Windows. The later ones no longer install on Windows 7.</summary>
    public static string? Release(Version windows) => windows switch
    {
        { Major: 6, Minor: 1 } => "10.8-R6",
        { Major: 6, Minor: 2 or 3 } => "10.8-R9",
        _ => null
    };

    /// <param name="devices">Connected devices, each with its Windows problem code (0: none).</param>
    /// <param name="client">The SafeNet software is installed.</param>
    /// <param name="tokenRead">A certificate was read from a SafeNet token.</param>
    public static bool Missing(IEnumerable<KeyValuePair<string, uint>> devices, bool client, bool tokenRead)
    {
        foreach (var device in devices)
        {
            var id = device.Key.ToUpperInvariant();
            var older = id.StartsWith(@"USB\VID_0529&", StringComparison.Ordinal);
            var fusion = id.StartsWith(@"USB\VID_08E6&PID_34C", StringComparison.Ordinal) ||
                id.StartsWith(@"USB\VID_08E6&PID_34D", StringComparison.Ordinal);
            // The first interface of a Fusion token is its FIDO key, which signs no documents.
            if (!older && (!fusion || id.Contains("&MI_00"))) continue;
            if (Broken.Contains(device.Value)) return true;
            if (older && !client && !tokenRead) return true;
        }
        return false;
    }

    /// <summary>The same question about this computer. An unreadable device list is no reason to alarm anyone.</summary>
    public static bool Missing(bool tokenRead)
    {
        try
        {
            return Missing(Connected(), File.Exists(Path.Combine(Environment.SystemDirectory, "eTPKCS11.dll")), tokenRead);
        }
        catch (Exception) { return false; }
    }

    private static List<KeyValuePair<string, uint>> Connected()
    {
        const uint present = 0x100, hasProblem = 0x400;
        var found = new List<KeyValuePair<string, uint>>();
        if (CM_Get_Device_ID_List_SizeW(out var length, null, present) != 0 || length is 0 or > 1 << 20) return found;
        var buffer = new char[length];
        if (CM_Get_Device_ID_ListW(null, buffer, length, present) != 0) return found;
        foreach (var id in new string(buffer).Split('\0'))
        {
            if (!id.StartsWith(@"USB\VID_", StringComparison.OrdinalIgnoreCase)) continue;
            if (CM_Locate_DevNodeW(out var node, id, 0) != 0 ||
                CM_Get_DevNode_Status(out var status, out var problem, node, 0) != 0) continue;
            found.Add(new(id, (status & hasProblem) != 0 ? problem : 0));
        }
        return found;
    }

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int CM_Get_Device_ID_List_SizeW(out uint length, string? filter, uint flags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int CM_Get_Device_ID_ListW(string? filter, [Out] char[] buffer, uint length, uint flags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int CM_Locate_DevNodeW(out uint node, string id, uint flags);
    [DllImport("cfgmgr32.dll", ExactSpelling = true)]
    private static extern int CM_Get_DevNode_Status(out uint status, out uint problem, uint node, uint flags);
}
