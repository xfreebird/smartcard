using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core.Tests;

public sealed class AppMcpJobTests : IDisposable
{
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(30);
    private static readonly byte[] Original = "%PDF-1.7\nsynthetic original\n%%EOF\n"u8.ToArray();
    private const string File1 = """{"filename":"review.pdf"}""";
    private const string PendingStep = "Call get_job now with this job_id. It waits up to 15 seconds and returns early when ready. " +
        "If pending, call get_job again immediately. Do not sleep or submit signing again.";
    private static readonly TimeSpan BeforeDefaultDeadline = TimeSpan.FromSeconds(5);

    private readonly string _folder = AppMcpTestFolder.Create();
    private readonly (AppMcpClient Client, string Token) _owner = AppMcpClient.Issue("Editor");
    private readonly (AppMcpClient Client, string Token) _other = AppMcpClient.Issue("Editor");
    private readonly TaskCompletionSource<byte[]> _answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource _presented = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource _withdrawn = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private AppMcpJobs? _jobs;
    private AppMcpJob? _job;
    private CancellationToken _reviewToken;
    private byte[]? _bytes;
    private int _reviews;

    private string At(string name) => Path.Combine(_folder, name);
    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));

    private void Open(TimeSpan? timeout = null, byte[]? pdf = null, AppMcpSignBatch? signBatch = null)
    {
        File.WriteAllBytes(At("review.pdf"), pdf ?? Original);
        _jobs = new AppMcpJobs(new AppMcpFolder(AppMcpFolder.Select(_folder)), [_owner.Client, _other.Client], (job, bytes, withdrawn) =>
        {
            Interlocked.Increment(ref _reviews);
            (_job, _bytes) = (job, bytes);
            _reviewToken = withdrawn;
            withdrawn.Register(() => _withdrawn.TrySetResult());
            _presented.TrySetResult();
            return _answer.Task;
        }, timeout, signBatch);
    }

    public void Dispose()
    {
        _answer.TrySetCanceled();
        _jobs?.Close();
        AppMcpTestFolder.Delete(_folder);
    }

    private Task<AppMcpReply> Post(string tool, string arguments, string? token = null, CancellationToken cancellation = default) =>
        _jobs!.RespondAsync(token ?? _owner.Token,
            Encoding.UTF8.GetBytes($$$"""{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"{{{tool}}}","arguments":{{{arguments}}}}}"""),
            "2025-11-25", cancellation);

    private async Task<Dictionary<string, string>> Call(string tool, string arguments, string? token = null)
    {
        var reply = await Post(tool, arguments, token);
        Assert.Equal(200, reply.Status);
        return JsonSerializer.Deserialize<Dictionary<string, string>>((string)JsonNode.Parse(reply.Body!)!["result"]!["content"]![0]!["text"]!)!;
    }

    private static string Job(string id) => $$"""{"job_id":"{{id}}"}""";
    private static string Immediate(string id) => $$"""{"job_id":"{{id}}","wait_seconds":0}""";

    private static void Same(Dictionary<string, string> actual, params (string, string)[] expected) =>
        Assert.Equal(expected.OrderBy(field => field.Item1, StringComparer.Ordinal), actual.Select(field => (field.Key, field.Value)).OrderBy(field => field.Key, StringComparer.Ordinal));

    private static (string, string)[] State(string id, string state, byte[]? input = null)
    {
        (string, string)[] fields = [("job_id", id), ("state", state), ("input_sha256", Hash(input ?? Original))];
        return state == "pending" ? [.. fields, ("next_step", PendingStep)] : fields;
    }

    private async Task<string> Prepare()
    {
        var fields = await Call("prepare_signing", File1);
        var id = fields["job_id"];
        Same(fields, State(id, "pending"));
        Assert.Equal(id.ToUpperInvariant(), id);
        await _presented.Task.WaitAsync(Patience);
        Assert.Equal(Guid.Parse(id), _job!.Id);
        Assert.Same(_owner.Client, _job.Client);
        Assert.Null(_job.Stamp);
        Assert.True(_job.Authorized);
        return id;
    }

    private Task<Dictionary<string, string>> Final(string id) =>
        Call("get_job", Job(id)).WaitAsync(BeforeDefaultDeadline);

    [Fact]
    public async Task Status_waits_are_bounded_and_never_repeat_a_review()
    {
        Open();
        var id = await Prepare();
        var waiting = Call("get_job", Job(id));
        Assert.False(waiting.IsCompleted);
        Same(await Call("get_job", Immediate(id)).WaitAsync(BeforeDefaultDeadline), State(id, "pending"));
        var started = Environment.TickCount64;
        var afterDeadline = await Call("get_job", $$"""{"job_id":"{{id}}","wait_seconds":1}""").WaitAsync(BeforeDefaultDeadline);
        Assert.True(Environment.TickCount64 - started >= 900);
        Same(afterDeadline, State(id, "pending"));
        Assert.True(_job!.TryStartSigning(_bytes));
        Assert.False(waiting.IsCompleted);
        _answer.SetResult(Original);
        var completed = await waiting.WaitAsync(BeforeDefaultDeadline);
        Assert.Equal("completed", completed["state"]);
        Assert.Equal(Hash(Original), completed["output_sha256"]);
        Assert.Contains("case-insensitive", completed["next_step"]);
        Assert.Equal(completed, await Call("get_job", Job(id)).WaitAsync(BeforeDefaultDeadline));
        Assert.Equal(1, _reviews);
    }

    [Fact]
    public async Task Cancelling_a_poll_leaves_the_job_and_other_waiters_alone()
    {
        Open();
        var id = await Prepare();
        using var cancellation = new CancellationTokenSource();
        var detached = Post("get_job", Job(id), cancellation: cancellation.Token);
        var remaining = Call("get_job", Job(id));
        Assert.False(detached.IsCompleted);
        await cancellation.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => detached.WaitAsync(BeforeDefaultDeadline));
        Assert.False(_withdrawn.Task.IsCompleted);
        Assert.True(_job!.Authorized);
        Assert.False(remaining.IsCompleted);
        _answer.SetCanceled();
        Same(await remaining.WaitAsync(BeforeDefaultDeadline), State(id, "cancelled"));
        Assert.Equal(1, _reviews);
    }

    [Fact]
    public async Task Only_currently_authorized_clients_can_locate_the_folder()
    {
        Open();
        const string tool = "get_pdf_folder";
        Assert.Equal(new AppMcpReply(401), await Post(tool, "{}", AppMcpClient.Issue("Editor").Token));
        var fields = await Call(tool, "{}");
        Same(fields, ("folder_path", _folder), ("max_pdf_bytes", "33554432"), ("next_step", fields["next_step"]));
        Assert.Contains("expected_sha256", fields["next_step"]);
        Assert.Contains("verify_pdf", fields["next_step"]);
        _jobs!.UpdateClients([_other.Client]);
        Assert.Equal(new AppMcpReply(401), await Post(tool, "{}"));
        Assert.Equal(fields, await Call(tool, "{}", _other.Token));
        Assert.Equal(0, _reviews);
    }

    [Fact]
    public async Task Moving_replacing_or_linking_a_folder_cannot_disclose_a_path()
    {
        Open();
        var moved = _folder + "-moved";
        if (OperatingSystem.IsWindows())
        {
            Assert.ThrowsAny<IOException>(() => Directory.Move(_folder, moved));
            return;
        }

        async Task Refused()
        {
            var fields = await Call("get_pdf_folder", "{}");
            Assert.Contains("reselect", fields["next_step"]);
            Same(fields, ("error", "FOLDER_UNAVAILABLE"), ("next_step", fields["next_step"]));
            Assert.DoesNotContain(_folder, fields["next_step"]);
        }

        Directory.Move(_folder, moved);
        try
        {
            await Refused();
            Directory.CreateDirectory(_folder);
            await Refused();
            Directory.Delete(_folder);
            Directory.CreateSymbolicLink(_folder, moved);
            await Refused();
        }
        finally
        {
            if (Directory.Exists(_folder)) Directory.Delete(_folder);
            Directory.Move(moved, _folder);
        }
    }

    [Fact]
    public async Task Existing_filename_with_different_bytes_cannot_trigger_review()
    {
        Open();
        var attachment = TestPdf.Pages(1);
        var hash = Hash(attachment).ToLowerInvariant();
        var mismatch = await Call("prepare_signing", $$"""{"filename":"review.pdf","expected_sha256":"{{hash}}"}""");
        Assert.Contains("Stop", mismatch["next_step"]);
        Same(mismatch, ("error", "PDF_MISMATCH"), ("next_step", mismatch["next_step"]));
        Assert.Null(_job);
        Assert.Equal(0, _reviews);
        Assert.Equal(Original, File.ReadAllBytes(At("review.pdf")));

        var copy = $"attachment-{Guid.NewGuid():N}.pdf";
        File.WriteAllBytes(At(copy), attachment);
        var ready = await Call("prepare_signing", $$$"""{"filename":"{{{copy}}}","expected_sha256":"{{{hash}}}","stamp":{"pages":"last"}}""");
        Same(ready, State(ready["job_id"], "pending", attachment));
        await _presented.Task.WaitAsync(Patience);
        Assert.Equal(Hash(attachment), _job!.Stamp!.DocumentSHA256);
        Assert.Equal(attachment, _bytes);
        Assert.Equal(1, _reviews);
    }

    private async Task<JsonObject> BatchCall(string arguments, string? id = null, bool immediate = false)
    {
        var response = id is null ? await Post("prepare_signing_batch", arguments)
            : await Post("get_job", immediate ? Immediate(id) : Job(id));
        return Fields(response);
    }

    private static JsonObject Fields(AppMcpReply response)
    {
        Assert.Equal(200, response.Status);
        var result = JsonNode.Parse(response.Body!)!["result"]!;
        var fields = JsonNode.Parse((string)result["content"]![0]!["text"]!)!.AsObject();
        Assert.Equal(fields.ContainsKey("error"), (bool)result["isError"]!);
        return fields;
    }

    [Fact]
    public async Task Batch_cancellation_withdraws_the_whole_review()
    {
        Open(pdf: TestPdf.Pages(1), signBatch: async (job, _, withdrawn) =>
        {
            _job = job;
            _presented.SetResult();
            await Task.Delay(Patience, withdrawn);
        });
        File.WriteAllBytes(At("another.pdf"), TestPdf.Pages(2));
        var pending = await BatchCall("""{"documents":[{"filename":"review.pdf"},{"filename":"another.pdf"}]}""");
        var id = (string)pending["job_id"]!;
        await _presented.Task.WaitAsync(Patience);
        Same(await Call("cancel_job", Job(id), _other.Token), ("error", "JOB_NOT_FOUND"));
        Assert.True(_job!.Authorized);
        var waiting = BatchCall("", id);
        Assert.False(waiting.IsCompleted);
        Assert.Equal(200, (await Post("cancel_job", Job(id))).Status);
        Assert.False(_job.Authorized);
        var result = await waiting.WaitAsync(BeforeDefaultDeadline);
        Assert.Equal("cancelled", (string?)result["state"]);
        Assert.All(result["documents"]!.AsArray(), item => Assert.Null(item!["output_filename"]));
        Assert.Equal(2, Directory.GetFiles(_folder).Length);
    }

    [Fact]
    public async Task Revocation_keeps_the_in_flight_signature_but_stops_the_next_one()
    {
        var inFlight = new TaskCompletionSource<AppMcpJob>(TaskCreationOptions.RunContinuationsAsynchronously);
        var sign = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var signatures = 0;
        Open(pdf: TestPdf.Pages(1), signBatch: async (job, pdfs, _) =>
        {
            if (!job.TryStartSigning(pdfs)) throw new InvalidOperationException();
            Interlocked.Increment(ref signatures);
            inFlight.SetResult(job);
            await sign.Task.WaitAsync(Patience);
            try
            {
                job.SaveSignedPdf(0, pdfs[0]);
                Interlocked.Increment(ref signatures);
                job.SaveSignedPdf(1, pdfs[1]);
            }
            finally { stopped.SetResult(); }
        });
        File.WriteAllBytes(At("second.pdf"), TestPdf.Pages(2));
        var pending = await BatchCall("""{"documents":[{"filename":"review.pdf"},{"filename":"second.pdf"}]}""");
        var job = await inFlight.Task.WaitAsync(Patience);
        var request = Job((string)pending["job_id"]!);
        var waiting = Post("get_job", request);
        Assert.False(waiting.IsCompleted);
        _jobs!.UpdateClients([_other.Client]);
        Assert.Equal(new AppMcpReply(401), await waiting.WaitAsync(BeforeDefaultDeadline));
        sign.SetResult();
        await stopped.Task.WaitAsync(Patience);
        Assert.ThrowsAny<OperationCanceledException>(job.ThrowIfRevoked);
        Assert.Equal(1, signatures);
        var output = Assert.Single(Directory.GetFiles(_folder, "*-semnat-*.pdf"));
        Assert.Equal(File.ReadAllBytes(At("review.pdf")), File.ReadAllBytes(output));
        Assert.Equal(new AppMcpReply(401), await Post("get_job", request));
        Same(await Call("get_job", request, _other.Token), ("error", "JOB_NOT_FOUND"));
    }

    [Fact]
    public async Task Nothing_is_submitted_until_every_batch_input_passes()
    {
        Open(pdf: TestPdf.Pages(1), signBatch: (_, _, _) =>
        {
            Interlocked.Increment(ref _reviews);
            return Task.CompletedTask;
        });
        static string Batch(string second) => $$"""{"documents":[{{File1}},{{second}}]}""";
        var file = At("second.pdf");
        const string second = """{"filename":"second.pdf"}""";
        Assert.Equal("PDF_UNAVAILABLE", (await Call("prepare_signing_batch", Batch(second)))["error"]);
        File.WriteAllBytes(file, Original); // PDF header but no readable pages
        Assert.Equal("PDF_UNAVAILABLE", (await Call("prepare_signing_batch", Batch(second)))["error"]);
        Assert.Equal("INVALID_STAMP", (await Call("prepare_signing_batch", Batch("""{"filename":"second.pdf","stamp":{}}""")))["error"]);
        File.WriteAllBytes(file, TestPdf.Pages(1));
        var mismatch = $$"""{"filename":"second.pdf","expected_sha256":"{{Hash(Original)}}"}""";
        Assert.Equal("PDF_MISMATCH", (await Call("prepare_signing_batch", Batch(mismatch)))["error"]);
        Assert.Equal("INVALID_STAMP", (await Call("prepare_signing_batch", Batch("""{"filename":"second.pdf","stamp":{"pages":"2"}}""")))["error"]);
        using (var stream = File.OpenWrite(file)) stream.SetLength(AppMcpFolder.InputLimit);
        Assert.Equal("PDF_UNAVAILABLE", (await Call("prepare_signing_batch", Batch(second)))["error"]);
        Assert.Equal(0, _reviews);
    }

    [Theory]
    [InlineData("completed")]
    [InlineData("failed")]
    [InlineData("cancelled")]
    [InlineData("save failed")]
    public async Task One_approval_covers_the_ordered_snapshots_and_preserves_partial_outputs(string scenario)
    {
        var first = TestPdf.Pages(2);
        var second = TestPdf.Pages(1);
        var authorize = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var firstSaved = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var reviewed = new TaskCompletionSource<(AppMcpJob, IReadOnlyList<byte[]>)>(TaskCreationOptions.RunContinuationsAsynchronously);
        Open(pdf: first, signBatch: async (job, pdfs, withdrawn) =>
        {
            Interlocked.Increment(ref _reviews);
            reviewed.SetResult((job, pdfs));
            await authorize.Task.WaitAsync(Patience, withdrawn);
            if (!job.TryStartSigning(pdfs)) throw new OperationCanceledException(withdrawn);
            job.SaveSignedPdf(0, pdfs[0]);
            firstSaved.SetResult();
            await resume.Task.WaitAsync(Patience, withdrawn);
            if (scenario == "failed") throw new IOException("PRIVATE");
            if (scenario == "cancelled") throw new OperationCanceledException(withdrawn);
            job.SaveSignedPdf(1, scenario == "save failed" ? [] : pdfs[1]);
        });
        File.WriteAllBytes(At("second.pdf"), second);
        var pending = await BatchCall($$$"""
            {"documents":[{"filename":"review.pdf","expected_sha256":"{{{Hash(first)}}}","stamp":{"pages":"last"}},
                          {"filename":"second.pdf","expected_sha256":"{{{Hash(second)}}}"}]}
            """);
        var id = (string)pending["job_id"]!;
        Assert.Equal("pending", (string?)pending["state"]);
        Assert.Equal(PendingStep, (string?)pending["next_step"]);
        Assert.False(pending.ContainsKey("input_sha256"));
        Assert.Equal(2, pending["documents"]!.AsArray().Count);
        var (job, snapshots) = await reviewed.Task.WaitAsync(Patience);
        Assert.Equal(1, _reviews);
        Assert.Equal(["review.pdf", "second.pdf"], job.Documents.Select(doc => doc.FileName));
        Assert.Equal([1], job.Documents[0].Stamp!.StampedPages(2));
        Assert.Null(job.Documents[1].Stamp);
        Assert.False(job.TryStartSigning(first));
        Assert.False(job.TryStartSigning([second, first]));
        Assert.False(job.TryStartSigning([first]));
        Same(await Call("get_job", Job(id), _other.Token), ("error", "JOB_NOT_FOUND"));
        File.WriteAllBytes(At("second.pdf"), Original);
        Assert.Equal(second, snapshots[1]);
        authorize.SetResult();
        await firstSaved.Task.WaitAsync(Patience);
        var waiting = BatchCall("", id);
        try
        {
            Assert.True(JsonNode.DeepEquals(pending, await BatchCall("", id, immediate: true)));
            var cancel = await Post("cancel_job", Job(id));
            var content = JsonNode.Parse(cancel.Body!)!["result"]!["content"]![0]!["text"]!;
            Assert.True(JsonNode.DeepEquals(pending, JsonNode.Parse(content.GetValue<string>())));
            Assert.False(waiting.IsCompleted);
        }
        finally { resume.SetResult(); }

        var result = await waiting.WaitAsync(BeforeDefaultDeadline);
        Assert.Equal(scenario == "save failed" ? "failed" : scenario, (string?)result["state"]);
        if (scenario == "save failed") Assert.Equal("SIGNED_OUTPUT_NOT_SAVED", (string?)result["error"]);
        Assert.Contains("output_sha256", (string)result["next_step"]!);
        Assert.DoesNotContain("PRIVATE", result.ToJsonString());
        var documents = result["documents"]!.AsArray();
        Assert.Equal(2, documents.Count);
        for (var i = 0; i < documents.Count; i++)
        {
            var document = documents[i]!;
            Assert.Equal(job.Documents[i].FileName, (string?)document["filename"]);
            Assert.Equal(Hash(snapshots[i]), (string?)document["input_sha256"]);
            if (i == 1 && scenario != "completed") Assert.Null(document["output_path"]);
            else
            {
                var path = At((string)document["output_filename"]!);
                Assert.Equal(path, (string?)document["output_path"]);
                Assert.Equal(Hash(File.ReadAllBytes(path)), (string?)document["output_sha256"]);
                Assert.Equal(snapshots[i], File.ReadAllBytes(path));
            }
        }
    }

    [Fact]
    public async Task An_approved_document_is_saved_from_the_captured_bytes()
    {
        Open();
        var id = await Prepare();
        var replacement = "%PDF-1.7\nreplacement\n%%EOF\n"u8.ToArray();
        File.WriteAllBytes(At("review.pdf"), replacement);
        Assert.Equal(Original, _bytes);
        Assert.False(_job!.TryStartSigning(replacement));
        Assert.True(_job.TryStartSigning(_bytes));
        Assert.False(_job.TryStartSigning(_bytes));
        Same(await Call("cancel_job", Job(id)), State(id, "pending"));
        Assert.False(_withdrawn.Task.IsCompleted);
        byte[] signed = [.. Original, .. "synthetic signature\n%%EOF\n"u8];
        _answer.SetResult(signed);
        var output = $"review-semnat-{id}.pdf";
        (string, string)[] expected = [.. State(id, "completed"), ("output_filename", output), ("output_sha256", Hash(signed))];
        var result = await Final(id);
        Assert.Equal(At(output), result["output_path"]);
        Assert.Contains("output_sha256", result["next_step"]);
        Same(result, [.. expected, ("output_path", At(output)), ("next_step", result["next_step"])]);
        Assert.Equal(signed, File.ReadAllBytes(At(output)));
        Assert.Equal(replacement, File.ReadAllBytes(At("review.pdf")));
        Same(await Call("cancel_job", Job(id)), expected);
        File.Move(At(output), At("elsewhere.pdf"));
        File.WriteAllBytes(At(output), new byte[signed.Length]);
        var replaced = await Final(id);
        Assert.False(replaced.ContainsKey("output_path"));
        File.Delete(At(output));
        var missing = await Final(id);
        Assert.Contains("Never sign again", missing["next_step"]);
        Same(missing, [.. expected, ("next_step", missing["next_step"])]);
        if (OperatingSystem.IsWindows())
            Assert.True(AppMcpTestFolder.CreateHardLinkW(At(output), At("review.pdf"), 0));
        else
            File.CreateSymbolicLink(At(output), At("review.pdf"));
        Same(await Final(id), [.. expected, ("next_step", missing["next_step"])]);
    }

    [Fact]
    public async Task A_phone_approval_that_crosses_a_cancellation_keeps_its_outcome()
    {
        Open();
        var id = await Prepare();
        Same(await Call("cancel_job", Job(id)), State(id, "pending"));
        await _withdrawn.Task.WaitAsync(Patience);
        Assert.False(_job!.Authorized);
        Assert.False(_job.TryStartSigning(_bytes));
        _job.SigningStarted();
        _answer.SetResult(Original);
        Assert.Equal("completed", (await Final(id))["state"]);
    }

    [Fact]
    public async Task Only_the_owner_sees_a_job_and_revocation_withdraws_it()
    {
        Open();
        var id = await Prepare();
        foreach (var tool in new[] { "get_job", "cancel_job" }) Same(await Call(tool, Job(id), _other.Token), ("error", "JOB_NOT_FOUND"));
        Assert.True(_job!.Authorized);
        _jobs!.UpdateClients([_other.Client]);
        await _withdrawn.Task.WaitAsync(Patience);
        Assert.False(_job.Authorized);
        foreach (var tool in new[] { "get_job", "cancel_job", "prepare_signing", "verify_pdf" })
            Assert.Equal(new AppMcpReply(401), await Post(tool, tool.EndsWith("_job", StringComparison.Ordinal) ? Job(id) : File1));
        _jobs.UpdateClients([_owner.Client, _other.Client]);
        Same(await Call("get_job", Job(id)), ("error", "JOB_NOT_FOUND"));
    }

    [Fact]
    public async Task One_review_at_a_time_and_a_cancellation_waits_for_its_acknowledgement()
    {
        Open();
        var both = await Task.WhenAll(Call("prepare_signing", File1), Call("prepare_signing", File1));
        Same(Assert.Single(both, fields => fields.ContainsKey("error")), ("error", "BUSY"));
        var id = both.Single(fields => fields.ContainsKey("job_id"))["job_id"];
        await _presented.Task.WaitAsync(Patience);
        Same(await Call("prepare_signing", File1, _other.Token), ("error", "BUSY"));
        Same(await Call("cancel_job", Job(id)), State(id, "pending"));
        Same(await Call("get_job", Immediate(id)), State(id, "pending"));
        _answer.SetCanceled();
        Same(await Final(id), State(id, "cancelled"));
        // The next prompt has to wait a little.
        Same(await Call("prepare_signing", File1), ("error", "BUSY"));
        Assert.Equal(1, _reviews);
        Assert.Equal([At("review.pdf")], Directory.GetFileSystemEntries(_folder));
    }

    [Fact]
    public async Task Withdrawal_keeps_the_token_alive_until_the_signer_and_callbacks_finish()
    {
        Open();
        var id = await Prepare();
        using var release = new ManualResetEventSlim();
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var registration = _reviewToken.Register(() =>
        {
            entered.TrySetResult();
            release.Wait(Patience);
        });
        try
        {
            Same(await Call("cancel_job", Job(id)), State(id, "pending"));
            await entered.Task.WaitAsync(Patience);
            Assert.True(_reviewToken.WaitHandle.WaitOne(0));
            _answer.SetCanceled();
            Same(await Final(id), State(id, "cancelled"));
            Assert.True(_reviewToken.WaitHandle.WaitOne(0));
        }
        finally { release.Set(); }

        using var limit = new CancellationTokenSource(Patience);
        while (true)
        {
            try { _ = _reviewToken.WaitHandle; }
            catch (ObjectDisposedException) { break; }
            await Task.Delay(10, limit.Token);
        }
        Same(await Call("cancel_job", Job(id)), State(id, "cancelled"));
    }

    [Fact]
    public async Task An_expired_request_is_withdrawn_and_its_late_result_discarded()
    {
        Open(TimeSpan.FromSeconds(2));
        var id = await Prepare();
        await _withdrawn.Task.WaitAsync(Patience);
        Same(await Call("get_job", Immediate(id)), State(id, "pending"));
        Assert.False(_job!.TryStartSigning(_bytes));
        _answer.SetResult(Original);
        Same(await Final(id), State(id, "expired"));
        Assert.Equal([At("review.pdf")], Directory.GetFileSystemEntries(_folder));
    }

    [Fact]
    public async Task A_result_without_an_approval_is_not_saved()
    {
        Open();
        var id = await Prepare();
        _answer.SetResult(Original);
        Same(await Final(id), State(id, "cancelled"));
        Assert.Equal([At("review.pdf")], Directory.GetFileSystemEntries(_folder));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Failures_do_not_name_the_device(bool started)
    {
        Open();
        var id = await Prepare();
        if (started) Assert.True(_job!.TryStartSigning(_bytes));
        _answer.SetException(new CardException(CardErrorKind.WrongPin, "USB Reader Fixture-A, Fictional Signer"));
        (string, string)[] expected = [.. State(id, "failed"), ("error", "SIGNING_NOT_CONFIRMED")];
        Same(await Final(id), expected);
        Same(await Call("cancel_job", Job(id)), expected);
    }

    [Fact]
    public async Task An_existing_output_is_kept()
    {
        Open();
        var id = await Prepare();
        var output = At($"review-semnat-{id}.pdf");
        File.WriteAllText(output, "already here");
        Assert.True(_job!.TryStartSigning(_bytes));
        _answer.SetResult(Original);
        Same(await Final(id), [.. State(id, "failed"), ("error", "SIGNED_OUTPUT_NOT_SAVED")]);
        Assert.Equal("already here", File.ReadAllText(output));
        Assert.Equal(2, Directory.GetFileSystemEntries(_folder).Length);
    }

    [Fact]
    public async Task Closing_during_a_signature_still_saves_it()
    {
        Open();
        var id = await Prepare();
        Assert.True(_job!.TryStartSigning(_bytes));
        _jobs!.Close();
        _answer.SetResult(Original);
        for (var tries = 0; !File.Exists(At($"review-semnat-{id}.pdf")) && tries < 1000; tries++) await Task.Delay(10);
        Assert.True(File.Exists(At($"review-semnat-{id}.pdf")));
    }

    [Fact]
    public async Task The_stamp_is_resolved_against_the_captured_bytes()
    {
        var pdf = TestPdf.Pages(2);
        Open(pdf: pdf);
        Same(await Call("prepare_signing", """{"filename":"review.pdf","stamp":{"pages":"3"}}"""), ("error", "INVALID_STAMP"));
        Assert.Equal(0, _reviews);
        var fields = await Call("prepare_signing",
            """{"filename":"review.pdf","stamp":{"pages":"1-2","x":0.15,"placements":[{"page":2,"x":0.41,"y":0.12,"width":0.33}]}}""");
        Same(fields, State(fields["job_id"], "pending", pdf));
        await _presented.Task.WaitAsync(Patience);
        var stamp = _job!.Stamp!;
        Assert.Equal(Hash(pdf), stamp.DocumentSHA256);
        Assert.Equal([0, 1], stamp.StampedPages(2));
        Assert.Equal((.15, .41), (stamp.PlaceOn(0).X, stamp.PlaceOn(1).X));
        Assert.True(stamp.CanApplyTo(pdf));
    }

    private async Task<JsonObject> Verify(byte[] pdf, string status, int count)
    {
        File.WriteAllBytes(At("review.pdf"), pdf);
        var fields = Fields(await Post("verify_pdf", File1));
        Assert.Equal(status, (string?)fields["status"]);
        Assert.Equal(count.ToString(CultureInfo.InvariantCulture), (string?)fields["signature_count"]);
        Assert.Equal(Hash(pdf), (string?)fields["input_sha256"]);
        Assert.Equal("offline", (string?)fields["mode"]);
        Assert.False((bool)fields["revocation_checked"]!);
        Assert.False((bool)fields["timestamp_signature_checked"]!);
        Assert.Equal(Math.Min(100, count), fields["signatures"]!.AsArray().Count);
        if (count > 100) Assert.True((bool)fields["signatures_truncated"]!);
        else Assert.False(fields.ContainsKey("signatures_truncated"));
        Assert.Equal(count > 100 ? 8 : 7, fields.Count);
        Assert.Equal(0, _reviews);
        return fields;
    }

    [Fact]
    public async Task Verification_omits_unknown_fields_and_never_prompts()
    {
        Open();
        foreach (var tool in new[] { "prepare_signing", "verify_pdf" })
        {
            var fields = await Call(tool, """{"filename":"missing.pdf"}""");
            Assert.Contains("get_pdf_folder", fields["next_step"]);
            Same(fields, ("error", "PDF_UNAVAILABLE"), ("next_step", fields["next_step"]));
        }
        await Verify(Original, "no_recognized_signature", 0);
        var invalid = "%PDF-1.7\n1 0 obj\n<< /Name (Synthetic) /ByteRange [0 1 9999 2] >>\nendobj\n%%EOF\n"u8.ToArray();
        var result = await Verify(invalid, "invalid", 1);
        Assert.True(JsonNode.DeepEquals(result["signatures"]![0], JsonNode.Parse("""
            {"index":1,"kind":"PAdES","status":"invalid","content_intact":false,"signature_valid":false,"chain_trusted":false}
            """)));
    }

    [Fact]
    public async Task Verification_describes_each_counter_signature_in_order_even_when_the_last_is_invalid()
    {
        Open();
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var signer = new PadesSigner(pki.Trust);
        var first = signer.Sign(TestPdf.Pages(1), identity.Certificate, identity.Sign);
        var second = signer.Sign(first, identity.Certificate, identity.Sign);
        byte[] changed = [.. second, .. "extra"u8];
        var result = await Verify(changed, "invalid", 2);
        var entries = result["signatures"]!.AsArray();
        var reports = Validator.ValidatePdf(changed);
        static string Utc(DateTime time) => time.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
        for (var i = 0; i < 2; i++)
        {
            var entry = entries[i]!.AsObject();
            Assert.Equal(11, entry.Count);
            Assert.Equal(i + 1, (int)entry["index"]!);
            Assert.Equal("PAdES", (string?)entry["kind"]);
            Assert.Equal("PAdES-B-T", (string?)entry["level"]);
            Assert.Equal(i == 0 ? "unconfirmed" : "invalid", (string?)entry["status"]);
            Assert.Equal(i == 0, (bool)entry["content_intact"]!);
            Assert.True((bool)entry["signature_valid"]!);
            Assert.False((bool)entry["chain_trusted"]!);
            Assert.Equal("TEST SIGNER", (string?)entry["signer_name"]);
            Assert.Equal(Utc(DateTime.Parse(reports[i].SigningTime, CultureInfo.InvariantCulture)), (string?)entry["signing_time"]);
            Assert.Equal(Utc(DateTime.Parse(reports[i].TimestampTime!, CultureInfo.InvariantCulture)), (string?)entry["timestamp_time"]);
            var certificate = entry["certificate"]!.AsObject();
            Assert.Equal(5, certificate.Count);
            Assert.Equal("Fixture Issuer", (string?)certificate["issuer"]);
            Assert.Equal("263430", (string?)certificate["serial_number"]);
            Assert.Equal(Hash(identity.Certificate), (string?)certificate["sha256"]);
            Assert.Equal(Utc(identity.PrivateCertificate.NotBefore), (string?)certificate["valid_from"]);
            Assert.Equal(Utc(identity.PrivateCertificate.NotAfter), (string?)certificate["valid_until"]);
        }
    }

    [Fact]
    public async Task Verification_releases_only_sanitized_common_names_without_IDNP_or_subject_fallback()
    {
        Open();
        using var identity = new SigningCoreTests.TestIdentity();
        using var pki = new SigningCoreTests.FakePki(identity);
        var signer = new PadesSigner(pki.Trust);
        var longName = new string('A', 199) + "𝄞";
        foreach (var (cn, expected) in new (string?, string?)[]
        {
            (null, null), ("Name 1234567\u202E890123", null), ("private@example.test", null), ("CN=Other,O=Private", null),
            ("  Șt\n ef\u202Aan\u202C ", "Șt efan"), (longName + "truncated", longName),
        })
        {
            var subject = new X500DistinguishedNameBuilder();
            subject.AddOrganizationName("PRIVATE");
            subject.Add("2.5.4.5", "1234567890123");
            if (cn is not null) subject.Add("2.5.4.3", cn);
            var request = new CertificateRequest(subject.Build(), identity.Key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
            var signed = signer.Sign(TestPdf.Pages(1), certificate.RawData, identity.Sign);
            var result = await Verify(signed, "unconfirmed", 1);
            var entry = result["signatures"]![0]!.AsObject();
            var issuer = entry["certificate"]!.AsObject();
            Assert.Equal(expected, (string?)entry["signer_name"]);
            Assert.Equal(expected, (string?)issuer["issuer"]);
            Assert.Equal(expected is not null, entry.ContainsKey("signer_name"));
            Assert.Equal(expected is not null, issuer.ContainsKey("issuer"));
            Assert.DoesNotContain("PRIVATE", result.ToJsonString());
            Assert.DoesNotContain("1234567890123", result.ToJsonString());
        }
    }

    [Theory]
    [InlineData(100)]
    [InlineData(101)]
    public async Task Verification_limits_report_detail_without_truncating_the_count(int count)
    {
        Open();
        var text = "%PDF-1.7\n" + string.Concat(Enumerable.Range(1, count).Select(n =>
            $"{n} 0 obj\n<< /ByteRange [0 1 9999 2] >>\nendobj\n")) + "%%EOF\n";
        var result = await Verify(Encoding.ASCII.GetBytes(text), "invalid", count);
        Assert.Equal(Enumerable.Range(1, 100), result["signatures"]!.AsArray().Select(entry => (int)entry!["index"]!));
    }

    [Fact]
    public async Task A_folder_without_write_permission_is_only_read()
    {
        if (OperatingSystem.IsWindows()) return; // AppMcpFolderTests has the Windows permissions.
        Open();
        File.SetUnixFileMode(_folder, UnixFileMode.UserRead | UnixFileMode.UserExecute);
        try
        {
            Assert.Equal(Hash(Original), (string?)Fields(await Post("verify_pdf", File1))["input_sha256"]);
            Same(await Call("prepare_signing", File1), ("error", "FOLDER_NOT_WRITABLE"));
            Same(await Call("prepare_signing", """{"filename":"missing.pdf"}"""), ("error", "FOLDER_NOT_WRITABLE"));
            var unavailable = await Call("get_pdf_folder", "{}");
            Assert.Equal("FOLDER_UNAVAILABLE", unavailable["error"]);
            Assert.False(unavailable.ContainsKey("folder_path"));
        }
        finally { File.SetUnixFileMode(_folder, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute); }
    }
}

public sealed class AppMcpListenerTests
{
    private const string Head = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\nAuthorization: Bearer fixture-token\r\n" +
                                "Content-Type: application/json; charset=utf-8\r\nContent-Length: 2\r\n\r\n";
    private const string Request = Head + "{}";
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(30);

    private static void Rejects(string input, int status) =>
        Assert.Equal(status, Assert.Throws<AppMcpHttpException>(() => new AppMcpHttp(18481).Append(Encoding.UTF8.GetBytes(input))).Status);

    private static string With(string part, string other) => Request.Replace(part, other, StringComparison.Ordinal);

    [Fact]
    public void Fragments_are_joined()
    {
        var body = """{"name":"ș"}"""u8.ToArray();
        byte[] bytes = [.. Encoding.ASCII.GetBytes("POST /mcp HTTP/1.1\r\nhOSt: 127.0.0.1:18481\r\naUthorization: bearer Test_Token-1\r\n" +
            "Accept: application/json\r\nAccept: text/event-stream\r\nContent-Type: application/json\r\nmcp-protocol-version: 2025-11-25\r\n" +
            $"Content-Length: {body.Length}\r\n\r\n"), .. body];
        var parser = new AppMcpHttp(18481);
        foreach (var value in bytes[..^1]) Assert.Null(parser.Append([value]));
        var request = parser.Append([bytes[^1]])!;
        Assert.Equal(("Test_Token-1", "2025-11-25"), (request.Bearer, request.Version));
        Assert.Equal(body, request.Body);
    }

    [Fact]
    public void The_address_the_path_and_the_caller_are_exact()
    {
        foreach (var host in new[] { "localhost:18481", "127.0.0.1", "127.0.0.1:18480", "example.com:18481" }) Rejects(With("127.0.0.1:18481", host), 403);
        foreach (var origin in new[] { "", "null", "https://msign.gov.md", "http://127.0.0.1:18481" }) Rejects(With("Host:", $"OrIgIn: {origin}\r\nHost:"), 403);
        foreach (var target in new[] { "/", "/mcp/", "/mcp?token=x", "http://127.0.0.1:18481/mcp" }) Rejects(With("/mcp", target), 404);
        foreach (var method in new[] { "GET", "DELETE", "OPTIONS" }) Rejects(method + " /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\n\r\n", 405);
        foreach (var value in new[] { "", "Basic test", "Bearer", "Bearer two words", "Bearer a,b" }) Rejects(With("Bearer fixture-token", value), 401);
        Rejects(With("Authorization:", "moldSign:"), 401);
        Rejects(With("application/json", "text/plain"), 415);
    }

    [Fact]
    public void The_length_is_unambiguous_and_bounded()
    {
        foreach (var line in new[] { "HOST: 127.0.0.1:18481", "authorization: Bearer other", "Content-Length: 2", "Transfer-Encoding: chunked",
                                     "Content-Encoding: gzip", "Origin : null", " folded: header", "Field: a\nOrigin: null", "Field: a\0b", "Field: ș",
                                     "MCP-Protocol-Version: v\r\nMCP-Protocol-Version: v" })
            Rejects(With("Host:", line + "\r\nHost:"), 400);
        foreach (var length in new[] { "0", "-1", "+2", "2, 2", new string('9', 100) }) Rejects(With("Length: 2", "Length: " + length), 400);
        Rejects(Request + Request, 400);
        Rejects(new string('X', 16 * 1024), 431);
        Rejects(Head.Replace("Length: 2", "Length: 65537", StringComparison.Ordinal), 413);
        var parser = new AppMcpHttp(18481);
        Assert.Null(parser.Append(Encoding.ASCII.GetBytes(Head.Replace("Length: 2", "Length: 65536", StringComparison.Ordinal))));
        Assert.Equal(65536, parser.Append(new byte[65536])!.Body.Length);
    }

    private static async Task<HttpResponseMessage> Send(HttpClient http, int port, string? body, string? token = null, string? origin = null)
    {
        using var request = new HttpRequestMessage(body is null ? HttpMethod.Get : HttpMethod.Post, $"http://127.0.0.1:{port}/mcp");
        if (body is not null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
        if (token is not null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (origin is not null) request.Headers.Add("Origin", origin);
        request.Headers.Add("MCP-Protocol-Version", "2025-11-25");
        var response = await http.SendAsync(request);
        Assert.False(response.Headers.Contains("Access-Control-Allow-Origin"));
        Assert.True(response.Headers.CacheControl!.NoStore);
        return response;
    }

    [Fact]
    public async Task Every_request_over_loopback_needs_the_token()
    {
        var calls = 0;
        AppMcpListener.Handler handler = (token, body, version, _) =>
        {
            Interlocked.Increment(ref calls);
            Assert.Equal("2025-11-25", version);
            return Task.FromResult(token != "fixture-token" ? new AppMcpReply(401) : body.Length == 2 ? new AppMcpReply(202, body) : new AppMcpReply(200, body));
        };
        var listener = new AppMcpListener(0, handler);
        using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false }) { Timeout = Patience };
        using var get = await Send(http, listener.Port, null);
        Assert.Equal(HttpStatusCode.MethodNotAllowed, get.StatusCode);
        Assert.Equal(["POST"], get.Content.Headers.Allow);
        using var browser = await Send(http, listener.Port, "{}", "fixture-token", "null");
        Assert.Equal(HttpStatusCode.Forbidden, browser.StatusCode);
        using var missing = await Send(http, listener.Port, "{}");
        Assert.Equal(HttpStatusCode.Unauthorized, missing.StatusCode);
        Assert.Equal("Bearer", missing.Headers.WwwAuthenticate.ToString());
        // A refusal sent before a large body was read still arrives.
        using var large = await Send(http, listener.Port, new string(' ', 70_000), "fixture-token");
        Assert.Equal(HttpStatusCode.RequestEntityTooLarge, large.StatusCode);
        Assert.Equal(0, calls);
        using var wrong = await Send(http, listener.Port, "{}", "other");
        Assert.Equal(HttpStatusCode.Unauthorized, wrong.StatusCode);
        using var accepted = await Send(http, listener.Port, "{}", "fixture-token");
        Assert.Equal(HttpStatusCode.Accepted, accepted.StatusCode);
        Assert.Empty(await accepted.Content.ReadAsByteArrayAsync());
        const string json = """{"jsonrpc":"2.0","method":"ping","id":1}""";
        using var success = await Send(http, listener.Port, json, "fixture-token");
        Assert.Equal("application/json", success.Content.Headers.ContentType!.MediaType);
        Assert.Equal(json, await success.Content.ReadAsStringAsync());
        Assert.Equal(3, calls);
        listener.Stop();
    }

    [Fact]
    public async Task The_port_is_exclusive_and_stop_cancels_a_request()
    {
        var began = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var cancelled = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var listener = new AppMcpListener(0, async (_, _, _, cancellation) =>
        {
            began.TrySetResult();
            try { await Task.Delay(Patience, cancellation); }
            catch (OperationCanceledException)
            {
                cancelled.TrySetResult();
                await release.Task.WaitAsync(Patience);
                throw;
            }
            return new AppMcpReply(202);
        });
        AppMcpListener.Handler unused = (_, _, _, _) => throw new InvalidOperationException();
        Assert.ThrowsAny<SocketException>(() => new AppMcpListener(listener.Port, unused));
        using var http = new HttpClient(new SocketsHttpHandler { UseProxy = false }) { Timeout = Patience };
        var pending = Send(http, listener.Port, "{}", "fixture-token");
        await began.Task.WaitAsync(Patience);
        listener.Stop();
        await cancelled.Task.WaitAsync(Patience);
        listener.Stop();
        Assert.False(listener.Completion.IsCompleted);
        release.SetResult();
        await listener.Completion.WaitAsync(Patience);
        listener.Stop();
        await Assert.ThrowsAnyAsync<Exception>(() => pending);
        // A settings change stops the listener and takes the same port again.
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                var replacement = new AppMcpListener(listener.Port, unused);
                replacement.Stop();
                await replacement.Completion.WaitAsync(Patience);
                break;
            }
            catch (SocketException) when (attempt < 20) { await Task.Delay(100); }
        }
    }
}
