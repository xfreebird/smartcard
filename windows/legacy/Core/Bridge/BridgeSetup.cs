using System.Net;
using MoldSign.App.Services;

namespace MoldSign.Core;

public sealed partial class LegacyBridgeHost
{
    private const string IdentityOverride = "MSIGN_TLS_P12";
    private const int MaxIdentityBytes = 1024 * 1024;

    private static string? LocalIdentityPath()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return string.IsNullOrWhiteSpace(local) ? null : Path.Combine(local, "MoldSign", "Legacy", "localhost.p12");
    }

    // A bad explicit or imported identity must fail closed. Never silently serve
    // another identity. The modern app's resolver supplies its local or bundled copy.
    internal static string ResolveIdentityPath() =>
        SelectIdentityPath(Environment.GetEnvironmentVariable(IdentityOverride), LocalIdentityPath(), BridgeTls.ResolvePath());

    internal static string SelectIdentityPath(string? configured, string? local, string fallback) =>
        configured ?? (local != null && File.Exists(local) ? local : fallback);

    public static bool IdentityAvailable
    {
        get
        {
            try { return IsValidIdentity(ResolveIdentityPath(), BridgeTls.Password); }
            catch (Exception) { return false; }
        }
    }

    internal static bool IsValidIdentity(string path, string password)
    {
        try
        {
            _ = new LegacyBridgeIdentity(path, password);
            return true;
        }
        catch (Exception) { return false; }
    }

    /// <summary>Install a chosen PKCS#12 for the next start, without touching the OS or modern app's key store.</summary>
    public static void ImportIdentity(string path) =>
        ImportIdentity(path, LocalIdentityPath(), BridgeTls.Password, Environment.GetEnvironmentVariable(IdentityOverride));

    internal static void ImportIdentity(string path, string? destination, string password, string? configured)
    {
        if (configured != null)
            throw new InvalidOperationException("An administrator or environment override controls the HTTPS identity.");
        if (destination == null) throw new IOException("Local application storage is unavailable.");

        var folder = Path.GetDirectoryName(destination)!;
        var temporary = Path.Combine(folder, Path.GetRandomFileName());
        var created = false;
        try
        {
            using (var source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                if (source.Length is <= 0 or > MaxIdentityBytes) throw InvalidIdentity();
                Directory.CreateDirectory(folder);
                if ((File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Unsafe identity directory.");
                using var stage = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                created = true;
                var buffer = new byte[8192];
                try
                {
                    int read;
                    while ((read = source.Read(buffer, 0, buffer.Length)) != 0)
                    {
                        if (stage.Length + read > MaxIdentityBytes) throw InvalidIdentity();
                        stage.Write(buffer, 0, read);
                    }
                    stage.Flush(flushToDisk: true);
                }
                finally { Array.Clear(buffer, 0, buffer.Length); }
            }

            // Validate the exact bytes being published, not a second read of the selected path.
            if (!IsValidIdentity(temporary, password)) throw InvalidIdentity();
            if (File.Exists(destination))
            {
                if ((File.GetAttributes(destination) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Unsafe identity destination.");
                File.Replace(temporary, destination, null);
            }
            else File.Move(temporary, destination);
            created = false;
        }
        finally { if (created) File.Delete(temporary); }
    }

    private static InvalidDataException InvalidIdentity() => new("Invalid localhost.cts.md HTTPS identity.");

    /// <summary>Explicit, bounded check of the single host used by the external browser.</summary>
    public static Task<bool> ResolveNameAsync() =>
        ResolveNameAsync(Dns.GetHostAddressesAsync, TimeSpan.FromSeconds(3));

    internal static async Task<bool> ResolveNameAsync(Func<string, Task<IPAddress[]>> resolve, TimeSpan timeout)
    {
        // CLR 4 has no cancellable DNS API. Observe late failures without blocking the UI.
        async Task<bool> CheckAsync()
        {
            try
            {
                var addresses = await resolve(LegacyBridgeIdentity.Host).ConfigureAwait(false);
                return addresses.Length > 0 && addresses.All(IPAddress.Loopback.Equals);
            }
            catch (Exception) { return false; }
        }
        var lookup = Task.Run(CheckAsync);
        return await Task.WhenAny(lookup, Task.Delay(timeout)).ConfigureAwait(false) == lookup &&
            await lookup.ConfigureAwait(false);
    }
}
