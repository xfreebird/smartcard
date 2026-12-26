using System.Runtime.InteropServices;

[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

namespace MoldSign.Core;

internal static class WindowsLibraries
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern nint GetModuleHandleW(string name);

    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, ExactSpelling = true)]
    private static extern nint GetProcAddress(nint module, string name);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern nint LoadLibraryExW(string path, nint reserved, uint flags);

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool FreeLibrary(nint module);

    internal static bool TryGetExport(nint module, string name, out nint address)
    {
        address = GetProcAddress(module, name);
        return address != 0;
    }

    internal static void Free(nint module) => FreeLibrary(module);

    internal static void RequireSystemSearch()
    {
        // Microsoft's LoadLibraryExW capability check. Windows 7 SP1 needs
        // KB2533623 or a superseding update. Never retry using the default search order.
        var kernel = Environment.OSVersion.Platform == PlatformID.Win32NT ? GetModuleHandleW("kernel32.dll") : 0;
        if (kernel == 0 || GetProcAddress(kernel, "AddDllDirectory") == 0)
            throw new PlatformNotSupportedException("Windows system-only DLL loading is required (KB2533623).");
    }

    internal static nint LoadClient(string module)
    {
        RequireSystemSearch();
        const uint LoadLibrarySearchSystem32 = 0x800;
        var directory = Environment.SystemDirectory;
        if (directory.Length < 3 || directory[1] != ':' || directory[2] != '\\' ||
            module is not ("eTPKCS11.dll" or "acospkcs11.dll")) return 0;
        return LoadLibraryExW(Path.Combine(directory, module), 0, LoadLibrarySearchSystem32);
    }
}
