#if canImport(Network)
import Network
import XCTest
@testable import MoldSignKit

/// The relay an in-app browser uses to reach the bridge without resolving its name. 127.0.0.1 only.
final class BridgeNameRelayTests: XCTestCase {
    private var relays: [BridgeNameRelay] = []
    private var echoes: [Echo] = []

    override func tearDown() {
        relays.forEach { $0.stop() }
        echoes.forEach { $0.stop() }
        relays = []; echoes = []
        super.tearDown()
    }

    func testAConnectForTheBridgeIsJoinedAndBytesPassBothWays() throws {
        let echo = try startEcho()
        let client = try Client(port: try startRelay(to: echo.port))
        try client.send("CONNECT localhost.cts.md:18443 HTTP/1.1\r\nHost: localhost.cts.md:18443\r\n\r\n")
        XCTAssertEqual(try client.readText(count: 39), "HTTP/1.1 200 Connection established\r\n\r\n")
        try client.send("hello")
        XCTAssertEqual(try client.readText(count: 10), "echo:hello")
        // More than one receive on each side.
        let large = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
        try client.send(large)
        XCTAssertEqual(try client.read(count: large.count), large)
        XCTAssertEqual(echo.connections, 1)
    }

    func testBytesSentWithTheRequestReachTheBridge() throws {
        let echo = try startEcho()
        let client = try Client(port: try startRelay(to: echo.port))
        try client.send("CONNECT LOCALHOST.cts.md:18443 HTTP/1.1\r\n\r\nping")
        XCTAssertEqual(try client.readText(count: 39 + 9), "HTTP/1.1 200 Connection established\r\n\r\necho:ping")
    }

    func testNothingButTheBridgeIsReached() throws {
        let echo = try startEcho()
        let port = try startRelay(to: echo.port)
        for request in ["CONNECT example.com:443 HTTP/1.1\r\n\r\n",
                        "CONNECT localhost.cts.md:443 HTTP/1.1\r\n\r\n",
                        "CONNECT 127.0.0.1:18443 HTTP/1.1\r\n\r\n",
                        "CONNECT localhost.cts.md.example.com:18443 HTTP/1.1\r\n\r\n",
                        "GET http://localhost.cts.md:18443/certificates HTTP/1.1\r\nHost: localhost.cts.md:18443\r\n\r\n",
                        "CONNECT localhost.cts.md:18443\r\n\r\n"] {
            let client = try Client(port: port)
            try client.send(request)
            XCTAssertTrue(try client.readToEnd().hasPrefix("HTTP/1.1 403 Forbidden\r\n"), request)
        }
        XCTAssertEqual(echo.connections, 0)
    }

    func testARequestThatNeverEndsIsRefused() throws {
        let echo = try startEcho()
        let client = try Client(port: try startRelay(to: echo.port))
        try client.send(Data(repeating: 0x41, count: 16 * 1024))
        XCTAssertTrue(try client.readToEnd().hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
        XCTAssertEqual(echo.connections, 0)
    }

    func testABridgeThatIsOffIsReportedToThePage() throws {
        let echo = try startEcho()
        let closed = echo.port
        echo.stop()
        Thread.sleep(forTimeInterval: 0.2)
        let client = try Client(port: try startRelay(to: closed))
        try client.send("CONNECT localhost.cts.md:18443 HTTP/1.1\r\n\r\n")
        XCTAssertTrue(try client.readToEnd().hasPrefix("HTTP/1.1 502 Bad Gateway\r\n"))
    }

    func testStartingTwiceAnswersTheSamePort() throws {
        let echo = try startEcho()
        let relay = BridgeNameRelay(targetPort: echo.port)
        relays.append(relay)
        let first = try port(of: relay)
        XCTAssertEqual(try port(of: relay), first)
    }

    // MARK: - Support

    private func startEcho() throws -> Echo {
        let echo = try Echo()
        echoes.append(echo)
        return echo
    }

    private func startRelay(to target: UInt16) throws -> UInt16 {
        let relay = BridgeNameRelay(targetPort: target)
        relays.append(relay)
        return try port(of: relay)
    }

    private func port(of relay: BridgeNameRelay) throws -> UInt16 {
        let ready = DispatchSemaphore(value: 0)
        let port = Locked<UInt16?>(nil)
        relay.start { port.value = $0; ready.signal() }
        XCTAssertEqual(ready.wait(timeout: .now() + 5), .success)
        return try XCTUnwrap(port.value)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Stands for the bridge: sends back what it receives, after "echo:" once per connection.
private final class Echo: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "relay-test-echo")
    private let count = Locked(0)
    let port: UInt16
    var connections: Int { count.value }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [count, queue] connection in
            count.value += 1
            connection.start(queue: queue)
            Echo.answer(connection, first: true)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port?.rawValue else {
            throw POSIXError(.EADDRNOTAVAIL)
        }
        self.port = port
    }

    private static func answer(_ connection: NWConnection, first: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
            guard let data, !data.isEmpty else { connection.cancel(); return }
            connection.send(content: (first ? Data("echo:".utf8) : Data()) + data, completion: .contentProcessed { _ in
                if complete || error != nil { connection.cancel() } else { answer(connection, first: false) }
            })
        }
    }

    func stop() { listener.cancel() }
}

/// A blocking client, as a browser's connection to its proxy.
private final class Client {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "relay-test-client")
    private var pending = Data()

    init(port: UInt16) throws {
        // Use the same direct loopback route as the relay, including on proxied runners.
        let parameters = NWParameters.tcp
        parameters.preferNoProxies = true
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        let ready = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { state in
            switch state {
            // A waiting path can become ready without a new connection.
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        connection.start(queue: queue)
        let outcome = ready.wait(timeout: .now() + 5)
        let state = connection.state
        guard outcome == .success, state == .ready else {
            connection.cancel()
            switch state {
            case .failed(let error), .waiting(let error): throw error
            default: throw POSIXError(.ETIMEDOUT)
            }
        }
    }

    deinit { connection.cancel() }

    func send(_ text: String) throws { try send(Data(text.utf8)) }

    func send(_ data: Data) throws {
        let done = DispatchSemaphore(value: 0)
        let failure = Locked<NWError?>(nil)
        connection.send(content: data, completion: .contentProcessed { failure.value = $0; done.signal() })
        guard done.wait(timeout: .now() + 10) == .success else { throw POSIXError(.ETIMEDOUT) }
        if let error = failure.value { throw error }
    }

    /// One receive: the bytes, and whether the other side has ended.
    private func receive() throws -> Bool {
        let done = DispatchSemaphore(value: 0)
        let result = Locked<(Data?, Bool)>((nil, false))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
            result.value = (data, complete || error != nil)
            done.signal()
        }
        guard done.wait(timeout: .now() + 10) == .success else { throw POSIXError(.ETIMEDOUT) }
        if let data = result.value.0 { pending.append(data) }
        return result.value.1
    }

    func read(count: Int) throws -> Data {
        while pending.count < count {
            if try receive(), pending.count < count { throw POSIXError(.ECONNRESET) }
        }
        let head = Data(pending.prefix(count))
        pending = Data(pending.dropFirst(count))
        return head
    }

    func readText(count: Int) throws -> String { String(decoding: try read(count: count), as: UTF8.self) }

    func readToEnd() throws -> String {
        while try !receive() {}
        defer { pending = Data() }
        return String(decoding: pending, as: UTF8.self)
    }
}
#endif
