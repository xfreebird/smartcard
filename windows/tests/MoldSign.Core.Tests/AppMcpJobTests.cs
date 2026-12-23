using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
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

    private void Open(TimeSpan? timeout = null, byte[]? pdf = null)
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
        }, timeout);
    }

    public void Dispose()
    {
        _answer.TrySetCanceled();
        _jobs?.Close();
        AppMcpTestFolder.Delete(_folder);
    }

    private Task<AppMcpReply> Post(string tool, string arguments, string? token = null) => _jobs!.RespondAsync(token ?? _owner.Token,
        Encoding.UTF8.GetBytes($$$"""{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"{{{tool}}}","arguments":{{{arguments}}}}}"""), "2025-11-25");

    private async Task<Dictionary<string, string>> Call(string tool, string arguments, string? token = null)
    {
        var reply = await Post(tool, arguments, token);
        Assert.Equal(200, reply.Status);
        return JsonSerializer.Deserialize<Dictionary<string, string>>((string)JsonNode.Parse(reply.Body!)!["result"]!["content"]![0]!["text"]!)!;
    }

    private static string Job(string id) => $$"""{"job_id":"{{id}}"}""";

    private static void Same(Dictionary<string, string> actual, params (string, string)[] expected) =>
        Assert.Equal(expected.OrderBy(field => field.Item1, StringComparer.Ordinal), actual.Select(field => (field.Key, field.Value)).OrderBy(field => field.Key, StringComparer.Ordinal));

    private static (string, string)[] State(string id, string state, byte[]? input = null) =>
        [("job_id", id), ("state", state), ("input_sha256", Hash(input ?? Original))];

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

    private async Task<Dictionary<string, string>> Final(string id)
    {
        using var limit = new CancellationTokenSource(Patience);
        while (true)
        {
            var fields = await Call("get_job", Job(id));
            if (fields["state"] != "pending") return fields;
            await Task.Delay(10, limit.Token);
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
        Same(await Final(id), expected);
        Assert.Equal(signed, File.ReadAllBytes(At(output)));
        Assert.Equal(replacement, File.ReadAllBytes(At("review.pdf")));
        Same(await Call("cancel_job", Job(id)), expected);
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
        Same(await Call("get_job", Job(id)), State(id, "pending"));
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
        Same(await Call("get_job", Job(id)), State(id, "pending"));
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

    [Fact]
    public async Task Verification_returns_counts_only_and_never_prompts()
    {
        Open();
        Same(await Call("prepare_signing", """{"filename":"missing.pdf"}"""), ("error", "PDF_UNAVAILABLE"));
        Same(await Call("verify_pdf", File1), ("status", "no_recognized_signature"), ("signature_count", "0"), ("input_sha256", Hash(Original)));
        var invalid = "%PDF-1.7\n1 0 obj\n<< /Name (Synthetic) /ByteRange [0 1 9999 2] >>\nendobj\n%%EOF\n"u8.ToArray();
        File.WriteAllBytes(At("review.pdf"), invalid);
        Same(await Call("verify_pdf", File1), ("status", "invalid"), ("signature_count", "1"), ("input_sha256", Hash(invalid)));
        Assert.Equal(0, _reviews);
    }

    [Fact]
    public async Task A_folder_without_write_permission_is_only_read()
    {
        if (OperatingSystem.IsWindows()) return; // AppMcpFolderTests has the Windows permissions.
        Open();
        File.SetUnixFileMode(_folder, UnixFileMode.UserRead | UnixFileMode.UserExecute);
        try
        {
            Assert.Equal(Hash(Original), (await Call("verify_pdf", File1))["input_sha256"]);
            Same(await Call("prepare_signing", File1), ("error", "FOLDER_NOT_WRITABLE"));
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
