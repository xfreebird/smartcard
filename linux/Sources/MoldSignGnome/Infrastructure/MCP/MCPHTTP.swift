import Foundation

struct MCPHTTP {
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
