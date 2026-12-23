import CryptoKit
import XCTest
@testable import MacMCPKit

final class ClientTests: XCTestCase {
    func testIssuedTokensAreIndependentAndOnlyTheDigestIsSaved() throws {
        let (first, token) = try MacMCPClient.issue(name: "  Editor  ")
        let (second, otherToken) = try MacMCPClient.issue(name: "Editor")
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
        XCTAssertEqual(fields["tokenHash"], Data(SHA256.hash(data: Data(token.utf8))).base64EncodedString())
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains(token))

        let restored = try JSONDecoder().decode(MacMCPClient.self, from: saved)
        XCTAssertEqual(restored.id, first.id)
        XCTAssertEqual(restored.name, first.name)
        XCTAssertTrue(restored.accepts(token))
        for invalid in ["", "Bearer " + token, token + "\n", String(token.dropLast()), otherToken] {
            XCTAssertFalse(restored.accepts(invalid))
        }
    }

    func testNamesAreBoundedAndSingleLineOnIssueAndRestore() throws {
        let limit = String(repeating: "ș", count: 50)
        let (client, _) = try MacMCPClient.issue(name: limit)
        XCTAssertEqual(client.name, limit)
        let saved = try JSONEncoder().encode(client)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: String])
        for invalid in ["", "  ", "\u{fe0f}", limit + "x", "a\0b", "a\tb", "a\nb", "a\r", "a\u{2028}b",
                        "a\u{2029}b", "a\u{202e}b", "\u{2066}b", "a\u{200f}"] {
            XCTAssertNil(MacMCPClient.validatedName(invalid))
            XCTAssertThrowsError(try MacMCPClient.issue(name: invalid))
            fields["name"] = invalid
            let modified = try JSONEncoder().encode(fields)
            XCTAssertThrowsError(try JSONDecoder().decode(MacMCPClient.self, from: modified))
        }
        fields["name"] = limit
        fields["tokenHash"] = Data([1]).base64EncodedString()
        let damaged = try JSONEncoder().encode(fields)
        XCTAssertThrowsError(try JSONDecoder().decode(MacMCPClient.self, from: damaged))
    }

    func testJSONAndTOMLUseTheLocalEndpointAndBearerHeader() throws {
        let token = String(repeating: "0123456789abcdef", count: 4)
        let url = "http://127.0.0.1:18481/mcp"
        for config in [MacMCPConfig.claude, .cursor] {
            let data = Data(config.snippet(token: token).utf8)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: [String: Any]]])
            let server = try XCTUnwrap(json["mcpServers"]?["esemnbun"])
            XCTAssertEqual(server["url"] as? String, url)
            XCTAssertEqual(server["type"] as? String, config == .claude ? "http" : nil)
            XCTAssertEqual(server["headers"] as? [String: String], ["Authorization": "Bearer \(token)"])
        }
        XCTAssertEqual(MacMCPConfig.codex.snippet(token: token), """
        [mcp_servers.esemnbun]
        url = "\(url)"
        http_headers = { "Authorization" = "Bearer \(token)" }
        """)
        for config in MacMCPConfig.allCases {
            XCTAssertTrue(config.snippet(token: String(token.dropLast()) + "\"").isEmpty)
        }
    }
}
