using System.Runtime.InteropServices;
using System.Security.Principal;

namespace MoldSign.Core;

// Windows SDK winbio_types.h. Both the identity tag and SID length are ULONG.
// The SID occupies the fixed-size union in WINBIO_IDENTITY on both architectures.
[StructLayout(LayoutKind.Sequential, Pack = 4)]
internal struct WinBioIdentity
{
    private const int SidOffset = 8, SidCapacity = 68; // SECURITY_MAX_SID_SIZE

    // Same inline layout as a fixed-size byte field. No managed array inside the native union.
    [StructLayout(LayoutKind.Sequential, Pack = 1, Size = SidCapacity)]
    internal struct SidBuffer
    {
        internal byte First;
    }

    internal uint Type, Size;
    internal SidBuffer Sid;

    internal static WinBioIdentity FromSid(byte[] sid)
    {
        if (sid.Length is < 12 or > SidCapacity || sid[0] != 1 || sid.Length != 8 + 4 * sid[1])
            throw new InvalidDataException();
        var box = new WinBioIdentity[1]; // Zero-pad the unused bytes of the SID.
        box[0].Type = 3; // WINBIO_ID_TYPE_SID
        box[0].Size = (uint)sid.Length;
        var raw = MemoryMarshal.AsBytes(box.AsSpan());
        if (raw.Length != SidOffset + SidCapacity) throw new InvalidOperationException();
        sid.AsSpan().CopyTo(raw.Slice(SidOffset, SidCapacity));
        return box[0];
    }
}

// BOOLEAN in PWINBIO_VERIFY_CALLBACK is one byte. WINBIO_SESSION_HANDLE is a
// 32-bit ULONG even on x64. Only SIZE_T counts and pointers are pointer-sized.
[UnmanagedFunctionPointer(CallingConvention.Winapi)]
internal delegate void WinBioVerified(nint context, int status, uint unit, byte match, uint rejectDetail);

internal interface IWinBioApi
{
    BiometricAvailability EnvironmentStatus();
    bool IsForeground();
    byte[] CurrentSid();
    int Units(out nint units, out nuint count);
    int Open(out uint session);
    int Enrollments(uint session, uint unit, in WinBioIdentity user, out nint factors, out nuint count);
    int Verify(uint session, in WinBioIdentity user, WinBioVerified callback, nint context);
    int Cancel(uint session);
    int Wait(uint session);
    int Close(uint session);
    void Free(nint address);
}

internal sealed class WinBioApi : IWinBioApi
{
    internal const uint Fingerprint = 8, SystemPool = 1;
    private const uint DefaultFlags = 0;
    private const byte AnyFinger = 0xff; // WINBIO_SUBTYPE_ANY, never a wildcard identity
    private const string Library = "winbio.dll";

    public BiometricAvailability EnvironmentStatus()
    {
        // The assembly restricts DLLs to System32. Refuse an unpatched Windows 7 loader.
        WindowsLibraries.RequireSystemSearch();
        if (GetSystemMetrics(0x1000) != 0) return BiometricAvailability.RemoteSession;
        WinBioGetEnabledSetting(out var enabled, out var source);
        if (source is < 1 or > 3) return BiometricAvailability.Unavailable;
        return enabled == 0 ? BiometricAvailability.PolicyDisabled : BiometricAvailability.Available;
    }

    public bool IsForeground() =>
        GetWindowThreadProcessId(GetForegroundWindow(), out var process) != 0 && process == GetCurrentProcessId();

    public byte[] CurrentSid()
    {
#if NET10_0_OR_GREATER
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
#endif
        using var impersonation = WindowsIdentity.GetCurrent(true); // thread token only
        using var user = WindowsIdentity.GetCurrent();
        if (impersonation != null || user.IsAnonymous || user.IsSystem || user.User is not { } sid ||
            !sid.IsAccountSid() || sid.BinaryLength is < 12 or > 68)
            throw new UnauthorizedAccessException();
        var bytes = new byte[sid.BinaryLength];
        sid.GetBinaryForm(bytes, 0);
        return bytes;
    }

    // https://learn.microsoft.com/windows/win32/api/winbio/nf-winbio-winbioopensession
    // https://learn.microsoft.com/windows/win32/api/winbio/nf-winbio-winbioenumenrollments
    public int Units(out nint units, out nuint count) => WinBioEnumBiometricUnits(Fingerprint, out units, out count);
    public int Open(out uint session) =>
        WinBioOpenSession(Fingerprint, SystemPool, DefaultFlags, 0, 0, 1 /* WINBIO_DB_DEFAULT */, out session);
    public int Enrollments(uint session, uint unit, in WinBioIdentity user, out nint factors, out nuint count) =>
        WinBioEnumEnrollments(session, unit, in user, out factors, out count);
    public int Verify(uint session, in WinBioIdentity user, WinBioVerified callback, nint context) =>
        WinBioVerifyWithCallback(session, in user, AnyFinger, callback, context);
    public int Cancel(uint session) => WinBioCancel(session);
    public int Wait(uint session) => WinBioWait(session);
    public int Close(uint session) => WinBioCloseSession(session);
    public void Free(nint address)
    {
        if (WinBioFree(address) != 0) throw new InvalidOperationException();
    }

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern nint GetForegroundWindow();
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern uint GetWindowThreadProcessId(nint window, out uint process);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern uint GetCurrentProcessId();
    [DllImport(Library, ExactSpelling = true)]
    private static extern void WinBioGetEnabledSetting(out byte enabled, out uint source);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioEnumBiometricUnits(uint factor, out nint units, out nuint count);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioOpenSession(uint factor, uint pool, uint flags, nint units,
        nuint count, nint database, out uint session);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioEnumEnrollments(uint session, uint unit, in WinBioIdentity user,
        out nint factors, out nuint count);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioVerifyWithCallback(uint session, in WinBioIdentity user,
        byte subFactor, WinBioVerified callback, nint context);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioCancel(uint session);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioWait(uint session);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioCloseSession(uint session);
    [DllImport(Library, ExactSpelling = true)]
    private static extern int WinBioFree(nint memory);
}
