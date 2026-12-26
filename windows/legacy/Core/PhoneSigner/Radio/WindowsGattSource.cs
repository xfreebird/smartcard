using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace MoldSign.Core;

// Microsoft bthdef.h / bthledef.h. GATT writes and event registrations require
// a service handle. A Bluetooth device handle alone is insufficient.
internal sealed class WindowsGattSource : IWindowsGattSource
{
    private static readonly Guid Radio = new("0850302A-B344-4FDA-9BE9-90576B8D46F0");
    private static readonly Guid ServiceInterface = new("6E3BB679-4372-40C8-9EAA-4509DF260CD8");
    private static readonly Guid ServiceProperty = new("2BD67D8B-8BEB-48D5-87E0-6CDA3428040A");
    private const int MaxInterfaces = 512, MaxPathBytes = 32768;

    public bool HasRadio()
    {
        if (Environment.OSVersion.Platform != PlatformID.Win32NT ||
            Environment.OSVersion.Version < new Version(6, 2))
            throw new PlatformNotSupportedException();
        return Interfaces(Radio, CancellationToken.None).Any();
    }

    public IEnumerable<string> Services(CancellationToken token) => Interfaces(ServiceInterface, token);

    public IWindowsGattService Open(string path, CancellationToken token) =>
        new WindowsGattService(OpenHandle(path, true), token);

    private static SafeFileHandle OpenHandle(string path, bool writable)
    {
        var handle = CreateFileW(path, writable ? 0xc0000000u : 0x80000000u, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (!handle.IsInvalid) return handle;
        int error = Marshal.GetLastWin32Error();
        handle.Dispose();
        if (error == 5) throw new UnauthorizedAccessException();
        throw new IOException();
    }

    private static IEnumerable<string> Interfaces(Guid kind, CancellationToken token)
    {
        var list = SetupDiGetClassDevsW(ref kind, IntPtr.Zero, IntPtr.Zero, 0x12); // PRESENT | DEVICEINTERFACE
        if (list == new IntPtr(-1)) throw new InvalidOperationException();
        try
        {
            for (uint index = 0; index < MaxInterfaces; index++)
            {
                token.ThrowIfCancellationRequested();
                var item = new InterfaceInfo { Size = Marshal.SizeOf(typeof(InterfaceInfo)) };
                if (!SetupDiEnumDeviceInterfaces(list, IntPtr.Zero, ref kind, index, ref item))
                {
                    if (Marshal.GetLastWin32Error() != 259) throw new InvalidOperationException();
                    yield break;
                }
                if (kind == Radio) { yield return ""; yield break; }

                // Windows 8.1+ may publish the service GUID on the interface.
                // If absent, read the associated service table with read-only access.
                var key = new PropertyKey { Category = ServiceProperty, Id = 2 };
                var known = SetupDiGetDeviceInterfacePropertyW(list, ref item, ref key, out uint type,
                    out Guid guid, 16, out uint size, 0);
                if (known && (type != 13 || size != 16 || guid != PhoneGatt.Service)) continue;
                var path = PathOf(list, ref item);
                if (path == null) continue;
                if (!known)
                {
                    try
                    {
                        using var probe = OpenHandle(path, false);
                        if (!GattNative.IsPhoneService(probe)) continue;
                    }
                    catch (IOException) { continue; }
                    catch (UnauthorizedAccessException) { continue; }
                }
                yield return path;
            }
            throw new InvalidOperationException();
        }
        finally { SetupDiDestroyDeviceInfoList(list); }
    }

    private static string? PathOf(IntPtr list, ref InterfaceInfo item)
    {
        if (SetupDiGetDeviceInterfaceDetailW(list, ref item, IntPtr.Zero, 0, out uint bytes, IntPtr.Zero) ||
            Marshal.GetLastWin32Error() != 122 || bytes < 8 || bytes > MaxPathBytes || (bytes & 1) != 0)
            return null;
        var storage = Marshal.AllocHGlobal((int)bytes);
        try
        {
            // SP_DEVICE_INTERFACE_DETAIL_DATA_W.cbSize includes ABI alignment,
            // while its inline WCHAR DevicePath starts after the four-byte DWORD.
            Marshal.WriteInt32(storage, IntPtr.Size == 8 ? 8 : 6);
            if (!SetupDiGetDeviceInterfaceDetailW(list, ref item, storage, bytes, out uint actual, IntPtr.Zero)
                || actual != bytes) return null;
            string? path = Marshal.PtrToStringUni(IntPtr.Add(storage, 4), ((int)bytes - 4) / 2);
            if (string.IsNullOrEmpty(path) || path!.IndexOf('\0') != path.Length - 1) return null;
            return path.Substring(0, path.Length - 1);
        }
        finally { Marshal.FreeHGlobal(storage); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct InterfaceInfo { internal int Size; internal Guid Class; internal uint Flags; internal IntPtr Reserved; }
    [StructLayout(LayoutKind.Sequential)]
    private struct PropertyKey { internal Guid Category; internal uint Id; }

    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true)]
    private static extern IntPtr SetupDiGetClassDevsW(ref Guid kind, IntPtr enumerator, IntPtr parent, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", SetLastError = true)]
    private static extern bool SetupDiEnumDeviceInterfaces(IntPtr list, IntPtr device, ref Guid kind, uint index, ref InterfaceInfo item);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true, SetLastError = true)]
    private static extern bool SetupDiGetDeviceInterfaceDetailW(IntPtr list, ref InterfaceInfo item, IntPtr data,
        uint bytes, out uint required, IntPtr device);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true)]
    private static extern bool SetupDiGetDeviceInterfacePropertyW(IntPtr list, ref InterfaceInfo item, ref PropertyKey key,
        out uint type, out Guid value, uint size, out uint actual, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll")]
    private static extern bool SetupDiDestroyDeviceInfoList(IntPtr list);
    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security,
        uint creation, uint flags, IntPtr template);
}
