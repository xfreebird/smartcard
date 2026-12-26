#if NETFRAMEWORK
using System.IO.Ports;
using System.Runtime.InteropServices;
using System.Text;
#endif

namespace MoldSign.Core;

// Explicit USB CDC transport. The BLED112 owns the BLE stack, so no Windows
// Bluetooth APIs, OS pairing, programmatic driver install or serial probing.
internal sealed class Bled112Radio(string port) : ILegacyRadio
{
    public void Run(RadioSession session)
    {
        if (!IsPort(port)) throw new InvalidOperationException();
        session.Token.ThrowIfCancellationRequested();
        using var serial = Open(port);
        var radio = new Bled112Protocol(serial, session.Token);
        try
        {
            radio.Initialize();
            radio.Scan();
            session.Ready();
            while (!session.Token.IsCancellationRequested)
            {
                var target = radio.Find(session.Eligible);
                RadioConnection? link = null;
                try
                {
                    radio.Connect(target);
                    session.Token.ThrowIfCancellationRequested();
                    link = session.Attach(target.Identity);
                    while (link.IsOpen && !session.Token.IsCancellationRequested)
                    {
                        if (link.TryWrite(out var write) && write != null)
                        {
                            session.Token.ThrowIfCancellationRequested();
                            if (!link.IsOpen) break;
                            radio.Send(write.Data, link.Received);
                            write.Complete();
                        }
                        else radio.Poll(link.Received);
                    }
                }
                catch (Bled112PeerException) { /* Drop this peer and resume discovery after cleanup. */ }
                finally
                {
                    link?.Close();
                    // Also protect the interval before the controller posts its handshake outcome.
                    if (!session.Token.IsCancellationRequested) session.Failed(target.Identity);
                    radio.Release();
                }
                if (!session.Token.IsCancellationRequested) radio.Scan();
            }
        }
        finally { radio.Release(); }
    }

    internal static bool IsPort(string? name) => name is { Length: >= 4 and <= 6 } &&
        name.StartsWith("COM", StringComparison.OrdinalIgnoreCase) && name[3] != '0' &&
        name.Skip(3).All(c => c is >= '0' and <= '9') && int.TryParse(name.Substring(3), out int number) && number <= 256;

    // Only the production USB CDC identity. Never open a DFU port or an
    // arbitrary serial device merely because its COM number matches.
    internal static bool IsDevice(string instance) =>
        instance.StartsWith(@"USB\VID_2458&PID_0001\", StringComparison.OrdinalIgnoreCase);

    private static IBled112Port Open(string name)
    {
#if NETFRAMEWORK
        if (!Present(name)) throw new InvalidOperationException();
        var serial = new SerialPort(name.ToUpperInvariant(), 115200, Parity.None, 8, StopBits.One)
        {
            DtrEnable = true, RtsEnable = true, Handshake = Handshake.None,
            ReadTimeout = 25, WriteTimeout = 750, ReadBufferSize = 8192
        };
        try
        {
            serial.Open();
            if (!Present(name)) throw new InvalidOperationException();
            return new Port(serial);
        }
        catch (UnauthorizedAccessException) { serial.Dispose(); throw; }
        catch (Exception) { serial.Dispose(); throw new InvalidOperationException(); }
#else
        throw new InvalidOperationException();
#endif
    }

#if NETFRAMEWORK
    private sealed class Port(SerialPort serial) : IBled112Port
    {
        public int Read(byte[] data, int offset, int length)
        {
            try { return serial.Read(data, offset, length); }
            catch (TimeoutException) { return 0; }
            catch (IOException) { throw new InvalidOperationException(); }
        }

        public void Write(byte[] frame)
        {
            try { serial.Write(frame, 0, frame.Length); }
            catch (Exception ex) when (ex is IOException or TimeoutException) { throw new InvalidOperationException(); }
        }

        public void Dispose() => serial.Dispose();
    }

    private static bool Present(string portName)
    {
        var ports = new Guid("4D36E978-E325-11CE-BFC1-08002BE10318"); // GUID_DEVCLASS_PORTS
        var bad = new IntPtr(-1);
        var set = SetupDiGetClassDevsW(ref ports, "USB", IntPtr.Zero, 2); // DIGCF_PRESENT
        if (set == bad || set == IntPtr.Zero)
        {
            if (Marshal.GetLastWin32Error() == 5) throw new UnauthorizedAccessException();
            return false;
        }
        try
        {
            var item = new DeviceInfo { Size = Marshal.SizeOf(typeof(DeviceInfo)) };
            for (uint index = 0; index < 1024 && SetupDiEnumDeviceInfo(set, index, ref item); index++)
            {
                var id = new StringBuilder(256);
                if (!SetupDiGetDeviceInstanceIdW(set, ref item, id, id.Capacity, out _) || !IsDevice(id.ToString()))
                    continue;
                // DICS_FLAG_GLOBAL, DIREG_DEV, KEY_QUERY_VALUE
                var key = SetupDiOpenDevRegKey(set, ref item, 1, 0, 1, 1);
                if (key == bad || key == IntPtr.Zero)
                {
                    if (Marshal.GetLastWin32Error() == 5) throw new UnauthorizedAccessException();
                    continue;
                }
                try
                {
                    var value = new byte[32];
                    int size = value.Length;
                    int status = RegQueryValueExW(key, "PortName", IntPtr.Zero, out int type, value, ref size);
                    if (status == 5) throw new UnauthorizedAccessException();
                    if (status == 0 &&
                        type == 1 && size == (portName.Length + 1) * 2 && value[size - 2] == 0 && value[size - 1] == 0 &&
                        string.Equals(portName, Encoding.Unicode.GetString(value, 0, size - 2), StringComparison.OrdinalIgnoreCase))
                        return true;
                }
                finally { RegCloseKey(key); }
            }
            return false;
        }
        finally { SetupDiDestroyDeviceInfoList(set); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DeviceInfo { public int Size; public Guid ClassGuid; public uint DevInst; public UIntPtr Reserved; }

    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern IntPtr SetupDiGetClassDevsW(ref Guid type, string bus, IntPtr owner, uint flags);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true)]
    private static extern bool SetupDiEnumDeviceInfo(IntPtr set, uint index, ref DeviceInfo item);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool SetupDiGetDeviceInstanceIdW(IntPtr set, ref DeviceInfo item, StringBuilder id, int length, out int required);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true, SetLastError = true)]
    private static extern IntPtr SetupDiOpenDevRegKey(IntPtr set, ref DeviceInfo item, int scope, int profile, int type, int access);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("setupapi.dll", ExactSpelling = true)]
    private static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int RegQueryValueExW(IntPtr key, string name, IntPtr reserved, out int type, [Out] byte[] value, ref int length);
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("advapi32.dll", ExactSpelling = true)]
    private static extern int RegCloseKey(IntPtr key);
#endif
}

internal interface IBled112Port : IDisposable
{
    int Read(byte[] data, int offset, int length);
    void Write(byte[] frame);
}
