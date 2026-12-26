#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Buffers;
using System.ComponentModel;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace MoldSign.Desktop.Mcp;

/// <summary>A folder the person chose: its path and what tells this folder from another one put at the same path.</summary>
public sealed record AppMcpFolderSelection(string Path, string Identity);

/// <summary>
/// The person chooses a folder in the app. A client can only name a single PDF directly in it.
/// On Windows the folder and every folder above it stay open without delete sharing, so none of them can be renamed or
/// replaced while the server uses them (Explorer says that the folder is in use). On other systems, where only the tests
/// run, paths are checked and not held.
/// </summary>
public sealed partial class AppMcpFolder : IDisposable
{
    public const int InputLimit = 32 * 1024 * 1024;
    private const string Unavailable = "The folder is not available";
#if NETFRAMEWORK
    private static readonly char[] InvalidNameCharacters = "/\\:*?\"<>|".ToCharArray();
#else
    private static readonly SearchValues<char> InvalidNameCharacters = SearchValues.Create("/\\:*?\"<>|");
#endif
    private readonly List<SafeFileHandle> _pinned = [];
    private readonly string _root;

    private readonly string _identity;

    /// <summary>The path as the app displays it. Client responses must use VerifiedPath.</summary>
    public string Path { get; }

    /// <summary>Throws <see cref="IOException"/> when the folder is missing, a link, on a network path, or not the one chosen.</summary>
    public AppMcpFolder(AppMcpFolderSelection selection)
    {
        ArgumentNullException.ThrowIfNull(selection);
        Path = Checked(selection.Path);
        _root = OperatingSystem.IsWindows() ? @"\\?\" + Path : Path;
        try
        {
            _identity = Pin();
            if (_identity != selection.Identity) throw new IOException(Unavailable);
        }
        catch { Dispose(); throw; }
    }

    private AppMcpFolder(string path)
    {
        _identity = string.Empty;
        Path = Checked(path);
        _root = OperatingSystem.IsWindows() ? @"\\?\" + Path : Path;
    }

    /// <summary>What to save for the folder at <paramref name="path"/>. Throws like the constructor.</summary>
    public static AppMcpFolderSelection Select(string path)
    {
        using var folder = new AppMcpFolder(path);
        return new AppMcpFolderSelection(folder.Path, folder.Pin());
    }

    public void Dispose()
    {
        // The deepest folder first.
        for (var index = _pinned.Count - 1; index >= 0; index--) _pinned[index].Dispose();
        _pinned.Clear();
    }

    private static string Checked(string path)
    {
        ArgumentNullException.ThrowIfNull(path);
#if NETFRAMEWORK
        return FrameworkFolder.Checked(path);
#else
        if (!System.IO.Path.IsPathFullyQualified(path) || path.Contains('\0')) throw new IOException(Unavailable);
        // Device and network namespaces have other path rules and are left out on purpose.
        if (OperatingSystem.IsWindows() && (path.Length < 3 || !char.IsAsciiLetter(path[0]) || path[1] != ':')) throw new IOException(Unavailable);
        return System.IO.Path.TrimEndingDirectorySeparator(System.IO.Path.GetFullPath(path));
#endif
    }

    internal sealed record Output(string Name, string Identity, long Size);

    // Open an independent chain and compare its identity with the original pinned directory.
    // Never disclose even a non-redirecting reparse point to a client that may interpret it differently.
    internal string? VerifiedPath(Output? saved = null)
    {
        try
        {
            using var current = new AppMcpFolder(Path);
            if (current.Pin(strict: true) != _identity || !current.CanSave) return null;
            if (saved is null) return Path;
            using var output = current.OpenInput(saved.Name, strict: true);
            if (output.Length != saved.Size || OutputIdentity(output.SafeFileHandle) != saved.Identity) return null;
            return System.IO.Path.Combine(Path, saved.Name);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return null;
        }
    }

    private string Pin(bool strict = false)
    {
#if LEGACY
        strict = true;
#endif
        if (OperatingSystem.IsWindows())
        {
            var current = _root[..7]; // \\?\C:\
            Native.Information info;
            _pinned.Add(Native.Open(current, directory: true, out info, strict));
            foreach (var part in _root[7..].Split('\\', StringSplitOptions.RemoveEmptyEntries))
            {
                current = System.IO.Path.Combine(current, part);
                _pinned.Add(Native.Open(current, directory: true, out info, strict));
            }
            return string.Create(CultureInfo.InvariantCulture, $"{info.Volume:x8}-{info.IndexHigh:x8}{info.IndexLow:x8}");
        }
#if NETFRAMEWORK
        throw new PlatformNotSupportedException();
#else
        for (var current = new DirectoryInfo(Path); current is not null; current = current.Parent)
            if (!current.Exists || current.LinkTarget is not null) throw new IOException(Unavailable);
        return Directory.GetCreationTimeUtc(Path).Ticks.ToString(CultureInfo.InvariantCulture);
#endif
    }

    /// <summary>A visible PDF name without a path that Windows also stores as it is written.</summary>
    public static bool IsPdfName(string name)
    {
        ArgumentNullException.ThrowIfNull(name);
#if LEGACY
        return name.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase) && IsDocumentName(name);
    }

    internal static bool IsDocumentName(string name)
    {
        if (name.Length == 0 || name.StartsWith('.') || name.EndsWith(' ') || name.EndsWith('.') || AppMcpText.HasForbiddenScalar(name) ||
#else
        if (name.StartsWith('.') || !name.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase) || AppMcpText.HasForbiddenScalar(name) ||
#endif
#if NETFRAMEWORK
            name.IndexOfAny(InvalidNameCharacters) >= 0 || Encoding.UTF8.GetByteCount(name) > 255) return false;
#else
            name.AsSpan().ContainsAny(InvalidNameCharacters) || Encoding.UTF8.GetByteCount(name) > 255) return false;
#endif
        // CON.pdf, COM1.old.pdf and the like name a device.
#if LEGACY
        var end = name.IndexOf('.');
        var stem = (end >= 0 ? name[..end] : name).TrimEnd(' ').ToUpperInvariant();
#else
        var stem = name[..name.IndexOf('.')].TrimEnd(' ').ToUpperInvariant();
#endif
        return !(stem is "CON" or "PRN" or "AUX" or "NUL" or "CONIN$" or "CONOUT$" ||
                 stem.Length == 4 && (stem.StartsWith("COM", StringComparison.Ordinal) || stem.StartsWith("LPT", StringComparison.Ordinal)) &&
                 stem[3] is (>= '0' and <= '9') or '\u00B9' or '\u00B2' or '\u00B3');
    }

    /// <summary>Whether the user may add files to the folder.</summary>
    public bool CanSave
    {
        get
        {
            if (OperatingSystem.IsWindows()) return Native.CanAddFiles(_root);
#if NETFRAMEWORK
            return false;
#else
            return File.GetUnixFileMode(Path).HasFlag(UnixFileMode.UserWrite | UnixFileMode.UserExecute);
#endif
        }
    }

    /// <summary>The bytes of one PDF. Throws <see cref="IOException"/> or <see cref="UnauthorizedAccessException"/>.</summary>
    public byte[] ReadPdf(string name, int remaining = InputLimit)
    {
        if (!IsPdfName(name)) throw Invalid();
        using var stream = OpenInput(name);
        var length = stream.Length;
        if (length is <= 0 or > InputLimit || length > remaining) throw Invalid();
        var bytes = new byte[length];
        stream.ReadExactly(bytes);
        // Nobody can write to the file while it is open here on Windows; elsewhere a change of size is refused.
        if (stream.Length != length || !IsPdf(bytes)) throw Invalid();
        return bytes;
    }

    private FileStream OpenInput(string name, bool strict = false)
    {
#if LEGACY
        strict = true;
#endif
        var path = System.IO.Path.Combine(_root, name);
        if (OperatingSystem.IsWindows())
        {
            var handle = Native.Open(path, directory: false, out var info, strict);
            try
            {
                // Another spelling, a short 8.3 name included, is not the name the person reviews.
                if (info.Links != 1 || Native.IsHidden(info) || Native.FinalName(handle) != name) throw Invalid();
                return new FileStream(handle, FileAccess.Read);
            }
            catch { handle.Dispose(); throw; }
        }
#if NETFRAMEWORK
        throw new PlatformNotSupportedException();
#else
        // The names on disk, so that another case or normalization does not match.
        var file = new DirectoryInfo(Path).EnumerateFiles().FirstOrDefault(entry => entry.Name == name);
        if (file is null || file.LinkTarget is not null || file.UnixFileMode == UnixFileMode.None) throw Invalid();
        return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
#endif
    }

    /// <summary>
    /// Saves next to the original as <c>&lt;stem&gt;-semnat-&lt;id&gt;.pdf</c>, private to the user, and never over another file.
    /// Returns the name. The file appears under it only once it is complete.
    /// </summary>
    public string SaveSignedPdf(byte[] signed, string originalName, Guid id) => SaveOutput(signed, originalName, id).Name;

    internal Output SaveOutput(byte[] signed, string originalName, Guid id)
    {
        // Only the app's signer supplies these bytes. A stamp on many pages can add several MiB to an input already at the limit.
        ArgumentNullException.ThrowIfNull(signed);
        if (!IsPdfName(originalName) || !IsPdf(signed)) throw Invalid();
        var suffix = $"-semnat-{id.ToString("D").ToUpperInvariant()}.pdf";
        var stem = originalName[..^4];
#if LEGACY
        return Publish(signed, stem, suffix);
    }

    private Output Publish(byte[] signed, string stem, string suffix)
    {
#endif
        var name = (Encoding.UTF8.GetByteCount(stem) + suffix.Length <= 255 ? stem : "document") + suffix;
        var temporary = System.IO.Path.Combine(_root, $".esemnbun-{Guid.NewGuid():D}.tmp");
        var target = System.IO.Path.Combine(_root, name);
        if (OperatingSystem.IsWindows())
            return new Output(name, Native.Save(temporary, target, signed), signed.LongLength);
#if NETFRAMEWORK
        throw new PlatformNotSupportedException();
#else
        string identity;
        try
        {
            using (var stream = new FileStream(temporary, new FileStreamOptions
                   {
                       Mode = FileMode.CreateNew, Access = FileAccess.Write, Share = FileShare.None,
                       UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite,
                   }))
            {
                stream.Write(signed);
                stream.Flush(flushToDisk: true);
                identity = OutputIdentity(stream.SafeFileHandle);
            }
            // File.Exists follows a link; a dangling one must not be replaced either.
            if (new FileInfo(target).LinkTarget is not null) throw new IOException("The file already exists");
            File.Move(temporary, target, overwrite: false);
        }
        finally { File.Delete(temporary); }
        return new Output(name, identity, signed.LongLength);
#endif
    }

    private static string OutputIdentity(SafeFileHandle handle) => OperatingSystem.IsWindows()
        ? Native.OutputIdentity(handle)
#if NETFRAMEWORK
        : throw new PlatformNotSupportedException();
#else
        : File.GetCreationTimeUtc(handle).Ticks.ToString(CultureInfo.InvariantCulture);
#endif

    private static bool IsPdf(byte[] bytes) => bytes.AsSpan().StartsWith("%PDF-"u8);
    private static IOException Invalid() => new("The PDF is not available");

#if !NETFRAMEWORK
    [SupportedOSPlatform("windows")]
#endif
    private static class Native
    {
        private const uint GenericRead = 0x80000000, AddFile = 2, ShareRead = 1, ShareWrite = 2, ShareDelete = 4, OpenExisting = 3;
        private const uint OpenReparsePoint = 0x00200000, BackupSemantics = 0x02000000;
        private const uint Hidden = 0x2, System = 0x4, IsDirectory = 0x10, ReparsePoint = 0x400, Offline = 0x1000, RecallOnOpen = 0x40000, RecallOnData = 0x400000;
        private const uint NameSurrogate = 0x20000000;
        private const int RenameInfo = 3, DispositionInfo = 4, AttributeTagInfo = 9;

        [StructLayout(LayoutKind.Sequential)]
        internal struct Information
        {
            public uint Attributes;
            public uint CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct AttributeTag { public uint Attributes, Tag; }

        internal static bool IsHidden(Information info) => (info.Attributes & (Hidden | System)) != 0;

        /// <summary>Opens the thing itself, not what a link points to. Folders allow writes inside; files allow no writer.</summary>
        internal static SafeFileHandle Open(string path, bool directory, out Information info, bool strict)
        {
            var handle = CreateFileW(path, GenericRead, directory ? ShareRead | ShareWrite : ShareRead, 0, OpenExisting,
                                     OpenReparsePoint | (directory ? BackupSemantics : 0), 0);
            info = default;
            if (!handle.IsInvalid && GetFileInformationByHandle(handle, out info) &&
                (info.Attributes & IsDirectory) != 0 == directory && !Redirects(handle, info, strict) &&
                (directory || (info.Attributes & (Offline | RecallOnOpen | RecallOnData)) == 0)) return handle;
            handle.Dispose();
            throw new IOException("The item is not available");
        }

        // Symbolic links and junctions stand for another name. A OneDrive folder is a reparse point too, and is itself.
        private static bool Redirects(SafeFileHandle handle, Information info, bool strict) => (info.Attributes & ReparsePoint) != 0 &&
            (strict || !GetFileInformationByHandleEx(handle, AttributeTagInfo, out var tag, (uint)Marshal.SizeOf<AttributeTag>()) || (tag.Tag & NameSurrogate) != 0);

        internal static string? FinalName(SafeFileHandle handle)
        {
            var path = new char[33000];
            var length = GetFinalPathNameByHandleW(handle, path, (uint)path.Length, 0);
            if (length == 0 || length >= path.Length) return null;
            var full = new string(path, 0, (int)length);
            return full[(full.LastIndexOf('\\') + 1)..];
        }

        internal static bool CanAddFiles(string folder)
        {
            using var handle = CreateFileW(folder + "\\", AddFile, ShareRead | ShareWrite | ShareDelete, 0, OpenExisting, BackupSemantics, 0);
            return !handle.IsInvalid;
        }

        internal static string OutputIdentity(SafeFileHandle handle)
        {
            if (!GetFileInformationByHandle(handle, out var info)) throw Invalid();
            return string.Create(CultureInfo.InvariantCulture,
                $"{info.Volume:x8}-{info.IndexHigh:x8}{info.IndexLow:x8}-{info.CreationHigh:x8}{info.CreationLow:x8}");
        }

        internal static string Save(string temporary, string target, byte[] bytes)
        {
            using var identity = WindowsIdentity.GetCurrent();
            var owner = identity.User ?? throw new IOException("The user is not known");
            // The access list exists before the first byte does.
            var security = new FileSecurity();
            security.SetOwner(owner);
            security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
            foreach (var account in new[] { owner, new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null),
                                            new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null) })
                security.AddAccessRule(new FileSystemAccessRule(account, FileSystemRights.FullControl, AccessControlType.Allow));
#if NETFRAMEWORK
            using var stream = FrameworkFolder.CreateOutput(temporary, security);
#else
            using var stream = new FileInfo(temporary).Create(FileMode.CreateNew,
                FileSystemRights.Write | FileSystemRights.Delete | FileSystemRights.ReadAttributes | FileSystemRights.Synchronize,
                FileShare.None, 4096, FileOptions.WriteThrough, security);
#endif
            var published = false;
            try
            {
                stream.Write(bytes);
                stream.Flush(flushToDisk: true);
                var savedIdentity = OutputIdentity(stream.SafeFileHandle);
                // Renames the open file itself, whatever stands at its temporary name now, and fails if the target exists.
                var rename = RenameRequest(target);
                if (!SetFileInformationByHandle(stream.SafeFileHandle, RenameInfo, rename, (uint)rename.Length))
#if NETFRAMEWORK
                    throw new IOException("The signed file was not saved", new Win32Exception(Marshal.GetLastWin32Error()));
#else
                    throw new IOException("The signed file was not saved", new Win32Exception(Marshal.GetLastPInvokeError()));
#endif
                published = true;
                return savedIdentity;
            }
            finally
            {
                if (!published) SetFileInformationByHandle(stream.SafeFileHandle, DispositionInfo, [1], 1);
            }
        }

        // FILE_RENAME_INFO: replace flag, root handle, name length in bytes, name.
        private static byte[] RenameRequest(string target)
        {
            var name = Encoding.Unicode.GetBytes(target);
            var lengthAt = 2 * IntPtr.Size;
            var request = new byte[lengthAt + 4 + name.Length + 4];
#if NETFRAMEWORK
            BitConverter.GetBytes((uint)name.Length).CopyTo(request, lengthAt);
#else
            BitConverter.TryWriteBytes(request.AsSpan(lengthAt), (uint)name.Length);
#endif
            name.CopyTo(request, lengthAt + 4);
            return request;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, nint security, uint creation, uint flags, nint template);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out Information info);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind, out AttributeTag info, uint size);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, [Out] char[] path, uint length, uint flags);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, byte[] info, uint size);
    }
}
