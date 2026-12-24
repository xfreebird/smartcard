#if os(macOS)
import Foundation
import Network

/// Streamable HTTP for local, non-browser clients. Each connection carries one
/// message. The app checks the bearer against its current token on every call.
@MainActor
final class MacMCPListener {
    typealias Handler = @MainActor (String, Data, String?) async -> (Int, Data?)

    private var port: NWEndpoint.Port
    private var listener: NWListener?
    private var closing: NWListener?
    private var clients: [ObjectIdentifier: (socket: NWConnection, task: Task<Void, Never>)] = [:]

    init() { port = 18481 }

    #if SWIFT_PACKAGE
    // Tests bind a free loopback port even if the installed app is running.
    init(testingPort: NWEndpoint.Port) { port = testingPort }
    var boundPort: UInt16? { listener?.port?.rawValue }
    #endif

    func start(onState: @escaping @MainActor (Bool) -> Void, handler: @escaping Handler) throws {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        parameters.allowLocalEndpointReuse = false
        let server = try NWListener(using: parameters)
        server.stateUpdateHandler = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server else { return }
                if case .cancelled = state, self.closing === server {
                    self.closing = nil
                    self.listener?.start(queue: .main)
                    return
                }
                guard self.listener === server else { return }
                switch state {
                case .ready:
                    self.port = server.port ?? self.port
                    onState(true)
                case .failed, .cancelled, .waiting:
                    self.listener = nil
                    server.cancel()
                    self.stop()
                    onState(false)
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] socket in
            Task { @MainActor in
                guard let self, let server, self.listener === server, let port = server.port,
                      self.clients.count < 16,
                      case .hostPort(.ipv4(let address), _) = socket.endpoint,
                      address.rawValue == IPv4Address.loopback.rawValue
                else { socket.cancel(); return }
                self.accept(socket, port: port.rawValue, handler: handler)
            }
        }
        listener = server
        // A settings refresh can stop and restart in one turn. Binding before
        // the old listener actually releases its port intermittently fails.
        if closing == nil { server.start(queue: .main) }
    }

    func stop() {
        if closing == nil { closing = listener }
        listener?.cancel()
        listener = nil
        for client in clients.values {
            client.task.cancel()
            client.socket.cancel()
        }
        clients.removeAll()
    }

    private func accept(_ socket: NWConnection, port: UInt16, handler: @escaping Handler) {
        let id = ObjectIdentifier(socket)
        socket.start(queue: .global(qos: .userInitiated))
        let task = Task { [weak self] in
            let deadline = Task { [weak self] in
                try await Task.sleep(for: .seconds(300))
                self?.clients.removeValue(forKey: id)?.task.cancel()
                socket.cancel()
            }
            defer {
                deadline.cancel()
                socket.cancel()
                self?.clients[id] = nil
            }
            let response: (Int, Data?)
            do {
                let request = try await Self.receive(socket, port: port)
                guard !Task.isCancelled else { return }
                response = await handler(request.bearer, request.body, request.version)
            } catch let failure as MacMCPHTTP.Failure {
                response = (failure.rawValue, nil)
            } catch { return }
            guard !Task.isCancelled else { return }
            let bytes = MacMCPHTTP.response(response.0, body: response.1)
            await withCheckedContinuation { done in
                socket.send(content: bytes, completion: .contentProcessed { _ in done.resume() })
            }
        }
        clients[id] = (socket, task)
    }

    nonisolated private static func receive(_ socket: NWConnection, port: UInt16) async throws -> MacMCPHTTP.Request {
        // One deadline for the entire request, including fragmented headers and body.
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel()
        }
        defer { timeout.cancel() }
        var parser = MacMCPHTTP(port: port)
        while !Task.isCancelled {
            let (chunk, complete): (Data, Bool) = try await withCheckedThrowingContinuation { done in
                socket.receive(minimumIncompleteLength: 1, maximumLength: 8192) { bytes, _, complete, error in
                    if let error { done.resume(throwing: error) }
                    else { done.resume(returning: (bytes ?? Data(), complete)) }
                }
            }
            if let request = try parser.append(chunk) { return request }
            if complete || chunk.isEmpty { throw MacMCPHTTP.Failure.badRequest }
        }
        throw CancellationError()
    }
}

/// A single Content-Length-delimited POST. Never share the browser bridge's
/// origin policy, authentication fallbacks, cookies or routing.
struct MacMCPHTTP {
    struct Request {
        let bearer: String
        let body: Data
        let version: String?
    }

    enum Failure: Int, Error {
        case badRequest = 400, unauthorized = 401, forbidden = 403, notFound = 404
        case methodNotAllowed = 405, tooLarge = 413, unsupportedType = 415, headersTooLarge = 431
    }

    private static let maximumHead = 16 * 1024
    private static let maximumBody = 64 * 1024
    private let host: String
    private var buffer = Data()
    private var head: (bearer: String, version: String?, length: Int)?

    init(port: UInt16) { host = "127.0.0.1:\(port)" }

    mutating func append(_ chunk: Data) throws -> Request? {
        // Only rescan the three bytes where a split CRLFCRLF could begin.
        let start = max(0, buffer.count - 3)
        buffer.append(chunk)
        if head == nil {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8), in: start..<buffer.endIndex) else {
                if buffer.count >= Self.maximumHead { throw Failure.headersTooLarge }
                return nil
            }
            guard end.upperBound <= Self.maximumHead else { throw Failure.headersTooLarge }
            head = try parseHead(buffer[..<end.lowerBound])
            buffer = Data(buffer[end.upperBound...])
        }
        guard let head, buffer.count <= head.length else { throw Failure.badRequest }
        guard buffer.count == head.length else { return nil }
        return Request(bearer: head.bearer, body: buffer, version: head.version)
    }

    private func parseHead(_ bytes: Data) throws -> (String, String?, Int) {
        guard let text = String(data: bytes, encoding: .ascii) else { throw Failure.badRequest }
        let lines = text.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[2] == "HTTP/1.1" else { throw Failure.badRequest }
        var fields = [String: String]()
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  line[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0) }),
                  line.utf8.allSatisfy({ $0 == 9 || (32...126).contains($0) })
            else { throw Failure.badRequest }
            let name = line[..<colon].lowercased()
            switch name {
            case "origin": throw Failure.forbidden
            case "transfer-encoding", "content-encoding": throw Failure.badRequest
            case "host", "authorization", "content-length", "content-type", "mcp-protocol-version":
                guard fields[name] == nil else { throw Failure.badRequest }
                fields[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            default: break
            }
        }
        guard fields["host"] == host else { throw Failure.forbidden }
        guard request[1] == "/mcp" else { throw Failure.notFound }
        guard request[0] == "POST" else { throw Failure.methodNotAllowed }
        guard let auth = fields["authorization"]?.split(separator: " "), auth.count == 2,
              auth[0].lowercased() == "bearer",
              auth[1].allSatisfy({ $0.isLetter || $0.isNumber || "-._~+/=".contains($0) })
        else { throw Failure.unauthorized }
        guard let type = fields["content-type"]?.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first,
              type.trimmingCharacters(in: .whitespaces).lowercased() == "application/json"
        else { throw Failure.unsupportedType }
        guard let raw = fields["content-length"], raw.allSatisfy(\.isNumber),
              let length = Int(raw), length > 0 else { throw Failure.badRequest }
        guard length <= Self.maximumBody else { throw Failure.tooLarge }
        return (String(auth[1]), fields["mcp-protocol-version"], length)
    }

    static func response(_ status: Int, body: Data?) -> Data {
        let reasons = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized",
                       403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
                       413: "Content Too Large", 415: "Unsupported Media Type", 429: "Too Many Requests",
                       431: "Request Header Fields Too Large", 503: "Service Unavailable"]
        let payload = status == 202 ? nil : body
        let line = reasons[status].map { "\(status) \($0)" } ?? "500 Internal Server Error"
        var headers = "HTTP/1.1 \(line)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        if status == 401 { headers += "WWW-Authenticate: Bearer\r\n" }
        if status == 405 { headers += "Allow: POST\r\n" }
        if payload != nil { headers += "Content-Type: application/json\r\n" }
        headers += "Content-Length: \(payload?.count ?? 0)\r\n\r\n"
        var bytes = Data(headers.utf8)
        if let payload { bytes.append(payload) }
        return bytes
    }
}
#endif
