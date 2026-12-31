using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace MoldSign.Core;

/// <summary>Reviewed SAC 10.9 R2 RevB ARM and 10.8 R6 system modules. Unknown images stay unavailable.</summary>
internal sealed class MpassSacApprovedModule : IDisposable
{
    /// <summary>The PE machine of this process and the images reviewed for it.</summary>
    private sealed record Reviewed(int Machine, params string[] Sha256);
    private static readonly Reviewed X86 = new(0x014C, "e536e5fc4a3eae5e9e7988cbc2e5829b19e438b7e76b17346a472b6d8d98a920",
        "73d30d0e5cc7159e0ee4fdbadb8e28bbca18cc6b9beaf57c4ca8f8559f7efc3e");
    private static readonly Reviewed X64 = new(0x8664, "9a74a2a9a7b06cd4630f58fd584f2f337e77ef88c679890170897bc21accb779");
#if !NETFRAMEWORK
    private static readonly Reviewed Arm64 = new(0xAA64, "767556bc6081e4a196a0ad907652e4ce803f34acd482b3c09df4270a7b1eb18a");
#endif

    private readonly FileStream _image;
    private MpassSacApprovedModule(FileStream image) => _image = image;
    public void Dispose() => _image.Dispose();

    internal static MpassSacApprovedModule? TryOpen()
    {
        if (Environment.OSVersion.Platform != PlatformID.Win32NT) return null;
#if NETFRAMEWORK
        var reviewed = IntPtr.Size == 4 ? X86 : X64; // CLR4 processes are x86/x64, regardless of the OS CPU.
#else
        var reviewed = RuntimeInformation.ProcessArchitecture switch
        { Architecture.X86 => X86, Architecture.X64 => X64, Architecture.Arm64 => Arm64, _ => null };
        if (reviewed is null) return null;
#endif
        FileStream? image = null;
        try
        {
            // Environment.SystemDirectory is OS-owned and reflects this process's system view (SysWOW64 for x86).
            // Keep the reviewed image open without write/delete sharing until its loaded session has finished.
            image = new FileStream(Path.Combine(Environment.SystemDirectory, "eTPKCS11.dll"), FileMode.Open, FileAccess.Read, FileShare.Read);
            if (image.Length is < 64 or > 64 * 1024 * 1024) return null;
            using var reader = new BinaryReader(image, System.Text.Encoding.UTF8, leaveOpen: true);
            if (reader.ReadUInt16() != 0x5A4D) return null;
            image.Position = 0x3C;
            var offset = reader.ReadInt32();
            if (offset < 64 || offset > image.Length - 6) return null;
            image.Position = offset;
            if (reader.ReadUInt32() != 0x4550 || reader.ReadUInt16() != reviewed.Machine) return null;
            image.Position = 0;
            using var sha = SHA256.Create();
            if (!reviewed.Sha256.Contains(Hex.Encode(sha.ComputeHash(image)).ToLowerInvariant())) return null;
            var approved = new MpassSacApprovedModule(image);
            image = null;
            return approved;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException) { return null; }
        finally { image?.Dispose(); }
    }
}
