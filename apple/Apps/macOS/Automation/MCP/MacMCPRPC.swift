#if os(macOS)
import CoreFoundation
import Foundation

/// The only information a client can pass to the app. In particular, initialization,
/// client capabilities and request metadata never grant access to files or a card.
enum MacMCPCall: Equatable {
    case verifyPDF(String)
    case prepareSigning(String, stamp: MacMCPStamp? = nil)
    case getJob(UUID)
    case cancelJob(UUID)
}

/// One authenticated Streamable HTTP POST. The transport and app own authentication
/// and job lifetime respectively. There is no shared JSON-RPC session between clients.
@MainActor
enum MacMCPRPC {
    private typealias Object = [String: Any]
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    private enum Tool: String, CaseIterable {
        case verifyPDF = "verify_pdf"
        case prepareSigning = "prepare_signing"
        case getJob = "get_job"
        case cancelJob = "cancel_job"

        var takesFile: Bool { self == .verifyPDF || self == .prepareSigning }
        var argument: String { takesFile ? "filename" : "job_id" }

        var definition: Object {
            let description: String
            switch self {
            case .verifyPDF: description = "Check PDF signatures offline in eSemnBun."
            case .prepareSigning: description = "Request approval to sign one PDF in eSemnBun. Check get_job for the outcome. Never retry automatically."
            case .getJob: description = "Check a signing request using the job_id returned by prepare_signing."
            case .cancelJob: description = "Request cancellation. Check get_job until the outcome is final. A signature cannot be undone."
            }
            let input: Object = takesFile
                ? ["type": "string", "minLength": 5, "maxLength": 255,
                   "description": "PDF filename in the folder selected by the user. Omit the path and use a non-hidden file."]
                : ["type": "string", "format": "uuid"]
            var properties = [argument: input]
            if self == .prepareSigning { properties["stamp"] = MacMCPStamp.schema }
            let schema: Object = ["type": "object", "properties": properties,
                                  "required": [argument], "additionalProperties": false]
            return ["name": rawValue, "description": description, "inputSchema": schema,
                    "annotations": ["readOnlyHint": self == .verifyPDF || self == .getJob,
                                    "openWorldHint": self == .prepareSigning]]
        }
    }

    static func respond(body: Data, version: String?,
                        call: @escaping @MainActor (MacMCPCall) async -> [String: String]) async -> (Int, Data?) {
        // A missing header is permitted for initialization and older Streamable HTTP clients.
        if let version, !versions.contains(version) { return (400, nil) }

        func error(_ code: Int, _ message: String, id: Any? = nil) -> (Int, Data?) {
            var response: Object = ["jsonrpc": "2.0", "error": ["code": code, "message": message]]
            response["id"] = id
            return (id == nil ? 400 : 200, try? JSONSerialization.data(withJSONObject: response))
        }

        // JSONSerialization also accepts UTF-16 and UTF-32. MCP messages must be UTF-8.
        guard !body.contains(0), String(data: body, encoding: .utf8) != nil,
              let parsed = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else {
            return error(-32700, "Parse error")
        }
        guard let request = parsed as? Object, request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String, !method.isEmpty,
              Set(request.keys).isSubset(of: ["jsonrpc", "method", "id", "params"]) else {
            return error(-32600, "Invalid request")
        }
        // Includes notifications/initialized. Even an id-less tools/call has no side effects.
        guard let id = request["id"] else { return (202, nil) }
        guard validID(id) else { return error(-32600, "Invalid request ID") }

        func result(_ value: Object) -> (Int, Data?) {
            let response: Object = ["jsonrpc": "2.0", "id": id, "result": value]
            return (200, try? JSONSerialization.data(withJSONObject: response))
        }
        func toolResult(_ fields: [String: String]) -> (Int, Data?) {
            guard let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys) else {
                return error(-32603, "Internal error", id: id)
            }
            return result(["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
                           "isError": fields["error"] != nil])
        }
        func invalidParams() -> (Int, Data?) { error(-32602, "Invalid params", id: id) }

        guard var params = (request["params"] ?? Object()) as? Object else { return invalidParams() }
        if let meta = params.removeValue(forKey: "_meta"), !(meta is Object) { return invalidParams() }
        switch method {
        case "initialize":
            guard Set(params.keys) == ["protocolVersion", "clientInfo", "capabilities"],
                  let requested = params["protocolVersion"] as? String, !requested.isEmpty,
                  let info = params["clientInfo"] as? Object, info["name"] is String, info["version"] is String,
                  params["capabilities"] is Object else { return invalidParams() }
            return result(["protocolVersion": versions.contains(requested) ? requested : versions[0],
                           "capabilities": ["tools": Object()],
                           "serverInfo": ["name": "eSemnBun", "version": "1"]])
        case "ping":
            guard params.isEmpty else { return invalidParams() }
            return result([:])
        case "tools/list":
            guard params.isEmpty else { return invalidParams() }
            return result(["tools": Tool.allCases.map(\.definition)])
        case "tools/call":
            guard Set(params.keys) == ["name", "arguments"], let name = params["name"] as? String,
                  let tool = Tool(rawValue: name), let arguments = params["arguments"] as? Object else {
                return invalidParams()
            }
            let allowed = tool == .prepareSigning ? ["filename", "stamp"] : [tool.argument]
            guard Set(arguments.keys).isSubset(of: allowed), let value = arguments[tool.argument] as? String else {
                return toolResult(["error": tool == .prepareSigning
                    ? "Provide the filename string and optionally a stamp object."
                    : "Provide only the required \(tool.argument) string."])
            }
            let operation: MacMCPCall
            if tool.takesFile {
                guard MacMCPFolder.isPDFName(value) else {
                    return toolResult(["error": "Provide a PDF filename without a path."])
                }
                if let raw = arguments["stamp"] {
                    guard let fields = raw as? Object, let stamp = MacMCPStamp(fields) else {
                        return toolResult(["error": "Check stamp pages, positions and widths."])
                    }
                    operation = .prepareSigning(value, stamp: stamp)
                } else {
                    operation = tool == .verifyPDF ? .verifyPDF(value) : .prepareSigning(value)
                }
            } else {
                guard value.utf8.count == 36, let id = UUID(uuidString: value) else {
                    return toolResult(["error": "Provide a job_id returned by prepare_signing."])
                }
                operation = tool == .getJob ? .getJob(id) : .cancelJob(id)
            }
            return toolResult(await call(operation))
        default:
            return error(-32601, "Method not found", id: id)
        }
    }

    private static func validID(_ id: Any) -> Bool {
        if let string = id as? String { return string.utf8.count <= 128 }
        guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number is Int
    }
}
#endif
