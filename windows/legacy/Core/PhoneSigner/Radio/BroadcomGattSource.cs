using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;

namespace MoldSign.Core;

// Explicit WIDCOMM/BTW 6.5.1 profile-pack path. It uses the installed stack's
// existing LE associations; it never installs a driver or pairs a device.
internal sealed class BroadcomGattSource : IWindowsGattSource
{
    private readonly Func<IBroadcomGattApi> _api;
    internal BroadcomGattSource(Func<IBroadcomGattApi>? api = null) =>
        _api = api ?? (() => BroadcomGattNative.Installed);

    public bool HasRadio()
    {
        _ = _api(); // Missing/incompatible vendor API is an explicit error.
        var parameters = new RadioParameters { Size = 4 };
        var find = BluetoothFindFirstRadio(ref parameters, out var radio);
        if (find == IntPtr.Zero) return false;
        try
        {
            for (int i = 0; i < 16; i++)
            {
                try
                {
                    if (radio != IntPtr.Zero && radio != new IntPtr(-1))
                    {
                        int bytes = Marshal.SizeOf(typeof(BroadcomRadioInfo));
                        var info = Marshal.AllocHGlobal(bytes);
                        try
                        {
                            Marshal.Copy(new byte[bytes], 0, info, bytes);
                            Marshal.WriteInt32(info, bytes);
                            if (BluetoothGetRadioInfo(radio, info) == 0 &&
                                unchecked((ushort)Marshal.ReadInt16(info, (int)Marshal.OffsetOf(typeof(BroadcomRadioInfo), nameof(BroadcomRadioInfo.Manufacturer)))) == 15)
                                return true;
                        }
                        finally { Marshal.FreeHGlobal(info); }
                    }
                }
                finally { if (radio != IntPtr.Zero && radio != new IntPtr(-1)) CloseHandle(radio); }
                if (!BluetoothFindNextRadio(find, out radio)) return false;
            }
            throw new IOException();
        }
        finally { BluetoothFindRadioClose(find); }
    }

    public IEnumerable<string> Services(CancellationToken token)
    {
        _ = _api();
        var list = SetupDiGetClassDevsW(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 6); // ALLCLASSES | PRESENT
        if (list == new IntPtr(-1)) throw new IOException();
        try
        {
            var seen = new HashSet<ulong>();
            for (uint index = 0; index < 4096; index++)
            {
                token.ThrowIfCancellationRequested();
                var item = new DeviceInfo { Size = Marshal.SizeOf(typeof(DeviceInfo)) };
                if (!SetupDiEnumDeviceInfo(list, index, ref item))
                {
                    if (Marshal.GetLastWin32Error() != 259) throw new IOException();
                    yield break;
                }
                var text = new StringBuilder(1024);
                if (!SetupDiGetDeviceInstanceIdW(list, ref item, text, text.Capacity, out int required) || required > text.Capacity)
                    continue;
                if (TryAddress(text.ToString(), out ulong address) && seen.Add(address))
                {
                    if (seen.Count > 128) throw new IOException();
                    yield return address.ToString("X12", CultureInfo.InvariantCulture);
                }
            }
            throw new IOException();
        }
        finally { SetupDiDestroyDeviceInfoList(list); }
    }

    public IWindowsGattService Open(string path, CancellationToken token)
    {
        if (path.Length != 12 || !ulong.TryParse(path, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out ulong address) || address == 0)
            throw new IOException();
        return new BroadcomGattService(_api(), address, token);
    }

    internal static bool TryAddress(string instance, out ulong address)
    {
        address = 0;
        // WIDCOMM exposes reversed UUID bytes in its BTHENUM instance IDs.
        string prefix = @"BTHENUM\{" + BroadcomGattNative.InstanceGuid(PhoneGatt.Service).ToString().ToUpperInvariant() + "}_";
        if (instance.Length > 1024 || !instance.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return false;
        int slash = instance.LastIndexOf('\\'), end = instance.LastIndexOf('_');
        if (slash < prefix.Length || end <= slash) return false;
        int start = instance.LastIndexOf('&', end);
        if (start <= slash || end - start != 13) return false;
        return ulong.TryParse(instance.Substring(start + 1, 12), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out address) && address != 0;
    }

    [StructLayout(LayoutKind.Sequential)] private struct RadioParameters { internal uint Size; }
    [StructLayout(LayoutKind.Sequential)] private struct DeviceInfo { internal int Size; internal Guid Class; internal uint Instance; internal IntPtr Reserved; }
    [DllImport("BluetoothApis.dll", ExactSpelling = true)] private static extern IntPtr BluetoothFindFirstRadio(ref RadioParameters parameters, out IntPtr radio);
    [DllImport("BluetoothApis.dll", ExactSpelling = true)] private static extern bool BluetoothFindNextRadio(IntPtr find, out IntPtr radio);
    [DllImport("BluetoothApis.dll", ExactSpelling = true)] private static extern uint BluetoothGetRadioInfo(IntPtr radio, IntPtr info);
    [DllImport("BluetoothApis.dll", ExactSpelling = true)] private static extern bool BluetoothFindRadioClose(IntPtr find);
    [DllImport("kernel32.dll", ExactSpelling = true)] private static extern bool CloseHandle(IntPtr handle);
    [DllImport("setupapi.dll", ExactSpelling = true)] private static extern IntPtr SetupDiGetClassDevsW(IntPtr kind, IntPtr enumerator, IntPtr parent, uint flags);
    [DllImport("setupapi.dll", SetLastError = true)] private static extern bool SetupDiEnumDeviceInfo(IntPtr list, uint index, ref DeviceInfo info);
    [DllImport("setupapi.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)] private static extern bool SetupDiGetDeviceInstanceIdW(IntPtr list, ref DeviceInfo info, StringBuilder id, int size, out int required);
    [DllImport("setupapi.dll")] private static extern bool SetupDiDestroyDeviceInfoList(IntPtr list);
}

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
internal struct BroadcomRadioInfo
{
    internal uint Size;
    internal ulong Address;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 248)] internal string Name;
    internal uint Class;
    internal ushort Subversion, Manufacturer;
}
