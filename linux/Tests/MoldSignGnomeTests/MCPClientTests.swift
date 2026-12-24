import MoldSignKit
import XCTest
@testable import MoldSignGnome

final class MCPClientTests: XCTestCase {
    func testIssuedTokensAreIndependentAndOnlyTheDigestIsSaved() throws {
        let (first, token) = try MCPClient.issue(name: "  Editor  ")
        let (second, otherToken) = try MCPClient.issue(name: "Editor")
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.name, "Editor")
        XCTAssertEqual(token.utf8.count, 64)
        XCTAssertTrue(token.allSatisfy { "0123456789abcdef".contains($0) })
        XCTAssertTrue(first.accepts(token))
        XCTAssertTrue(second.accepts(otherToken))
        XCTAssertFalse(first.accepts(otherToken))
        XCTAssertFalse(second.accepts(token))

        let saved = try JSONEncoder().encode(first)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: String])
        XCTAssertEqual(Set(fields.keys), ["id", "name", "tokenHash"])
        XCTAssertEqual(fields["tokenHash"], Data(token.utf8).sha256().base64EncodedString())
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains(token))

        let restored = try JSONDecoder().decode(MCPClient.self, from: saved)
        XCTAssertEqual(restored.id, first.id)
        XCTAssertEqual(restored.name, first.name)
        XCTAssertTrue(restored.accepts(token))
        for invalid in ["", "Bearer " + token, token + "\n", String(token.dropLast()), otherToken] {
            XCTAssertFalse(restored.accepts(invalid))
        }
    }

    func testNamesAreBoundedAndSingleLineOnIssueAndRestore() throws {
        let limit = String(repeating: "ș", count: 50)
        let (client, _) = try MCPClient.issue(name: limit)
        XCTAssertEqual(client.name, limit)
        let saved = try JSONEncoder().encode(client)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: String])
        for invalid in ["", "  ", "\u{fe0f}", limit + "x", "a\0b", "a\tb", "a\nb", "a\r", "a\u{2028}b",
                        "a\u{2029}b", "a\u{202e}b", "\u{2066}b", "a\u{200f}"] {
            XCTAssertNil(MCPClient.validatedName(invalid))
            XCTAssertThrowsError(try MCPClient.issue(name: invalid))
            fields["name"] = invalid
            let modified = try JSONEncoder().encode(fields)
            XCTAssertThrowsError(try JSONDecoder().decode(MCPClient.self, from: modified))
        }
        fields["name"] = limit
        fields["tokenHash"] = Data([1]).base64EncodedString()
        let damaged = try JSONEncoder().encode(fields)
        XCTAssertThrowsError(try JSONDecoder().decode(MCPClient.self, from: damaged))
    }

    func testPresetNamesAndPersonalDestinations() {
        let presets: [(MCPConfig, String, String?)] = [
            (.antigravity, "Google Antigravity CLI", "~/.gemini/config/mcp_config.json"),
            (.claude, "Claude Code", "~/.claude.json"),
            (.cline, "Cline CLI", "~/.cline/data/settings/cline_mcp_settings.json"),
            (.codex, "Codex", "~/.codex/config.toml"),
            (.cursor, "Cursor", "~/.cursor/mcp.json"),
            (.gemini, "Gemini CLI", "~/.gemini/settings.json"),
            (.copilot, "GitHub Copilot CLI", "~/.copilot/mcp-config.json"),
            (.kiro, "Kiro", "~/.kiro/settings/mcp.json"),
            (.opencode, "OpenCode", "~/.config/opencode/opencode.json"),
            (.zed, "Zed", "~/.config/zed/settings.json"),
            (.other, "Other", nil)
        ]
        XCTAssertEqual(MCPConfig.allCases, presets.map { $0.0 })
        for (config, title, path) in presets {
            XCTAssertEqual(config.title, title)
            XCTAssertEqual(config.destination, path, title)
        }
    }

    func testJSONPresetsUseEachClientsExactServerFormat() throws {
        let token = String(repeating: "0123456789abcdef", count: 4)
        let url = "http://127.0.0.1:18481/mcp"
        let headers = ["Authorization": "Bearer \(token)"]
        let basic: [String: Any] = ["url": url, "headers": headers]
        let openCode: [String: Any] = ["type": "remote", "url": url, "headers": headers,
                                      "oauth": false, "protocol": "legacy"]
        func standard(_ server: [String: Any]) -> [String: Any] {
            ["mcpServers": ["esemnbun": server]]
        }
        let cases: [(MCPConfig, [String: Any])] = [
            (.antigravity, standard(["serverUrl": url, "headers": headers])),
            (.claude, standard(["type": "http", "url": url, "headers": headers])),
            (.cline, standard(["type": "streamableHttp", "url": url, "headers": headers])),
            (.cursor, standard(basic)),
            (.gemini, standard(["httpUrl": url, "headers": headers])),
            (.copilot, standard(["type": "http", "url": url, "headers": headers, "tools": ["*"]])),
            (.kiro, standard(basic)),
            (.opencode, ["mcp": ["servers": ["esemnbun": openCode]]]),
            (.zed, ["context_servers": ["esemnbun": basic]])
        ]
        for (config, expected) in cases {
            let data = Data(config.snippet(token: token).utf8)
            let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(actual, expected as NSDictionary, config.title)
        }
    }

    func testCodexTOMLAndGenericAuthorizationHeaderValue() {
        let token = String(repeating: "0123456789abcdef", count: 4)
        XCTAssertEqual(MCPConfig.codex.snippet(token: token), """
        [mcp_servers.esemnbun]
        url = "http://127.0.0.1:18481/mcp"
        http_headers = { "Authorization" = "Bearer \(token)" }
        """)
        XCTAssertEqual(MCPConfig.other.snippet(token: token), "Bearer \(token)")
    }

    func testEveryPresetRejectsInvalidTokens() {
        let prefix = String(repeating: "a", count: 63)
        for config in MCPConfig.allCases {
            for token in ["", prefix, prefix + "00", prefix + "A", prefix + "g", prefix + "\"", prefix + "\n"] {
                XCTAssertTrue(config.snippet(token: token).isEmpty, config.title)
            }
        }
    }
}
