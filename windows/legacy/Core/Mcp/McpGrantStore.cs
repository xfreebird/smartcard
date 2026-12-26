using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Desktop.Mcp;

/// <summary>Only the shared service's selected folder, client names and token hashes are persisted.</summary>
public sealed class McpGrantStore : IAppMcpStore, IDisposable
{
    private readonly object _lock = new();
    private readonly string _path;
    private FileStream? _lease;
#if NETFRAMEWORK
    private AppMcpFolder? _profile;
#endif
    private bool _disposed;

    public McpGrantStore() : this(ProfilePath()) { }

    internal McpGrantStore(string path) => _path = path;

    private static string ProfilePath()
    {
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return profile.Length == 0 ? "" : Path.Combine(profile, "MoldSign", "Legacy", "Mcp", "access.v1");
    }

    private FileStream Open()
    {
        if (_disposed) throw new ObjectDisposedException(nameof(McpGrantStore));
        if (_lease != null) return _lease;
#if NETFRAMEWORK
        if (!Path.IsPathRooted(_path)) throw new IOException("The profile folder is unavailable.");
        var directory = Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
        var pinned = new AppMcpFolder(AppMcpFolder.Select(directory.FullName));
        try
        {
            // Pin the parent chain for the whole exclusive lease. A revocation must
            // reach the same settings file that the next process would open.
            _lease = FrameworkFolder.OpenGrants(_path);
            _profile = pinned;
            return _lease;
        }
        catch { pinned.Dispose(); throw; }
#else
        throw new PlatformNotSupportedException();
#endif
    }

    private static byte[] Protect(byte[] bytes, bool save)
    {
#if NETFRAMEWORK
        var purpose = Encoding.ASCII.GetBytes("eSemnBun MCP settings v1");
        return save ? ProtectedData.Protect(bytes, purpose, DataProtectionScope.CurrentUser)
            : ProtectedData.Unprotect(bytes, purpose, DataProtectionScope.CurrentUser);
#else
        // The portable harness supplies an in-memory store. Never write unprotected production grants.
        throw new PlatformNotSupportedException();
#endif
    }

    public string? Load()
    {
        lock (_lock)
        {
            if (_lease == null && !File.Exists(_path)) return null;
            var stream = Open();
            if (stream.Length is <= 0 or > 65536) return null;
            stream.Position = 0;
            var bytes = new byte[stream.Length];
            stream.ReadExactly(bytes);
            var clear = Protect(bytes, false);
            try { return new UTF8Encoding(false, true).GetString(clear); }
            finally { Array.Clear(clear, 0, clear.Length); }
        }
    }

    public void Save(string? settings)
    {
        lock (_lock)
        {
            var stream = Open();
            var clear = Encoding.UTF8.GetBytes(settings ?? "");
            try
            {
                var data = settings == null ? Array.Empty<byte>() : Protect(clear, true);
                if (data.Length > 65536) throw new IOException("Automation settings too large.");
                // Invalidate the old grants first. An interrupted replacement must fail closed
                // instead of restoring a token that the user has just revoked.
                stream.SetLength(0);
                stream.Flush(true);
                stream.Position = 0;
                if (data.Length == 0) return;
                stream.Write(data, 0, data.Length);
                stream.Flush(true);
            }
            finally { Array.Clear(clear, 0, clear.Length); }
        }
    }

    public void Dispose()
    {
        lock (_lock)
        {
            _disposed = true;
            _lease?.Dispose();
            _lease = null;
#if NETFRAMEWORK
            _profile?.Dispose();
            _profile = null;
#endif
        }
    }
}
