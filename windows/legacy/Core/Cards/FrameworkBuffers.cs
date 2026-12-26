#if NETFRAMEWORK
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core;

// .NET Framework 4.6.1 lacks the span overloads and collection helpers used by
// the card metadata readers and the PDF writer. Keep those readers shared.
internal static class FrameworkBuffers
{
    extension(char)
    {
        internal static bool IsAsciiDigit(char c) => c is >= '0' and <= '9';
        internal static bool IsAsciiLetterUpper(char c) => c is >= 'A' and <= 'Z';
    }

    extension(X509Certificate2 certificate)
    {
        internal ReadOnlyMemory<byte> RawDataMemory => certificate.RawData;
    }

    internal static Span<byte> AsSpan(this byte[] data, Index start) => data.AsSpan()[start..];
    internal static Span<byte> AsSpan(this byte[] data, Range range) => data.AsSpan()[range];

    // As on modern .NET, replace an unpaired surrogate with U+FFFD.
    internal static IEnumerable<Rune> EnumerateRunes(this string text)
    {
        for (var index = 0; index < text.Length; index++)
        {
            if (char.IsSurrogatePair(text, index))
            {
                yield return new Rune(char.ConvertToUtf32(text, index));
                index++;
            }
            else yield return new Rune(char.IsSurrogate(text[index]) ? 0xfffd : text[index]);
        }
    }

    internal static bool ContainsAnyExcept(this ReadOnlySpan<byte> data, byte value)
    {
        foreach (var item in data)
            if (item != value) return true;
        return false;
    }

    internal static string GetString(this Encoding encoding, ReadOnlySpan<byte> data) =>
        encoding.GetString(data.ToArray());

    internal static void Write(this Stream stream, byte[] data) => stream.Write(data, 0, data.Length);
    internal static void Write(this Stream stream, ReadOnlySpan<byte> data) => stream.Write(data.ToArray());
    internal static void AddRange(this List<byte> list, ReadOnlySpan<byte> data) => list.AddRange(data.ToArray());

    internal static void Deconstruct<K, V>(this KeyValuePair<K, V> item, out K key, out V value) =>
        (key, value) = (item.Key, item.Value);

    internal static bool TryAdd<K, V>(this Dictionary<K, V> items, K key, V value)
    {
        if (items.ContainsKey(key)) return false;
        items.Add(key, value);
        return true;
    }

    internal static V? GetValueOrDefault<K, V>(this Dictionary<K, V> items, K key) =>
        items.TryGetValue(key, out var value) ? value : default;

    internal static V GetValueOrDefault<K, V>(this Dictionary<K, V> items, K key, V fallback) =>
        items.TryGetValue(key, out var value) ? value : fallback;

    internal static bool Remove<K, V>(this Dictionary<K, V> items, K key, out V value) =>
        items.TryGetValue(key, out value) && items.Remove(key);

    internal static IOrderedEnumerable<T> Order<T>(this IEnumerable<T> values) => values.OrderBy(value => value);
}
#endif
