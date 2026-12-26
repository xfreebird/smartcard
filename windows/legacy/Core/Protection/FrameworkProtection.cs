#if NETFRAMEWORK
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;

namespace MoldSign.Core.Protection;

internal static class FrameworkProtection
{
    // MD5 is only used by the existing, read-only DES envelope decoder.
    extension(MD5)
    {
        internal static byte[] HashData(byte[] bytes)
        {
            using var digest = MD5.Create();
            return digest.ComputeHash(bytes);
        }
    }

    internal static bool ContainsAnyExceptInRange(this ReadOnlySpan<char> text, char low, char high)
    {
        foreach (var value in text)
            if (value < low || value > high) return true;
        return false;
    }

    extension(OperatingSystem)
    {
        internal static bool IsWindows() => Environment.OSVersion.Platform == PlatformID.Win32NT;
    }

    extension(RandomNumberGenerator)
    {
        internal static void Fill(byte[] buffer)
        {
            using var random = RandomNumberGenerator.Create();
            random.GetBytes(buffer);
        }
    }

    // Apply the owner-only ACL at exclusive creation. Never create and then tighten permissions.
    internal static FileStream Create(this System.IO.FileInfo file, FileMode mode, FileSystemRights rights,
        FileShare share, int bufferSize, FileOptions options, FileSecurity security) =>
        new(file.FullName, mode, rights, share, bufferSize, options, security);
}

public static partial class ProtectedFileIO
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, nint security,
        uint disposition, uint flags, nint template);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInfo info);

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern uint GetFileType(SafeFileHandle file);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetFileInformationByHandle(SafeFileHandle file, int infoClass, ref byte info, uint size);
}
#endif
