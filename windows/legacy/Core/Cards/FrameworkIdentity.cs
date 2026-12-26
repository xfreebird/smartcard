#if NETFRAMEWORK
namespace MoldSign.Core;

// Shared by the CLI document reader and phone identity previews.
internal static class FrameworkIdentity
{
    internal static int LastIndexOfAnyExcept(this Span<byte> bytes, byte value)
    {
        for (var i = bytes.Length - 1; i >= 0; i--) if (bytes[i] != value) return i;
        return -1;
    }

    internal static bool ContainsAnyExceptInRange(this Span<byte> data, byte low, byte high) =>
        ((ReadOnlySpan<byte>)data).ContainsAnyExceptInRange(low, high);

    internal static bool ContainsAnyExceptInRange(this ReadOnlySpan<byte> bytes, byte low, byte high)
    {
        foreach (var b in bytes) if (b < low || b > high) return true;
        return false;
    }
}

internal static class Ascii
{
    internal static bool IsValid(string text) => text.All(c => c <= 0x7f);
}

internal static class BitOperations
{
    // BAC checks the odd parity of each DES key byte.
    internal static int PopCount(byte value)
    {
        var count = 0;
        for (var i = 0; i < 8; i++) count += (value >> i) & 1;
        return count;
    }
}
#endif
