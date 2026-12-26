using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace MoldSign.Core;

// Layouts from the Windows SDK bthledef.h and bluetoothleapis.h. BOOLEAN
// fields are single bytes. GATT UUIDs are discriminated short/long unions.
internal static class GattNative
{
    private const string Library = "BluetoothApis.dll";
    private const int MoreData = unchecked((int)0x800700ea), AccessDenied = unchecked((int)0x80070005);

    [StructLayout(LayoutKind.Explicit, Size = 20)]
    internal struct Uuid
    {
        [FieldOffset(0)] internal byte Short;
        [FieldOffset(4)] internal ushort Number;
        [FieldOffset(4)] internal Guid Long;
        internal bool Matches(Guid uuid) => Short == 0 && Long == uuid;
        internal bool IsClientConfiguration => Short == 1 && Number == 0x2902 ||
            Matches(new Guid("00002902-0000-1000-8000-00805f9b34fb"));
    }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    internal struct Service
    {
        [FieldOffset(0)] internal Uuid Id;
        [FieldOffset(20)] internal ushort Handle;
    }

    [StructLayout(LayoutKind.Explicit, Size = 36)]
    internal struct Characteristic
    {
        [FieldOffset(0)] internal ushort Service;
        [FieldOffset(4)] internal Uuid Id;
        [FieldOffset(24)] internal ushort Attribute;
        [FieldOffset(26)] internal ushort Value;
        [FieldOffset(28)] internal byte Broadcast;
        [FieldOffset(29)] internal byte Read;
        [FieldOffset(30)] internal byte Write;
        [FieldOffset(31)] internal byte WriteWithoutResponse;
        [FieldOffset(32)] internal byte SignedWrite;
        [FieldOffset(33)] internal byte Notify;
        [FieldOffset(34)] internal byte Indicate;
        [FieldOffset(35)] internal byte Extended;
    }

    [StructLayout(LayoutKind.Explicit, Size = 32)]
    internal struct Descriptor
    {
        [FieldOffset(0)] internal ushort Service;
        [FieldOffset(2)] internal ushort Characteristic;
        [FieldOffset(4)] internal int Type;
        [FieldOffset(8)] internal Uuid Id;
        [FieldOffset(28)] internal ushort Attribute;
    }

    [StructLayout(LayoutKind.Explicit, Size = 80)]
    internal struct Configuration
    {
        [FieldOffset(0)] internal int Type;
        [FieldOffset(24)] internal byte Notify;
        [FieldOffset(25)] internal byte Indicate;
    }

    [StructLayout(LayoutKind.Explicit, Size = 40)]
    internal struct Registration
    {
        [FieldOffset(0)] internal ushort Count;
        [FieldOffset(4)] internal Characteristic Characteristic;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Changed
    {
        internal ushort Attribute;
        internal UIntPtr ValueBytes;
        internal IntPtr Value;
    }

    internal static void Check(int result)
    {
        if (result == AccessDenied) throw new UnauthorizedAccessException();
        if (result != 0) throw new IOException();
    }

    internal delegate int Read(ushort capacity, IntPtr buffer, out ushort actual);

    // Counts are returned by the OS and may change during discovery. A changed
    // table is never partially consumed, even when the native call reports success.
    internal static T[] Table<T>(Read read) where T : struct
    {
        int hr = read(0, IntPtr.Zero, out ushort count);
        if (hr != MoreData) Check(hr);
        if (count == 0 || count > 128) throw new IOException();
        int size = Marshal.SizeOf(typeof(T));
        var buffer = Marshal.AllocHGlobal(checked(size * count));
        try
        {
            Check(read(count, buffer, out ushort actual));
            if (actual != count) throw new IOException();
            var items = new T[count];
            for (int i = 0; i < count; i++)
                items[i] = Marshal.PtrToStructure<T>(IntPtr.Add(buffer, i * size));
            return items;
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    internal static bool IsPhoneService(SafeFileHandle file) => FindService(file).HasValue;

    private static Service? FindService(SafeFileHandle file)
    {
        var services = Table<Service>((ushort n, IntPtr data, out ushort actual) =>
            BluetoothGATTGetServices(file, n, data, out actual, 0));
        if (services.Length != 1 || !services[0].Id.Matches(PhoneGatt.Service) || services[0].Handle == 0)
            return null;
        return services[0];
    }

    internal static (Characteristic Write, Characteristic Notify, Descriptor Config) Discover(SafeFileHandle file)
    {
        var service = FindService(file) ?? throw new IOException();
        var chars = Table<Characteristic>((ushort n, IntPtr data, out ushort actual) =>
            BluetoothGATTGetCharacteristics(file, ref service, n, data, out actual, 0));
        var (write, notify) = Select(service.Handle, chars);
        var descriptors = Table<Descriptor>((ushort n, IntPtr data, out ushort actual) =>
            BluetoothGATTGetDescriptors(file, ref notify, n, data, out actual, 0));
        var config = descriptors.Where(d => d.Id.IsClientConfiguration).ToArray();
        if (config.Length != 1 || config[0].Type != 2 || config[0].Service != service.Handle ||
            config[0].Attribute == 0 ||
            (config[0].Characteristic != notify.Attribute && config[0].Characteristic != notify.Value))
            throw new IOException();
        return (write, notify, config[0]);
    }

    internal static (Characteristic Write, Characteristic Notify) Select(ushort service, Characteristic[] chars)
    {
        Characteristic Find(Guid uuid)
        {
            var found = chars.Where(c => c.Id.Matches(uuid)).ToArray();
            if (found.Length != 1 || found[0].Service != service || found[0].Attribute == 0 ||
                found[0].Value == 0 || found[0].Value == found[0].Attribute)
                throw new IOException();
            return found[0];
        }
        var write = Find(PhoneGatt.ToPhone);
        var notify = Find(PhoneGatt.ToComputer);
        if (write.Write != 1 || notify.Notify != 1 || write.Value == notify.Value ||
            write.Attribute == notify.Attribute || write.Attribute == notify.Value || write.Value == notify.Attribute)
            throw new IOException();
        return (write, notify);
    }

    // No long writes, reliable-write transactions, or WRITE_WITHOUT_RESPONSE.
    internal static void Send(SafeFileHandle file, ref Characteristic characteristic, byte[] bytes)
    {
        if (bytes.Length is < 1 or > 20) throw new IOException();
        var frame = new byte[24];
        frame[0] = (byte)bytes.Length; // ULONG DataSize, little-endian
        Buffer.BlockCopy(bytes, 0, frame, 4, bytes.Length);
        Check(BluetoothGATTSetCharacteristicValue(file, ref characteristic, frame, 0, 0));
    }

    internal static byte[] Notification(Changed changed, Characteristic expected)
    {
        ulong total = changed.ValueBytes.ToUInt64();
        if (changed.Value == IntPtr.Zero || total is < 5 or > 520 ||
            (changed.Attribute != expected.Attribute && changed.Attribute != expected.Value))
            throw new IOException();
        int count = Marshal.ReadInt32(changed.Value);
        if (count is < 1 or > 512 || (ulong)count > total - 4) throw new IOException();
        var data = new byte[count];
        Marshal.Copy(IntPtr.Add(changed.Value, 4), data, 0, count);
        return data;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    internal delegate void Callback(int type, IntPtr info, IntPtr context);

    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    private static extern int BluetoothGATTGetServices(SafeFileHandle device, ushort count, IntPtr buffer,
        out ushort actual, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    private static extern int BluetoothGATTGetCharacteristics(SafeFileHandle device, ref Service service,
        ushort count, IntPtr buffer, out ushort actual, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    private static extern int BluetoothGATTGetDescriptors(SafeFileHandle device, ref Characteristic characteristic,
        ushort count, IntPtr buffer, out ushort actual, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    private static extern int BluetoothGATTSetCharacteristicValue(SafeFileHandle file, ref Characteristic target,
        [In] byte[] data, ulong reliableWriteContext, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    internal static extern int BluetoothGATTSetDescriptorValue(SafeFileHandle file, ref Descriptor descriptor,
        ref Configuration value, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    internal static extern int BluetoothGATTGetDescriptorValue(SafeFileHandle file, ref Descriptor descriptor,
        uint size, out Configuration value, out ushort actual, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    internal static extern int BluetoothGATTRegisterEvent(SafeFileHandle file, int type, ref Registration registration,
        Callback callback, IntPtr context, out IntPtr cookie, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport(Library, ExactSpelling = true)]
    internal static extern int BluetoothGATTUnregisterEvent(IntPtr cookie, uint flags);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    internal static extern bool CancelIoEx(SafeFileHandle file, IntPtr overlapped);
}
