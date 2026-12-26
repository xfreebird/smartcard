#if NETFRAMEWORK
using System.Globalization;
using System.Text;

namespace MoldSign.Core;

// PDF numbers and offsets must use the writer's explicit invariant culture.
// .NET Framework predates the interpolated-string handler overloads.
internal static class FrameworkFormatting
{
    extension(string)
    {
        internal static string Create(IFormatProvider provider, FormattableString value) =>
            value.ToString(provider);
    }

    internal static StringBuilder Append(this StringBuilder builder, IFormatProvider provider, FormattableString value) =>
        builder.Append(value.ToString(provider));

    extension(long)
    {
        internal static bool TryParse(ReadOnlySpan<char> text, NumberStyles style, IFormatProvider provider, out long result) =>
            long.TryParse(text.ToString(), style, provider, out result);
    }
}
#endif
