import CAdwaita
import Foundation
import XCTest
@testable import MoldSignGnome

/// The built-in browser's way to the bridge on a network that hides the bridge's name (LNX-17): what it reads
/// from a request, and real connections through it on 127.0.0.1.
final class BridgeNameTunnelTests: GnomeTestCase {
    private func authorization(_ tunnel: BridgeNameTunnel, user: String = BridgeNameTunnel.user, token: String? = nil) -> String {
        "Basic " + Data("\(user):\(token ?? tunnel.token)".utf8).base64EncodedString()
    }

    private func head(_ target: String, _ tunnel: BridgeNameTunnel, method: String = "CONNECT", version: String = "HTTP/1.1") -> String {
        "\(method) \(target) \(version)\r\nHost: \(target)\r\nProxy-Authorization: \(authorization(tunnel))"
    }

    // MARK: - The request

    func testTheBridgeNameLeadsToThisComputerAndOtherHostsStayThemselves() {
        let tunnel = BridgeNameTunnel(bridgePort: 18443)
        XCTAssertEqual(tunnel.answer(head: head("localhost.cts.md:18443", tunnel)), .connect(host: "127.0.0.1", port: 18443, bridge: true))
        XCTAssertEqual(tunnel.answer(head: head("LocalHost.CTS.md:18443", tunnel)), .connect(host: "127.0.0.1", port: 18443, bridge: true))
        XCTAssertEqual(tunnel.answer(head: head("msign.gov.md:443", tunnel)), .connect(host: "msign.gov.md", port: 443, bridge: false))
        XCTAssertEqual(tunnel.answer(head: head("[2606:4700::1]:443", tunnel)), .connect(host: "2606:4700::1", port: 443, bridge: false))
        XCTAssertEqual(tunnel.answer(head: head("example.md:8443", tunnel, version: "HTTP/1.0")), .connect(host: "example.md", port: 8443, bridge: false))
        // The name is the bridge's and nothing else's: another port of it is not looked for anywhere.
        XCTAssertEqual(tunnel.answer(head: head("localhost.cts.md:443", tunnel)), .drop)
        // In tests the bridge's stand-in listens elsewhere; pages still name the bridge's port.
        let moved = BridgeNameTunnel(bridgePort: 18443, bridgeTarget: 40000)
        XCTAssertEqual(moved.answer(head: head("localhost.cts.md:18443", moved)), .connect(host: "127.0.0.1", port: 40000, bridge: true))
    }

    func testOnlyACallerWithThisRunsSecretIsServed() {
        let tunnel = BridgeNameTunnel()
        let request = "CONNECT msign.gov.md:443 HTTP/1.1\r\nHost: msign.gov.md:443"
        XCTAssertEqual(tunnel.answer(head: request), .unauthorized)
        XCTAssertEqual(tunnel.answer(head: request + "\r\nProxy-Authorization: " + authorization(tunnel, token: "0")), .unauthorized)
        XCTAssertEqual(tunnel.answer(head: request + "\r\nProxy-Authorization: " + authorization(tunnel, user: "someone")), .unauthorized)
        XCTAssertEqual(tunnel.answer(head: request + "\r\nProxy-Authorization: Bearer \(tunnel.token)"), .unauthorized)
        XCTAssertEqual(tunnel.answer(head: request + "\r\nAuthorization: " + authorization(tunnel)), .unauthorized)
        let other = BridgeNameTunnel()
        XCTAssertNotEqual(other.token, tunnel.token)
        XCTAssertEqual(tunnel.answer(head: request + "\r\nProxy-Authorization: " + authorization(other)), .unauthorized)
        // Header names are not case-sensitive.
        XCTAssertEqual(tunnel.answer(head: request + "\r\nproxy-authorization:" + authorization(tunnel)),
                       .connect(host: "msign.gov.md", port: 443, bridge: false))
        XCTAssertEqual(tunnel.token.count, 64)
        XCTAssertNil(tunnel.token.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdef").inverted))
    }

    func testAnythingButAConnectToAHostAndPortIsABadRequest() {
        let tunnel = BridgeNameTunnel()
        let bad = [
            head("https://msign.gov.md/", tunnel, method: "GET"),
            head("msign.gov.md:443", tunnel, method: "connect"),
            head("msign.gov.md:443", tunnel, version: "HTTP/2"),
            head("msign.gov.md", tunnel),
            head("msign.gov.md:0", tunnel),
            head("msign.gov.md:70000", tunnel),
            head("msign.gov.md:https", tunnel),
            head(":443", tunnel),
            head("user@msign.gov.md:443", tunnel),
            head("msign.gov.md/path:443", tunnel),
            "CONNECT msign.gov.md:443\r\nProxy-Authorization: \(authorization(tunnel))",
            "",
        ]
        for request in bad {
            XCTAssertEqual(tunnel.answer(head: request), .refuse("400 Bad Request"), request)
        }
    }

    func testTheAddressForTheWebViewExistsOnlyWhileItListens() throws {
        let tunnel = BridgeNameTunnel()
        XCTAssertNil(tunnel.proxyAddress)
        XCTAssertTrue(tunnel.start())
        XCTAssertTrue(tunnel.start())
        let port = try XCTUnwrap(tunnel.port)
        XCTAssertEqual(tunnel.proxyAddress, "http://esemnbun:\(tunnel.token)@127.0.0.1:\(port)")
        tunnel.stop()
        XCTAssertNil(tunnel.port)
        XCTAssertNil(tunnel.proxyAddress)
        // Nothing listens there any more.
        XCTAssertEqual(onWorker { Caller(port: port) == nil }, true)
    }

    // MARK: - Real connections on this computer

    func testBytesPassBothWaysBetweenAPageAndTheBridge() throws {
        let bridge = try XCTUnwrap(EchoBridge())
        defer { bridge.stop() }
        let tunnel = BridgeNameTunnel(bridgePort: 18443, bridgeTarget: bridge.port)
        XCTAssertTrue(tunnel.start())
        defer { tunnel.stop() }
        let port = try XCTUnwrap(tunnel.port)
        let request = head("localhost.cts.md:18443", tunnel) + "\r\n\r\n"
        let seen = onWorker { () -> [Caller.Reply] in
            guard let caller = Caller(port: port) else { return [] }
            var seen: [Caller.Reply] = []
            caller.send(request)
            seen.append(caller.read())
            caller.send("ping")
            seen.append(caller.read())
            caller.send("again")
            seen.append(caller.read())
            return seen
        }
        XCTAssertEqual(seen, [.text("HTTP/1.1 200 Connection established\r\n\r\n"), .text("bridge:ping"), .text("bridge:again")])
    }

    func testBytesSentWithTheRequestReachTheBridgeToo() throws {
        let bridge = try XCTUnwrap(EchoBridge())
        defer { bridge.stop() }
        let tunnel = BridgeNameTunnel(bridgePort: 18443, bridgeTarget: bridge.port)
        XCTAssertTrue(tunnel.start())
        defer { tunnel.stop() }
        let port = try XCTUnwrap(tunnel.port)
        let request = head("localhost.cts.md:18443", tunnel) + "\r\n\r\nearly"
        let seen = onWorker { () -> String in
            guard let caller = Caller(port: port) else { return "no connection" }
            caller.send(request)
            return caller.collect(until: "bridge:early")
        }
        XCTAssertEqual(seen, "HTTP/1.1 200 Connection established\r\n\r\nbridge:early")
    }

    func testACallerWithoutTheSecretIsAskedForItAndGoesNowhere() throws {
        let bridge = try XCTUnwrap(EchoBridge())
        defer { bridge.stop() }
        let tunnel = BridgeNameTunnel(bridgePort: 18443, bridgeTarget: bridge.port)
        XCTAssertTrue(tunnel.start())
        defer { tunnel.stop() }
        let port = try XCTUnwrap(tunnel.port)
        let seen = onWorker { () -> [Caller.Reply] in
            guard let caller = Caller(port: port) else { return [] }
            caller.send("CONNECT localhost.cts.md:18443 HTTP/1.1\r\nHost: localhost.cts.md:18443\r\n\r\n")
            return [caller.read(), caller.read()]
        }
        guard let seen, seen.count == 2, case .text(let reply) = seen[0] else { return XCTFail("No answer: \(String(describing: seen))") }
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 407 Proxy Authentication Required\r\n"), reply)
        XCTAssertTrue(reply.contains("Proxy-Authenticate: Basic realm=\"eSemnBun\"\r\n"), reply)
        XCTAssertEqual(seen[1], .closed)
        XCTAssertEqual(bridge.served, 0)
    }

    func testAHostThatCannotBeReachedIsAClosedConnectionWithoutAnAnswer() throws {
        // A port nothing listens on: it was free a moment ago.
        let gone = try XCTUnwrap(EchoBridge())
        let closedPort = gone.port
        gone.stop()
        let tunnel = BridgeNameTunnel()
        XCTAssertTrue(tunnel.start())
        defer { tunnel.stop() }
        let port = try XCTUnwrap(tunnel.port)
        // A status here would reach the page as if the site had answered (Cloudflare's check then waits for ever).
        for target in ["127.0.0.1:\(closedPort)", "localhost.cts.md:\(closedPort)"] {
            let request = head(target, tunnel) + "\r\n\r\n"
            let seen = onWorker { () -> Caller.Reply in
                guard let caller = Caller(port: port) else { return .failed("no connection") }
                caller.send(request)
                return caller.read()
            }
            XCTAssertEqual(seen, .closed, target)
        }
    }

    func testARequestThatIsNotAConnectIsRefused() throws {
        let tunnel = BridgeNameTunnel()
        XCTAssertTrue(tunnel.start())
        defer { tunnel.stop() }
        let port = try XCTUnwrap(tunnel.port)
        let request = head("http://example.md/", tunnel, method: "GET") + "\r\n\r\n"
        let seen = onWorker { () -> Caller.Reply in
            guard let caller = Caller(port: port) else { return .failed("no connection") }
            caller.send(request)
            return caller.read()
        }
        guard case .text(let reply)? = seen else { return XCTFail("No answer: \(String(describing: seen))") }
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 400 Bad Request\r\n"), reply)
    }

    // MARK: - Support

    /// Runs `body` on a worker (a page's connection) while the main loop, where the tunnel works, keeps turning.
    private func onWorker<T>(_ body: @escaping () -> T) -> T? {
        let result = Locked<T?>(nil)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { result.value = body(); done.signal() }
        XCTAssertTrue(GTKTest.pump(until: { done.wait(timeout: .now()) == .success }, timeout: 20))
        return result.value
    }
}

/// A caller of the tunnel, with blocking reads and writes (used on a worker only).
private final class Caller {
    enum Reply: Equatable {
        case text(String)
        /// The other side closed the connection.
        case closed
        case timedOut
        case failed(String)
    }

    private let connection: UnsafeMutablePointer<GSocketConnection>

    init?(port: UInt16) {
        let client = g_socket_client_new()!
        defer { g_object_unref(client.raw) }
        g_socket_client_set_enable_proxy(client, 0)
        g_socket_client_set_timeout(client, 10)
        var error: UnsafeMutablePointer<GError>?
        let connection = g_socket_client_connect_to_host(client, "127.0.0.1", port, nil, &error)
        if let error { g_error_free(error) }
        guard let connection else { return nil }
        self.connection = connection
    }

    deinit {
        g_io_stream_close(connection.cast(), nil, nil)
        g_object_unref(connection.raw)
    }

    func send(_ text: String) {
        let bytes = Array(text.utf8)
        _ = g_output_stream_write_all(g_io_stream_get_output_stream(connection.cast()), bytes, gsize(bytes.count), nil, nil, nil)
    }

    /// One read.
    func read() -> Reply {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var error: UnsafeMutablePointer<GError>?
        let count = g_input_stream_read(g_io_stream_get_input_stream(connection.cast()), &buffer, 4096, nil, &error)
        if let error {
            defer { g_error_free(error) }
            if error.pointee.code == G_IO_ERROR_TIMED_OUT.rawValue { return .timedOut }
            return .failed(String(cString: error.pointee.message))
        }
        return count > 0 ? .text(String(decoding: buffer[0..<Int(count)], as: UTF8.self)) : .closed
    }

    /// Reads until `marker` has arrived (or nothing more comes); everything read so far.
    func collect(until marker: String) -> String {
        var all = ""
        while !all.contains(marker), case .text(let more) = read() { all += more }
        return all
    }
}

/// Stands in for the bridge: answers every message with `bridge:` and the message, on a worker of its own.
private final class EchoBridge {
    let port: UInt16
    private let listener: UnsafeMutablePointer<GSocketListener>
    private let cancellable = g_cancellable_new()!
    private let finished = DispatchSemaphore(value: 0)
    private let count = Locked(0)
    private var stopped = false

    /// Connections accepted so far.
    var served: Int { count.value }

    init?() {
        let listener = g_socket_listener_new()!
        let loopback = g_inet_address_new_loopback(G_SOCKET_FAMILY_IPV4)!
        let address = g_inet_socket_address_new(loopback, 0)!
        defer { g_object_unref(address.raw); g_object_unref(loopback.raw) }
        var effective: UnsafeMutablePointer<GSocketAddress>?
        guard g_socket_listener_add_address(listener, address, G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_TCP, nil, &effective, nil) != 0,
              let effective else {
            g_object_unref(listener.raw)
            return nil
        }
        port = g_inet_socket_address_get_port(effective.cast())
        g_object_unref(effective.raw)
        self.listener = listener
        let finished = self.finished, count = self.count
        let handles = Locked((listener, cancellable))
        DispatchQueue.global().async {
            defer { finished.signal() }
            let (listener, cancellable) = handles.value
            while let connection = g_socket_listener_accept(listener, nil, cancellable, nil) {
                count.value += 1
                let input = g_io_stream_get_input_stream(connection.cast()), output = g_io_stream_get_output_stream(connection.cast())
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let read = g_input_stream_read(input, &buffer, 4096, cancellable, nil)
                    guard read > 0 else { break }
                    let reply = Array("bridge:".utf8) + buffer[0..<Int(read)]
                    guard g_output_stream_write_all(output, reply, gsize(reply.count), nil, cancellable, nil) != 0 else { break }
                }
                g_io_stream_close(connection.cast(), nil, nil)
                g_object_unref(connection.raw)
            }
        }
    }

    deinit {
        stop()
        g_object_unref(listener.raw)
        g_object_unref(cancellable.raw)
    }

    /// Ends the worker and frees the port.
    func stop() {
        guard !stopped else { return }
        stopped = true
        g_cancellable_cancel(cancellable)
        _ = finished.wait(timeout: .now() + 5)
        g_socket_listener_close(listener)
    }
}
