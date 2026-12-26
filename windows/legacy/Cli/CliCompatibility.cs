namespace MoldSign.Cli;

internal static class CliCompatibility
{
#if NETFRAMEWORK
    internal static bool TryAdd<TKey, TValue>(this Dictionary<TKey, TValue> values, TKey key, TValue value)
    {
        if (values.ContainsKey(key)) return false;
        values.Add(key, value);
        return true;
    }

    internal static TValue? GetValueOrDefault<TKey, TValue>(this Dictionary<TKey, TValue> values, TKey key) =>
        values.TryGetValue(key, out var value) ? value : default;
#endif
#if NET10_0_OR_GREATER
    [System.Runtime.Versioning.SupportedOSPlatformGuard("windows")]
#endif
    internal static bool Windows => Environment.OSVersion.Platform == PlatformID.Win32NT;
}
