#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Net.Sockets;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MoldSign.Desktop.Mcp;

/// <summary>Where the app keeps the server's settings: one text, private to the user. It has the folder, the client
/// names and the token hashes, never a token.</summary>
public interface IAppMcpStore
{
    /// <summary>The saved text, or null when there is none.</summary>
    string? Load();
    /// <summary>Replaces the text; null deletes it. Throws when it could not be saved.</summary>
    void Save(string? settings);
}

public enum AppMcpStatus { Off, Starting, Running, Unavailable }

/// <summary>
/// The app's own local MCP server. It does not depend on the command line program or on the website connection: each has
/// its own switch. Off until the person chooses a folder and turns it on. Safe to use from any thread.
/// </summary>
public sealed class AppMcpService
{
    public const int MaxClients = 16;

    private sealed record Configuration(bool Enabled = false, AppMcpFolderSelection? Folder = null, IReadOnlyList<AppMcpClient>? Saved = null)
    {
        public IReadOnlyList<AppMcpClient> Clients => Saved ?? [];
    }

    private readonly Lock _lock = new();
    private readonly IAppMcpStore _store;
    private readonly Func<bool> _demo;
    private readonly AppMcpSign _sign;
    private readonly AppMcpSignBatch? _signBatch;
    private readonly int _port;
    private Configuration _configuration;
    private AppMcpJobs? _jobs;
    private AppMcpListener? _listener;
    private int _session;
    private bool _started;
    private string? _folderPath;
    private AppMcpStatus _status;

    /// <param name="store">The app's settings storage.</param>
    /// <param name="demo">Whether demo mode is on. The server never runs then. Call <see cref="Refresh"/> when it changes.</param>
    /// <param name="sign">The review and the signature, see <see cref="AppMcpSign"/>.</param>
    /// <param name="port">Another port for tests; the client configurations always name the default one.</param>
    /// <param name="signBatch">Reviews all captured PDFs together before signing.</param>
    public AppMcpService(IAppMcpStore store, Func<bool> demo, AppMcpSign sign, int port = AppMcpListener.DefaultPort, AppMcpSignBatch? signBatch = null)
    {
        ArgumentNullException.ThrowIfNull(store);
        (_store, _demo, _sign, _port) = (store, demo, sign, port);
        _signBatch = signBatch;
        _configuration = Load(store);
        if (_configuration.Folder is not { } folder) return;
        try { using var opened = new AppMcpFolder(folder); _folderPath = opened.Path; }
        catch (Exception) { /* Missing for now: the settings page says so. */ }
    }

    /// <summary>The status, the folder or the clients changed. Raised on whichever thread changed them.</summary>
    public event Action? Changed;

    public AppMcpStatus Status { get { lock (_lock) return _status; } }
    public bool Enabled { get { lock (_lock) return _configuration.Enabled; } }
    /// <summary>A folder was chosen, whether or not it can be opened now.</summary>
    public bool HasFolder { get { lock (_lock) return _configuration.Folder is not null; } }
    /// <summary>The chosen folder, or null when none is chosen or it is not available.</summary>
    public string? FolderPath { get { lock (_lock) return _folderPath; } }
    public IReadOnlyList<AppMcpClient> Clients { get { lock (_lock) return _configuration.Clients; } }

    /// <summary>Call once when the app is ready to show a review.</summary>
    public void Start() { lock (_lock) _started = true; Refresh(); }

    /// <summary>Ends the server and withdraws an open review. The settings stay.</summary>
    public void Stop() { lock (_lock) { _started = false; End(AppMcpStatus.Off); } Changed?.Invoke(); }

    /// <summary>Starts the server again from the settings, or ends it when it is off or in demo mode.</summary>
    public void Refresh()
    {
        var session = 0;
        AppMcpJobs? jobs = null;
        lock (_lock)
        {
            End(AppMcpStatus.Off);
            if (_started && !_demo() && _configuration is { Enabled: true, Folder: { } selection })
            {
                try
                {
                    var folder = new AppMcpFolder(selection);
                    _folderPath = folder.Path;
                    _jobs = jobs = new AppMcpJobs(folder, _configuration.Clients, SignAsync, signBatch: SignBatchAsync);
                    session = _session;
                    _status = AppMcpStatus.Starting;
                }
                catch (Exception)
                {
                    _folderPath = null;
                    _status = AppMcpStatus.Unavailable;
                }
            }
        }
        Changed?.Invoke();
        if (jobs is not null) _ = Task.Run(() => ListenAsync(jobs, session));
    }

    private Task<byte[]> SignAsync(AppMcpJob job, byte[] pdf, CancellationToken withdrawn) =>
        _demo() ? Task.FromException<byte[]>(new OperationCanceledException()) : _sign(job, pdf, withdrawn);

    private Task SignBatchAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn) =>
        _demo() || _signBatch is null ? Task.FromException(new OperationCanceledException()) : _signBatch(job, pdfs, withdrawn);

    private async Task ListenAsync(AppMcpJobs jobs, int session)
    {
        // Windows can keep the port for a moment after the previous listener has closed.
        for (var attempt = 0; ; attempt++)
        {
            lock (_lock)
            {
                if (session != _session) return;
                try
                {
                    var listener = new AppMcpListener(_port, jobs.RespondAsync);
                    listener.Failed += () => Fail(session);
                    _listener = listener;
                    _status = AppMcpStatus.Running;
                    break;
                }
                catch (SocketException) when (attempt < 20) { }
                catch (Exception) { End(AppMcpStatus.Unavailable); break; }
            }
            await Task.Delay(100).ConfigureAwait(false);
        }
        Changed?.Invoke();
    }

    private void Fail(int session)
    {
        lock (_lock)
        {
            if (session != _session) return;
            End(AppMcpStatus.Unavailable);
        }
        Changed?.Invoke();
    }

    private void End(AppMcpStatus status)
    {
        _session++;
        _listener?.Stop();
        _listener = null;
        _jobs?.Close();
        _jobs = null;
        _status = status;
    }

    /// <summary>Turns the server on or off. On needs a folder that is available, outside demo mode.</summary>
    public void SetEnabled(bool enabled)
    {
        lock (_lock)
        {
            if (enabled && (_folderPath is null || _demo())) return;
            if (!TryPersist(_configuration with { Enabled = enabled })) Forget();
        }
        Refresh();
    }

    /// <summary>
    /// Chooses the folder all clients share. It revokes every client and leaves the server off. Throws when the folder
    /// cannot be used (a link, a network path) or the choice could not be saved; the previous settings then stay.
    /// </summary>
    public void ChooseFolder(string path)
    {
        if (_demo()) throw new InvalidOperationException("Not available in demo mode");
        var selection = AppMcpFolder.Select(path);
        lock (_lock)
        {
            Persist(new Configuration(Folder: selection));
            End(AppMcpStatus.Off);
            _folderPath = selection.Path;
        }
        Changed?.Invoke();
    }

    /// <summary>Forgets the folder and every client.</summary>
    public void ForgetFolder()
    {
        lock (_lock) Forget();
        Changed?.Invoke();
    }

    private void Forget()
    {
        End(AppMcpStatus.Off);
        _configuration = new Configuration();
        _folderPath = null;
        // Nothing listens any more, whatever happens to the file.
        try { _store.Save(null); } catch (Exception) { }
    }

    /// <summary>The cleaned-up name, or null when it is not a name or another client has it.</summary>
    public string? AvailableClientName(string raw)
    {
        lock (_lock)
            return AppMcpClient.ValidatedName(raw) is { } name &&
                   !_configuration.Clients.Any(client => client.Name.Equals(name, StringComparison.OrdinalIgnoreCase)) ? name : null;
    }

    /// <summary>The name to suggest for a preset: its title, numbered when taken; empty for <see cref="AppMcpPreset.Other"/>.</summary>
    public string SuggestedClientName(AppMcpPreset preset)
    {
        ArgumentNullException.ThrowIfNull(preset);
        if (preset.Destination is null) return "";
        var name = preset.Title;
        for (var number = 2; number <= MaxClients + 1 && AvailableClientName(name) is null; number++) name = $"{preset.Title} {number}";
        return name;
    }

    /// <summary>
    /// Adds a client and returns it with its token, which is not kept and cannot be shown again. <see cref="Revoke"/>
    /// the client if the token could not be handed over.
    /// </summary>
    public (AppMcpClient Client, string Token) CreateClient(string name)
    {
        (AppMcpClient Client, string Token) issued;
        lock (_lock)
        {
            if (_demo() || _folderPath is null || _configuration.Clients.Count >= MaxClients || AvailableClientName(name) is not { } available)
                throw new InvalidOperationException("The client cannot be added");
            issued = AppMcpClient.Issue(available);
            Persist(_configuration with { Saved = [.. _configuration.Clients, issued.Client] });
            _jobs?.UpdateClients(_configuration.Clients);
        }
        Changed?.Invoke();
        return issued;
    }

    /// <summary>Removes a client: its token stops working at once and its open request is withdrawn.</summary>
    public void Revoke(Guid id)
    {
        lock (_lock)
        {
            // A client that could come back at the next start is worse than none.
            if (TryPersist(_configuration with { Saved = [.. _configuration.Clients.Where(client => client.Id != id)] }))
                _jobs?.UpdateClients(_configuration.Clients);
            else Forget();
        }
        Changed?.Invoke();
    }

    private bool TryPersist(Configuration next)
    {
        try { Persist(next); return true; }
        catch (Exception) { return false; }
    }

    private void Persist(Configuration next)
    {
        var saved = new JsonObject { ["enabled"] = next.Enabled };
        if (next.Folder is { } folder) saved["folder"] = new JsonObject { ["path"] = folder.Path, ["identity"] = folder.Identity };
        saved["clients"] = new JsonArray([.. next.Clients.Select(client => client.ToJson())]);
        _store.Save(saved.ToJsonString());
        _configuration = next;
    }

    // Settings that cannot be read, or one bad client in them, count as none: the server is then off.
    private static Configuration Load(IAppMcpStore store)
    {
        try
        {
            if (store.Load() is not { Length: > 0 } text) return new Configuration();
            using var saved = JsonDocument.Parse(text);
            var root = saved.RootElement;
            var clients = root.GetProperty("clients").EnumerateArray().Select(AppMcpClient.FromJson).ToArray();
            if (clients.Length > MaxClients) return new Configuration();
            var folder = root.TryGetProperty("folder", out var value)
                ? new AppMcpFolderSelection(value.GetProperty("path").GetString()!, value.GetProperty("identity").GetString()!) : null;
            return new Configuration(root.GetProperty("enabled").GetBoolean(), folder, clients);
        }
        catch (Exception) { return new Configuration(); }
    }
}
