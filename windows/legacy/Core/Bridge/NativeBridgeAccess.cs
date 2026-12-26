using MoldSign.Desktop.Mcp;

namespace MoldSign.Core;

public sealed partial class LegacyBridgeHost
{
    // This name describes the protocol. A loopback caller cannot prove its application identity.
    public const string NativeRequester = "MoldSign Desktop Suite";
    private NativeGrant? _native;

    private sealed class NativeGrant(AppMcpFolderSelection selection, Func<string, bool> approveRead)
    {
        internal readonly AppMcpFolderSelection Selection = selection;
        internal readonly Func<string, bool> ApproveRead = approveRead;
        internal readonly CancellationTokenSource Revoked = new();
        internal void Cancel()
        {
            try { Revoked.Cancel(); }
            catch (AggregateException) { }
        }
    }

    // This grant is independent of MCP. It never survives stopping the bridge.
    public string? NativeFolder => Volatile.Read(ref _native)?.Selection.Path;

    public void AllowNativeFolder(string folder, Func<string, bool> approveRead)
    {
        ArgumentNullException.ThrowIfNull(approveRead);
        var selection = AppMcpFolder.Select(folder);
        using var pinned = new AppMcpFolder(selection);
        if (pinned.VerifiedPath() is null) throw new IOException("Folder is unavailable.");
        NativeGrant? old;
        lock (_lifecycle)
        {
            if (_server is null) throw new InvalidOperationException("Start the connection first.");
            old = Interlocked.Exchange(ref _native, new NativeGrant(selection, approveRead));
        }
        old?.Cancel();
    }

    public void RevokeNativeFolder() => Interlocked.Exchange(ref _native, null)?.Cancel();
}
