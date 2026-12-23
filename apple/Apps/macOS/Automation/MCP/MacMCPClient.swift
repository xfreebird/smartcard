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
    case claude, cursor, codex

    static let endpoint = "http://127.0.0.1:18481/mcp"

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        }
    }

    func snippet(token: String) -> String {
        guard MacMCPClient.isToken(token) else { return "" }
        switch self {
        case .claude, .cursor:
            let type = self == .claude ? #""type": "http", "# : ""
            return """
            {
              "mcpServers": {
                "esemnbun": {
                  \(type)"url": "\(Self.endpoint)",
                  "headers": { "Authorization": "Bearer \(token)" }
                }
              }
            }
            """
        case .codex:
            return """
            [mcp_servers.esemnbun]
            url = "\(Self.endpoint)"
            http_headers = { "Authorization" = "Bearer \(token)" }
            """
        }
    }
}
