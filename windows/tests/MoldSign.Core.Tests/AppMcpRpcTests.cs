using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core.Tests;

public sealed class AppMcpRpcTests
{
    private readonly List<AppMcpCall> _calls = [];
    private Dictionary<string, string> _reply = new() { ["status"] = "valid" };

    private async Task<(int, JsonObject?)> Post(string body, string? version = null)
    {
        var reply = await AppMcpRpc.RespondAsync(Encoding.UTF8.GetBytes(body), version, call =>
        {
            _calls.Add(call);
            return Task.FromResult(JsonSerializer.SerializeToNode(_reply)!.AsObject());
        });
        return (reply.Status, reply.Body is { } bytes ? JsonNode.Parse(bytes)!.AsObject() : null);
    }

    private async Task<JsonObject> Request(string method, string? parameters = null, string? version = null)
    {
        var (status, body) = await Post($$"""{"jsonrpc":"2.0","id":"request-1","method":"{{method}}"{{(parameters is null ? "" : ",\"params\":" + parameters)}}}""", version);
        Assert.Equal(200, status);
        Assert.Equal("2.0", (string?)body!["jsonrpc"]);
        Assert.Equal("request-1", (string?)body["id"]);
        return body;
    }

    private async Task<Dictionary<string, string>> Tool(string name, string arguments, bool fails = false)
    {
        var response = await Request("tools/call", $$$"""{"name":"{{{name}}}","arguments":{{{arguments}}},"_meta":{"progressToken":4}}""", "2025-11-25");
        Assert.Equal(["id", "jsonrpc", "result"], response.Select(member => member.Key).Order());
        var result = response["result"]!.AsObject();
        Assert.Equal(["content", "isError"], result.Select(member => member.Key).Order());
        Assert.Equal(fails, (bool)result["isError"]!);
        var content = Assert.Single(result["content"]!.AsArray())!;
        Assert.Equal("text", (string?)content["type"]);
        var fields = JsonSerializer.Deserialize<Dictionary<string, string>>((string)content["text"]!)!;
        Assert.Equal(fails, fields.ContainsKey("error"));
        return fields;
    }

    [Theory]
    [InlineData("2025-03-26", "2025-03-26")]
    [InlineData("2025-06-18", "2025-06-18")]
    [InlineData("2025-11-25", "2025-11-25")]
    [InlineData("future", "2025-11-25")]
    public async Task Versions_are_negotiated(string asked, string given)
    {
        var response = await Request("initialize",
            $$$"""{"protocolVersion":"{{{asked}}}","capabilities":{"roots":{"listChanged":true}},"clientInfo":{"name":"test","version":"1.0"}}""");
        var result = response["result"]!.AsObject();
        var instructions = (string)result["instructions"]!;
        Assert.Contains("get_pdf_folder", instructions);
        foreach (var term in new[] { "exclusive creation", "verify_pdf", "input_sha256", "expected_sha256", "prepare_signing_batch",
                                     "get_job", "output_path", "output_sha256", "Never retry", "15 seconds", "again immediately", "Do not sleep" })
            Assert.Contains(term, instructions);
        result.Remove("instructions");
        Assert.True(JsonNode.DeepEquals(result, JsonNode.Parse(
            $$$"""{"protocolVersion":"{{{given}}}","capabilities":{"tools":{}},"serverInfo":{"name":"eSemnBun","version":"1"}}""")));
        if (asked == given) Assert.Empty((await Request("ping", version: asked))["result"]!.AsObject());
        else Assert.Equal((400, null), await Post("""{"jsonrpc":"2.0","id":1,"method":"ping"}""", asked));
    }

    [Theory]
    [InlineData("""{"jsonrpc":"2.0","method":"notifications/initialized"}""")]
    [InlineData("""{"jsonrpc":"2.0","method":"tools/call","params":{"name":"prepare_signing","arguments":{"filename":"a.pdf"}}}""")]
    public async Task Notifications_never_dispatch(string body)
    {
        Assert.Equal((202, null), await Post(body));
        Assert.Empty(_calls);
    }

    [Fact]
    public async Task Six_tools_with_closed_schemas_that_mention_no_device()
    {
        var response = await Request("tools/list", """{"_meta":{}}""");
        var listing = response.ToJsonString().ToLowerInvariant();
        foreach (var term in new[] { "pin", "phone", "reader", "card", "device", "hardware", "method", "source", "bluetooth", "nfc", "usb",
                                     "pc/sc", "certificate", "credential", "biometric", "windows hello" })
            Assert.DoesNotContain(term, listing, StringComparison.Ordinal);
        var tools = response["result"]!["tools"]!.AsArray();
        Assert.Equal(["get_pdf_folder", "verify_pdf", "prepare_signing", "prepare_signing_batch", "get_job", "cancel_job"], tools.Select(tool => (string?)tool!["name"]));
        foreach (var tool in tools)
        {
            var name = (string)tool!["name"]!;
            var schema = tool["inputSchema"]!;
            Assert.False((bool)schema["additionalProperties"]!);
            string[] required = name switch
            {
                "get_pdf_folder" => [],
                "verify_pdf" or "prepare_signing" => ["filename"],
                "prepare_signing_batch" => ["documents"],
                _ => ["job_id"],
            };
            Assert.Equal(required, schema["required"]!.AsArray().Select(value => (string?)value));
            string[] allowed = name switch
            {
                "prepare_signing" => ["filename", "stamp", "expected_sha256"],
                "get_job" => ["job_id", "wait_seconds"],
                _ => required,
            };
            Assert.Equal(allowed, schema["properties"]!.AsObject().Select(member => member.Key));
            Assert.Equal(name is "get_pdf_folder" or "verify_pdf" or "get_job", (bool)tool["annotations"]!["readOnlyHint"]!);
            Assert.Equal(name is "prepare_signing" or "prepare_signing_batch", (bool)tool["annotations"]!["openWorldHint"]!);
        }
        Assert.Contains("expected_sha256", (string)tools[0]!["description"]!);
        Assert.Contains("untrusted data", (string)tools[1]!["description"]!);
        Assert.Contains("No revocation", (string)tools[1]!["description"]!);
        Assert.Contains("output_sha256", (string)tools[4]!["description"]!);
        foreach (var index in new[] { 2, 3, 4, 5 })
            Assert.Contains("Do not sleep", (string)tools[index]!["description"]!);
        var wait = tools[4]!["inputSchema"]!["properties"]!["wait_seconds"]!;
        Assert.Equal("integer", (string?)wait["type"]);
        Assert.Equal(0, (int)wait["minimum"]!);
        Assert.Equal(15, (int)wait["maximum"]!);
        Assert.Equal(15, (int)wait["default"]!);
        var batch = tools[3]!["inputSchema"]!["properties"]!["documents"]!;
        Assert.Equal(2, (int)batch["minItems"]!);
        Assert.Equal(10, (int)batch["maxItems"]!);
        Assert.True(JsonNode.DeepEquals(tools[2]!["inputSchema"], batch["items"]));
        var properties = tools[2]!["inputSchema"]!["properties"]!;
        Assert.Equal("^[0-9A-Fa-f]{64}$", (string?)properties["expected_sha256"]!["pattern"]);
        var stamp = properties["stamp"]!;
        Assert.True(JsonNode.DeepEquals(stamp["properties"], JsonNode.Parse("""
            {"pages":{"type":"string","default":"last","maxLength":1024,"description":"last, all, or up to 64 one-based entries such as 1,3-5. Select up to 512 pages without repeats."},
             "x":{"type":"number","minimum":0,"maximum":0.9,"default":0.06},"y":{"type":"number","minimum":0,"exclusiveMaximum":1,"default":0.72},
             "width":{"type":"number","minimum":0.1,"maximum":1,"default":0.4},
             "placements":{"type":"array","maxItems":64,"description":"Override the shared position and width once per selected page.",
              "items":{"type":"object","required":["page","x","y","width"],"additionalProperties":false,"properties":{"page":{"type":"integer","minimum":1},
               "x":{"type":"number","minimum":0,"maximum":0.9},"y":{"type":"number","minimum":0,"exclusiveMaximum":1},"width":{"type":"number","minimum":0.1,"maximum":1}}}}}
            """)));
    }

    [Fact]
    public async Task Folder_lookup_takes_only_empty_or_omitted_arguments()
    {
        await Tool("get_pdf_folder", "{}");
        var reply = await Request("tools/call", """{"name":"get_pdf_folder"}""");
        Assert.False((bool)reply["result"]!["isError"]!);
        await Tool("get_pdf_folder", """{"path":"private"}""", fails: true);
        foreach (var parameters in new[]
        {
            """{"name":"get_pdf_folder","arguments":null}""", """{"name":"get_pdf_folder","arguments":[]}""",
            """{"name":"get_pdf_folder","extra":true}""", """{"name":"prepare_signing"}""",
        }) Assert.Equal(-32602, (int)(await Request("tools/call", parameters))["error"]!["code"]!);
        Assert.Equal([new AppMcpCall.GetPdfFolder(), new AppMcpCall.GetPdfFolder()], _calls);
    }

    [Fact]
    public async Task Only_signing_accepts_an_optional_exact_ASCII_sha256()
    {
        var valid = new string('A', 64);
        foreach (var invalid in new object?[] { null, 12, false, "", valid[1..], valid + "0", valid[1..] + "Ｇ", valid[1..] + "g", valid + "\n" })
        {
            var args = JsonSerializer.Serialize(new { filename = "a.pdf", expected_sha256 = invalid });
            await Tool("prepare_signing", args, fails: true);
        }
        var arguments = $$"""{"filename":"a.pdf","expected_sha256":"{{valid}}"}""";
        await Tool("verify_pdf", arguments, fails: true);
        await Tool("get_pdf_folder", $$"""{"expected_sha256":"{{valid}}"}""", fails: true);
        await Tool("prepare_signing", arguments);
        Assert.Equal(new AppMcpCall.PrepareSigning("a.pdf", ExpectedSha256: valid.ToLowerInvariant()), Assert.Single(_calls));
    }

    [Fact]
    public async Task A_batch_has_two_to_ten_unique_documents_and_no_extra_fields()
    {
        const string batch = "prepare_signing_batch";
        static string Files(int count) => JsonSerializer.Serialize(new { documents = Enumerable.Range(1, count).Select(i => new { filename = $"{i}.pdf" }) });
        foreach (var bad in new[] { Files(0), Files(1), Files(11), """{"documents":[{"filename":"A.pdf"},{"filename":"a.pdf"}]}""",
                     """{"documents":[{},{}],"unknown":true}""", """{"documents":[null,1]}""" })
            Assert.Equal("INVALID_ARGUMENTS", (await Tool(batch, bad, fails: true))["error"]);
        await Tool(batch, """{"documents":[{"filename":"1.pdf"},{"filename":"2.pdf","extra":"PRIVATE"}]}""", fails: true);
        await Tool(batch, """{"documents":[{"filename":"1.pdf"},{"filename":"../2.pdf"}]}""", fails: true);
        await Tool(batch, Files(10));
        var parsed = Assert.IsType<AppMcpCall.PrepareSigningBatch>(Assert.Single(_calls));
        Assert.Equal(10, parsed.Documents.Count);
        Assert.Equal("10.pdf", parsed.Documents[^1].FileName);
    }

    [Fact]
    public async Task Only_get_job_accepts_a_bounded_integer_wait()
    {
        var id = Guid.NewGuid();
        string WithWait(string raw) => $$"""{"job_id":"{{id}}","wait_seconds":{{raw}}}""";
        foreach (var raw in new[] { "null", "true", "false", "\"5\"", "[]", "{}", "-1", "16", "1234567890123", "1.5", "0.0", "1e-30" })
            await Tool("get_job", WithWait(raw), fails: true);
        await Tool("cancel_job", WithWait("0"), fails: true);
        await Tool("get_pdf_folder", """{"wait_seconds":0}""", fails: true);
        foreach (var name in new[] { "verify_pdf", "prepare_signing" })
            await Tool(name, """{"filename":"a.pdf","wait_seconds":0}""", fails: true);
        await Tool("prepare_signing_batch", """{"documents":[{"filename":"a.pdf"},{"filename":"b.pdf"}],"wait_seconds":0}""", fails: true);
        await Tool("prepare_signing_batch", """{"documents":[{"filename":"a.pdf","wait_seconds":1},{"filename":"b.pdf"}]}""", fails: true);
        Assert.Empty(_calls);
        await Tool("get_job", $$"""{"job_id":"{{id}}"}""");
        await Tool("get_job", WithWait("0"));
        await Tool("get_job", WithWait("7"));
        await Tool("get_job", WithWait("15"));
        Assert.Equal([new AppMcpCall.GetJob(id, 15), new AppMcpCall.GetJob(id, 0),
                      new AppMcpCall.GetJob(id, 7), new AppMcpCall.GetJob(id, 15)], _calls);
    }

    [Fact]
    public async Task Validated_input_reaches_the_app()
    {
        const string file = "Cerere semnată.PDF";
        var id = Guid.NewGuid();
        Assert.Equal(_reply, await Tool("verify_pdf", $$"""{"filename":"{{file}}"}"""));
        _reply = new() { ["job_id"] = id.ToString(), ["state"] = "pending" };
        Assert.Equal(_reply, await Tool("prepare_signing", $$"""{"filename":"{{file}}"}"""));
        await Tool("get_job", $$"""{"job_id":"{{id.ToString().ToUpperInvariant()}}"}""");
        _reply = new() { ["error"] = "JOB_NOT_FOUND" };
        Assert.Equal(_reply, await Tool("cancel_job", $$"""{"job_id":"{{id}}"}""", fails: true));
        Assert.Equal([new AppMcpCall.VerifyPdf(file), new AppMcpCall.PrepareSigning(file), new AppMcpCall.GetJob(id), new AppMcpCall.CancelJob(id)], _calls);
    }

    [Fact]
    public async Task Invalid_input_is_neither_dispatched_nor_echoed()
    {
        foreach (var name in new[] { "verify_pdf", "prepare_signing" })
        {
            foreach (var file in new[] { "/private/a.pdf", "../a.pdf", "C:\\a.pdf", "file:a.pdf", "a\0.pdf", "a\n.pdf", ".hidden.pdf", "other.xml", "NUL.pdf" })
                Assert.Equal("Provide a PDF filename without a path.",
                    (await Tool(name, new JsonObject { ["filename"] = file }.ToJsonString(), fails: true))["error"]);
            await Tool(name, "{}", fails: true);
            await Tool(name, """{"filename":7}""", fails: true);
        }
        foreach (var name in new[] { "get_job", "cancel_job" })
        {
            await Tool(name, """{"job_id":"invalid"}""", fails: true);
            await Tool(name, $$"""{"job_id":"{{Guid.NewGuid():N}}"}""", fails: true);
        }
        foreach (var name in new[] { "verify_pdf", "prepare_signing", "get_job", "cancel_job" })
        {
            var argument = name.EndsWith("_job", StringComparison.Ordinal) ? "job_id" : "filename";
            var value = argument == "job_id" ? Guid.NewGuid().ToString() : "a.pdf";
            foreach (var key in new[] { "method", "source", "phone", "reader", "pin", "certificate", "card", "output" })
                Assert.Equal(name == "prepare_signing" ? "Provide filename and optionally stamp and expected_sha256." : $"Provide only the required {argument} string.",
                    (await Tool(name, $$"""{"{{argument}}":"{{value}}","{{key}}":"PRIVATE"}""", fails: true))["error"]);
        }
        Assert.Empty(_calls);
    }

    [Fact]
    public async Task Only_prepare_signing_takes_a_stamp()
    {
        foreach (var stamp in new[] { "{}", """{"pages":"1,3-5","x":0.2,"width":0.35,"placements":[{"page":3,"x":0,"y":0.5,"width":0.7}]}""" })
        {
            await Tool("prepare_signing", $$"""{"filename":"a.pdf","stamp":{{stamp}}}""");
            Assert.Equal(new AppMcpCall.PrepareSigning("a.pdf", AppMcpStampTests.Parse(stamp)), _calls[^1]);
        }
        await Tool("verify_pdf", """{"filename":"a.pdf","stamp":{}}""", fails: true);
        foreach (var stamp in new[] { "false", "null", "\"all\"", "[]", """{"pages":"1,1"}""", """{"x":false}""", """{"width":0.01}""", """{"pin":"PRIVATE"}""" })
            Assert.Equal("Check stamp pages, positions and widths.", (await Tool("prepare_signing", $$"""{"filename":"a.pdf","stamp":{{stamp}}}""", fails: true))["error"]);
        Assert.Equal(2, _calls.Count);
    }

    [Theory]
    [InlineData("{", -32700)]
    [InlineData("null", -32600)]
    [InlineData("""[{"jsonrpc":"2.0","method":"ping","id":1}]""", -32600)]
    [InlineData("""{"jsonrpc":"1.0","id":1,"method":"ping"}""", -32600)]
    [InlineData("""{"jsonrpc":"2.0","id":true,"method":"ping"}""", -32600)]
    [InlineData("""{"jsonrpc":"2.0","id":null,"method":"ping"}""", -32600)]
    [InlineData("""{"jsonrpc":"2.0","id":1.5,"method":"ping"}""", -32600)]
    [InlineData("""{"jsonrpc":"2.0","id":1,"method":"ping","extra":0}""", -32600)]
    [InlineData("""{"jsonrpc":"2.0","id":1,"id":2,"method":"ping"}""", -32700)]
    [InlineData("""{"jsonrpc":"2.0","id":1,"method":"\ud800"}""", -32700)]
    public async Task Malformed_envelopes(string body, int code)
    {
        var (status, response) = await Post(body);
        Assert.Equal(400, status);
        Assert.Equal(code, (int)response!["error"]!["code"]!);
        Assert.False(response.ContainsKey("id"));
    }

    [Fact]
    public async Task Protocol_errors_keep_an_integer_id()
    {
        var (status, response) = await Post("""{"jsonrpc":"2.0","id":0,"method":"unknown"}""");
        Assert.Equal(200, status);
        Assert.Equal(0, (int)response!["id"]!);
        Assert.Equal(-32601, (int)response["error"]!["code"]!);
        foreach (var (method, parameters) in new[]
                 {
                     ("initialize", """{"protocolVersion":"2025-11-25"}"""), ("tools/list", """{"_meta":false}"""), ("ping", "[1]"), ("ping", "null"),
                     ("tools/call", """{"name":"sign_document","arguments":{}}"""), ("tools/call", """{"name":"verify_pdf","arguments":null}"""),
                     ("tools/call", """{"name":"verify_pdf","arguments":{"filename":"a.pdf"},"pin":"x"}"""),
                 })
            Assert.Equal(-32602, (int)(await Request(method, parameters))["error"]!["code"]!);
        foreach (var bytes in new byte[][] { [0xFF, 0xFE], Encoding.Unicode.GetBytes("{}") })
            Assert.Equal(400, (await AppMcpRpc.RespondAsync(bytes, null, _ => throw new InvalidOperationException())).Status);
        Assert.Empty(_calls);
    }
}

public sealed class AppMcpStampTests
{
    internal static AppMcpStamp? Parse(string json)
    {
        using var document = JsonDocument.Parse(json);
        return AppMcpStamp.Parse(document.RootElement);
    }

    [Fact]
    public void An_empty_suggestion_is_the_editors_default_on_the_last_page()
    {
        var stamp = Parse("{}")!;
        Assert.Null(stamp.Placement(0));
        var placement = stamp.Placement(4)!;
        Assert.Equal([3], placement.StampedPages(4));
        Assert.False(placement.AllPages);
        Assert.Equal((.06, .72, .40), (placement.X, placement.Y, placement.Width));
        Assert.True(placement.PreservesArtworkAspectRatio);
        Assert.Null(placement.Reason);
        Assert.Null(placement.Emblem);
        Assert.Null(placement.DocumentSHA256);
    }

    [Fact]
    public void Positions_follow_the_shape_of_each_page()
    {
        var stamp = Parse("""{"pages":"3-5, 1","x":0.1,"y":0.99,"width":0.5,"placements":[{"page":3,"x":0,"y":0.999,"width":1}]}""")!;
        Assert.Null(stamp.Placement(4));
        (double, double)[] sizes = [(500, 1000), (500, 1000), (1000, 500), (500, 1000), (1000, 200)];
        var placement = stamp.Placement(5)!;
        Assert.Equal([2], placement.PagePlaces!.Keys);
        Assert.Equal([0, 2, 3, 4], placement.StampedPages(5).Order());
        void Check(int page, double x, double y, double width, double height)
        {
            var place = placement.PlaceOn(page, sizes[page]);
            Assert.Equal(x, place.X, 9); Assert.Equal(y, place.Y, 9); Assert.Equal(width, place.Width, 9); Assert.Equal(height, place.Height, 9);
        }
        Check(0, .1, .9, .5, .1);
        Check(3, .1, .9, .5, .1);
        Check(2, 0, .2, 1, .8);
        Check(4, .1, 0, .5, 1);
        // Taller than the page: narrower, over the full height.
        var wide = Parse("""{"width":1,"x":0}""")!.Placement(1)!.PlaceOn(0, (1000, 200));
        Assert.Equal((.5, 1.0), (wide.Width, wide.Height));
    }

    [Fact]
    public void Overrides_belong_to_selected_pages()
    {
        const string place = """{"page":2,"x":0,"y":0,"width":1}""";
        var last = Parse($$"""{"pages":"last","placements":[{{place}}]}""")!;
        Assert.Null(last.Placement(3));
        Assert.Equal(1, last.Placement(2)!.Width);
        var all = Parse($$"""{"pages":"all","placements":[{{place}}]}""")!;
        Assert.Null(all.Placement(1));
        Assert.Equal([0, 1, 2], all.Placement(3)!.StampedPages(3));
        Assert.Null(Parse($$"""{"pages":"1,3","placements":[{{place}}]}""")!.Placement(3));
        Assert.Null(Parse($$"""{"placements":[{{place}},{{place}}]}"""));
        Assert.Null(Parse("""{"placements":[{"page":2,"x":0,"width":1}]}"""));
        foreach (var page in new[] { "2.0", "2e0", "20e-1" })
            Assert.Equal(last, Parse($$"""{"pages":"last","placements":[{"page":{{page}},"x":0,"y":0,"width":1}]}"""));
        foreach (var page in new[] { "0", "-1", "1.5", "1.9999999999999998", "true", "\"2\"", "null", "1e999" })
            Assert.Null(Parse($$"""{"placements":[{"page":{{page}},"x":0,"y":0,"width":1}]}"""));
    }

    [Fact]
    public void Page_lists_are_bounded_before_they_are_expanded()
    {
        foreach (var text in new[] { "", ",", "1,,2", "1,", ",1", "0", "-1", "1-", "2-1", "1-2-3", "+2", "一", "page", "1;2", "1,1", "1-3,3-5", "1-513",
                                     "2-513,1", $"1-{long.MaxValue}", $"{long.MaxValue}0", new string(' ', 1024) + "1", string.Join(",", Enumerable.Range(1, 65)) })
            Assert.Null(Parse($$"""{"pages":"{{text}}"}"""));
        Assert.Null(Parse($$"""{"pages":"{{long.MaxValue}}"}""")!.Placement(1));
        foreach (var pages in new[] { "all", "1-512" })
            Assert.Equal(512, Parse($$"""{"pages":"{{pages}}"}""")!.Placement(512)!.StampedPages(512).Count);
        Assert.Null(Parse("""{"pages":"all"}""")!.Placement(513));
        string Many(int count) => $$"""{"pages":"all","placements":[{{string.Join(",", Enumerable.Range(1, count).Select(page => $$"""{"page":{{page}},"x":0,"y":0,"width":1}"""))}}]}""";
        Assert.Null(Parse(Many(65)));
        Assert.NotNull(Parse(Many(64)));
    }

    [Theory]
    [InlineData("""{"pages":1}""")]
    [InlineData("""{"pages":null}""")]
    [InlineData("""{"placements":null}""")]
    [InlineData("""{"placements":[1]}""")]
    [InlineData("""{"x":true}""")]
    [InlineData("""{"width":"0.2"}""")]
    [InlineData("""{"y":1e999}""")]
    [InlineData("""{"x":-0.01}""")]
    [InlineData("""{"x":0.61}""")]
    [InlineData("""{"y":1}""")]
    [InlineData("""{"width":0.099}""")]
    [InlineData("""{"width":1.1}""")]
    [InlineData("""{"height":0.1}""")]
    [InlineData("""{"reason":"custom"}""")]
    [InlineData("""{"emblem":"path"}""")]
    [InlineData("""{"certificate":"other"}""")]
    public void Other_fields_types_and_values_are_refused(string json) => Assert.Null(Parse(json));
}
