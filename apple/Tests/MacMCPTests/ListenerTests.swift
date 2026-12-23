#if os(macOS)
import XCTest
import Network
@testable import MacMCPKit

final class ListenerTests: XCTestCase {
    private let request = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\n" +
        "Authorization: Bearer fixture-token\r\nContent-Type: application/json; charset=utf-8\r\n" +
        "Content-Length: 2\r\n\r\n{}"

    func testFragmentedHeadersAndUTF8Body() throws {
        let body = Data(#"{"name":"ș"}"#.utf8)
        let head = "POST /mcp HTTP/1.1\r\nhOSt: 127.0.0.1:18481\r\naUthorization: bearer Test_Token-1\r\n" +
            "Accept: application/json\r\nAccept: text/event-stream\r\nContent-Type: application/json\r\n" +
            "mcp-protocol-version: 2025-11-25\r\nContent-Length: \(body.count)\r\n\r\n"
        var decoder = MacMCPHTTP(port: 18481)
        for byte in Data(head.utf8) + body.dropLast() {
            XCTAssertNil(try decoder.append(Data([byte])))
        }
        let result = try XCTUnwrap(decoder.append(Data(body.suffix(1))))
        XCTAssertEqual(result.bearer, "Test_Token-1")
        XCTAssertEqual(result.version, "2025-11-25")
        XCTAssertEqual(result.body, body)
    }

    private func rejects(_ input: String, _ failure: MacMCPHTTP.Failure,
                         file: StaticString = #filePath, line: UInt = #line) {
        var decoder = MacMCPHTTP(port: 18481)
        XCTAssertThrowsError(try decoder.append(Data(input.utf8)), file: file, line: line) {
            XCTAssertEqual($0 as? MacMCPHTTP.Failure, failure, file: file, line: line)
        }
    }

    func testRequiresExactAuthorityPathAndNoOrigin() {
        for host in ["localhost:18481", "127.0.0.1", "127.0.0.1:18480", "example.com:18481"] {
            rejects(request.replacingOccurrences(of: "127.0.0.1:18481", with: host), .forbidden)
        }
        for origin in ["", "null", "https://msign.gov.md", "http://127.0.0.1:18481"] {
            rejects(request.replacingOccurrences(of: "Host:", with: "OrIgIn: \(origin)\r\nHost:"), .forbidden)
        }
        for target in ["/", "/mcp/", "/mcp?token=x", "http://127.0.0.1:18481/mcp"] {
            rejects(request.replacingOccurrences(of: "/mcp", with: target), .notFound)
        }
        for method in ["GET", "DELETE", "OPTIONS"] {
            rejects("\(method) /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\n\r\n", .methodNotAllowed)
        }
    }

    func testRequiresSingleBearerAndUnambiguousFraming() {
        for auth in ["", "Basic test", "Bearer", "Bearer two words", "Bearer a,b"] {
            rejects(request.replacingOccurrences(of: "Bearer fixture-token", with: auth), .unauthorized)
        }
        rejects(request.replacingOccurrences(of: "Authorization:", with: "moldSign:"), .unauthorized)
        rejects(request.replacingOccurrences(of: "application/json", with: "text/plain"), .unsupportedType)
        for field in ["HOST: 127.0.0.1:18481", "authorization: Bearer other", "Content-Length: 2",
                      "Transfer-Encoding: chunked", "Content-Encoding: gzip", "Origin : null",
                      " folded: header", "Field: a\nOrigin: null", "Field: a\u{0}b",
                      "MCP-Protocol-Version: v\r\nMCP-Protocol-Version: v"] {
            rejects(request.replacingOccurrences(of: "Host:", with: "\(field)\r\nHost:"), .badRequest)
        }
        for length in ["0", "-1", "+2", "2, 2", String(repeating: "9", count: 100)] {
            rejects(request.replacingOccurrences(of: "Length: 2", with: "Length: \(length)"), .badRequest)
        }
        rejects(request + request, .badRequest)
    }

    func testLimitsApplyBeforeTheBodyArrives() throws {
        rejects(String(repeating: "X", count: 16 * 1024), .headersTooLarge)
        let head = String(request.dropLast(2))
        rejects(head.replacingOccurrences(of: "Length: 2", with: "Length: 65537"), .tooLarge)
        var decoder = MacMCPHTTP(port: 18481)
        XCTAssertNil(try decoder.append(Data(head.replacingOccurrences(of: "Length: 2", with: "Length: 65536").utf8)))
        let body = Data(repeating: 32, count: 65536)
        XCTAssertEqual(try decoder.append(body)?.body, body)
    }

    private func localSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.connectionProxyDictionary = [:]
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }

    @MainActor
    func testImmediateRestartReportsOnlyTheNewListenerState() async throws {
        let listener = MacMCPListener(testingPort: .any)
        defer { listener.stop() }
        let ready = expectation(description: "Replacement listener reported its state")
        let reject: MacMCPListener.Handler = { _, _, _ in (401, nil) }
        var states = [Bool]()

        // Stay on the main actor through both starts so the first callback is still pending.
        try listener.start(onState: { _ in XCTFail("Stopped listener reported a stale state") }, handler: reject)
        listener.stop()
        try listener.start(onState: { running in
            states.append(running)
            ready.fulfill()
        }, handler: reject)

        await fulfillment(of: [ready], timeout: 5)
        XCTAssertEqual(states, [true])
        XCTAssertNotNil(listener.boundPort)
    }

    @MainActor
    func testPortIsExclusiveAndStopCancelsAnInFlightRequest() async throws {
        let listener = MacMCPListener(testingPort: .any)
        defer { listener.stop() }
        let ready = expectation(description: "Listening")
        let began = expectation(description: "Request reached handler")
        let cancelled = expectation(description: "Handler cancelled by stop")
        try listener.start(onState: { running in
            XCTAssertTrue(running)
            ready.fulfill()
        }, handler: { _, _, _ in
            began.fulfill()
            do { try await Task.sleep(for: .seconds(30)) }
            catch is CancellationError { cancelled.fulfill() }
            catch { XCTFail("Unexpected handler error") }
            return (202, nil)
        })
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.boundPort)
        let other = MacMCPListener(testingPort: try XCTUnwrap(NWEndpoint.Port(rawValue: port)))
        defer { other.stop() }
        let refused = expectation(description: "Same port unavailable")
        try other.start(onState: { running in
            XCTAssertFalse(running)
            refused.fulfill()
        }, handler: { _, _, _ in XCTFail("Second listener accepted a request"); return (400, nil) })
        await fulfillment(of: [refused], timeout: 5)
        XCTAssertNil(other.boundPort)

        let session = localSession()
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer fixture-token", forHTTPHeaderField: "Authorization")
        session.dataTask(with: request) { _, _, _ in }.resume()
        await fulfillment(of: [began], timeout: 5)
        listener.stop()
        await fulfillment(of: [cancelled], timeout: 5)
    }

    @MainActor
    func testLoopbackHTTPRequiresAuthorizationEveryTimeAndNeverEnablesCORS() async throws {
        let listener = MacMCPListener(testingPort: .any)
        defer { listener.stop() }
        let ready = expectation(description: "Bound to an ephemeral loopback port")
        var calls = 0
        try listener.start(onState: { running in
            XCTAssertTrue(running)
            ready.fulfill()
        }, handler: { token, data, version in
            calls += 1
            guard token == "fixture-token" else { return (401, nil) }
            XCTAssertEqual(version, "2025-11-25")
            return data == Data("{}".utf8) ? (202, nil) : (200, data)
        })
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.boundPort)
        let session = localSession()
        defer { session.invalidateAndCancel() }

        func send(_ body: String?, token: String? = nil, origin: String? = nil) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
            request.httpMethod = body == nil ? "GET" : "POST"
            request.httpBody = body.map { Data($0.utf8) }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("2025-11-25", forHTTPHeaderField: "MCP-Protocol-Version")
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
            let (data, reply) = try await session.data(for: request)
            let response = try XCTUnwrap(reply as? HTTPURLResponse)
            XCTAssertNil(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
            XCTAssertNil(response.value(forHTTPHeaderField: "MCP-Session-Id"))
            XCTAssertEqual(response.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            return (data, response)
        }
        let get = try await send(nil)
        XCTAssertEqual(get.1.statusCode, 405)
        XCTAssertEqual(get.1.value(forHTTPHeaderField: "Allow"), "POST")
        let browser = try await send("{}", token: "fixture-token", origin: "null")
        XCTAssertEqual(browser.1.statusCode, 403)
        XCTAssertEqual(calls, 0)
        let wrong = try await send("{}", token: "other")
        XCTAssertEqual(wrong.1.statusCode, 401)
        let accepted = try await send("{}", token: "fixture-token")
        XCTAssertEqual(accepted.1.statusCode, 202)
        XCTAssertTrue(accepted.0.isEmpty)
        let missing = try await send("{}")
        XCTAssertEqual(missing.1.statusCode, 401)
        XCTAssertEqual(missing.1.value(forHTTPHeaderField: "WWW-Authenticate"), "Bearer")
        let json = #"{"jsonrpc":"2.0","method":"ping","id":1}"#
        let success = try await send(json, token: "fixture-token")
        XCTAssertEqual(success.1.statusCode, 200)
        XCTAssertEqual(success.1.mimeType, "application/json")
        XCTAssertEqual(success.0, Data(json.utf8))
        XCTAssertEqual(calls, 3)
        listener.stop()
        XCTAssertNil(listener.boundPort)
        // A settings change stops the old listener and rebinds the same port.
        let rebound = expectation(description: "Previous port is available again")
        try listener.start(onState: { running in
            XCTAssertTrue(running)
            rebound.fulfill()
        }, handler: { _, _, _ in (401, nil) })
        await fulfillment(of: [rebound], timeout: 5)
        XCTAssertEqual(listener.boundPort, port)
    }
}
#endif
