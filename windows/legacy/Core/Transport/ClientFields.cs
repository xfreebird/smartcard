using System.Runtime.InteropServices;

namespace MoldSign.Core;

internal sealed partial class SafeNetClientProvider
{
    // CLR 4 lacks InlineArray. These packed fields stay blittable in the common
    // CK_SLOT_INFO and CK_TOKEN_INFO layouts on both Windows architectures.
    // Return a managed copy: no span may escape a temporary or unpinned struct.
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private unsafe struct Bytes16
    {
        private fixed byte _data[16];
        public static implicit operator ReadOnlySpan<byte>(Bytes16 field) =>
            new ReadOnlySpan<byte>(field._data, sizeof(Bytes16)).ToArray();
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private unsafe struct Bytes32
    {
        private fixed byte _data[32];
        public static implicit operator ReadOnlySpan<byte>(Bytes32 field) =>
            new ReadOnlySpan<byte>(field._data, sizeof(Bytes32)).ToArray();
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private unsafe struct Bytes64
    {
        private fixed byte _data[64];
        public static implicit operator ReadOnlySpan<byte>(Bytes64 field) =>
            new ReadOnlySpan<byte>(field._data, sizeof(Bytes64)).ToArray();
    }
}
