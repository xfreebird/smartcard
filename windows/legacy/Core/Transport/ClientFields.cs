using System.Runtime.InteropServices;

namespace MoldSign.Core;

internal sealed partial class SafeNetClientProvider
{
    // CLR 4 lacks InlineArray. These packed fields stay blittable in the common
    // CK_SLOT_INFO and CK_TOKEN_INFO layouts on both Windows architectures.
    // Return a managed copy: no span may escape a temporary or unpinned struct.
    [StructLayout(LayoutKind.Sequential, Pack = 1, Size = 16)]
    private struct Bytes16
    {
        internal byte First;
        public static implicit operator ReadOnlySpan<byte>(Bytes16 field) => OwnedFieldBytes(field, 16);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1, Size = 32)]
    private struct Bytes32
    {
        internal byte First;
        public static implicit operator ReadOnlySpan<byte>(Bytes32 field) => OwnedFieldBytes(field, 32);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1, Size = 64)]
    private struct Bytes64
    {
        internal byte First;
        public static implicit operator ReadOnlySpan<byte>(Bytes64 field) => OwnedFieldBytes(field, 64);
    }

    // The returned span keeps this heap copy alive after the field's owner goes away.
    private static ReadOnlySpan<byte> OwnedFieldBytes<T>(T field, int size) where T : struct
    {
        var bytes = MemoryMarshal.AsBytes(new ReadOnlySpan<T>(new[] { field }));
        return bytes.Length == size ? bytes : throw new InvalidOperationException();
    }
}
