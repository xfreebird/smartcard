#if NETFRAMEWORK
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

namespace MoldSign.Desktop.Mcp;

internal static class FrameworkFolder
{
    internal static string Checked(string path)
    {
        if (path.Length < 3 || !char.IsAsciiLetter(path[0]) || path[1] != ':' ||
            path[2] is not ('\\' or '/') || path.IndexOf(':', 2) >= 0 || path.IndexOf('\0') >= 0)
            throw new IOException("Select a local folder.");
        var full = Path.GetFullPath(path);
        if (new DriveInfo(full.Substring(0, 3)).DriveType is not (DriveType.Fixed or DriveType.Removable))
            throw new IOException("Select a local folder.");
        return full.Length <= 3 ? full : full.TrimEnd('\\');
    }

    // The 4.6.1 file APIs reject extended \\?\ paths. Keep the prefix through the
    // native create and handle-based rename, including long output names.
    [StructLayout(LayoutKind.Sequential)]
    private struct SecurityAttributes
    {
        internal int Size;
        internal IntPtr Descriptor;
        internal int Inherit;
    }

    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share,
        ref SecurityAttributes attributes, uint disposition, uint flags, IntPtr template);

    [StructLayout(LayoutKind.Sequential)]
    private struct Information
    {
        public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Information information);

    internal static FileStream OpenGrants(string path)
    {
        using var identity = WindowsIdentity.GetCurrent();
        var owner = identity.User ?? throw new IOException("No current user.");
        var security = new FileSecurity();
        security.SetOwner(owner);
        security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        security.AddAccessRule(new FileSystemAccessRule(owner, FileSystemRights.FullControl, AccessControlType.Allow));
        return CreateOutput(path, security, grants: true);
    }

    internal static FileStream CreateOutput(string temporary, FileSecurity security, bool grants = false)
    {
        var pinned = GCHandle.Alloc(security.GetSecurityDescriptorBinaryForm(), GCHandleType.Pinned);
        try
        {
            var attributes = new SecurityAttributes
            {
                Size = Marshal.SizeOf(typeof(SecurityAttributes)),
                Descriptor = pinned.AddrOfPinnedObject()
            };
            const FileSystemRights rights = FileSystemRights.Write | FileSystemRights.Delete |
                FileSystemRights.ReadAttributes | FileSystemRights.Synchronize;
            const uint createNew = 1, openAlways = 4, readWrite = 0xc0000000;
            const uint writeThrough = 0x80000000, openReparsePoint = 0x00200000;
            var handle = CreateFileW(temporary, grants ? readWrite : (uint)rights, 0, ref attributes,
                grants ? openAlways : createNew, writeThrough | openReparsePoint, IntPtr.Zero);
            try
            {
                if (handle.IsInvalid)
                    throw new IOException("Cannot create an output.", new Win32Exception(Marshal.GetLastWin32Error()));
                if (grants && (!GetFileInformationByHandle(handle, out var info) || info.Links != 1 ||
                    (info.Attributes & (uint)(FileAttributes.Directory | FileAttributes.ReparsePoint |
                        FileAttributes.Offline)) != 0)) throw new IOException("Invalid automation settings file.");
                return new FileStream(handle, grants ? FileAccess.ReadWrite : FileAccess.Write);
            }
            catch { handle.Dispose(); throw; }
        }
        finally { pinned.Free(); }
    }

    internal static void ReadExactly(this Stream stream, byte[] bytes)
    {
        for (var offset = 0; offset < bytes.Length;)
        {
            var count = stream.Read(bytes, offset, bytes.Length - offset);
            if (count == 0) throw new EndOfStreamException();
            offset += count;
        }
    }
}
#endif
