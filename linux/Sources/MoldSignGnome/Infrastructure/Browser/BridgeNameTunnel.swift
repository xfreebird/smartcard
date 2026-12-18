import CAdwaita
import Foundation
import MoldSignKit

/// The built-in browser's way to the bridge on a network that hides the bridge's name (LNX-17).
///
/// Portals call the bridge as `https://localhost.cts.md:18443`. A router with DNS rebind protection drops that
/// name's answer (127.0.0.1) and the page finds no card. The other platforms give their web view a proxy for that
/// one host. WebKitGTK takes a proxy per scheme, not per host, so on such a network every HTTPS connection of the
/// built-in browser comes here: `CONNECT localhost.cts.md:<bridge port>` is joined to the bridge on this
/// computer, any other host is connected the way the browser would have (through GIO, so a system proxy still
/// applies). Bytes pass unread: TLS ends at the site or at the bridge.
///
/// It listens on 127.0.0.1 only and serves only a caller that knows the secret of this run, which the web view is
/// given with the proxy address: it is not a proxy for other programs on this computer. On a network that
/// resolves the name it is not started at all.
final class BridgeNameTunnel {
    static let user = "esemnbun"
    static let host = "localhost.cts.md"
    private static let maxHead = 8 * 1024

    /// The secret of this run: 256 random bits as 64 hex digits, safe inside an address.
    let token: String
    private(set) var port: UInt16?
    private let bridgePort: UInt16
    private let bridgeTarget: UInt16
    private var listener: UnsafeMutablePointer<GSocketListener>?
    private let cancellable = g_cancellable_new()!

    /// - Parameters:
    ///   - bridgePort: the port pages name, and the one the bridge listens on.
    ///   - bridgeTarget: where the bridge really listens on 127.0.0.1, when it differs (tests).
    init(bridgePort: UInt16 = MoldSignServer.defaultHTTPSPort, bridgeTarget: UInt16? = nil) {
        self.bridgePort = bridgePort
        self.bridgeTarget = bridgeTarget ?? bridgePort
        var random = SystemRandomNumberGenerator()
        token = (0..<4).map { _ in
            let part = String(random.next() as UInt64, radix: 16)
            return String(repeating: "0", count: 16 - part.count) + part
        }.joined()
    }

    deinit {
        stop()
        g_object_unref(cancellable.raw)
    }

    /// The proxy address for the web view, secret included, once `start()` succeeded.
    var proxyAddress: String? {
        port.map { "http://\(Self.user):\(token)@127.0.0.1:\($0)" }
    }

    /// Listens on a free port of 127.0.0.1. Connections are served on the main loop.
    @discardableResult
    func start() -> Bool {
        guard listener == nil else { return port != nil }
        let listener = g_socket_listener_new()!
        let loopback = g_inet_address_new_loopback(G_SOCKET_FAMILY_IPV4)!
        let address = g_inet_socket_address_new(loopback, 0)!
        defer { g_object_unref(address.raw); g_object_unref(loopback.raw) }
        var effective: UnsafeMutablePointer<GSocketAddress>?
        var error: UnsafeMutablePointer<GError>?
        let added = g_socket_listener_add_address(listener, address, G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_TCP,
                                                  nil, &effective, &error)
        if let error { g_error_free(error) }
        guard added != 0, let effective else {
            g_object_unref(listener.raw)
            return false
        }
        port = g_inet_socket_address_get_port(effective.cast())
        g_object_unref(effective.raw)
        self.listener = listener
        accept()
        return true
    }

    func stop() {
        g_cancellable_cancel(cancellable)
        if let listener {
            g_socket_listener_close(listener)
            g_object_unref(listener.raw)
        }
        listener = nil
        port = nil
    }

    private func accept() {
        guard let listener else { return }
        let (callback, data) = asyncReady { [weak self] result in
            guard let self, let listener = self.listener else { return }
            var error: UnsafeMutablePointer<GError>?
            let client = g_socket_listener_accept_finish(listener, result, nil, &error)
            if let error { g_error_free(error) }
            guard g_cancellable_is_cancelled(self.cancellable) == 0 else {
                if let client { g_object_unref(client.raw) }
                return
            }
            if let client {
                Link(self, client: client).readHead()
                self.accept()
            } else {
                // An accept that failed (no descriptors left): try again, without spinning.
                after(milliseconds: 1000) { [weak self] in self?.accept() }
            }
        }
        g_socket_listener_accept_async(listener, cancellable, callback, data)
    }

    // MARK: - The request

    enum Answer: Equatable {
        /// Join the caller to `host:port`; `bridge` when that is the bridge on this computer.
        case connect(host: String, port: UInt16, bridge: Bool)
        case refuse(String)
        /// Close without an answer, as a host that cannot be reached.
        case drop
        /// No secret, or a wrong one.
        case unauthorized
    }

    /// Reads the request head: `CONNECT host:port HTTP/1.x` with this run's secret, and nothing else.
    func answer(head: String) -> Answer {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[0] == "CONNECT", parts[2].hasPrefix("HTTP/1.") else { return .refuse("400 Bad Request") }
        let expected = "Basic " + Data("\(Self.user):\(token)".utf8).base64EncodedString()
        let given = lines.dropFirst().first { $0.lowercased().hasPrefix("proxy-authorization:") }
            .map { $0.dropFirst("proxy-authorization:".count).trimmingCharacters(in: .whitespaces) }
        guard let given, Self.same(given, expected) else { return .unauthorized }
        let authority = String(parts[1])
        guard let colon = authority.lastIndex(of: ":"), let port = UInt16(authority[authority.index(after: colon)...]),
              port != 0 else { return .refuse("400 Bad Request") }
        var host = String(authority[..<colon])
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        guard !host.isEmpty, !host.contains(where: { $0 == "/" || $0 == "@" || $0.isWhitespace }) else {
            return .refuse("400 Bad Request")
        }
        if host.lowercased() == Self.host {
            // The name leads to the bridge and to nothing else on this computer.
            guard port == bridgePort else { return .drop }
            return .connect(host: "127.0.0.1", port: bridgeTarget, bridge: true)
        }
        return .connect(host: host, port: port, bridge: false)
    }

    /// Compares without stopping at the first difference.
    private static func same(_ first: String, _ second: String) -> Bool {
        let a = Array(first.utf8), b = Array(second.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: - One connection

    /// Lives until its connection ends: every step's callback holds it.
    private final class Link {
        private let tunnel: BridgeNameTunnel
        private let client: UnsafeMutablePointer<GSocketConnection>
        private var upstream: UnsafeMutablePointer<GSocketConnection>?
        private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        private var received = Data()
        /// Bytes being written; GIO reads them until the write's callback.
        private var outgoing: UnsafeMutablePointer<UInt8>?

        init(_ tunnel: BridgeNameTunnel, client: UnsafeMutablePointer<GSocketConnection>) {
            self.tunnel = tunnel
            self.client = client
            // A caller that sends nothing is dropped; lifted once the two sides are joined.
            g_socket_set_timeout(g_socket_connection_get_socket(client), 30)
        }

        deinit {
            buffer.deallocate()
            outgoing?.deallocate()
            g_object_unref(client.raw)
            if let upstream { g_object_unref(upstream.raw) }
        }

        func readHead() {
            let (callback, data) = asyncReady { [self] result in
                var error: UnsafeMutablePointer<GError>?
                let count = g_input_stream_read_finish(g_io_stream_get_input_stream(client.cast()), result, &error)
                if let error { g_error_free(error) }
                guard count > 0 else { return close() }
                received.append(buffer, count: Int(count))
                if let end = received.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: received[received.startIndex..<end.lowerBound], as: UTF8.self)
                    let early = Data(received[end.upperBound...])
                    switch tunnel.answer(head: head) {
                    case .connect(let host, let port, let bridge): connect(host, port, bridge: bridge, early: early)
                    case .refuse(let status): refuse(status)
                    case .drop: close()
                    case .unauthorized: refuse("407 Proxy Authentication Required", extra: "Proxy-Authenticate: Basic realm=\"eSemnBun\"\r\n")
                    }
                } else if received.count > BridgeNameTunnel.maxHead {
                    refuse("400 Bad Request")
                } else {
                    readHead()
                }
            }
            g_input_stream_read_async(g_io_stream_get_input_stream(client.cast()), buffer, 4096, G_PRIORITY_DEFAULT,
                                      tunnel.cancellable, callback, data)
        }

        private func connect(_ host: String, _ port: UInt16, bridge: Bool, early: Data) {
            let connector = g_socket_client_new()!
            g_socket_client_set_timeout(connector, 30)
            // This computer's own port is never asked of a system proxy.
            if bridge { g_socket_client_set_enable_proxy(connector, 0) }
            let (callback, data) = asyncReady { [self] result in
                var error: UnsafeMutablePointer<GError>?
                let joined = g_socket_client_connect_to_host_finish(connector, result, &error)
                if let error { g_error_free(error) }
                g_object_unref(connector.raw)
                // No status for a host that cannot be reached: WebKitGTK hands a proxy's answer to the page as
                // if the site had sent it, and a page that tests a connection (Cloudflare's check asks an
                // IPv6-only host) then believes it worked and waits for ever. A closed connection is the
                // failure the page would have seen without the tunnel.
                guard let joined else { return close() }
                upstream = joined
                send("HTTP/1.1 200 Connection established\r\n\r\n", to: client) { [self] sent in
                    guard sent else { return close() }
                    if early.isEmpty { return splice() }
                    send(early, to: joined) { [self] sent in sent ? splice() : close() }
                }
            }
            let target = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
            g_socket_client_connect_to_host_async(connector, target, port, tunnel.cancellable, callback, data)
        }

        private func splice() {
            guard let upstream else { return close() }
            // Pages keep connections open and silent for minutes.
            g_socket_set_timeout(g_socket_connection_get_socket(client), 0)
            g_socket_set_timeout(g_socket_connection_get_socket(upstream), 0)
            let (callback, data) = asyncReady { [self] result in
                var error: UnsafeMutablePointer<GError>?
                _ = g_io_stream_splice_finish(result, &error)
                if let error { g_error_free(error) }
                _ = self   // both streams are closed; the link ends with this callback
            }
            // G_IO_STREAM_SPLICE_CLOSE_STREAM1 | CLOSE_STREAM2 (the names do not import): when one side ends,
            // both are closed.
            let flags = GIOStreamSpliceFlags(rawValue: 1 << 0 | 1 << 1)
            g_io_stream_splice_async(client.cast(), upstream.cast(), flags, G_PRIORITY_DEFAULT, tunnel.cancellable,
                                     callback, data)
        }

        private func refuse(_ status: String, extra: String = "") {
            send("HTTP/1.1 \(status)\r\n\(extra)Content-Length: 0\r\nConnection: close\r\n\r\n", to: client) { [self] _ in close() }
        }

        private func send(_ text: String, to connection: UnsafeMutablePointer<GSocketConnection>, done: @escaping (Bool) -> Void) {
            send(Data(text.utf8), to: connection, done: done)
        }

        private func send(_ bytes: Data, to connection: UnsafeMutablePointer<GSocketConnection>, done: @escaping (Bool) -> Void) {
            outgoing?.deallocate()
            let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: max(bytes.count, 1))
            bytes.copyBytes(to: copy, count: bytes.count)
            outgoing = copy
            let stream = g_io_stream_get_output_stream(connection.cast())
            let (callback, data) = asyncReady { result in
                var error: UnsafeMutablePointer<GError>?
                let sent = g_output_stream_write_all_finish(stream, result, nil, &error) != 0
                if let error { g_error_free(error) }
                done(sent)
            }
            g_output_stream_write_all_async(stream, copy, gsize(bytes.count), G_PRIORITY_DEFAULT, tunnel.cancellable, callback, data)
        }

        private func close() {
            g_io_stream_close(client.cast(), nil, nil)
            if let upstream { g_io_stream_close(upstream.cast(), nil, nil) }
        }
    }
}
