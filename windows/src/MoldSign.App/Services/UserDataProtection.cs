using System.ComponentModel;
using System.Runtime.InteropServices;

namespace MoldSign.App.Services;

/// <summary>
/// Windows data protection (DPAPI) bound to the signed-in user: what it seals opens only in this user's
/// sessions on this device. Used for the phone signer's long-term key (PhoneSignerFileStore).
/// </summary>
internal static class UserDataProtection
{
    private const int UiForbidden = 0x1;
    private static readonly byte[] s_purpose = "eSemnBun phone signer key v1"u8.ToArray();

    [StructLayout(LayoutKind.Sequential)]
    private struct Blob
    {
        public int Size;
        public nint Data;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(ref Blob input, string? description, ref Blob entropy, nint reserved,
                                                nint prompt, int flags, out Blob output);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(ref Blob input, nint description, ref Blob entropy, nint reserved,
                                                  nint prompt, int flags, out Blob output);

    [DllImport("kernel32.dll")]
    private static extern nint LocalFree(nint memory);

    public static byte[] Protect(byte[] data) => Transform(data, protect: true);

    public static byte[] Unprotect(byte[] data) => Transform(data, protect: false);

    private static byte[] Transform(byte[] data, bool protect)
    {
        var input = GCHandle.Alloc(data, GCHandleType.Pinned);
        var purpose = GCHandle.Alloc(s_purpose, GCHandleType.Pinned);
        try
        {
            var source = new Blob { Size = data.Length, Data = input.AddrOfPinnedObject() };
            var entropy = new Blob { Size = s_purpose.Length, Data = purpose.AddrOfPinnedObject() };
            var done = protect
                ? CryptProtectData(ref source, null, ref entropy, 0, 0, UiForbidden, out var output)
                : CryptUnprotectData(ref source, 0, ref entropy, 0, 0, UiForbidden, out output);
            if (!done) throw new Win32Exception(Marshal.GetLastWin32Error());
            try
            {
                var result = new byte[output.Size];
                Marshal.Copy(output.Data, result, 0, output.Size);
                return result;
            }
            finally
            {
                LocalFree(output.Data);
            }
        }
        finally
        {
            input.Free();
            purpose.Free();
        }
    }
}
