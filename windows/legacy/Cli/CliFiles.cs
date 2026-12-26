using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;

namespace MoldSign.Cli;

internal sealed class CliFileException(string code) : IOException
{
    internal string Code { get; } = code;
}

/// <summary>Read-only directory authority. Derived from the modern CLI's McpTrustedRoot read path.</summary>
internal sealed class CliFileRoot : IDisposable
{
    private readonly string _path;
    private readonly List<SafeFileHandle> _parents = new();
    private readonly SafeFileHandle? _unix;
    private static bool Mac => !CliCompatibility.Windows && Directory.Exists("/System/Library");
    private static int DirectoryFlags => (Mac ? 0x100000 : 0x10000) | (Mac ? 0x100 : 0x20000) | (Mac ? 0x1000000 : 0x80000);

    internal CliFileRoot(string path)
    {
        _path = Path.GetFullPath(path);
        try
        {
            if (CliCompatibility.Windows)
            {
                if (_path.Length < 3 || !char.IsLetter(_path[0]) || _path[1] != ':' || _path[2] != '\\') throw Denied();
                var current = Path.GetPathRoot(_path)!;
                _parents.Add(OpenWindows(current, true));
                foreach (var part in _path.Substring(current.Length).Split(new[] { '\\', '/' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    ValidatePart(part);
                    current = Path.Combine(current, part);
                    _parents.Add(OpenWindows(current, true));
                }
            }
            else
            {
                var fd = open("/", DirectoryFlags);
                if (fd < 0) throw Denied();
                try
                {
                    foreach (var part in _path.Split(new[] { '/' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        ValidatePart(part);
                        var next = openat(fd, part, DirectoryFlags);
                        close(fd);
                        fd = next;
                        if (fd < 0) throw Denied();
                    }
                    _unix = new SafeFileHandle((IntPtr)fd, true);
                    fd = -1;
                }
                finally { if (fd >= 0) close(fd); }
            }
        }
        catch { Dispose(); throw; }
    }

    internal byte[] Read(string name, int limit)
    {
        ValidatePart(name);
        if (limit < 0) throw new CliFileException("LIMIT_EXCEEDED");
        SafeFileHandle handle;
        if (CliCompatibility.Windows) handle = OpenWindows(Path.Combine(_path, name), false);
        else
        {
            var fd = openatHandle(_unix!, name, (Mac ? 0x100 : 0x20000) | (Mac ? 0x1000000 : 0x80000) | (Mac ? 4 : 2048));
            if (fd < 0) throw Denied();
            handle = new SafeFileHandle((IntPtr)fd, true);
        }
        using (handle)
        using (var stream = new FileStream(handle, FileAccess.Read))
        {
            if (!stream.CanSeek) throw Denied();
            var length = stream.Length;
            if (length > limit) throw new CliFileException("LIMIT_EXCEEDED");
            var bytes = new byte[checked((int)length)];
            for (var offset = 0; offset < bytes.Length;)
            {
                var read = stream.Read(bytes, offset, bytes.Length - offset);
                if (read == 0) throw Denied();
                offset += read;
            }
            if (stream.ReadByte() != -1) throw Denied();
            return bytes;
        }
    }

    private static CliFileException Denied() => new("PATH_DENIED");

    internal static void ValidatePart(string part)
    {
        var basename = part.Split('.')[0].ToUpperInvariant();
        if (basename is "CON" or "PRN" or "AUX" or "NUL" || basename.Length == 4 &&
            (basename.StartsWith("COM", StringComparison.Ordinal) || basename.StartsWith("LPT", StringComparison.Ordinal)) &&
            basename[3] is >= '1' and <= '9') throw Denied();
        if (part.Length == 0 || part is "." or ".." || part.EndsWith(".", StringComparison.Ordinal) ||
            part.EndsWith(" ", StringComparison.Ordinal) || part.Any(char.IsControl) ||
            part.IndexOfAny(new[] { ':', '\\', '/', '*', '?', '<', '>', '|', '"' }) >= 0) throw Denied();
    }

    private static SafeFileHandle OpenWindows(string path, bool directory)
    {
        var handle = CreateFileW(path, 0x80000000, directory ? 3u : 1u, IntPtr.Zero, 3,
            0x00200000u | (directory ? 0x02000000u : 0u), IntPtr.Zero);
        if (handle.IsInvalid) { handle.Dispose(); throw Denied(); }
        if (!GetFileInformationByHandle(handle, out var info) || GetFileType(handle) != 1 ||
            (info.Attributes & (0x400 | 0x1000 | 0x400000)) != 0 || ((info.Attributes & 0x10) != 0) != directory)
        { handle.Dispose(); throw Denied(); }
        return handle;
    }

    public void Dispose()
    {
        _unix?.Dispose();
        for (var i = _parents.Count - 1; i >= 0; i--) _parents[i].Dispose();
        _parents.Clear();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Information
    {
        public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh,
            Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Information info);
    [DllImport("kernel32.dll")] private static extern uint GetFileType(SafeFileHandle handle);
    [DllImport("libc", SetLastError = true)] private static extern int open(string path, int flags);
    [DllImport("libc", SetLastError = true)] private static extern int openat(int fd, string path, int flags);
    [DllImport("libc", EntryPoint = "openat", SetLastError = true)] private static extern int openatHandle(SafeFileHandle fd, string path, int flags);
    [DllImport("libc")] private static extern int close(int fd);
}

internal static class CliFiles
{
    internal const int MaximumBytes = 64 * 1024 * 1024;
    internal static byte[] Read(string file, int limit = MaximumBytes)
    {
        var full = Path.GetFullPath(file);
        using var root = new CliFileRoot(Path.GetDirectoryName(full) ?? throw new IOException());
        return root.Read(Path.GetFileName(full), limit);
    }
}
