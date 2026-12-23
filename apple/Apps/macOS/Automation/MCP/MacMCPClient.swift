import CryptoKit
import Foundation

/// The bearer token is returned once, separately from the record saved by the app.
struct MacMCPClient: Identifiable, Codable, Sendable {
    let id: UUID
    let name: String
    private let tokenHash: Data

    private enum InvalidRecord: Error { case name, tokenHash }

    static func validatedName(_ raw: String) -> String? {
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        guard !raw.unicodeScalars.contains(where: { forbidden.contains($0) || $0.properties.isBidiControl }) else {
            return nil
        }
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard (1...50).contains(name.count), name.unicodeScalars.contains(where: {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint
        }) else { return nil }
        return name
    }

    private init(id: UUID, name: String, tokenHash: Data) throws {
        guard let name = Self.validatedName(name) else { throw InvalidRecord.name }
        guard tokenHash.count == SHA256.byteCount else { throw InvalidRecord.tokenHash }
        self.id = id
        self.name = name
        self.tokenHash = tokenHash
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: values.decode(UUID.self, forKey: .id),
                      name: values.decode(String.self, forKey: .name),
                      tokenHash: values.decode(Data.self, forKey: .tokenHash))
    }

    static func issue(name: String) throws -> (MacMCPClient, String) {
        let token = SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        let hash = SHA256.hash(data: Data(token.utf8))
        return (try MacMCPClient(id: UUID(), name: name, tokenHash: Data(hash)), token)
    }

    fileprivate static func isToken(_ token: String) -> Bool {
        token.utf8.count == 64 && token.unicodeScalars.allSatisfy {
            $0.properties.isASCIIHexDigit && !$0.properties.isUppercase
        }
    }

    func accepts(_ token: String) -> Bool {
        Self.isToken(token) && SHA256.hash(data: Data(token.utf8)) == tokenHash
    }
}

enum MacMCPConfig: String, CaseIterable {
    case antigravity, claude, cline, codex, cursor, gemini, copilot, kiro, opencode, zed, other

    static let endpoint = "http://127.0.0.1:18481/mcp"

    var title: String {
        switch self {
        case .antigravity: return "Google Antigravity CLI"
        case .claude: return "Claude Code"
        case .cline: return "Cline CLI"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini CLI"
        case .copilot: return "GitHub Copilot CLI"
        case .kiro: return "Kiro"
        case .opencode: return "OpenCode"
        case .zed: return "Zed"
        case .other: return "Other"
        }
    }

    var destination: String? {
        switch self {
        case .antigravity: return "~/.gemini/config/mcp_config.json"
        case .claude: return "~/.claude.json"
        case .cline: return "~/.cline/data/settings/cline_mcp_settings.json"
        case .codex: return "~/.codex/config.toml"
        case .cursor: return "~/.cursor/mcp.json"
        case .gemini: return "~/.gemini/settings.json"
        case .copilot: return "~/.copilot/mcp-config.json"
        case .kiro: return "~/.kiro/settings/mcp.json"
        case .opencode: return "~/.config/opencode/opencode.json"
        case .zed: return "~/.config/zed/settings.json"
        case .other: return nil
        }
    }

    func snippet(token: String) -> String {
        guard MacMCPClient.isToken(token) else { return "" }
        let bearer = "Bearer \(token)"
        var server: [String: Any]
        switch self {
        case .antigravity:
            server = ["serverUrl": Self.endpoint]
        case .claude:
            server = ["type": "http", "url": Self.endpoint]
        case .cline:
            server = ["type": "streamableHttp", "url": Self.endpoint]
        case .codex:
            return """
            [mcp_servers.esemnbun]
            url = "\(Self.endpoint)"
            http_headers = { "Authorization" = "\(bearer)" }
            """
        case .cursor, .kiro, .zed:
            server = ["url": Self.endpoint]
        case .gemini:
            server = ["httpUrl": Self.endpoint]
        case .copilot:
            server = ["type": "http", "url": Self.endpoint, "tools": ["*"]]
        case .opencode:
            // OpenCode v2 otherwise probes server/discover before the initialize handshake.
            server = ["type": "remote", "url": Self.endpoint, "oauth": false, "protocol": "legacy"]
        case .other:
            return bearer
        }
        server["headers"] = ["Authorization": bearer]
        let servers = ["esemnbun": server]
        let config: [String: Any]
        switch self {
        case .opencode: config = ["mcp": ["servers": servers]]
        case .zed: config = ["context_servers": servers]
        default: config = ["mcpServers": servers]
        }
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: options) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
