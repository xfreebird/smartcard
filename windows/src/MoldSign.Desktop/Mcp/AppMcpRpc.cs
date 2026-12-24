using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MoldSign.Desktop.Mcp;

/// <summary>The only information a client can pass to the app.</summary>
public abstract record AppMcpCall
{
    public sealed record VerifyPdf(string FileName) : AppMcpCall;
    public sealed record PrepareSigning(string FileName, AppMcpStamp? Stamp = null) : AppMcpCall;
    public sealed record GetJob(Guid Id) : AppMcpCall;
    public sealed record CancelJob(Guid Id) : AppMcpCall;
}

/// <summary>What one HTTP POST is answered with. No body for a notification and for a refused request.</summary>
public readonly record struct AppMcpReply(int Status, byte[]? Body = null);

/// <summary>One authenticated Streamable HTTP POST. The transport and the jobs own authentication and job lifetime;
/// there is no JSON-RPC session shared between clients.</summary>
public static class AppMcpRpc
{
    private static readonly string[] Versions = ["2025-11-25", "2025-06-18", "2025-03-26"];
    private static readonly JsonSerializerOptions Relaxed = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    private static readonly UTF8Encoding Strict = new(false, true);

    private static readonly (string Name, bool TakesFile, bool ReadOnly, bool OpenWorld, string Description)[] Tools =
    [
        ("verify_pdf", true, true, false, "Check PDF signatures offline in eSemnBun."),
        ("prepare_signing", true, false, true, "Request approval to sign one PDF in eSemnBun. Check get_job for the outcome. Never retry automatically."),
        ("get_job", false, true, false, "Check a signing request using the job_id returned by prepare_signing."),
        ("cancel_job", false, false, false, "Request cancellation. Check get_job until the outcome is final. A signature cannot be undone."),
    ];

    public static async Task<AppMcpReply> RespondAsync(byte[] body, string? version,
                                                       Func<AppMcpCall, Task<IReadOnlyDictionary<string, string>>> call)
    {
        ArgumentNullException.ThrowIfNull(body);
        ArgumentNullException.ThrowIfNull(call);
        // A missing header is permitted for initialization and older Streamable HTTP clients.
        if (version is not null && !Versions.Contains(version, StringComparer.Ordinal)) return new(400);
        AppMcpReply? reply;
        AppMcpCall? operation;
        JsonNode? id;
        try { (reply, operation, id) = Read(body); }
        // Malformed JSON, a repeated member, or a string that is not text.
        catch (Exception error) when (error is JsonException or InvalidOperationException or DecoderFallbackException)
        {
            return Error(-32700, "Parse error");
        }
        return reply ?? ToolResult(await call(operation!).ConfigureAwait(false), id!);
    }

    private static (AppMcpReply?, AppMcpCall?, JsonNode?) Read(byte[] body)
    {
        // MCP messages must be UTF-8.
        if (body.Contains((byte)0)) return (Error(-32700, "Parse error"), null, null);
        _ = Strict.GetCharCount(body);
        using var document = JsonDocument.Parse(body, new JsonDocumentOptions { AllowDuplicateProperties = false });
        if (AppMcpJson.Fields(document.RootElement) is not { } request || Text(request, "jsonrpc") != "2.0" ||
            Text(request, "method") is not { Length: > 0 } method ||
            request.Keys.Any(key => key is not ("jsonrpc" or "method" or "id" or "params")))
            return (Error(-32600, "Invalid request"), null, null);
        // Includes notifications/initialized. Even a tools/call without an id has no side effects.
        if (!request.TryGetValue("id", out var rawId)) return (new AppMcpReply(202), null, null);
        JsonNode id;
        if (rawId.ValueKind == JsonValueKind.String && rawId.GetString() is { } name && Encoding.UTF8.GetByteCount(name) <= 128) id = name;
        else if (AppMcpJson.Integer(rawId) is { } number) id = number;
        else return (Error(-32600, "Invalid request ID"), null, null);

        (AppMcpReply?, AppMcpCall?, JsonNode?) Answer(AppMcpReply value) => (value, null, null);
        (AppMcpReply?, AppMcpCall?, JsonNode?) Refuse(string message) =>
            Answer(ToolResult(new Dictionary<string, string> { ["error"] = message }, id));
        var invalid = Answer(Error(-32602, "Invalid params", id));

        var parameters = new Dictionary<string, JsonElement>();
        if (request.TryGetValue("params", out var rawParameters))
        {
            if (AppMcpJson.Fields(rawParameters) is not { } given) return invalid;
            parameters = given;
        }
        if (parameters.Remove("_meta", out var meta) && meta.ValueKind != JsonValueKind.Object) return invalid;
        switch (method)
        {
            case "initialize":
                if (parameters.Count != 3 || Text(parameters, "protocolVersion") is not { Length: > 0 } requested ||
                    !parameters.TryGetValue("clientInfo", out var rawInfo) || AppMcpJson.Fields(rawInfo) is not { } info ||
                    Text(info, "name") is null || Text(info, "version") is null ||
                    !parameters.TryGetValue("capabilities", out var capabilities) || capabilities.ValueKind != JsonValueKind.Object) return invalid;
                return Answer(Result(new JsonObject
                {
                    ["protocolVersion"] = Versions.Contains(requested, StringComparer.Ordinal) ? requested : Versions[0],
                    ["capabilities"] = new JsonObject { ["tools"] = new JsonObject() },
                    ["serverInfo"] = new JsonObject { ["name"] = "eSemnBun", ["version"] = "1" },
                }, id));
            case "ping":
                return parameters.Count == 0 ? Answer(Result(new JsonObject(), id)) : invalid;
            case "tools/list":
                return parameters.Count == 0
                    ? Answer(Result(new JsonObject { ["tools"] = new JsonArray([.. Tools.Select(tool => Definition(tool.Name, tool.TakesFile, tool.ReadOnly, tool.OpenWorld, tool.Description))]) }, id))
                    : invalid;
            case "tools/call":
                break;
            default:
                return Answer(Error(-32601, "Method not found", id));
        }

        if (parameters.Count != 2 || Text(parameters, "name") is not { } toolName ||
            !parameters.TryGetValue("arguments", out var rawArguments) || AppMcpJson.Fields(rawArguments) is not { } arguments) return invalid;
        var index = Array.FindIndex(Tools, tool => tool.Name == toolName);
        if (index < 0) return invalid;
        var signs = toolName == "prepare_signing";
        var argument = Tools[index].TakesFile ? "filename" : "job_id";
        if (arguments.Keys.Any(key => key != argument && !(signs && key == "stamp")) || Text(arguments, argument) is not { } value)
            return Refuse(signs ? "Provide the filename string and optionally a stamp object." : $"Provide only the required {argument} string.");
        if (!Tools[index].TakesFile)
        {
            if (value.Length != 36 || !Guid.TryParseExact(value, "D", out var job)) return Refuse("Provide a job_id returned by prepare_signing.");
            return (null, toolName == "get_job" ? new AppMcpCall.GetJob(job) : new AppMcpCall.CancelJob(job), id);
        }
        if (!AppMcpFolder.IsPdfName(value)) return Refuse("Provide a PDF filename without a path.");
        if (!signs) return (null, new AppMcpCall.VerifyPdf(value), id);
        if (!arguments.TryGetValue("stamp", out var rawStamp)) return (null, new AppMcpCall.PrepareSigning(value), id);
        return AppMcpStamp.Parse(rawStamp) is { } stamp ? (null, new AppMcpCall.PrepareSigning(value, stamp), id)
            : Refuse("Check stamp pages, positions and widths.");
    }

    private static string? Text(Dictionary<string, JsonElement> fields, string key) =>
        fields.TryGetValue(key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    private static JsonObject Definition(string name, bool takesFile, bool readOnly, bool openWorld, string description)
    {
        var argument = takesFile ? "filename" : "job_id";
        var properties = new JsonObject
        {
            [argument] = takesFile
                ? new JsonObject
                {
                    ["type"] = "string", ["minLength"] = 5, ["maxLength"] = 255,
                    ["description"] = "PDF filename in the folder selected by the user. Omit the path and use a non-hidden file.",
                }
                : new JsonObject { ["type"] = "string", ["format"] = "uuid" },
        };
        if (name == "prepare_signing") properties["stamp"] = AppMcpStamp.Schema();
        return new JsonObject
        {
            ["name"] = name,
            ["description"] = description,
            ["inputSchema"] = new JsonObject
            {
                ["type"] = "object", ["properties"] = properties, ["required"] = new JsonArray(argument), ["additionalProperties"] = false,
            },
            ["annotations"] = new JsonObject { ["readOnlyHint"] = readOnly, ["openWorldHint"] = openWorld },
        };
    }

    private static byte[] Bytes(JsonNode value) => Encoding.UTF8.GetBytes(value.ToJsonString(Relaxed));

    private static AppMcpReply Error(int code, string message, JsonNode? id = null)
    {
        var response = new JsonObject { ["jsonrpc"] = "2.0", ["error"] = new JsonObject { ["code"] = code, ["message"] = message } };
        if (id is not null) response["id"] = id.DeepClone();
        return new(id is null ? 400 : 200, Bytes(response));
    }

    private static AppMcpReply Result(JsonObject value, JsonNode id) =>
        new(200, Bytes(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = id.DeepClone(), ["result"] = value }));

    private static AppMcpReply ToolResult(IReadOnlyDictionary<string, string> fields, JsonNode id)
    {
        var text = new JsonObject();
        foreach (var (key, value) in fields.OrderBy(field => field.Key, StringComparer.Ordinal)) text[key] = value;
        return Result(new JsonObject
        {
            ["content"] = new JsonArray(new JsonObject { ["type"] = "text", ["text"] = text.ToJsonString(Relaxed) }),
            ["isError"] = fields.ContainsKey("error"),
        }, id);
    }
}
