#if canImport(Network)
import Foundation
import Network

/// A way to the bridge that does not ask the network for its name.
///
/// Portals call the bridge as `https://localhost.cts.md:18443`. Public DNS answers that name with 127.0.0.1,
/// but routers with DNS rebind protection (FRITZ!Box by default) drop answers that point to this computer:
/// the bridge runs and the page still finds no card. An in-app browser that accepts a proxy for one host is
/// given this relay for that host: it takes `CONNECT localhost.cts.md:<port>` and nothing else, and joins the
/// connection to the bridge on 127.0.0.1. It passes bytes on unread, so TLS still ends at the bridge.
public final class BridgeNameRelay: @unchecked Sendable {
    public static let host = "localhost.cts.md"
    private static let maxHead = 8 * 1024

    private let authority: String
    private let target: NWEndpoint.Port
    private let queue = DispatchQueue(label: "msign-bridge-name-relay")
    // Used on `queue` only.
    private var listener: NWListener?
    private var whenStopped: (@Sendable () -> Void)?
    private var open: [ObjectIdentifier: NWConnection] = [:]

    /// - Parameters:
    ///   - bridgePort: the port pages name, and the one the bridge listens on.
    ///   - targetPort: where the bridge really listens on 127.0.0.1, when it differs (tests).
    public init(bridgePort: UInt16 = MoldSignServer.defaultHTTPSPort, targetPort: UInt16? = nil) {
        authority = "\(Self.host):\(bridgePort)"
        target = NWEndpoint.Port(rawValue: targetPort ?? bridgePort)!
    }

    /// Called when a relay that was listening stops by itself (the system took its socket), not after `stop()`.
    public var stopped: (@Sendable () -> Void)? {
        get { queue.sync { whenStopped } }
        set { queue.async { self.whenStopped = newValue } }
    }

    /// Listens on a free port of 127.0.0.1. `ready` is called once, with that port, or nil when it failed.
    public func start(ready: @escaping @Sendable (UInt16?) -> Void) {
        queue.async { [self] in
            guard listener == nil else { ready(listener?.port?.rawValue); return }
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            guard let listener = try? NWListener(using: parameters) else { ready(nil); return }
            var answered = false
            listener.newConnectionHandler = { [weak self] client in self?.accept(client) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                let port: UInt16?
                switch state {
                case .ready: port = listener?.port?.rawValue
                case .failed, .cancelled:
                    port = nil
                    // `stop()` clears `listener` first, so this is a listener that ended on its own.
                    if let self, let listener, self.listener === listener {
                        self.listener = nil
                        if answered { self.whenStopped?() }
                    }
                default: return
                }
                if !answered { answered = true; ready(port) }
            }
            self.listener = listener
            listener.start(queue: queue)
        }
    }

    public func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            open.values.forEach { $0.cancel() }
            open.removeAll()
        }
    }

    // MARK: - One connection

    private func accept(_ client: NWConnection) {
        track(client)
        client.start(queue: queue)
        readHead(client, Data())
    }

    private func readHead(_ client: NWConnection, _ received: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self else { client.cancel(); return }
            var received = received
            if let data { received.append(data) }
            if let end = received.range(of: Data("\r\n\r\n".utf8)) {
                let head = Data(received[received.startIndex..<end.lowerBound])
                let early = Data(received[end.upperBound...])
                guard self.asksForTheBridge(head) else { self.refuse(client, "403 Forbidden"); return }
                self.join(client, early: early)
            } else if error != nil || complete || received.count > Self.maxHead {
                self.refuse(client, "400 Bad Request")
            } else {
                self.readHead(client, received)
            }
        }
    }

    /// `CONNECT localhost.cts.md:<port> HTTP/1.x` and nothing else: this is not a proxy to anywhere.
    private func asksForTheBridge(_ head: Data) -> Bool {
        guard let line = String(data: head, encoding: .utf8)?.components(separatedBy: "\r\n").first else { return false }
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        return parts.count == 3 && parts[0] == "CONNECT" && parts[1].lowercased() == authority
            && parts[2].hasPrefix("HTTP/1.")
    }

    private func join(_ client: NWConnection, early: Data) {
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true // a system proxy must not be asked for this computer's own port
        let bridge = NWConnection(host: "127.0.0.1", port: target, using: parameters)
        track(bridge)
        var joined = false
        bridge.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !joined else { return }
                joined = true
                let established = Data("HTTP/1.1 200 Connection established\r\n\r\n".utf8)
                client.send(content: established, completion: .contentProcessed { [weak self] error in
                    guard let self, error == nil else { self?.close(client, bridge); return }
                    if early.isEmpty {
                        self.pass(from: client, to: bridge)
                    } else {
                        bridge.send(content: early, completion: .contentProcessed { [weak self] error in
                            guard let self, error == nil else { self?.close(client, bridge); return }
                            self.pass(from: client, to: bridge)
                        })
                    }
                    self.pass(from: bridge, to: client)
                })
            case .waiting, .failed:
                // Nothing listens there: the bridge is off or its port belongs to another program.
                bridge.cancel()
                self.forget(bridge)
                if !joined { self.refuse(client, "502 Bad Gateway") } else { self.close(client, bridge) }
            default: break
            }
        }
        bridge.start(queue: queue)
    }

    private func pass(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { source.cancel(); destination.cancel(); return }
            let ended = complete || error != nil
            guard let data, !data.isEmpty else {
                if ended { self.close(source, destination) } else { self.pass(from: source, to: destination) }
                return
            }
            destination.send(content: data, completion: .contentProcessed { [weak self] sendError in
                guard let self else { return }
                if ended || sendError != nil { self.close(source, destination) } else { self.pass(from: source, to: destination) }
            })
        }
    }

    private func refuse(_ client: NWConnection, _ status: String) {
        let answer = Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        client.send(content: answer, completion: .contentProcessed { [weak self] _ in
            client.cancel()
            self?.forget(client)
        })
    }

    private func close(_ first: NWConnection, _ second: NWConnection) {
        first.cancel(); second.cancel()
        forget(first); forget(second)
    }

    private func track(_ connection: NWConnection) { open[ObjectIdentifier(connection)] = connection }
    private func forget(_ connection: NWConnection) { open[ObjectIdentifier(connection)] = nil }
}
#endif
