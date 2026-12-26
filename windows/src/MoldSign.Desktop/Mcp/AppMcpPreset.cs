#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MoldSign.Desktop.Mcp;

/// <summary>
/// The programs the settings page writes a configuration for, in the order it lists them. <see cref="Destination"/> is
/// null only for <see cref="Other"/>. <see cref="WindowsPathDocumented"/> is false where the program's documentation gives
/// just <c>~/…</c>: the path here is then that one under the user's profile, not a location stated for Windows.
/// </summary>
public sealed record AppMcpPreset(string Id, string Title, string? Destination, bool WindowsPathDocumented)
{
    public const string Endpoint = "http://127.0.0.1:18481/mcp";

    public static AppMcpPreset Antigravity { get; } = new("antigravity", "Google Antigravity CLI", @"%USERPROFILE%\.gemini\config\mcp_config.json", true);
    public static AppMcpPreset Claude { get; } = new("claude", "Claude Code", @"%USERPROFILE%\.claude.json", true);
    public static AppMcpPreset Cline { get; } = new("cline", "Cline CLI", @"%USERPROFILE%\.cline\data\settings\cline_mcp_settings.json", false);
    public static AppMcpPreset Codex { get; } = new("codex", "Codex", @"%USERPROFILE%\.codex\config.toml", true);
    public static AppMcpPreset Cursor { get; } = new("cursor", "Cursor", @"%USERPROFILE%\.cursor\mcp.json", true);
    public static AppMcpPreset Gemini { get; } = new("gemini", "Gemini CLI", @"%USERPROFILE%\.gemini\settings.json", true);
    public static AppMcpPreset Copilot { get; } = new("copilot", "GitHub Copilot CLI", @"%USERPROFILE%\.copilot\mcp-config.json", false);
    public static AppMcpPreset Kiro { get; } = new("kiro", "Kiro", @"%USERPROFILE%\.kiro\settings\mcp.json", false);
    public static AppMcpPreset OpenCode { get; } = new("opencode", "OpenCode", @"%USERPROFILE%\.config\opencode\opencode.json", false);
    public static AppMcpPreset Zed { get; } = new("zed", "Zed", @"%APPDATA%\Zed\settings.json", true);
    /// <summary>Any other Streamable HTTP client: the person enters <see cref="Endpoint"/> and the header value by hand.</summary>
    public static AppMcpPreset Other { get; } = new("other", "Other", null, true);

    public static IReadOnlyList<AppMcpPreset> All { get; } =
        [Antigravity, Claude, Cline, Codex, Cursor, Gemini, Copilot, Kiro, OpenCode, Zed, Other];

    /// <summary>"TOML" or "JSON"; null for <see cref="Other"/>.</summary>
    public string? Format => Destination is null ? null : Destination.EndsWith(".toml", StringComparison.Ordinal) ? "TOML" : "JSON";

    /// <summary>The text to copy, with the token in it: the whole header value for <see cref="Other"/>. Empty for anything but a token.</summary>
    public string Snippet(string token)
    {
        ArgumentNullException.ThrowIfNull(token);
        if (!AppMcpClient.IsToken(token)) return "";
        var bearer = "Bearer " + token;
        if (Id == Other.Id) return bearer;
        if (Id == Codex.Id)
            return $$"""
                [mcp_servers.esemnbun]
                url = "{{Endpoint}}"
                http_headers = { "Authorization" = "{{bearer}}" }
                """.ReplaceLineEndings("\n");

        var server = new JsonObject { ["headers"] = new JsonObject { ["Authorization"] = bearer } };
        switch (Id)
        {
            case "antigravity": server["serverUrl"] = Endpoint; break;
            case "gemini": server["httpUrl"] = Endpoint; break;
            case "claude": server["type"] = "http"; server["url"] = Endpoint; break;
            case "cline": server["type"] = "streamableHttp"; server["url"] = Endpoint; break;
            case "copilot": server["tools"] = new JsonArray("*"); server["type"] = "http"; server["url"] = Endpoint; break;
            case "opencode":
                // OpenCode v2 otherwise probes server/discover before the initialize handshake.
                server["oauth"] = false; server["protocol"] = "legacy"; server["type"] = "remote"; server["url"] = Endpoint;
                break;
            default: server["url"] = Endpoint; break;
        }
        var servers = new JsonObject { ["esemnbun"] = server };
        var config = Id switch
        {
            "opencode" => new JsonObject { ["mcp"] = new JsonObject { ["servers"] = servers } },
            "zed" => new JsonObject { ["context_servers"] = servers },
            _ => new JsonObject { ["mcpServers"] = servers },
        };
        using var bytes = new MemoryStream();
        using (var writer = new Utf8JsonWriter(bytes, new JsonWriterOptions
#if NETFRAMEWORK
               { Indented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }))
#else
               { Indented = true, NewLine = "\n", Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }))
#endif
            config.WriteTo(writer);
        return System.Text.Encoding.UTF8.GetString(bytes.ToArray());
    }
}
