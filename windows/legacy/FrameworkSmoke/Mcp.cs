using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using MoldSign.Core;
using MoldSign.Desktop.Mcp;
using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Exercise CLR 4 and Windows-specific code paths with a private fixture and
    // ephemeral loopback port. There is no production configuration or signer here.
    private static void CheckMcp()
    {
        var directory = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N")));
        try
        {
            var folder = directory.CreateSubdirectory("input").FullName;
            var grants = Path.Combine(directory.FullName, "fixture.dat");
            var files = (Fields)Load("manifest.json")["files"];
            var pdf = Convert.FromBase64String((string)((Fields)files["object-streams"])["pdfBase64"]);
            File.WriteAllBytes(Path.Combine(folder, "input.pdf"), pdf);
            var selection = AppMcpFolder.Select(folder);
            using (var opened = new AppMcpFolder(selection))
            {
                Require(opened.ReadPdf("input.pdf").SequenceEqual(pdf), "MCP input");
                Require(opened.CanSave && opened.VerifiedPath() == selection.Path, "MCP folder identity");
                var id = Guid.NewGuid();
                // Exercise publication independently of the synthetic PAdES test.
                var output = opened.SaveOutput(pdf, "input.pdf", id);
                Require(opened.VerifiedPath(output) == Path.Combine(selection.Path, output.Name), "MCP published identity");
                try
                {
                    opened.SaveOutput(pdf, "input.pdf", id);
                    Require(false, "MCP exclusive output");
                }
                catch (IOException) { }
                Require(opened.ReadPdf(output.Name).SequenceEqual(pdf), "MCP preserved output");
            }

            string token;
            AppMcpService Settings(McpGrantStore store) => new(store, () => false,
                (_, _, _) => throw new InvalidOperationException(), port: 0);
            using (var store = new McpGrantStore(grants))
            {
                var settings = Settings(store);
                Require(!settings.Enabled && !settings.HasFolder, "MCP default off");
                settings.ChooseFolder(folder);
                settings.SetEnabled(true);
                token = settings.CreateClient("Synthetic client").Token;
                var saved = store.Load();
                Require(saved != null && !saved.Contains(token), "MCP hash only");
            }
            var encrypted = Encoding.UTF8.GetString(File.ReadAllBytes(grants));
            Require(!encrypted.Contains(token) && !encrypted.Contains("Synthetic client"), "MCP protected settings");
            using (var store = new McpGrantStore(grants))
            {
                var settings = Settings(store);
                var client = settings.Clients.Single();
                Require(settings.Enabled && settings.FolderPath == selection.Path && client.Accepts(token), "MCP restored grant");
                CheckMcpWire(settings, selection, token);
            }
            using (var store = new McpGrantStore(grants))
            {
                var settings = Settings(store);
                Require(settings.Clients.Count == 0, "MCP persisted revocation");
                settings.ForgetFolder();
                Require(!settings.Enabled && store.Load() == null, "MCP forget folder");
            }
        }
        finally { directory.Delete(recursive: true); }
    }

    private static void CheckMcpWire(AppMcpService settings, AppMcpFolderSelection selection, string token)
    {
        var presented = new TaskCompletionSource<Guid>(TaskCreationOptions.RunContinuationsAsynchronously);
        var jobs = new AppMcpJobs(new AppMcpFolder(selection), settings.Clients, async (job, _, cancellation) =>
        {
            presented.TrySetResult(job.Id);
            await Task.Delay(10000, cancellation).ConfigureAwait(false);
            throw new TimeoutException();
        });
        var listener = new AppMcpListener(0, jobs.RespondAsync);
        try
        {
            string Send(string request, int status = 200, bool browser = false) =>
                McpPost(listener.Port, token, request, status, browser);

            const string list = """{"jsonrpc":"2.0","id":"list","method":"tools/list"}""";
            Send(list, 403, browser: true);
            Send("""{"jsonrpc":"2.0","id":1,"method":"ping","params":{"_meta":{"k":1,"\u006b":2}}}""", 400);
            using (var answer = JsonDocument.Parse(Send(list)))
            {
                Require(answer.RootElement.GetProperty("id").GetString() == "list", "MCP request id");
                Require(answer.RootElement.GetProperty("result").GetProperty("tools").GetArrayLength() == 6, "MCP tools");
            }
            string Call(string tool, string arguments)
            {
                var message = $$$"""{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"{{{tool}}}","arguments":{{{arguments}}}}}""";
                using var answer = JsonDocument.Parse(Send(message));
                var result = answer.RootElement.GetProperty("result");
                Require(!result.GetProperty("isError").GetBoolean(), "MCP tool call");
                return result.GetProperty("content")[0].GetProperty("text").GetString()!;
            }
            const string input = """{"filename":"input.pdf"}""";
            using (var verified = JsonDocument.Parse(Call("verify_pdf", input)))
            {
                var result = verified.RootElement;
                Require(result.GetProperty("mode").GetString() == "offline" &&
                    result.GetProperty("input_sha256").GetString() == LegacySigningService.InputSha256(Path.Combine(selection.Path, "input.pdf")),
                    "MCP offline digest");
            }
            using var job = JsonDocument.Parse(Call("prepare_signing", input));
            Require(presented.Task.Wait(5000) &&
                Guid.Parse(job.RootElement.GetProperty("job_id").GetString()!) == presented.Task.Result, "MCP review");
            var query = "{\"job_id\":\"" + presented.Task.Result.ToString("D") + "\"}";
            Call("cancel_job", query);
            using var cancelled = JsonDocument.Parse(Call("get_job", query));
            Require(cancelled.RootElement.GetProperty("state").GetString() == "cancelled", "MCP withdrawal");
            settings.Revoke(settings.Clients.Single().Id);
            jobs.UpdateClients(settings.Clients);
            Send(list, 401);
        }
        finally
        {
            listener.Stop();
            jobs.Close();
            Require(listener.Completion.Wait(5000), "MCP listener shutdown");
        }
    }

    private static string McpPost(int port, string token, string json, int status, bool browser)
    {
        using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
        {
            ReceiveTimeout = 5000, SendTimeout = 5000
        };
        var pending = socket.BeginConnect(IPAddress.Loopback, port, null, null);
        using (var wait = pending.AsyncWaitHandle)
        {
            Require(wait.WaitOne(5000), "MCP connect");
            socket.EndConnect(pending);
        }
        using var stream = new NetworkStream(socket);
        var body = Encoding.UTF8.GetBytes(json);
        var head = Encoding.ASCII.GetBytes("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:" + port +
            "\r\nAuthorization: Bearer " + token + (browser ? "\r\nOrigin: null" : "") +
            "\r\nContent-Type: application/json\r\nContent-Length: " + body.Length + "\r\n\r\n");
        stream.Write(head, 0, head.Length);
        stream.Write(body, 0, body.Length);
        socket.Shutdown(SocketShutdown.Send);
        using var response = new MemoryStream();
        var buffer = new byte[8192];
        int count;
        while ((count = stream.Read(buffer, 0, buffer.Length)) > 0)
        {
            Require(response.Length + count <= 128 * 1024, "MCP response bound");
            response.Write(buffer, 0, count);
        }
        var text = Encoding.UTF8.GetString(response.ToArray());
        var start = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
        Require(start > 0 && text.StartsWith("HTTP/1.1 " + status + " ", StringComparison.Ordinal) &&
            !text.Contains(token), "MCP private HTTP response");
        return text.Substring(start + 4);
    }
}
