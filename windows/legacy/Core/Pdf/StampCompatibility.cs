#if NETFRAMEWORK
namespace MoldSign.Core;

// The .NET Framework stamp uses the same PDF operators, glyph table and SVG parser as the modern app.
internal static class StampCompatibility
{
    extension(double)
    {
        internal static bool IsFinite(double value) => !double.IsNaN(value) && !double.IsInfinity(value);
        // Match Double.IsInteger exactly. A fractional coordinate must never round into an integer.
        internal static bool IsInteger(double value) => double.IsFinite(value) && Math.Truncate(value).CompareTo(value) == 0;
    }

    internal static bool EndsWith(this string text, char character) =>
        text.Length != 0 && text[^1] == character;

    internal static string[] Split(this string text, char separator, StringSplitOptions options) =>
        text.Split([separator], options);

    // The ToUnicode CMap emits at most 100 mappings per beginbfchar section.
    internal static IEnumerable<string[]> Chunk(this string[] entries, int size)
    {
        if (size <= 0) throw new ArgumentOutOfRangeException(nameof(size));
        for (var index = 0; index < entries.Length; index += size)
            yield return entries.AsSpan(index, Math.Min(size, entries.Length - index)).ToArray();
    }
}

// Only used for in-memory GetHashCode on stamp settings. It never enters the signed PDF.
internal struct StampHashCode
{
    private int _value;

    public static int Combine<T, U>(T first, U second) => (first, second).GetHashCode();
    public void Add<T>(T value) => _value = Combine(_value, value);
    public void AddBytes(byte[]? bytes)
    {
        if (bytes is null) return;
        foreach (var value in bytes) _value = unchecked(_value * 31 + value);
    }

    public int ToHashCode() => _value;
}
#endif
