using System.Security.Cryptography;
using MoldSign.Core;

namespace MoldSign.Desktop.Mcp;

/// <summary>
/// Asks the person and signs. Called on a thread-pool thread. A session makes one call at a time; after a restart an earlier call may still be finishing. <paramref name="withdrawn"/> is
/// cancelled when the request is no longer wanted and signing has not started: close the review and the PIN dialog then.
/// Throw <see cref="OperationCanceledException"/> when the person declines. No other error's text or type reaches the client.
/// </summary>
public delegate Task<byte[]> AppMcpSign(AppMcpJob job, byte[] pdf, CancellationToken withdrawn);

/// <summary>One signing request. It holds metadata only: the captured bytes go straight to the signer, and a status
/// query cannot fetch the PDF, a certificate or a PIN. Safe to use from any thread.</summary>
public sealed class AppMcpJob
{
    private enum State { AwaitingUser, Cancelling, Signing, Completed, Failed, Expired, Cancelled }

    private readonly Lock _lock = new();
    private readonly CancellationTokenSource _withdrawn = new();
    private Task _withdrawal = Task.CompletedTask;
    private readonly long _deadline;
    private State _state;
    private State _afterCancelling;
    private (string Key, string Value)[] _outcome = [];

    public Guid Id { get; } = Guid.NewGuid();
    /// <summary>Who asks. The name was typed by the person in this app.</summary>
    public AppMcpClient Client { get; }
    public string FileName { get; }
    /// <summary>SHA-256 of the captured bytes, uppercase hex.</summary>
    public string Hash { get; }
    /// <summary>The suggested geometry, bound to <see cref="Hash"/>. The artwork and the reason are this computer's.</summary>
    public PdfStampPlacement? Stamp { get; }

    internal AppMcpJob(AppMcpClient client, string fileName, string hash, TimeSpan timeout, PdfStampPlacement? stamp)
    {
        (Client, FileName, Hash, Stamp) = (client, fileName, hash, stamp);
        _deadline = Environment.TickCount64 + (long)timeout.TotalMilliseconds;
    }

    internal CancellationToken Withdrawn => _withdrawn.Token;
    internal long Deadline => _deadline;

    /// <summary>Whether the person may still approve.</summary>
    public bool Authorized { get { lock (_lock) return IsAuthorized; } }
    private bool IsAuthorized => _state == State.AwaitingUser && Environment.TickCount64 < _deadline;

    /// <summary>
    /// Call right before the card is used, with the bytes about to be signed. False when the request was withdrawn or
    /// expired meanwhile, or when the bytes are not the captured ones: then nothing may be signed. After true the request
    /// can no longer be cancelled.
    /// </summary>
    public bool TryStartSigning(ReadOnlySpan<byte> pdf)
    {
        var unchanged = Convert.ToHexString(SHA256.HashData(pdf)) == Hash;
        lock (_lock)
        {
            if (!unchanged || !IsAuthorized) return false;
            _state = State.Signing;
            return true;
        }
    }

    /// <summary>
    /// For a paired phone, whose owner can approve while a cancellation is on its way: the signature is being made, so
    /// the true outcome is kept even if the client has gone.
    /// </summary>
    public void SigningStarted()
    {
        lock (_lock) if (_state is State.AwaitingUser or State.Cancelling) _state = State.Signing;
    }

    internal bool IsSigning { get { lock (_lock) return _state == State.Signing; } }

    /// <summary>Every unfinished request looks the same to a client; device-specific stages stay in the app.</summary>
    internal Dictionary<string, string> Result
    {
        get
        {
            lock (_lock)
            {
                var fields = _outcome.ToDictionary(entry => entry.Key, entry => entry.Value);
                fields["job_id"] = Id.ToString("D").ToUpperInvariant();
                fields["state"] = _state switch
                {
                    State.Completed => "completed", State.Failed => "failed", State.Expired => "expired", State.Cancelled => "cancelled",
                    _ => "pending",
                };
                fields["input_sha256"] = Hash;
                return fields;
            }
        }
    }

    internal void Cancel()
    {
        lock (_lock)
        {
            if (_state != State.AwaitingUser) return;
            // No final outcome before the signer has acknowledged: the phone may already have started the card operation.
            _afterCancelling = Environment.TickCount64 >= _deadline ? State.Expired : State.Cancelled;
            _state = State.Cancelling;
            // Publish the task with the state change. CancelAsync schedules the window callbacks on another thread.
            _withdrawal = _withdrawn.CancelAsync();
        }
    }

    // Only the runner releases the source, after the signer returns and the job reaches a terminal state.
    // Late cancellations then do nothing, even while the job remains in history.
    internal async Task ReleaseAsync()
    {
        Task callbacks;
        lock (_lock) callbacks = _withdrawal;
        // A failing UI callback must not change a recorded result or prevent the next request.
        await callbacks.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);
        _withdrawn.Dispose();
    }

    internal void Finish(string output, string hash) => End(State.Completed, ("output_filename", output), ("output_sha256", hash));
    internal void OutputNotSaved() => End(State.Failed, ("error", "SIGNED_OUTPUT_NOT_SAVED"));

    internal void Fail(bool cancelled)
    {
        if (cancelled || !Authorized) Cancel();
        lock (_lock)
        {
            if (_state == State.Cancelling) _state = _afterCancelling;
            // Never a hardware error, even one that looks like a safe code.
            else if (_state is State.AwaitingUser or State.Signing) (_state, _outcome) = (State.Failed, [("error", "SIGNING_NOT_CONFIRMED")]);
        }
    }

    private void End(State state, params (string, string)[] outcome)
    {
        lock (_lock) (_state, _outcome) = (state, outcome);
    }
}

/// <summary>A running listener owns one set of jobs and one folder. Changing the folder ends the whole session,
/// reads already in flight included. Safe to use from any thread.</summary>
public sealed class AppMcpJobs
{
    private const int MaxHistory = 64;
    private static readonly TimeSpan Kept = TimeSpan.FromHours(1), BetweenPrompts = TimeSpan.FromSeconds(5);
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromMinutes(5);

    private readonly Lock _lock = new();
    private readonly AppMcpFolder _folder;
    private readonly AppMcpSign _sign;
    private readonly TimeSpan _timeout;
    private readonly List<AppMcpJob> _history = [];
    private IReadOnlyList<AppMcpClient> _clients;
    private AppMcpJob? _active;
    private bool _reading, _closed;
    private long _nextPrompt = long.MinValue;

    /// <summary>Takes over <paramref name="folder"/>: it is released after <see cref="Close"/>, once nothing uses it.</summary>
    public AppMcpJobs(AppMcpFolder folder, IReadOnlyList<AppMcpClient> clients, AppMcpSign sign, TimeSpan? timeout = null) =>
        (_folder, _clients, _sign, _timeout) = (folder, clients, sign, timeout ?? DefaultTimeout);

    /// <summary>Withdraws and forgets the requests of clients that are gone. A signature already being made is finished and saved.</summary>
    public void UpdateClients(IReadOnlyList<AppMcpClient> clients)
    {
        AppMcpJob? orphan;
        lock (_lock)
        {
            _clients = [.. clients];
            orphan = _active is { } active && !Owns(active.Client) ? active : null;
            _history.RemoveAll(job => !Owns(job.Client));
        }
        orphan?.Cancel();
    }

    public void Close()
    {
        UpdateClients([]);
        lock (_lock) _closed = true;
        ReleaseWhenIdle();
    }

    private void ReleaseWhenIdle()
    {
        lock (_lock) if (_closed && !_reading && _active is null) _folder.Dispose();
    }

    private bool Owns(AppMcpClient client) => _clients.Any(known => known.Id == client.Id);
    private bool OwnsNow(AppMcpClient client) { lock (_lock) return Owns(client); }

    public async Task<AppMcpReply> RespondAsync(string token, byte[] body, string? version, CancellationToken cancellation = default)
    {
        AppMcpClient? client;
        lock (_lock) client = _clients.FirstOrDefault(known => known.Accepts(token));
        if (client is null) return new(401);
        var reply = await AppMcpRpc.RespondAsync(body, version, call => ExecuteAsync(call, client, cancellation)).ConfigureAwait(false);
        return OwnsNow(client) ? reply : new(401);
    }

    private static Dictionary<string, string> Error(string code) => new() { ["error"] = code };

    private async Task<IReadOnlyDictionary<string, string>> ExecuteAsync(AppMcpCall call, AppMcpClient client, CancellationToken cancellation)
    {
        switch (call)
        {
            case AppMcpCall.GetJob query: return Find(query.Id, client)?.Result ?? Error("JOB_NOT_FOUND");
            case AppMcpCall.CancelJob query:
                if (Find(query.Id, client) is not { } job) return Error("JOB_NOT_FOUND");
                job.Cancel();
                return job.Result;
        }
        lock (_lock)
        {
            if (!Owns(client)) return Error("ACCESS_REVOKED");
            // Bounds both the number of documents in memory and the prompts the person sees.
            if (_reading || call is AppMcpCall.PrepareSigning && (_active is not null || Environment.TickCount64 < _nextPrompt)) return Error("BUSY");
            _reading = true;
        }
        try
        {
            return await Task.Run(() => call is AppMcpCall.VerifyPdf file
                ? Verify(file.FileName, client, cancellation)
                : Prepare((AppMcpCall.PrepareSigning)call, client, cancellation), CancellationToken.None).ConfigureAwait(false);
        }
        finally
        {
            lock (_lock) _reading = false;
            ReleaseWhenIdle();
        }
    }

    private AppMcpJob? Find(Guid id, AppMcpClient client)
    {
        lock (_lock)
        {
            var now = Environment.TickCount64;
            _history.RemoveAll(job => job != _active && now >= job.Deadline + (long)Kept.TotalMilliseconds);
            return _history.Find(job => job.Id == id && job.Client.Id == client.Id);
        }
    }

    private byte[]? Read(string name)
    {
        try { return _folder.ReadPdf(name); }
        catch (Exception) { return null; }
    }

    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    private Dictionary<string, string> Verify(string name, AppMcpClient client, CancellationToken cancellation)
    {
        if (Read(name) is not { } pdf) return Error("PDF_UNAVAILABLE");
        var reports = Validator.ValidatePdf(pdf);
        var status = reports.Count == 0 ? "no_recognized_signature"
            : reports.Any(report => report.Verdict == Verdict.Invalid) ? "invalid"
            : reports.All(report => report.ChainTrusted) ? "valid" : "unconfirmed";
        if (cancellation.IsCancellationRequested || !OwnsNow(client)) return Error("CANCELLED");
        return new()
        {
            ["status"] = status, ["input_sha256"] = Hash(pdf),
            ["signature_count"] = reports.Count.ToString(System.Globalization.CultureInfo.InvariantCulture),
        };
    }

    private Dictionary<string, string> Prepare(AppMcpCall.PrepareSigning call, AppMcpClient client, CancellationToken cancellation)
    {
        if (Read(call.FileName) is not { } pdf) return Error("PDF_UNAVAILABLE");
        if (cancellation.IsCancellationRequested || !OwnsNow(client)) return Error("CANCELLED");
        if (!_folder.CanSave) return Error("FOLDER_NOT_WRITABLE");
        var hash = Hash(pdf);
        PdfStampPlacement? stamp = null;
        if (call.Stamp is { } suggestion)
        {
            // "last" and page ranges are resolved against the very bytes to be reviewed.
            if (PdfStampDocument.PageSizes(pdf) is not { } sizes || suggestion.Placement(sizes.Count) is not { } placement) return Error("INVALID_STAMP");
            stamp = placement with { DocumentSHA256 = hash };
        }
        AppMcpJob job;
        lock (_lock)
        {
            if (cancellation.IsCancellationRequested || !Owns(client)) return Error("CANCELLED");
            job = new AppMcpJob(client, call.FileName, hash, _timeout, stamp);
            _nextPrompt = Environment.TickCount64 + (long)BetweenPrompts.TotalMilliseconds;
            _active = job;
            if (_history.Count >= MaxHistory) _history.RemoveAt(0);
            _history.Add(job);
        }
        _ = Task.Run(() => RunAsync(job, pdf), CancellationToken.None);
        return job.Result;
    }

    private async Task RunAsync(AppMcpJob job, byte[] pdf)
    {
        try
        {
            using var expiry = new Timer(_ => job.Cancel(), null, Math.Max(0, job.Deadline - Environment.TickCount64), Timeout.Infinite);
            if (!job.Authorized) { job.Fail(cancelled: true); return; }
            var signed = await _sign(job, pdf, job.Withdrawn).ConfigureAwait(false);
            // A result nobody reported as started was not approved in time: it is not saved.
            if (!job.IsSigning) { job.Fail(cancelled: true); return; }
            // The signer got the captured bytes; if they are other bytes now, it is not known what was signed.
            if (Hash(pdf) != job.Hash) { job.Fail(cancelled: false); return; }
            string output;
            try { output = _folder.SaveSignedPdf(signed, job.FileName, job.Id); }
            catch (Exception) { job.OutputNotSaved(); return; }
            job.Finish(output, Hash(signed));
        }
        catch (Exception error) { job.Fail(error is OperationCanceledException); }
        finally
        {
            await job.ReleaseAsync().ConfigureAwait(false);
            lock (_lock) _active = null;
            ReleaseWhenIdle();
        }
    }
}
