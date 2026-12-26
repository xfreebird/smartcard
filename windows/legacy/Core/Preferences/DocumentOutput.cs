using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;

namespace MoldSign.Core;

// A path is a hint to the file manager, not permission to delete whatever now
// occupies that name. Check the recorded identity and remove on the same handle.
internal static class DocumentOutput
{
    private const uint ReadAttributes = 0x80;
    private const uint DeleteAccess = 0x10000;
    private const uint OpenExisting = 3;
    private const uint OpenReparsePoint = 0x00200000;

    internal static string? Identity(string path)
    {
        if (!Eligible(path)) return null;
        using var file = CreateFileW(path, ReadAttributes, (uint)FileShare.Read, 0, OpenExisting, OpenReparsePoint, 0);
        return Identify(file);
    }

    internal static bool Delete(string path, string identity)
    {
        if (!Eligible(path)) return false;
        using var file = CreateFileW(path, ReadAttributes | DeleteAccess, 0, 0, OpenExisting, OpenReparsePoint, 0);
        if (!string.Equals(Identify(file), identity, StringComparison.Ordinal)) return false;
        byte disposition = 1;
        return SetFileInformationByHandle(file, 4 /* FileDispositionInfo */, ref disposition, 1);
    }

    private static bool Eligible(string path) =>
        Environment.OSVersion.Platform == PlatformID.Win32NT && path.Length >= 3 &&
        path[1] == ':' && path[2] == '\\' && path.IndexOf(':', 2) < 0 &&
        Path.GetExtension(path).ToLowerInvariant() is ".pdf" or ".xml" &&
        new DriveInfo(path.Substring(0, 3)).DriveType == DriveType.Fixed;

    private static string? Identify(SafeFileHandle file)
    {
        if (file.IsInvalid || GetFileType(file) != 1 || !GetFileInformationByHandle(file, out var info) ||
            info.Links != 1 || (info.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint |
            FileAttributes.Offline)) != 0) return null;
        return $"{info.Volume:X8}{info.IndexHigh:X8}{info.IndexLow:X8}{info.CreationHigh:X8}{info.CreationLow:X8}" +
               $"{info.WriteHigh:X8}{info.WriteLow:X8}{info.SizeHigh:X8}{info.SizeLow:X8}";
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HandleInfo
    {
        public FileAttributes Attributes;
        public uint CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, nint security,
        uint disposition, uint flags, nint template);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern uint GetFileType(SafeFileHandle handle);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out HandleInfo info);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref byte data, uint size);
}
