using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core.Tests;

public sealed class AppMcpClientTests
{
    private static readonly string Token = string.Concat(Enumerable.Repeat("0123456789abcdef", 4));

    [Fact]
    public void Issued_tokens_are_independent()
    {
        var (first, token) = AppMcpClient.Issue("  Editor  ");
        var (second, other) = AppMcpClient.Issue("Editor");
        Assert.NotEqual(first.Id, second.Id);
        Assert.Equal("Editor", first.Name);
        Assert.Matches("^[0-9a-f]{64}$", token);
        Assert.True(first.Accepts(token));
        Assert.True(second.Accepts(other));
        foreach (var invalid in new[] { "", "Bearer " + token, token + "\n", token[..^1], token.ToUpperInvariant(), other })
            Assert.False(first.Accepts(invalid));
    }

    [Fact]
    public void Names_are_bounded_and_on_one_line()
    {
        var limit = new string('ș', 50);
        Assert.Equal(limit, AppMcpClient.Issue(limit).Client.Name);
        foreach (var invalid in new[] { "", "  ", "\ufe0f", limit + "x", "a\0b", "a\tb", "a\nb", "a\r", "a\u2028b", "a\u2029b",
                                        "a\u202eb", "\u2066b", "a\u200f", "a\ud800" })
        {
            Assert.Null(AppMcpClient.ValidatedName(invalid));
            Assert.Throws<FormatException>(() => AppMcpClient.Issue(invalid));
        }
    }

    [Fact]
    public void Presets_name_windows_locations()
    {
        Assert.Equal(["antigravity", "claude", "cline", "codex", "cursor", "gemini", "copilot", "kiro", "opencode", "zed", "other"],
                     AppMcpPreset.All.Select(preset => preset.Id));
        foreach (var preset in AppMcpPreset.All.Where(preset => preset.Id != "other"))
        {
            Assert.Matches(@"^%(USERPROFILE|APPDATA)%(\\[^\\/~]+)+$", preset.Destination);
            Assert.Equal(preset.Id == "codex" ? "TOML" : "JSON", preset.Format);
        }
        Assert.Null(AppMcpPreset.Other.Destination);
        Assert.Null(AppMcpPreset.Other.Format);
    }

    [Theory]
    [InlineData("antigravity", """{"mcpServers":{"esemnbun":{"serverUrl":"URL","headers":H}}}""")]
    [InlineData("claude", """{"mcpServers":{"esemnbun":{"type":"http","url":"URL","headers":H}}}""")]
    [InlineData("cline", """{"mcpServers":{"esemnbun":{"type":"streamableHttp","url":"URL","headers":H}}}""")]
    [InlineData("cursor", """{"mcpServers":{"esemnbun":{"url":"URL","headers":H}}}""")]
    [InlineData("gemini", """{"mcpServers":{"esemnbun":{"httpUrl":"URL","headers":H}}}""")]
    [InlineData("copilot", """{"mcpServers":{"esemnbun":{"type":"http","url":"URL","headers":H,"tools":["*"]}}}""")]
    [InlineData("kiro", """{"mcpServers":{"esemnbun":{"url":"URL","headers":H}}}""")]
    [InlineData("opencode", """{"mcp":{"servers":{"esemnbun":{"type":"remote","url":"URL","headers":H,"oauth":false,"protocol":"legacy"}}}}""")]
    [InlineData("zed", """{"context_servers":{"esemnbun":{"url":"URL","headers":H}}}""")]
    public void Json_presets_use_each_clients_format(string id, string expected)
    {
        var json = expected.Replace("URL", "http://127.0.0.1:18481/mcp", StringComparison.Ordinal)
            .Replace("\"headers\":H", "\"headers\":{\"Authorization\":\"Bearer " + Token + "\"}", StringComparison.Ordinal);
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(json), JsonNode.Parse(AppMcpPreset.All.Single(preset => preset.Id == id).Snippet(Token))));
    }

    [Fact]
    public void Codex_and_the_plain_header()
    {
        Assert.Equal("[mcp_servers.esemnbun]\nurl = \"http://127.0.0.1:18481/mcp\"\n" +
                     $"http_headers = {{ \"Authorization\" = \"Bearer {Token}\" }}", AppMcpPreset.Codex.Snippet(Token));
        Assert.Equal("Bearer " + Token, AppMcpPreset.Other.Snippet(Token));
        foreach (var preset in AppMcpPreset.All)
            foreach (var invalid in new[] { "", Token[1..], Token + "0", Token[1..] + "A", Token[1..] + "\"", Token[1..] + "\n" })
                Assert.Empty(preset.Snippet(invalid));
    }
}

public sealed class AppMcpServiceTests : IDisposable
{
    private sealed class Store : IAppMcpStore
    {
        public string? Text;
        public bool Broken;
        public string? Load() => Text;
        public void Save(string? settings) { if (Broken) throw new IOException(); Text = settings; }
    }

    private readonly string _folder = AppMcpTestFolder.Create();
    private readonly Store _store = new();
    private readonly List<AppMcpService> _services = [];
    private bool _demo;

    private AppMcpService Service()
    {
        var service = new AppMcpService(_store, () => _demo, (_, _, _) => throw new InvalidOperationException(), port: 0);
        _services.Add(service);
        return service;
    }

    public void Dispose()
    {
        foreach (var service in _services) service.Stop();
        AppMcpTestFolder.Delete(_folder);
    }

    private static async Task Until(Func<bool> condition)
    {
        for (var tries = 0; !condition() && tries < 1000; tries++) await Task.Delay(10);
        Assert.True(condition());
    }

    [Fact]
    public async Task Off_until_a_folder_is_chosen_and_it_is_turned_on()
    {
        var service = Service();
        service.Start();
        service.SetEnabled(true);
        Assert.False(service.Enabled);
        Assert.Throws<InvalidOperationException>(() => service.CreateClient("Editor"));
        service.ChooseFolder(_folder);
        Assert.Equal(AppMcpStatus.Off, service.Status);
        Assert.False(service.Enabled);
        service.SetEnabled(true);
        await Until(() => service.Status == AppMcpStatus.Running);
        _demo = true;
        service.Refresh();
        Assert.Equal(AppMcpStatus.Off, service.Status);
        Assert.True(service.Enabled);
        Assert.Throws<InvalidOperationException>(() => service.CreateClient("Editor"));
        Assert.Throws<InvalidOperationException>(() => service.ChooseFolder(_folder));
    }

    [Fact]
    public void Only_the_digest_of_a_token_is_saved_and_clients_come_back()
    {
        var service = Service();
        service.ChooseFolder(_folder);
        var (client, token) = service.CreateClient(" Editor ");
        Assert.DoesNotContain(token, _store.Text!, StringComparison.Ordinal);
        var saved = JsonNode.Parse(_store.Text!)!["clients"]![0]!.AsObject();
        Assert.Equal(["id", "name", "tokenHash"], saved.Select(member => member.Key));
        Assert.Equal(Convert.ToBase64String(SHA256.HashData(Encoding.ASCII.GetBytes(token))), (string?)saved["tokenHash"]);

        var restored = Service();
        Assert.Equal(_folder, restored.FolderPath);
        Assert.Equal(client.Id, Assert.Single(restored.Clients).Id);
        Assert.True(restored.Clients[0].Accepts(token));
        Assert.Null(restored.AvailableClientName("EDITOR"));
        restored.Revoke(client.Id);
        Assert.Empty(Service().Clients);
    }

    [Theory]
    [InlineData("\"name\":\"Editor\"", "\"name\":\"a\\u202Eb\"")]
    [InlineData("\"tokenHash\":\"", "\"tokenHash\":\"AAAA")]
    [InlineData("\"clients\"", "\"other\"")]
    [InlineData("{", "[")]
    public void Damaged_settings_count_as_none(string part, string damage)
    {
        var service = Service();
        service.ChooseFolder(_folder);
        service.CreateClient("Editor");
        var damaged = _store.Text!.Replace(part, damage, StringComparison.Ordinal);
        Assert.NotEqual(_store.Text, damaged);
        _store.Text = damaged;
        var restored = Service();
        Assert.False(restored.HasFolder);
        Assert.Empty(restored.Clients);
    }

    [Fact]
    public void Suggested_names_are_numbered_and_clients_are_limited()
    {
        var service = Service();
        service.ChooseFolder(_folder);
        Assert.Equal("", service.SuggestedClientName(AppMcpPreset.Other));
        for (var number = 1; number <= AppMcpService.MaxClients; number++)
        {
            var name = service.SuggestedClientName(AppMcpPreset.Codex);
            Assert.Equal(number == 1 ? "Codex" : $"Codex {number}", name);
            service.CreateClient(name);
        }
        Assert.Throws<InvalidOperationException>(() => service.CreateClient("One more"));
        service.ChooseFolder(_folder);
        Assert.Empty(service.Clients);
    }

    [Fact]
    public async Task A_revocation_that_cannot_be_saved_ends_the_server()
    {
        var service = Service();
        service.Start();
        service.ChooseFolder(_folder);
        var client = service.CreateClient("Editor").Client;
        service.SetEnabled(true);
        await Until(() => service.Status == AppMcpStatus.Running);
        _store.Broken = true;
        service.Revoke(client.Id);
        Assert.Equal(AppMcpStatus.Off, service.Status);
        Assert.False(service.HasFolder);
        Assert.Empty(service.Clients);
    }

    [Fact]
    public async Task A_missing_folder_is_reported_and_the_settings_stay()
    {
        var chosen = Path.Combine(_folder, "chosen");
        Directory.CreateDirectory(chosen);
        var service = Service();
        service.ChooseFolder(chosen);
        service.SetEnabled(true);
        Directory.Delete(chosen);
        var restored = Service();
        restored.Start();
        await Until(() => restored.Status == AppMcpStatus.Unavailable);
        Assert.Null(restored.FolderPath);
        Assert.True(restored.HasFolder);
        Assert.True(restored.Enabled);
    }
}
