#if NETFRAMEWORK
using System.Security.Cryptography;

namespace MoldSign.Core;

// Static extensions with identical parameter lists need separate containing classes.
internal static class FrameworkSha384
{
    extension(SHA384)
    {
        internal static byte[] HashData(byte[] data)
        {
            using var hash = SHA384.Create();
            return hash.ComputeHash(data);
        }
    }
}

internal static class FrameworkSha512
{
    extension(SHA512)
    {
        internal static byte[] HashData(byte[] data)
        {
            using var hash = SHA512.Create();
            return hash.ComputeHash(data);
        }
    }
}

internal static class FrameworkSigning
{
    extension(Enum)
    {
        internal static bool IsDefined<T>(T value) where T : struct, Enum => Enum.IsDefined(typeof(T), value);
    }

    internal static bool StartsWith(this string text, char character) =>
        text.Length != 0 && text[0] == character;

    internal static string Replace(this string text, string before, string after, StringComparison comparison) =>
        comparison == StringComparison.Ordinal ? text.Replace(before, after) : throw new ArgumentOutOfRangeException(nameof(comparison));
}
#endif
