#if os(macOS)
import XCTest
@testable import MacMCPKit

@MainActor
final class RPCTests: XCTestCase {
    private typealias Object = [String: Any]
    private var calls: [MacMCPCall] = []
    private var reply = ["status": "valid"]

    private func post(_ body: Data, version: String? = nil) async -> (Int, Data?) {
        await MacMCPRPC.respond(body: body, version: version) { operation in
            self.calls.append(operation)
            return self.reply
        }
    }

    private func request(_ method: String, _ params: Any? = nil, version: String? = nil) async throws -> Object {
        var request: Object = ["jsonrpc": "2.0", "id": "request-1", "method": method]
        request["params"] = params
        let (status, data) = await post(try JSONSerialization.data(withJSONObject: request), version: version)
        XCTAssertEqual(status, 200)
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? Object)
        XCTAssertEqual(response["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(response["id"] as? String, "request-1")
        return response
    }

    private func tool(_ name: String, _ arguments: Object, fails: Bool = false) async throws -> [String: String] {
        let params: Object = ["name": name, "arguments": arguments, "_meta": ["progressToken": 4]]
        let response = try await request("tools/call", params, version: "2025-11-25")
        XCTAssertEqual(Set(response.keys), ["jsonrpc", "id", "result"])
        let result = try XCTUnwrap(response["result"] as? Object)
        XCTAssertEqual(Set(result.keys), ["content", "isError"])
        XCTAssertEqual(result["isError"] as? Bool, fails)
        let content = try XCTUnwrap(result["content"] as? [[String: String]])
        let text = try XCTUnwrap(content.first?["text"])
        XCTAssertEqual(content, [["type": "text", "text": text]])
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
        XCTAssertEqual(fields["error"] != nil, fails)
        return fields
    }

    func testVersionNegotiationIsIndependentForEveryClient() async throws {
        for version in ["2025-03-26", "2025-06-18", "2025-11-25", "future"] {
            let params: Object = [
                "protocolVersion": version, "capabilities": ["roots": ["listChanged": true]],
                "clientInfo": ["name": "test", "version": "1.0"]
            ]
            let response = try await request("initialize", params)
            let result = try XCTUnwrap(response["result"] as? Object)
            XCTAssertEqual(result["protocolVersion"] as? String, version == "future" ? "2025-11-25" : version)
            XCTAssertEqual((result["serverInfo"] as? Object)?["name"] as? String, "eSemnBun")
            let instructions = try XCTUnwrap(result["instructions"] as? String)
            for term in ["get_pdf_folder", "verify_pdf", "input_sha256", "expected_sha256", "prepare_signing_batch", "get_job", "output_sha256", "output_path"] {
                XCTAssertTrue(instructions.contains(term))
            }
            let capabilities = try XCTUnwrap(result["capabilities"] as? Object)
            XCTAssertEqual(Array(capabilities.keys), ["tools"])
            if version != "future" {
                let pong = try await request("ping", version: version)
                XCTAssertEqual((pong["result"] as? Object)?.count, 0)
            }
        }
        let (status, _) = await post(Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8), version: "future")
        XCTAssertEqual(status, 400)
        XCTAssertTrue(calls.isEmpty)
    }

    func testNotificationsNeverDispatch() async throws {
        for notification in [
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"prepare_signing","arguments":{"filename":"a.pdf"}}}"#
        ] {
            let (status, body) = await post(Data(notification.utf8))
            XCTAssertEqual(status, 202)
            XCTAssertNil(body)
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testOnlySixToolsWithClosedSchemas() async throws {
        let response = try await request("tools/list", ["_meta": Object()])
        let listing = String(decoding: try JSONSerialization.data(withJSONObject: response, options: .withoutEscapingSlashes),
                             as: UTF8.self).lowercased()
        for term in ["pin", "phone", "reader", "card", "device", "hardware", "method", "source", "bluetooth",
                     "nfc", "usb", "pc/sc", "provider", "credential", "keychain", "biometric", "touch id"] {
            XCTAssertFalse(listing.contains(term), "Tool discovery mentions \(term)")
        }
        let tools = try XCTUnwrap((response["result"] as? Object)?["tools"] as? [Object])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["get_pdf_folder", "verify_pdf", "prepare_signing",
                                                                "prepare_signing_batch", "get_job", "cancel_job"])
        for tool in tools {
            let name = try XCTUnwrap(tool["name"] as? String)
            // Verification describes public information in an existing PDF.
            // Neither the signing tools nor any input schema may select an identity.
            var restricted = tool
            if name == "verify_pdf" {
                let description = try XCTUnwrap(restricted.removeValue(forKey: "description") as? String).lowercased()
                for term in ["offline", "certificate", "signer", "revocation"] {
                    XCTAssertTrue(description.contains(term), "Verification should explain \(term)")
                }
            }
            let definition = String(decoding: try JSONSerialization.data(withJSONObject: restricted), as: UTF8.self)
            for term in ["certificate", "signer"] {
                XCTAssertFalse(definition.lowercased().contains(term), "\(name) exposes \(term)")
            }
            let argument = name.hasSuffix("_job") ? "job_id" : "filename"
            let schema = try XCTUnwrap(tool["inputSchema"] as? Object)
            XCTAssertEqual(schema["type"] as? String, "object")
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
            let properties = try XCTUnwrap(schema["properties"] as? [String: Object])
            switch name {
            case "get_pdf_folder":
                XCTAssertEqual(schema["required"] as? [String], [])
                XCTAssertTrue(properties.isEmpty)
                XCTAssertEqual((tool["annotations"] as? Object)?["readOnlyHint"] as? Bool, true)
                continue
            case "get_job":
                XCTAssertEqual(schema["required"] as? [String], ["job_id"])
                XCTAssertEqual(Set(properties.keys), ["job_id", "wait_seconds"])
                XCTAssertEqual(properties["job_id"]?["type"] as? String, "string")
                let wait = try XCTUnwrap(properties["wait_seconds"])
                XCTAssertEqual(wait["type"] as? String, "integer")
                XCTAssertEqual(wait["minimum"] as? Int, 0)
                XCTAssertEqual(wait["maximum"] as? Int, 15)
                XCTAssertEqual(wait["default"] as? Int, 15)
                continue
            case "prepare_signing_batch":
                XCTAssertEqual(schema["required"] as? [String], ["documents"])
                XCTAssertEqual(Set(properties.keys), ["documents"])
                let array = try XCTUnwrap(properties["documents"])
                XCTAssertEqual(array["minItems"] as? Int, 2)
                XCTAssertEqual(array["maxItems"] as? Int, 10)
                XCTAssertEqual(array["items"] as? NSDictionary, tools[2]["inputSchema"] as? NSDictionary)
                continue
            default: break
            }
            XCTAssertEqual(schema["required"] as? [String], [argument])
            XCTAssertEqual(Set(properties.keys), name == "prepare_signing" ? [argument, "stamp", "expected_sha256"] : [argument])
            XCTAssertEqual(properties[argument]?["type"] as? String, "string")
            if name == "prepare_signing" {
                let stamp = try XCTUnwrap(properties["stamp"])
                XCTAssertEqual(stamp["additionalProperties"] as? Bool, false)
                let fields = try XCTUnwrap(stamp["properties"] as? [String: Object])
                XCTAssertEqual(Set(fields.keys), ["pages", "x", "y", "width", "placements"])
                XCTAssertEqual(fields["pages"]?["default"] as? String, "last")
                let entry = try XCTUnwrap(fields["placements"]?["items"] as? Object)
                XCTAssertEqual(entry["additionalProperties"] as? Bool, false)
                XCTAssertEqual(entry["required"] as? [String], ["page", "x", "y", "width"])
            }
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testOnlyValidatedInputReachesTheAppAndErrorsAreToolResults() async throws {
        let file = "Cerere semnată.PDF"
        let id = UUID()
        reply = ["status": "invalid"]
        let verification = try await tool("verify_pdf", ["filename": file])
        XCTAssertEqual(verification, reply)
        reply = ["job_id": id.uuidString, "state": "pending"]
        let signing = try await tool("prepare_signing", ["filename": file])
        XCTAssertEqual(signing["job_id"], id.uuidString)
        XCTAssertEqual(signing["state"], "pending")
        XCTAssertTrue(try XCTUnwrap(signing["next_step"]).contains("get_job"))
        reply = ["job_id": id.uuidString, "state": "completed"]
        _ = try await tool("get_job", ["job_id": id.uuidString.lowercased()])
        reply = ["error": "job_expired"]
        let cancelled = try await tool("cancel_job", ["job_id": id.uuidString], fails: true)
        XCTAssertEqual(cancelled, reply)
        XCTAssertEqual(calls, [.verifyPDF(file), .prepareSigning(file), .getJob(id), .cancelJob(id)])
    }

    func testOnlyGetJobAcceptsAnIntegerWaitWithinBounds() async throws {
        let id = UUID()
        reply = ["job_id": id.uuidString, "state": "completed"]
        for value in [0, 1, 15] {
            let status = try await tool("get_job", ["job_id": id.uuidString, "wait_seconds": value])
            XCTAssertEqual(status, reply)
        }
        reply = ["job_id": id.uuidString, "state": "pending"]
        let immediate = try await tool("get_job", ["job_id": id.uuidString, "wait_seconds": 0])
        XCTAssertEqual(immediate["state"], "pending")
        XCTAssertTrue(try XCTUnwrap(immediate["next_step"]).contains("get_job"))
        for value in [false, true, "0", "15", -1, 16, 0.5, 14.9, NSNull(), [], Object()] as [Any] {
            _ = try await tool("get_job", ["job_id": id.uuidString, "wait_seconds": value], fails: true)
        }
        _ = try await tool("get_job", ["wait_seconds": 1], fails: true)
        _ = try await tool("cancel_job", ["job_id": id.uuidString, "wait_seconds": 0], fails: true)
        _ = try await tool("get_pdf_folder", ["wait_seconds": 0], fails: true)
        for toolName in ["prepare_signing", "verify_pdf"] {
            _ = try await tool(toolName, ["filename": "a.pdf", "wait_seconds": 0], fails: true)
        }
        let docs = [["filename": "a.pdf"], ["filename": "b.pdf"]]
        _ = try await tool("prepare_signing_batch", ["documents": docs, "wait_seconds": 0], fails: true)
        XCTAssertEqual(calls, Array(repeating: .getJob(id), count: 4))
    }

    func testInvalidInputsNeverDispatchOrEchoValues() async throws {
        for name in ["verify_pdf", "prepare_signing"] {
            for filename in ["/private/a.pdf", "../a.pdf", "folder/a.pdf", "C:\\a.pdf", "file:a.pdf",
                             "file\0.pdf", "a\n.pdf", ".hidden.pdf", "other.xml", String(repeating: "x", count: 252) + ".pdf"] {
                let fields = try await tool(name, ["filename": filename], fails: true)
                XCTAssertFalse(fields.values.joined().contains(filename))
            }
            _ = try await tool(name, [:], fails: true)
            _ = try await tool(name, ["filename": 7], fails: true)
        }
        for name in ["get_job", "cancel_job"] {
            _ = try await tool(name, ["job_id": "invalid"], fails: true)
            _ = try await tool(name, ["job_id": UUID().uuidString, "output": "file.pdf"], fails: true)
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testNoToolAcceptsOrEchoesSigningMethodOrIdentityArguments() async throws {
        let id = UUID().uuidString
        for name in ["verify_pdf", "prepare_signing", "get_job", "cancel_job"] {
            let argument = name.hasSuffix("_job") ? "job_id" : "filename"
            let value = argument == "job_id" ? id : "a.pdf"
            for key in ["method", "signing_method", "source", "phone", "reader", "device", "pin", "certificate",
                        "card", "signer", "nfc", "bluetooth", "saved_pin"] {
                let extra = try await tool(name, [argument: value, key: "PRIVATE-\(key)-FIXTURE"], fails: true)
                XCTAssertEqual(extra, ["error": name == "prepare_signing"
                    ? "Provide the filename string and optionally a stamp object and expected_sha256."
                    : "Provide only the required \(argument) string."])
            }
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testOnlyPrepareSigningTakesAnOptionalStamp() async throws {
        let file = "review.pdf"
        let suggested: Object = ["pages": "1,3-5", "x": 0.2, "width": 0.35,
                                 "placements": [["page": 3, "x": 0, "y": 0.5, "width": 0.7]]]
        for value in [Object(), suggested] {
            _ = try await tool("prepare_signing", ["filename": file, "stamp": value])
            let stamp = try XCTUnwrap(MacMCPStamp(value))
            XCTAssertEqual(calls.last, .prepareSigning(file, stamp: stamp))
        }
        for name in ["verify_pdf", "get_job", "cancel_job"] {
            var fields: Object = name == "verify_pdf" ? ["filename": file] : ["job_id": UUID().uuidString]
            fields["stamp"] = suggested
            _ = try await tool(name, fields, fails: true)
        }
        let invalid: [Any] = [false, NSNull(), "all", [], ["pages": "1,1"], ["x": false], ["width": 0.01],
                              ["pin": "PRIVATE"], ["placements": [["page": 1, "x": 0, "y": 0, "width": 1, "path": "PRIVATE"] as Object]]]
        for stamp in invalid {
            let fields = try await tool("prepare_signing", ["filename": file, "stamp": stamp], fails: true)
            XCTAssertEqual(fields, ["error": "Check stamp pages, positions and widths."])
        }
        XCTAssertEqual(calls.count, 2)
    }

    func testFolderDiscoveryAndBatchValidateBeforeDispatch() async throws {
        _ = try await request("tools/call", ["name": "get_pdf_folder"])
        _ = try await tool("get_pdf_folder", [:])
        _ = try await tool("get_pdf_folder", ["path": "/private"], fails: true)
        let hash = String(repeating: "A0", count: 32)
        let a = ["filename": "a.pdf", "expected_sha256": hash]
        let b: Object = ["filename": "b.pdf", "stamp": ["pages": "last"]]
        _ = try await tool("prepare_signing_batch", ["documents": [a as Object, b]])
        let suggestion = try XCTUnwrap(MacMCPStamp(["pages": "last"]))
        XCTAssertEqual(calls, [.getPDFFolder, .getPDFFolder, .prepareSigningBatch([
            .init(filename: "a.pdf", expectedSHA256: hash.lowercased()), .init(filename: "b.pdf", stamp: suggestion)])])
        let badLists: [Any] = [[], [a], [a, a], [a, ["filename": "a.pdf"]], [a, ["filename": "A.PDF"]], [a, ["filename": "../b.pdf"]],
                               [a, ["filename": "b.pdf", "output_path": "/private"]], [a, false],
                               (0...10).map { ["filename": "item-\($0).pdf"] }]
        for list in badLists {
            _ = try await tool("prepare_signing_batch", ["documents": list], fails: true)
        }
        _ = try await tool("prepare_signing_batch", ["documents": [a as Object, b], "approve": true], fails: true)
        for invalid in [true, NSNull(), "abc", hash + "1", String(repeating: "z", count: 64)] as [Any] {
            let bad: Object = ["filename": "x.pdf", "expected_sha256": invalid]
            _ = try await tool("prepare_signing", bad, fails: true)
            _ = try await tool("prepare_signing_batch", ["documents": [a as Object, bad]], fails: true)
        }
        XCTAssertEqual(calls.count, 3)
    }

    func testMalformedEnvelopeAndBatch() async throws {
        for (json, code) in [
            ("{", -32700), ("null", -32600), (#"[{"jsonrpc":"2.0","method":"ping","id":1}]"#, -32600),
            (#"{"jsonrpc":"1.0","id":1,"method":"ping"}"#, -32600),
            (#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#, -32600),
            (#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#, -32600),
            (#"{"jsonrpc":"2.0","id":1.5,"method":"ping"}"#, -32600),
            (#"{"jsonrpc":"2.0","id":1,"method":"ping","extra":0}"#, -32600)
        ] {
            let (status, data) = await post(Data(json.utf8))
            XCTAssertEqual(status, 400)
            let response = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? Object)
            XCTAssertEqual((response["error"] as? Object)?["code"] as? Int, code)
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testProtocolErrorsAndIntegerID() async throws {
        let (status, data) = await post(Data(#"{"jsonrpc":"2.0","id":0,"method":"unknown"}"#.utf8))
        XCTAssertEqual(status, 200)
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? Object)
        XCTAssertEqual(response["id"] as? Int, 0)
        XCTAssertEqual((response["error"] as? Object)?["code"] as? Int, -32601)
        let invalid: [(String, Object)] = [
            ("initialize", ["protocolVersion": "2025-11-25"]), ("tools/list", ["_meta": false]),
            ("tools/call", ["name": "sign_document", "arguments": Object()]),
            ("tools/call", ["name": "verify_pdf", "arguments": ["filename": "a.pdf"], "pin": "forbidden"]),
            ("tools/call", ["name": "verify_pdf", "arguments": NSNull()])
        ]
        for (method, params) in invalid {
            let response = try await request(method, params)
            XCTAssertEqual((response["error"] as? Object)?["code"] as? Int, -32602)
        }
        let malformed = try await request("ping", [1])
        XCTAssertEqual((malformed["error"] as? Object)?["code"] as? Int, -32602)
        XCTAssertTrue(calls.isEmpty)
    }
}
#endif
