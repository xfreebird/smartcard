import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

/// A single HTTP POST per TCP connection. The listener is independent of the
/// website bridge and never accepts a browser origin, a LAN peer or a proxy.
final class MCPListener {
    typealias Handler = (String, Data, String?) async -> (Int, Data?)
    private let source: DispatchSourceRead
    let port: UInt16

    init(port: UInt16 = 18481, handler: @escaping Handler) throws {
        #if os(Linux)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw POSIXError(.EMFILE) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        var reuse: Int32 = 1
        let ready = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 && fcntl(fd, F_SETFL, O_NONBLOCK) == 0 &&
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0 &&
                bind(fd, $0, length) == 0 && listen(fd, 16) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard ready else { close(fd); throw POSIXError(.EADDRINUSE) }
        self.port = UInt16(bigEndian: address.sin_port)
        let slots = DispatchSemaphore(value: 16)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "md.esemnbun.mcp"))
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [port = self.port] in
            let socket = accept(fd, nil, nil)
            guard socket >= 0 else { return }
            guard slots.wait(timeout: .now()) == .success else { close(socket); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let request: MCPHTTP.Request
                do {
                    request = try Self.readRequest(socket, port: port)
                } catch {
                    Self.respond(socket, ((error as? MCPHTTP.Failure)?.rawValue ?? 400, nil))
                    slots.signal()
                    return
                }
                Task {
                    let response = await handler(request.bearer, request.body, request.version)
                    DispatchQueue.global().async {
                        Self.respond(socket, response)
                        slots.signal()
                    }
                }
            }
        }
        source.resume()
    }

    deinit { source.cancel() }

    private static func readRequest(_ socket: Int32, port: UInt16) throws -> MCPHTTP.Request {
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        #if !os(Linux)
        var yes: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        #endif
        guard fcntl(socket, F_SETFD, FD_CLOEXEC) == 0, fcntl(socket, F_SETFL, 0) == 0,
              setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
              setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0
        else { throw MCPHTTP.Failure.badRequest }
        let deadline = ContinuousClock.now + .seconds(10)
        var parser = MCPHTTP(port: port)
        var chunk = [UInt8](repeating: 0, count: 8192)
        while ContinuousClock.now < deadline {
            let count = recv(socket, &chunk, chunk.count, 0)
            guard count > 0 else { break }
            if let request = try parser.append(Data(chunk.prefix(count))) { return request }
        }
        throw MCPHTTP.Failure.badRequest
    }

    private static func respond(_ socket: Int32, _ result: (Int, Data?)) {
        defer { close(socket) }
        #if os(Linux)
        let flags = Int32(MSG_NOSIGNAL)
        #else
        let flags: Int32 = 0
        #endif
        MCPHTTP.response(result.0, body: result.1).withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let sent = send(socket, base + offset, bytes.count - offset, flags)
                guard sent > 0 else { break }
                offset += sent
            }
        }
    }
}
