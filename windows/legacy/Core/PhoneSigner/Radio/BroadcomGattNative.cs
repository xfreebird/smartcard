using System.Globalization;
using System.Runtime.InteropServices;
using Microsoft.Win32;
#if NETFRAMEWORK
using System.Security.AccessControl;
using System.Security.Principal;
#endif

namespace MoldSign.Core;

// Independently declared C ABI. The API/endianness is documented by the WICED
// Smart HelloClient sample's btwleapis.h and Win7Interface.cpp. No vendor source,
// header, driver, SDK or DLL is distributed with eSemnBun.
internal interface IBroadcomGattApi
{
    uint Register(ulong address, BroadcomGattNative.ConnectCallback connected,
        BroadcomGattNative.CompleteCallback complete, BroadcomGattNative.RequestCallback request, IntPtr context, out IntPtr registration);
    void Deregister(IntPtr registration);
    uint Connect(IntPtr registration, ulong address);
    uint Service(ulong address, uint index, out Guid uuid, out ushort handle);
    uint Characteristic(ulong address, ushort service, uint index, out Guid uuid, out ushort handle);
    uint Descriptor(ulong address, ushort service, ushort characteristic, uint index, out Guid uuid, out ushort handle);
    uint ReadConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr operation);
    uint WriteConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr value, IntPtr operation);
    uint Write(IntPtr registration, ulong address, Guid service, Guid characteristic, IntPtr value, IntPtr operation);
}

internal sealed class BroadcomGattNative : IBroadcomGattApi
{
    private static readonly Lazy<BroadcomGattNative> Instance = new(() => new BroadcomGattNative());
    internal static IBroadcomGattApi Installed => Instance.Value;
    private readonly IntPtr _module; // Process lifetime: a driver can dispatch a late callback.
    private readonly RegisterFunction _register;
    private readonly DeregisterFunction _deregister;
    private readonly ConnectFunction _connect;
    private readonly ServiceFunction _service;
    private readonly CharacteristicFunction _characteristic;
    private readonly DescriptorFunction _descriptor;
    private readonly CharacteristicValueFunction _write;
    private readonly DescriptorValueFunction _readConfiguration, _writeConfiguration;

    private BroadcomGattNative()
    {
        _module = BroadcomInstalledLibrary.Load();
        try
        {
            _register = Export<RegisterFunction>("BtwGattRegister");
            _deregister = Export<DeregisterFunction>("BtwGattDeregister");
            _connect = Export<ConnectFunction>("BtwGattConnect");
            _service = Export<ServiceFunction>("BtwGattEnumService");
            _characteristic = Export<CharacteristicFunction>("BtwGattEnumCharacteristic");
            _descriptor = Export<DescriptorFunction>("BtwGattEnumDescriptor");
            _write = Export<CharacteristicValueFunction>("BtwGattWriteCharacteristic");
            _readConfiguration = Export<DescriptorValueFunction>("BtwGattReadDescriptor");
            _writeConfiguration = Export<DescriptorValueFunction>("BtwGattWriteDescriptor");
        }
        catch { WindowsLibraries.Free(_module); throw; }
    }

    private T Export<T>(string name) where T : Delegate => WindowsLibraries.TryGetExport(_module, name, out var entry)
        ? (T)Marshal.GetDelegateForFunctionPointer(entry, typeof(T)) : throw new PlatformNotSupportedException("The installed WIDCOMM stack lacks the BLE API.");

    public uint Register(ulong address, ConnectCallback connected, CompleteCallback complete, RequestCallback request, IntPtr context, out IntPtr registration) =>
        _register(ref address, connected, complete, request, context, out registration);
    public void Deregister(IntPtr registration) => _deregister(registration);
    public uint Connect(IntPtr registration, ulong address) => _connect(registration, ref address, false);
    public uint Service(ulong address, uint index, out Guid uuid, out ushort handle) => _service(ref address, index, out uuid, out handle);
    public uint Characteristic(ulong address, ushort service, uint index, out Guid uuid, out ushort handle) => _characteristic(ref address, service, index, out uuid, out handle);
    public uint Descriptor(ulong address, ushort service, ushort characteristic, uint index, out Guid uuid, out ushort handle) => _descriptor(ref address, service, characteristic, index, out uuid, out handle);
    public uint ReadConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr operation) =>
        _readConfiguration(registration, ref address, ref service, 0, ref characteristic, 0, ref descriptor, 0, IntPtr.Zero, false, operation);
    public uint WriteConfiguration(IntPtr registration, ulong address, Guid service, Guid characteristic, Guid descriptor, IntPtr value, IntPtr operation) =>
        _writeConfiguration(registration, ref address, ref service, 0, ref characteristic, 0, ref descriptor, 0, value, false, operation);
    public uint Write(IntPtr registration, ulong address, Guid service, Guid characteristic, IntPtr value, IntPtr operation) =>
        _write(registration, ref address, ref service, 0, ref characteristic, 0, 0, value, false, operation);

    internal static Guid NativeGuid(Guid uuid) => new(ReverseNetworkBytes(uuid));
    internal static Guid InstanceGuid(Guid uuid) => Guid.ParseExact(string.Concat(ReverseNetworkBytes(uuid).Select(b => b.ToString("x2", CultureInfo.InvariantCulture))), "N");
    private static byte[] ReverseNetworkBytes(Guid uuid)
    {
        string text = uuid.ToString("N");
        var result = new byte[16];
        for (int i = 0; i < 16; i++) result[15 - i] = byte.Parse(text.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
        return result;
    }

    // WINAPI functions use StdCall, but the header's callback typedefs have no
    // WINAPI qualifier and therefore use Cdecl on x86. DWORD is always 32 bits.
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate void ConnectCallback(IntPtr context, IntPtr address, [MarshalAs(UnmanagedType.Bool)] bool connected);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate void CompleteCallback(IntPtr context, uint status, IntPtr value);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] internal delegate uint RequestCallback(IntPtr context, IntPtr address, IntPtr service, uint serviceInstance,
        IntPtr characteristic, uint characteristicInstance, IntPtr descriptor, uint security, int operation, IntPtr value);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint RegisterFunction(ref ulong address, ConnectCallback connected, CompleteCallback complete, RequestCallback request, IntPtr context, out IntPtr registration);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate void DeregisterFunction(IntPtr registration);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint ConnectFunction(IntPtr registration, ref ulong address, [MarshalAs(UnmanagedType.Bool)] bool wait);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint ServiceFunction(ref ulong address, uint index, out Guid uuid, out ushort handle);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint CharacteristicFunction(ref ulong address, ushort service, uint index, out Guid uuid, out ushort handle);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint DescriptorFunction(ref ulong address, ushort service, ushort characteristic, uint index, out Guid uuid, out ushort handle);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint CharacteristicValueFunction(IntPtr registration, ref ulong address, ref Guid service, uint serviceInstance, ref Guid characteristic, uint characteristicInstance,
        uint security, IntPtr value, [MarshalAs(UnmanagedType.Bool)] bool wait, IntPtr operation);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] private delegate uint DescriptorValueFunction(IntPtr registration, ref ulong address, ref Guid service, uint serviceInstance, ref Guid characteristic, uint characteristicInstance,
        ref Guid descriptor, uint security, IntPtr value, [MarshalAs(UnmanagedType.Bool)] bool wait, IntPtr operation);
}

internal static class BroadcomInstalledLibrary
{
    internal static IntPtr Load()
    {
        WindowsLibraries.RequireSystemSearch();
#if NETFRAMEWORK
        // The vendor supports x86 from the SysWow64 child of the native install
        // directory. Registry redirection must not silently choose another stack.
        using var root = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, Environment.Is64BitOperatingSystem ? RegistryView.Registry64 : RegistryView.Registry32);
        using var key = root.OpenSubKey(@"Software\WIDCOMM\Install", writable: false);
        if (key?.GetValue("INSTALLDIR", null, RegistryValueOptions.DoNotExpandEnvironmentNames) is not string directory)
            throw new PlatformNotSupportedException("The WIDCOMM BLE profile pack is not installed.");
        if (directory.Length < 3 || directory[1] != ':' || directory[2] != '\\') throw new UnauthorizedAccessException();
        string native = Path.GetFullPath(directory);
        if (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess) native = Path.Combine(native, "SysWow64");
        string path = Path.GetFullPath(Path.Combine(native, "BtwLeApi.dll"));
        var roots = new[] { Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), NativeProgramFiles(), Environment.SystemDirectory };
        string? trustedRoot = roots.Where(r => IsBeneath(path, r)).OrderByDescending(r => r.Length).FirstOrDefault();
        if (trustedRoot == null) throw new UnauthorizedAccessException("The vendor library is outside a protected installation directory.");
        Validate(path, trustedRoot);
        var version = System.Diagnostics.FileVersionInfo.GetVersionInfo(path);
        if (version.FileMajorPart != 6 || version.FileMinorPart != 5 || version.FileBuildPart != 1)
            throw new PlatformNotSupportedException("This adapter path requires WIDCOMM BTW 6.5.1.");
        const uint safeSearch = 0x100 | 0x800; // DLL_LOAD_DIR | SYSTEM32
        var module = LoadLibraryExW(path, IntPtr.Zero, safeSearch);
        if (module == IntPtr.Zero) throw new PlatformNotSupportedException("The installed WIDCOMM BLE library could not be loaded for this app architecture.");
        return module;
#else
        throw new PlatformNotSupportedException();
#endif
    }

    internal static bool IsBeneath(string path, string root)
    {
        if (string.IsNullOrWhiteSpace(root) || root.Length < 3 || root[1] != ':' || root[2] != '\\' ||
            path.Length < 3 || path[1] != ':' || path[2] != '\\' || path.IndexOf('/') >= 0 || path.IndexOf('\0') >= 0 ||
            path.Substring(2).IndexOf(':') >= 0 || path.Split('\\').Any(p => p is "." or "..")) return false;
        return path.StartsWith(root.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
    }

#if NETFRAMEWORK
    private static string NativeProgramFiles()
    {
        if (!Environment.Is64BitOperatingSystem) return "";
        var id = new Guid("6D809377-6AF0-444B-8957-A3773F02200E"); // FOLDERID_ProgramFilesX64
        int result = SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out IntPtr path);
        if (result != 0 || path == IntPtr.Zero) return "";
        try { return Marshal.PtrToStringUni(path) ?? ""; }
        finally { Marshal.FreeCoTaskMem(path); }
    }
    private static bool Trusted(SecurityIdentifier sid) => sid.Value is "S-1-5-18" or "S-1-5-32-544" or
        "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"; // SYSTEM, Administrators, TrustedInstaller
    private static void Validate(string path, string trustedRoot)
    {
        // Both the DLL and every ancestor down to the protected root must resist
        // replacement. A reparse point at any level is rejected, including above it.
        for (string? current = path; !string.IsNullOrEmpty(current); current = Path.GetDirectoryName(current))
        {
            var attributes = File.GetAttributes(current!);
            if ((attributes & FileAttributes.ReparsePoint) != 0) throw new UnauthorizedAccessException();
            if (current!.Length < trustedRoot.TrimEnd('\\').Length) continue;
            FileSystemSecurity security = (attributes & FileAttributes.Directory) != 0
                ? Directory.GetAccessControl(current, AccessControlSections.Owner | AccessControlSections.Access)
                : File.GetAccessControl(current, AccessControlSections.Owner | AccessControlSections.Access);
            if (security.GetOwner(typeof(SecurityIdentifier)) is not SecurityIdentifier owner || !Trusted(owner)) throw new UnauthorizedAccessException();
            const FileSystemRights writes = FileSystemRights.Write | FileSystemRights.Delete | FileSystemRights.DeleteSubdirectoriesAndFiles |
                FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership;
            foreach (FileSystemAccessRule rule in security.GetAccessRules(true, true, typeof(SecurityIdentifier)))
                if (rule.AccessControlType == AccessControlType.Allow && (rule.PropagationFlags & PropagationFlags.InheritOnly) == 0 &&
                    (rule.FileSystemRights & writes) != 0 && !Trusted((SecurityIdentifier)rule.IdentityReference))
                    throw new UnauthorizedAccessException();
        }
    }
#endif
    [DllImport("shell32.dll", ExactSpelling = true)] private static extern int SHGetKnownFolderPath(ref Guid id, uint flags, IntPtr token, out IntPtr path);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)] private static extern IntPtr LoadLibraryExW(string path, IntPtr reserved, uint flags);
}
