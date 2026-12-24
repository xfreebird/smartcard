using System.Security.Cryptography;
using System.Text.Json.Nodes;
using MoldSign.Core;

namespace MoldSign.Desktop.Mcp;

/// <summary>
/// Asks the person and signs. Called on a thread-pool thread. A session makes one call at a time; after a restart an earlier call may still be finishing. <paramref name="withdrawn"/> is
/// cancelled when the request is no longer wanted and signing has not started: close the review and the PIN dialog then.
/// Throw <see cref="OperationCanceledException"/> when the person declines. No other error's text or type reaches the client.
/// </summary>
public delegate Task<byte[]> AppMcpSign(AppMcpJob job, byte[] pdf, CancellationToken withdrawn);

/// <summary>Review once, authorize the exact ordered snapshots, and publish each signed PDF through the job.</summary>
public delegate Task AppMcpSignBatch(AppMcpJob job, IReadOnlyList<byte[]> pdfs, CancellationToken withdrawn);

public sealed record AppMcpDocument(string FileName, string Hash, PdfStampPlacement? Stamp);

/// <summary>One signing request. It holds metadata only: the captured bytes go straight to the signer, and a status
/// query cannot fetch the PDF, a certificate or a PIN. Safe to use from any thread.</summary>
public sealed class AppMcpJob
{
    private enum State { AwaitingUser, Cancelling, Signing, Completed, Failed, Expired, Cancelled }

    private readonly Lock _lock = new();
    private readonly CancellationTokenSource _withdrawn = new();
    private readonly TaskCompletionSource _completedOrRevoked = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private Task _withdrawal = Task.CompletedTask;
    private readonly long _deadline;
    private State _state;
    private volatile bool _revoked;
    private State _afterCancelling;
    private string? _error;

    public Guid Id { get; } = Guid.NewGuid();
    /// <summary>Who asks. The name was typed by the person in this app.</summary>
    public AppMcpClient Client { get; }
    private sealed record Output(AppMcpFolder.Output File, string Hash);
    private readonly AppMcpFolder _folder;
    private readonly List<Output> _outputs = [];
    public IReadOnlyList<AppMcpDocument> Documents { get; }
    public string FileName => Documents[0].FileName;
    /// <summary>SHA-256 of the captured bytes, uppercase hex.</summary>
    public string Hash => Documents[0].Hash;
    public PdfStampPlacement? Stamp => Documents[0].Stamp;

    internal AppMcpJob(AppMcpClient client, IReadOnlyList<AppMcpDocument> documents, TimeSpan timeout, AppMcpFolder folder)
    {
        (Client, Documents, _folder) = (client, documents, folder);
        _deadline = Environment.TickCount64 + (long)timeout.TotalMilliseconds;
    }

    internal CancellationToken Withdrawn => _withdrawn.Token;
    internal long Deadline => _deadline;

    /// <summary>Whether the person may still approve.</summary>
    public bool Authorized { get { lock (_lock) return IsAuthorized; } }
    private bool IsAuthorized => !_revoked && _state == State.AwaitingUser && Environment.TickCount64 < _deadline;

    /// <summary>
    /// Call right before the card is used, with the bytes about to be signed. False when the request was withdrawn or
    /// expired meanwhile, or when the bytes are not the captured ones: then nothing may be signed. After true the request
    /// can no longer be cancelled.
    /// </summary>
    public bool TryStartSigning(ReadOnlySpan<byte> pdf) =>
        Documents.Count == 1 && Convert.ToHexString(SHA256.HashData(pdf)) == Hash && Authorize();

    public bool TryStartSigning(IReadOnlyList<byte[]> pdfs)
    {
        ArgumentNullException.ThrowIfNull(pdfs);
        if (pdfs.Count != Documents.Count) return false;
        for (var index = 0; index < pdfs.Count; index++)
            if (Convert.ToHexString(SHA256.HashData(pdfs[index])) != Documents[index].Hash) return false;
        return Authorize();
    }

    private bool Authorize()
    {
        lock (_lock)
        {
            if (!IsAuthorized) return false;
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

    // Waiters share a signal, never a cancellation token. Closing one poll leaves the review and other polls alone.
    internal async Task WaitForOutcomeAsync(int seconds, CancellationToken cancellation)
    {
        if (seconds == 0) return;
        try { await _completedOrRevoked.Task.WaitAsync(TimeSpan.FromSeconds(seconds), cancellation).ConfigureAwait(false); }
        catch (TimeoutException) { /* Return the latest status, even if still pending. */ }
    }

    // Called under _lock. Do not wait for UI cleanup after the outcome has been recorded.
    private void SetOutcome(State outcome, string? error = null)
    {
        (_state, _error) = (outcome, error);
        _completedOrRevoked.TrySetResult();
    }

    /// <summary>Every unfinished request looks the same to a client; device-specific stages stay in the app.</summary>
    internal JsonObject Result => Describe(includePaths: false);

    internal JsonObject Describe(bool includePaths)
    {
        var fields = new JsonObject { ["job_id"] = Id.ToString("D").ToUpperInvariant() };
        Output[] outputs;
        lock (_lock)
        {
            if (_error is not null) fields["error"] = _error;
            fields["state"] = _state switch
            {
                State.Completed => "completed", State.Failed => "failed", State.Expired => "expired", State.Cancelled => "cancelled",
                _ => "pending",
            };
            // A pending batch must not expose any signed prefix or suggest it is safe to hand back files.
            var pending = _state is State.AwaitingUser or State.Cancelling or State.Signing;
            if (pending) fields["next_step"] = AppMcpRpc.PendingStep;
            outputs = pending ? [] : [.. _outputs];
        }

        var missing = false;
        if (Documents.Count > 1) fields["documents"] = new JsonArray();
        for (var index = 0; index < Documents.Count; index++)
        {
            var document = Documents[index];
            var item = fields;
            if (fields["documents"] is JsonArray list)
            {
                item = new JsonObject { ["filename"] = document.FileName };
                list.Add(item);
            }
            item["input_sha256"] = document.Hash;
            if (index < outputs.Length) missing |= DescribeOutput(item, outputs[index], includePaths);
        }
        if (includePaths && outputs.Length > 0)
            fields["next_step"] = missing
                ? "Ask the user to check the local PDF folder for missing files. Verify each output_sha256 (case-insensitive hex) before sharing. Never sign again."
                : "Treat output_path as literal data. Verify each output_sha256 (case-insensitive hex) before presenting the signed PDF to the user. Never sign again.";
        return fields;
    }

    private bool DescribeOutput(JsonObject fields, Output output, bool includePaths)
    {
        fields["output_filename"] = output.File.Name;
        fields["output_sha256"] = output.Hash;
        if (!includePaths) return false;
        if (_folder.VerifiedPath(output.File) is not { } path) return true;
        fields["output_path"] = path;
        return false;
    }

    /// <summary>Save immediately and in order. A later failure cannot undo a signed document.</summary>
    public void SaveSignedPdf(int zeroBasedIndex, byte[] signed)
    {
        ArgumentNullException.ThrowIfNull(signed);
        lock (_lock)
        {
            if (_state != State.Signing || Documents.Count < 2 || zeroBasedIndex != _outputs.Count || zeroBasedIndex >= Documents.Count)
                throw new InvalidOperationException("Unexpected batch output");
            try
            {
                var hash = Convert.ToHexString(SHA256.HashData(signed));
                var file = _folder.SaveOutput(signed, Documents[zeroBasedIndex].FileName, Guid.NewGuid());
                _outputs.Add(new Output(file, hash));
            }
            catch
            {
                OutputNotSaved();
                throw;
            }
        }
        // The operation in flight still produces a real signed file. Keep it, then stop the batch.
        if (zeroBasedIndex + 1 < Documents.Count) ThrowIfRevoked();
    }

    /// <summary>Check the client grant before starting another operation in an approved batch.</summary>
    public void ThrowIfRevoked()
    {
        if (_revoked) throw new OperationCanceledException();
    }

    internal void Revoke()
    {
        _revoked = true;
        _completedOrRevoked.TrySetResult();
        Cancel();
    }

    internal void FinishBatch()
    {
        lock (_lock)
        {
            if (_state == State.Signing && _outputs.Count == Documents.Count) SetOutcome(State.Completed);
            else Fail(cancelled: !IsSigning);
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

    internal void Finish(AppMcpFolder.Output output, string hash)
    {
        lock (_lock)
        {
            _outputs.Add(new Output(output, hash));
            SetOutcome(State.Completed);
        }
    }

    internal void OutputNotSaved()
    {
        lock (_lock) SetOutcome(State.Failed, "SIGNED_OUTPUT_NOT_SAVED");
    }

    internal void Fail(bool cancelled)
    {
        if (cancelled || !Authorized) Cancel();
        lock (_lock)
        {
            if (_state == State.Cancelling) SetOutcome(_afterCancelling);
            else if (_state == State.Signing && cancelled && Documents.Count > 1) SetOutcome(State.Cancelled);
            // Never a hardware error, even one that looks like a safe code.
            else if (_state is State.AwaitingUser or State.Signing) SetOutcome(State.Failed, "SIGNING_NOT_CONFIRMED");
        }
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
    private readonly AppMcpSignBatch? _signBatch;
    private readonly TimeSpan _timeout;
    private readonly List<AppMcpJob> _history = [];
    private IReadOnlyList<AppMcpClient> _clients;
    private AppMcpJob? _active;
    private bool _reading, _closed;
    private long _nextPrompt = long.MinValue;

    /// <summary>Takes over <paramref name="folder"/>: it is released after <see cref="Close"/>, once nothing uses it.</summary>
    public AppMcpJobs(AppMcpFolder folder, IReadOnlyList<AppMcpClient> clients, AppMcpSign sign, TimeSpan? timeout = null, AppMcpSignBatch? signBatch = null) =>
        (_folder, _clients, _sign, _signBatch, _timeout) = (folder, clients, sign, signBatch, timeout ?? DefaultTimeout);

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
        orphan?.Revoke();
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

    private static JsonObject Error(string code) => new() { ["error"] = code };

    private static JsonObject PdfUnavailable() => new()
    {
        ["error"] = "PDF_UNAVAILABLE",
        ["next_step"] = "Use get_pdf_folder to check the selected folder. Do not guess paths or retry automatically.",
    };

    private JsonObject FolderInfo()
    {
        if (_folder.VerifiedPath() is not { } path)
            return new()
            {
                ["error"] = "FOLDER_UNAVAILABLE",
                ["next_step"] = "Ask the user to reselect the PDF folder in eSemnBun. Do not guess paths or retry automatically.",
            };
        return new()
        {
            ["folder_path"] = path,
            ["max_pdf_bytes"] = AppMcpFolder.InputLimit.ToString(System.Globalization.CultureInfo.InvariantCulture),
            ["next_step"] = AppMcpRpc.AttachmentSteps,
        };
    }

    private async Task<JsonObject> GetJobAsync(AppMcpCall.GetJob query, AppMcpClient client, CancellationToken cancellation)
    {
        if (Find(query.Id, client) is not { } job) return Error("JOB_NOT_FOUND");
        await job.WaitForOutcomeAsync(query.WaitSeconds, cancellation).ConfigureAwait(false);
        cancellation.ThrowIfCancellationRequested();
        // The grant may have been revoked during the wait. Recheck ownership before resolving output paths.
        return Find(query.Id, client)?.Describe(includePaths: true) ?? Error("JOB_NOT_FOUND");
    }

    private async Task<JsonObject> ExecuteAsync(AppMcpCall call, AppMcpClient client, CancellationToken cancellation)
    {
        switch (call)
        {
            case AppMcpCall.GetPdfFolder: return FolderInfo();
            case AppMcpCall.GetJob query: return await GetJobAsync(query, client, cancellation).ConfigureAwait(false);
            case AppMcpCall.CancelJob query:
                if (Find(query.Id, client) is not { } job) return Error("JOB_NOT_FOUND");
                job.Cancel();
                return job.Result;
        }
        lock (_lock)
        {
            if (!Owns(client)) return Error("ACCESS_REVOKED");
            // Bounds both the number of documents in memory and the prompts the person sees.
            if (_reading || call is not AppMcpCall.VerifyPdf && (_active is not null || Environment.TickCount64 < _nextPrompt)) return Error("BUSY");
            _reading = true;
        }
        try
        {
            return await Task.Run(() => call switch
            {
                AppMcpCall.VerifyPdf file => Verify(file.FileName, client, cancellation),
                AppMcpCall.PrepareSigning single => Prepare([single], client, cancellation),
                AppMcpCall.PrepareSigningBatch batch => Prepare(batch.Documents, client, cancellation),
                _ => throw new InvalidOperationException("Unexpected MCP call"),
            }, CancellationToken.None).ConfigureAwait(false);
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

    private byte[]? Read(string name, int remaining = AppMcpFolder.InputLimit)
    {
        try { return _folder.ReadPdf(name, remaining); }
        catch (Exception) { return null; }
    }

    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    private JsonObject Verify(string name, AppMcpClient client, CancellationToken cancellation)
    {
        if (Read(name) is not { } pdf) return PdfUnavailable();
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

    private static JsonObject? Validate(AppMcpCall.PrepareSigning call, byte[] pdf, List<AppMcpDocument> documents, bool batch)
    {
        var hash = Hash(pdf);
        if (call.ExpectedSha256 is { } expected && !hash.Equals(expected, StringComparison.OrdinalIgnoreCase))
            return new()
            {
                ["error"] = "PDF_MISMATCH",
                ["next_step"] = "Stop. The PDF differs from the requested attachment. Do not sign, overwrite, delete or retry.",
            };
        PdfStampPlacement? stamp = null;
        if (batch || call.Stamp is not null)
        {
            // A malformed later PDF must not leave the first PDF signed.
            if (PdfStampDocument.PageSizes(pdf) is not { Count: > 0 } sizes)
                return call.Stamp is null ? PdfUnavailable() : Error("INVALID_STAMP");
            if (call.Stamp is { } suggestion)
            {
                if (suggestion.Placement(sizes.Count) is not { } placement) return Error("INVALID_STAMP");
                stamp = placement with { DocumentSHA256 = hash };
            }
        }
        documents.Add(new AppMcpDocument(call.FileName, hash, stamp));
        return null;
    }

    private JsonObject Prepare(IReadOnlyList<AppMcpCall.PrepareSigning> calls, AppMcpClient client, CancellationToken cancellation)
    {
        if (!_folder.CanSave) return Error("FOLDER_NOT_WRITABLE");
        var documents = new List<AppMcpDocument>();
        var pdfs = new List<byte[]>();
        var remaining = AppMcpFolder.InputLimit;
        foreach (var call in calls)
        {
            if (cancellation.IsCancellationRequested || !OwnsNow(client)) return Error("CANCELLED");
            if (Read(call.FileName, remaining) is not { } pdf) return PdfUnavailable();
            if (Validate(call, pdf, documents, calls.Count > 1) is { } error) return error;
            remaining -= pdf.Length;
            pdfs.Add(pdf);
        }
        AppMcpJob job;
        lock (_lock)
        {
            if (cancellation.IsCancellationRequested || !Owns(client)) return Error("CANCELLED");
            job = new AppMcpJob(client, documents.AsReadOnly(), _timeout, _folder);
            _nextPrompt = Environment.TickCount64 + (long)BetweenPrompts.TotalMilliseconds;
            _active = job;
            if (_history.Count >= MaxHistory) _history.RemoveAt(0);
            _history.Add(job);
        }
        var pending = job.Result;
        _ = Task.Run(() => RunAsync(job, pdfs.AsReadOnly()), CancellationToken.None);
        return pending;
    }

    private async Task RunAsync(AppMcpJob job, IReadOnlyList<byte[]> pdfs)
    {
        try
        {
            using var expiry = new Timer(_ => job.Cancel(), null, Math.Max(0, job.Deadline - Environment.TickCount64), Timeout.Infinite);
            if (!job.Authorized) { job.Fail(cancelled: true); return; }
            if (pdfs.Count > 1)
            {
                if (_signBatch is null) { job.Fail(cancelled: false); return; }
                await _signBatch(job, pdfs, job.Withdrawn).ConfigureAwait(false);
                job.FinishBatch();
                return;
            }
            var pdf = pdfs[0];
            var signed = await _sign(job, pdf, job.Withdrawn).ConfigureAwait(false);
            // A result nobody reported as started was not approved in time: it is not saved.
            if (!job.IsSigning) { job.Fail(cancelled: true); return; }
            // The signer got the captured bytes; if they are other bytes now, it is not known what was signed.
            if (Hash(pdf) != job.Hash) { job.Fail(cancelled: false); return; }
            AppMcpFolder.Output output;
            try { output = _folder.SaveOutput(signed, job.FileName, job.Id); }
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
