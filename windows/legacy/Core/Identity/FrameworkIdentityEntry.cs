#if NETFRAMEWORK
namespace MoldSign.Desktop.Identity;

// The printed fields accept ASCII letters and digits only, before case conversion.
internal static class FrameworkIdentityEntry
{
    extension(char)
    {
        internal static bool IsAscii(char value) => value <= 0x7f;
        internal static bool IsAsciiLetterOrDigit(char value) =>
            value is >= 'A' and <= 'Z' or >= 'a' and <= 'z' or >= '0' and <= '9';
    }
}
#endif
