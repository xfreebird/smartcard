#if NETFRAMEWORK

namespace MoldSign.Core
{
    internal sealed class TaskCompletionSource(TaskCreationOptions options) : TaskCompletionSource<bool>(options)
    {
        public bool TrySetResult() => TrySetResult(true);
    }

    internal static class FrameworkPhoneText
    {
        extension(char)
        {
            internal static bool IsAsciiHexDigitLower(char c) => c is >= '0' and <= '9' or >= 'a' and <= 'f';
            internal static bool IsAsciiHexDigit(char c) => Uri.IsHexDigit(c);
        }
    }
}

namespace MoldSign.Core.PhoneSigner
{
    // The Framework timer lacks DisposeAsync. Wait for an already queued callback
    // before allowing the next exchange to use this link.
    internal sealed class FrameworkWatchdog(Action expire, TimeSpan timeout) : IDisposable
    {
        private readonly Timer _timer = new(_ => expire(), null, timeout, Timeout.InfiniteTimeSpan);

        public void Dispose()
        {
            using var finished = new ManualResetEvent(false);
            if (_timer.Dispose(finished)) finished.WaitOne();
        }
    }

    internal static class PhoneWireExtensions
    {
        internal static IEnumerable<bool[]> Chunk(this List<bool> bits, int size)
        {
            for (var start = 0; start < bits.Count; start += size)
                yield return bits.GetRange(start, Math.Min(size, bits.Count - start)).ToArray();
        }
    }
}
#endif
