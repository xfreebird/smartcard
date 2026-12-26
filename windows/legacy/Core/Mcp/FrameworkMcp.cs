#if NETFRAMEWORK
using System.Diagnostics;
using System.Globalization;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MoldSign.Desktop.Mcp;

// CLR 4 adapters for the shared MCP implementation. Keep the protocol, input limits,
// permissions, state transitions and write-by-handle policy in the desktop sources.
internal static class FrameworkMcp
{
    private static readonly Stopwatch Clock = Stopwatch.StartNew();
    internal static long TickCount64 => Clock.ElapsedMilliseconds;

    extension(OperatingSystem)
    {
        internal static bool IsWindows() => System.Environment.OSVersion.Platform == PlatformID.Win32NT;
    }

    extension(char)
    {
        internal static bool IsAsciiLetter(char c) => c is >= 'a' and <= 'z' or >= 'A' and <= 'Z';
        internal static bool IsAsciiLetterOrDigit(char c) => char.IsAsciiLetter(c) || c is >= '0' and <= '9';
    }

    internal static int IndexOf(this string value, char c, StringComparison comparison) =>
        comparison == StringComparison.Ordinal ? value.IndexOf(c) : throw new ArgumentOutOfRangeException(nameof(comparison));

    internal static bool Contains(this string value, char c, StringComparison comparison) =>
        value.IndexOf(c, comparison) >= 0;

    internal static string[] Split(this string value, string delimiter) =>
        value.Split(new[] { delimiter }, StringSplitOptions.None);

    internal static string ReplaceLineEndings(this string value, string newline) =>
        value.Replace("\r\n", "\n").Replace("\r", "\n").Replace("\n", newline);

    internal static bool ContainsAnyInRange(this ReadOnlySpan<byte> values, byte low, byte high)
    {
        foreach (var value in values)
            if (value >= low && value <= high) return true;
        return false;
    }

    internal static bool TryAdd<K, V>(this SortedDictionary<K, V> values, K key, V value)
    {
        if (values.ContainsKey(key)) return false;
        values.Add(key, value);
        return true;
    }

    internal static V? GetValueOrDefault<K, V>(this IReadOnlyDictionary<K, V> values, K key) =>
        values.TryGetValue(key, out var value) ? value : default;

    // Only the validated integer or short string JSON-RPC id needs a fresh parent.
    internal static JsonNode DeepClone(this JsonNode id) => JsonNode.Parse(id.ToJsonString())!;

    internal static IEnumerable<Rune> EnumerateRunes(this string text)
    {
        for (var index = 0; index < text.Length;)
        {
            if (!Rune.TryGetRuneAt(text, index, out var scalar)) yield break;
            yield return scalar;
            index += scalar.Utf16SequenceLength;
        }
    }

    // System.Text.Json before .NET 10 has no AllowDuplicateProperties switch.
    // Compare decoded names even in nested metadata that the tool will ignore.
    internal static void UniqueNames(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name)) throw new JsonException();
                UniqueNames(property.Value);
            }
        }
        else if (value.ValueKind == JsonValueKind.Array)
            foreach (var item in value.EnumerateArray()) UniqueNames(item);
    }

    internal static async Task WaitAsync(this Task task, TimeSpan timeout, CancellationToken cancellation)
    {
        using var pending = CancellationTokenSource.CreateLinkedTokenSource(cancellation, CancellationToken.None);
        var delay = Task.Delay(timeout, pending.Token);
        if (await Task.WhenAny(task, delay).ConfigureAwait(false) == delay)
        {
            cancellation.ThrowIfCancellationRequested();
            throw new TimeoutException();
        }
        pending.Cancel();
        await task.ConfigureAwait(false);
    }

    // Job.Cancel is under its state lock. Never invoke the UI cancellation handler on that thread.
    internal static Task CancelAsync(this CancellationTokenSource source) => Task.Run(() => source.Cancel(), CancellationToken.None);

    internal static async Task IgnoreErrors(Task task)
    {
        try { await task.ConfigureAwait(false); }
        catch (Exception) { }
    }

    // Socket disposal interrupts pending APM calls. Each accepted socket serves one request.
    internal static Task<Socket> AcceptAsync(this Socket socket, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        // Listener.Stop closes the socket itself before waiting for outstanding handlers.
        return Task<Socket>.Factory.FromAsync(socket.BeginAccept, socket.EndAccept, null);
    }

    internal static Task<int> ReceiveAsync(this Socket socket, byte[] buffer, SocketFlags flags,
        CancellationToken cancellation) => Transfer(socket, buffer, flags, cancellation, send: false);

    internal static Task<int> SendAsync(this Socket socket, ReadOnlyMemory<byte> bytes, SocketFlags flags,
        CancellationToken cancellation) => Transfer(socket, bytes.ToArray(), flags, cancellation, send: true);

    private static async Task<int> Transfer(Socket socket, byte[] buffer, SocketFlags flags,
        CancellationToken cancellation, bool send)
    {
        cancellation.ThrowIfCancellationRequested();
        using var stop = cancellation.Register(() => socket.Close(0));
        if (!send)
            return await Task<int>.Factory.FromAsync(
                (callback, state) => socket.BeginReceive(buffer, 0, buffer.Length, flags, callback, state),
                socket.EndReceive, null).ConfigureAwait(false);
        var count = await Task<int>.Factory.FromAsync(
            (callback, state) => socket.BeginSend(buffer, 0, buffer.Length, flags, callback, state),
            socket.EndSend, null).ConfigureAwait(false);
        if (count == 0) throw new EndOfStreamException();
        return count;
    }
}

internal readonly record struct Rune(int Value)
{
    internal int Utf16SequenceLength => Value <= 0xffff ? 1 : 2;

    internal static bool TryGetRuneAt(string text, int index, out Rune scalar)
    {
        scalar = default;
        if ((uint)index >= (uint)text.Length ||
            char.IsSurrogate(text[index]) && !char.IsSurrogatePair(text, index)) return false;
        scalar = new Rune(char.ConvertToUtf32(text, index));
        return true;
    }

    public override string ToString() => char.ConvertFromUtf32(Value);
    internal static UnicodeCategory GetUnicodeCategory(Rune rune) =>
        CharUnicodeInfo.GetUnicodeCategory(rune.ToString(), 0);
    internal static bool IsWhiteSpace(Rune rune) => rune.Value <= 0xffff && char.IsWhiteSpace((char)rune.Value);
    internal static bool IsDigit(Rune rune) => GetUnicodeCategory(rune) == UnicodeCategory.DecimalDigitNumber;
}
#endif
