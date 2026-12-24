#if os(macOS)
import Network
import CoreGraphics
import CryptoKit
import XCTest
@testable import MacMCPKit

@MainActor
final class JobTests: XCTestCase {
    private typealias Fields = [String: String]
    private let original = Data("%PDF-1.7\nsynthetic original\n%%EOF\n".utf8)
    private let file = ["filename": "review.pdf"]
    private let pendingStep = "Call get_job now with this job_id. It waits up to 15 seconds and returns early when ready. " +
        "If pending, call get_job again immediately. Do not sleep or submit signing again."
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var directory: URL { root.appendingPathComponent("Approved PDFs", isDirectory: true) }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02X", $0) }.joined()
    }

    // Decode as a client would. JSONDecoder distinguishes booleans from JSON 0/1.
    private struct Verification: Decodable {
        struct Signature: Decodable {
            let index: Int
            let kind, status: String
            let contentIntact, signatureValid, chainTrusted: Bool
        }
        let status, signatureCount, mode: String
        let revocationChecked, timestampSignatureChecked: Bool
        let signatures: [Signature]
        let signaturesTruncated: Bool?
    }

    private func verification(_ fields: [String: Any], pdf: Data) throws -> Verification {
        XCTAssertEqual(fields["input_sha256"] as? String, digest(pdf))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(Verification.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(result.mode, "offline")
        XCTAssertFalse(result.revocationChecked)
        XCTAssertFalse(result.timestampSignatureChecked)
        return result
    }

    // Receiving a cancellation and acknowledging it are separate events on the phone.
    @MainActor
    private final class Review {
        let presented = XCTestExpectation(description: "Review presented")
        let withdrawn = XCTestExpectation(description: "Cancellation requested")
        var job: MacMCPJob?
        var bytes: Data?
        var batch: [MacMCPDocument] = []
        var failAt: Int?
        var cancellations = 0
        private var reply: CheckedContinuation<Data, Error>?

        func sign(_ job: MacMCPJob, _ bytes: Data) async throws -> Data {
            guard self.job == nil else {
                XCTFail("Unexpected second approval prompt")
                throw CancellationError()
            }
            self.job = job
            self.bytes = bytes
            job.cancelReview = { [weak self] in
                self?.cancellations += 1
                self?.withdrawn.fulfill()
            }
            return try await withCheckedThrowingContinuation {
                reply = $0
                presented.fulfill()
            }
        }

        func finish(_ result: Result<Data, Error> = .failure(CancellationError())) {
            reply?.resume(with: result)
            reply = nil
        }

        func signBatch(_ job: MacMCPJob, _ documents: [MacMCPDocument],
                       _ save: @escaping @MainActor (Int, Data) async throws -> Void) async throws {
            batch = documents
            // One decision supplies a synthetic signature for the entire list.
            let suffix = try await sign(job, Data())
            job.signingStarted()
            for (index, document) in documents.enumerated() {
                if index == failAt { throw NSError(domain: "Private signer failure", code: 1) }
                try await save(index, document.bytes + suffix)
            }
        }
    }

    @MainActor
    private struct Session {
        let jobs: MacMCPJobs
        let review: Review
        let owner: (MacMCPClient, String)
        let other: (MacMCPClient, String)

        func post(_ tool: String, _ arguments: [String: Any], token: String? = nil) async throws -> (Int, Data?) {
            let params: [String: Any] = ["name": tool, "arguments": arguments]
            let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params]
            let body = try JSONSerialization.data(withJSONObject: request)
            return await jobs.respond(token: token ?? owner.1, body: body, version: "2025-11-25")
        }

        func call(_ tool: String, _ arguments: [String: Any], token: String? = nil) async throws -> Fields {
            let result = try await object(tool, arguments, token: token)
            return try XCTUnwrap(result as? Fields)
        }

        func object(_ tool: String, _ arguments: [String: Any], token: String? = nil) async throws -> [String: Any] {
            let (status, body) = try await post(tool, arguments, token: token)
            XCTAssertEqual(status, 200)
            let response = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(body)) as? [String: Any])
            XCTAssertEqual(Set(response.keys), ["id", "jsonrpc", "result"])
            XCTAssertEqual(response["id"] as? Int, 1)
            XCTAssertEqual(response["jsonrpc"] as? String, "2.0")
            let result = try XCTUnwrap(response["result"] as? [String: Any])
            XCTAssertEqual(Set(result.keys), ["content", "isError"])
            let content = try XCTUnwrap(result["content"] as? [Fields])
            let text = try XCTUnwrap(content.first?["text"])
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            XCTAssertEqual(content, [["type": "text", "text": text]])
            XCTAssertEqual(result["isError"] as? Bool, fields["error"] != nil)
            return fields
        }

        func waitForResult(_ state: String, id: String) async throws -> [String: Any] {
            let result = try await object("get_job", ["job_id": id])
            XCTAssertEqual(result["state"] as? String, state)
            return result
        }

        func waitForState(_ state: String, id: String) async throws -> Fields {
            let result = try await waitForResult(state, id: id)
            return try XCTUnwrap(result as? Fields)
        }
    }

    private func session(timeout: Duration = .seconds(300)) throws -> Session {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let review = Review()
        let url = root
        addTeardownBlock {
            await review.finish()
            try FileManager.default.removeItem(at: url)
        }
        try original.write(to: directory.appendingPathComponent("review.pdf"))
        let folder = try MacMCPFolder(bookmark: MacMCPFolder.select(url: directory))
        // A display name grants no rights over another client's jobs.
        let owner = try MacMCPClient.issue(name: "Editor")
        let other = try MacMCPClient.issue(name: "Editor")
        let jobs = MacMCPJobs(folder: folder, clients: [owner.0, other.0], timeout: timeout,
                              signBatch: review.signBatch, sign: review.sign)
        return Session(jobs: jobs, review: review, owner: owner, other: other)
    }

    private func pending(_ id: String) -> Fields {
        ["job_id": id, "state": "pending", "input_sha256": digest(original), "next_step": pendingStep]
    }

    private func prepare(_ session: Session) async throws -> String {
        let fields = try await session.call("prepare_signing", file)
        let id = try XCTUnwrap(fields["job_id"])
        XCTAssertEqual(fields, pending(id))
        await fulfillment(of: [session.review.presented], timeout: 5)
        let job = try XCTUnwrap(session.review.job)
        XCTAssertEqual(job.state, "awaiting_user")
        XCTAssertEqual(job.id.uuidString, id)
        XCTAssertEqual(job.client.id, session.owner.0.id)
        XCTAssertEqual(job.filename, "review.pdf")
        XCTAssertNil(job.stamp)
        return id
    }

    private func checkPath(_ value: String?, matches location: URL) throws {
        let path = try XCTUnwrap(value)
        XCTAssertTrue(path.hasPrefix("/"))
        XCTAssertEqual(URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
                       location.resolvingSymlinksInPath().path)
    }

    private func checkRecovery(_ fields: Fields, code: String) throws {
        XCTAssertEqual(Set(fields.keys), ["error", "next_step"])
        XCTAssertEqual(fields["error"], code)
        let hint = try XCTUnwrap(fields["next_step"])
        XCTAssertFalse(hint.isEmpty)
        XCTAssertFalse(hint.contains(directory.path))
        if code == "PDF_UNAVAILABLE" { XCTAssertTrue(hint.contains("get_pdf_folder")) }
    }

    func testLoopbackAttachmentBatchHandsBackTheExactFilesFromOneApproval() async throws {
        let s = try session()
        let listener = MacMCPListener(testingPort: .any)
        defer { listener.stop() }
        let ready = expectation(description: "Test listener bound to loopback")
        let suffix = Data("synthetic output".utf8)
        try listener.start(onState: { running in
            XCTAssertTrue(running)
            ready.fulfill()
        }, handler: { token, data, version in
            // Approve on the UI actor only after the client's first status request arrives.
            // A blocking wait would prevent this task running before the HTTP deadline.
            if let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let params = message["params"] as? [String: Any], params["name"] as? String == "get_job" {
                Task { @MainActor in
                    try await Task.sleep(for: .milliseconds(100))
                    s.review.finish(.success(suffix))
                }
            }
            return await s.jobs.respond(token: token, body: data, version: version)
        })
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.boundPort)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.connectionProxyDictionary = [:]
        config.urlCredentialStorage = nil
        let http = URLSession(configuration: config)
        defer { http.invalidateAndCancel() }
        func send(_ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/mcp")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(s.owner.1)", forHTTPHeaderField: "Authorization")
            let params: [String: Any] = ["name": name, "arguments": arguments]
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params])
            let (data, response) = try await http.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let result = try XCTUnwrap(envelope["result"] as? [String: Any])
            let text = try XCTUnwrap((result["content"] as? [Fields])?.first?["text"])
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }

        let discovery = try await send("get_pdf_folder", [:])
        let folder = URL(fileURLWithPath: try XCTUnwrap(discovery["folder_path"] as? String), isDirectory: true)
        try checkPath(folder.path, matches: directory)
        let attachments = try [pdf(pages: 1), pdf(pages: 2)]
        let documents: [Fields] = try attachments.enumerated().map { index, data in
            let name = "Cerere \(index) (test).pdf"
            try data.write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
            return ["filename": name, "expected_sha256": digest(data)]
        }
        for (document, attachment) in zip(documents, attachments) {
            let report = try await send("verify_pdf", ["filename": try XCTUnwrap(document["filename"])])
            let checked = try verification(report, pdf: attachment)
            XCTAssertEqual(checked.status, "no_recognized_signature")
            XCTAssertEqual(checked.signatureCount, "0")
            XCTAssertTrue(checked.signatures.isEmpty)
        }
        let response = try await send("prepare_signing_batch", ["documents": documents])
        let id = try XCTUnwrap(response["job_id"] as? String)
        XCTAssertEqual(response["next_step"] as? String, pendingStep)
        await fulfillment(of: [s.review.presented], timeout: 5)
        XCTAssertEqual(s.review.batch.map(\.bytes), attachments)
        let receipt = try await send("get_job", ["job_id": id])
        XCTAssertEqual(receipt["state"] as? String, "completed")
        let outputs = try XCTUnwrap(receipt["documents"] as? [Fields])
        XCTAssertEqual(outputs.count, 2)
        for (original, item) in zip(attachments, outputs) {
            let path = try XCTUnwrap(item["output_path"])
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            XCTAssertEqual(data, original + suffix)
            XCTAssertEqual(digest(data), item["output_sha256"])
        }
    }

    func testExistingClientsCanDiscoverTheSelectedFolderUntilRevoked() async throws {
        let session = try session()
        // Simulate reloading a previously issued client's saved record without issuing a new token.
        let record = try JSONEncoder().encode(session.owner.0)
        let existing = try JSONDecoder().decode(MacMCPClient.self, from: record)
        session.jobs.updateClients([existing, session.other.0])
        for token in [session.owner.1, session.other.1] {
            let result = try await session.call("get_pdf_folder", [:], token: token)
            XCTAssertEqual(Set(result.keys), ["folder_path", "max_pdf_bytes", "next_step"])
            try checkPath(result["folder_path"], matches: directory)
            XCTAssertEqual(result["max_pdf_bytes"], "33554432")
            XCTAssertFalse(try XCTUnwrap(result["next_step"]).isEmpty)
        }
        session.jobs.updateClients([session.other.0])
        for token in [session.owner.1, "invalid"] {
            let (status, body) = try await session.post("get_pdf_folder", [:], token: token)
            XCTAssertEqual(status, 401)
            XCTAssertNil(body)
        }
        XCTAssertNil(session.review.job)
    }

    func testDiscoveryDoesNotAdvertiseAMovedFolderOrItsReplacement() async throws {
        let session = try session()
        let manager = FileManager.default
        let moved = root.appendingPathComponent("Moved")
        try manager.moveItem(at: directory, to: moved)
        let missing = try await session.call("get_pdf_folder", [:])
        try checkRecovery(missing, code: "FOLDER_UNAVAILABLE")
        XCTAssertFalse(try XCTUnwrap(missing["next_step"]).contains(moved.path))
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let replaced = try await session.call("get_pdf_folder", [:])
        try checkRecovery(replaced, code: "FOLDER_UNAVAILABLE")
        XCTAssertFalse(try XCTUnwrap(replaced["next_step"]).contains(moved.path))
        XCTAssertNil(session.review.job)
    }

    func testAttachmentMismatchNeverPromptsAndCorrectedFileCanBeSubmittedImmediately() async throws {
        let session = try session()
        let attachment = Data("%PDF-1.7\nattachment\n%%EOF\n".utf8)
        let expected = digest(attachment)
        let arguments = ["filename": "review.pdf", "expected_sha256": expected]
        let mismatch = try await session.call("prepare_signing", arguments)
        try checkRecovery(mismatch, code: "PDF_MISMATCH")
        XCTAssertNil(session.review.job)
        let url = directory.appendingPathComponent("review.pdf")
        XCTAssertEqual(try Data(contentsOf: url), original)
        try attachment.write(to: url, options: .atomic)
        let result = try await session.call("prepare_signing", arguments)
        XCTAssertEqual(result["state"], "pending")
        XCTAssertEqual(result["input_sha256"], expected)
        await fulfillment(of: [session.review.presented], timeout: 5)
        XCTAssertEqual(session.review.bytes, attachment)
        XCTAssertNil(session.review.job?.stamp)
        session.review.finish()
    }

    private func pdf(pages: Int) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 300, height: 600)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 4, y: 4, width: 12, height: 12))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    func testStampResolvesAgainstTheReviewedBytesAndIsPrivate() async throws {
        let session = try session()
        let original = try pdf(pages: 2)
        let url = directory.appendingPathComponent("review.pdf")
        try original.write(to: url)
        let invalid = try await session.call("prepare_signing", ["filename": "review.pdf", "stamp": ["pages": "3"]])
        XCTAssertEqual(invalid, ["error": "INVALID_STAMP"])
        XCTAssertNil(session.review.job)
        let stamp: [String: Any] = ["pages": "1-2", "x": 0.15,
                                    "placements": [["page": 2, "x": 0.41, "y": 0.12, "width": 0.33]]]
        let fields = try await session.call("prepare_signing", ["filename": "review.pdf", "stamp": stamp,
                                                                "expected_sha256": digest(original).lowercased()])
        let id = try XCTUnwrap(fields["job_id"])
        XCTAssertEqual(fields, ["job_id": id, "state": "pending", "input_sha256": digest(original),
                                "next_step": pendingStep])
        try self.original.write(to: url)
        await fulfillment(of: [session.review.presented], timeout: 5)
        XCTAssertEqual(session.review.bytes, original)
        let appearance = try XCTUnwrap(session.review.job?.stamp)
        XCTAssertEqual(appearance.documentSHA256, digest(original))
        XCTAssertEqual(appearance.stampedPages(pageCount: 2), [0, 1])
        XCTAssertEqual(appearance.place(on: 0).x, 0.15)
        XCTAssertEqual(appearance.place(on: 1).x, 0.41)
        XCTAssertTrue(appearance.preservesArtworkAspectRatio)
        session.review.finish()
        let cancelled = try await session.waitForState("cancelled", id: id)
        XCTAssertEqual(cancelled, ["job_id": id, "state": "cancelled", "input_sha256": digest(original)])
        XCTAssertEqual(try Data(contentsOf: url), self.original)
    }

    func testBatchPreflightsLaterDocumentsBeforePromptingForAnyOfThem() async throws {
        let s = try session()
        let original = try pdf(pages: 2)
        try original.write(to: directory.appendingPathComponent("review.pdf"))
        try pdf(pages: 1).write(to: directory.appendingPathComponent("annex.pdf"))
        let cases: [([String: Any], String)] = [
            (["filename": "missing.pdf"], "PDF_UNAVAILABLE"),
            (["filename": "annex.pdf", "expected_sha256": digest(original)], "PDF_MISMATCH"),
            (["filename": "annex.pdf", "stamp": ["pages": "2"]], "INVALID_STAMP")
        ]
        for (last, code) in cases {
            let result = try await s.object("prepare_signing_batch", ["documents": [file, last]])
            XCTAssertEqual(result["error"] as? String, code)
            XCTAssertNil(result["job_id"])
            XCTAssertNil(s.review.job)
        }
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)),
                       ["annex.pdf", "review.pdf"])
    }

    func testBatchRejectsCombinedInputOneByteOverLimitBeforeReview() async throws {
        let s = try session()
        let original = try pdf(pages: 2)
        try original.write(to: directory.appendingPathComponent("review.pdf"))
        let names = ["review.pdf", "other.pdf"]
        for (index, name) in names.enumerated() {
            let url = directory.appendingPathComponent(name)
            try original.write(to: url)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(16 * 1024 * 1024 + index))
        }
        let result = try await s.object("prepare_signing_batch", ["documents": names.map { ["filename": $0] }])
        XCTAssertNotNil(result["error"])
        XCTAssertNil(result["job_id"])
        XCTAssertNil(s.review.job)
    }

    func testOneBatchReviewRetainsOrderStampsAndImmutableBytesUntilAllOutputsAreSaved() async throws {
        let s = try session()
        let names = ["review.pdf", "annex.pdf"]
        let inputs = try [pdf(pages: 2), pdf(pages: 1)]
        let hashes = inputs.map(digest)
        let documents: [[String: Any]] = [
            ["filename": names[0], "expected_sha256": hashes[0].lowercased(), "stamp": ["pages": "last", "x": 0.12]],
            ["filename": names[1], "expected_sha256": hashes[1], "stamp": ["pages": "1", "x": 0.32]]
        ]
        for index in inputs.indices { try inputs[index].write(to: directory.appendingPathComponent(names[index])) }
        let pending = try await s.object("prepare_signing_batch", ["documents": documents])
        let id = try XCTUnwrap(pending["job_id"] as? String)
        XCTAssertEqual(pending["state"] as? String, "pending")
        XCTAssertNil(pending["input_sha256"])
        let summary = names.indices.map { ["filename": names[$0], "input_sha256": hashes[$0]] }
        XCTAssertEqual(pending["documents"] as? [Fields], summary)
        try original.write(to: directory.appendingPathComponent(names[0]), options: .atomic)
        await fulfillment(of: [s.review.presented], timeout: 5)
        XCTAssertEqual(s.review.job?.id.uuidString, id)
        XCTAssertEqual(s.review.batch.map(\.filename), names)
        XCTAssertEqual(s.review.batch.map(\.bytes), inputs)
        XCTAssertEqual(s.review.batch.map(\.hash), hashes)
        XCTAssertEqual(s.review.batch.compactMap { $0.stamp?.documentSHA256 }, hashes)
        XCTAssertEqual(s.review.batch.first?.stamp?.stampedPages(pageCount: 2), [1])
        XCTAssertEqual(s.review.batch.last?.stamp?.stampedPages(pageCount: 1), [0])
        XCTAssertEqual(s.review.batch.first?.stamp?.place(on: 1).x, 0.12)
        XCTAssertEqual(s.review.batch.last?.stamp?.place(on: 0).x, 0.32)
        let busy = try await s.call("prepare_signing", file)
        XCTAssertEqual(busy, ["error": "BUSY"])
        let hidden = try await s.call("get_job", ["job_id": id], token: s.other.1)
        XCTAssertEqual(hidden, ["error": "JOB_NOT_FOUND"])

        let suffix = Data("synthetic signature\n%%EOF\n".utf8)
        s.review.finish(.success(suffix))
        let completed = try await s.waitForResult("completed", id: id)
        XCTAssertNil(completed["output_path"])
        let outputs = try XCTUnwrap(completed["documents"] as? [Fields])
        XCTAssertEqual(outputs.count, inputs.count)
        for (index, output) in zip(inputs.indices, outputs) {
            XCTAssertEqual(output["filename"], names[index])
            XCTAssertEqual(output["input_sha256"], hashes[index])
            let name = try XCTUnwrap(output["output_filename"])
            let url = directory.appendingPathComponent(name)
            try checkPath(output["output_path"], matches: url)
            let bytes = try Data(contentsOf: url)
            XCTAssertEqual(output["output_sha256"], digest(bytes))
            XCTAssertEqual(bytes, inputs[index] + suffix)
        }
        let terminal = try await s.object("cancel_job", ["job_id": id])
        let records = try XCTUnwrap(terminal["documents"] as? [Fields])
        XCTAssertTrue(records.allSatisfy { $0["output_path"] == nil })
    }

    func testBatchFailureKeepsFirstSignedOutputAndDoesNotRetry() async throws {
        let s = try session()
        let original = try pdf(pages: 2)
        try original.write(to: directory.appendingPathComponent("review.pdf"))
        let other = try pdf(pages: 1)
        try other.write(to: directory.appendingPathComponent("other.pdf"))
        s.review.failAt = 1
        let pending = try await s.object("prepare_signing_batch",
                                         ["documents": [file, ["filename": "other.pdf"]]])
        let id = try XCTUnwrap(pending["job_id"] as? String)
        await fulfillment(of: [s.review.presented], timeout: 5)
        let suffix = Data("synthetic signature\n%%EOF\n".utf8)
        s.review.finish(.success(suffix))
        let failed = try await s.waitForResult("failed", id: id)
        let documents = try XCTUnwrap(failed["documents"] as? [Fields])
        XCTAssertEqual(documents.count, 2)
        let first = try XCTUnwrap(documents.first)
        XCTAssertEqual(first["filename"], "review.pdf")
        XCTAssertEqual(first["output_sha256"], digest(original + suffix))
        let output = directory.appendingPathComponent(try XCTUnwrap(first["output_filename"]))
        try checkPath(first["output_path"], matches: output)
        XCTAssertEqual(try Data(contentsOf: output), original + suffix)
        XCTAssertEqual(documents.last, ["filename": "other.pdf", "input_sha256": digest(other)])
        XCTAssertFalse(String(describing: failed).contains("Private signer failure"))
        XCTAssertFalse(try XCTUnwrap(failed["next_step"] as? String).isEmpty)
        let repeated = try await s.object("get_job", ["job_id": id])
        XCTAssertEqual(repeated["documents"] as? [Fields], documents)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 3)
    }

    func testOnlyOwnerCanReadOrCancelAndRevocationWithdrawsAndForgetsReview() async throws {
        let session = try session()
        let id = try await prepare(session)
        for tool in ["get_job", "cancel_job"] {
            let result = try await session.call(tool, ["job_id": id], token: session.other.1)
            XCTAssertEqual(result, ["error": "JOB_NOT_FOUND"])
        }
        XCTAssertEqual(session.review.cancellations, 0)
        session.jobs.updateClients([session.other.0])
        XCTAssertEqual(session.review.cancellations, 1)
        XCTAssertEqual(session.review.job?.authorized, false)
        for tool in ["get_job", "cancel_job", "prepare_signing", "verify_pdf"] {
            let (status, body) = try await session.post(tool, tool.hasSuffix("_job") ? ["job_id": id] : file)
            XCTAssertEqual(status, 401)
            XCTAssertNil(body)
        }
        session.jobs.updateClients([session.owner.0, session.other.0])
        let forgotten = try await session.call("get_job", ["job_id": id])
        XCTAssertEqual(forgotten, ["error": "JOB_NOT_FOUND"])
        session.review.finish()
    }

    /// Actual AcroForm signatures with out-of-bounds ranges, one invalid report per field.
    private func invalidSignatures(_ count: Int) -> Data {
        let fields = (0..<count).map { "\($0 * 2 + 3) 0 R" }.joined(separator: " ")
        var objects = ["<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [\(fields)] >> >>",
                       "<< /Type /Pages /Count 0 /Kids [] >>"]
        for index in 0..<count {
            objects.append("<< /FT /Sig /T (Signature\(index + 1)) /V \(index * 2 + 4) 0 R >>")
            objects.append("<< /Type /Sig /Name (Synthetic) /ByteRange [0 1 999999 2] /Contents <3000> >>")
        }
        var pdf = Data("%PDF-1.7\n".utf8)
        let size = objects.count + 1
        var table = "xref\n0 \(size)\n0000000000 65535 f \n"
        for (index, body) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", pdf.count)
            pdf.append(contentsOf: "\(index + 1) 0 obj\n\(body)\nendobj\n".utf8)
        }
        table += "trailer\n<< /Size \(size) /Root 1 0 R >>\nstartxref\n\(pdf.count)\n%%EOF\n"
        pdf.append(contentsOf: table.utf8)
        return pdf
    }

    func testVerificationReturnsOnlyOfflineMetadataAndExtraArgumentsNeverPrompt() async throws {
        let session = try session()
        for key in ["pin", "output", "certificate", "approve", "method", "source", "reader", "phone"] {
            let fields = try await session.call("prepare_signing", ["filename": "review.pdf", key: "DO-NOT-ECHO"])
            XCTAssertEqual(Set(fields.keys), ["error"])
            XCTAssertFalse(try XCTUnwrap(fields["error"]).contains("DO-NOT-ECHO"))
        }
        let missing = try await session.call("prepare_signing", ["filename": "missing.pdf"])
        try checkRecovery(missing, code: "PDF_UNAVAILABLE")
        let unsigned = try await session.object("verify_pdf", file)
        let empty = try verification(unsigned, pdf: original)
        XCTAssertEqual(empty.status, "no_recognized_signature")
        XCTAssertEqual(empty.signatureCount, "0")
        XCTAssertTrue(empty.signatures.isEmpty)
        XCTAssertNil(empty.signaturesTruncated)
        let invalid = invalidSignatures(1)
        try invalid.write(to: directory.appendingPathComponent("review.pdf"))
        let fields = try await session.object("verify_pdf", file)
        let report = try verification(fields, pdf: invalid)
        XCTAssertEqual(report.status, "invalid")
        XCTAssertEqual(report.signatureCount, "1")
        XCTAssertEqual(report.signatures.count, 1)
        let signature = try XCTUnwrap(report.signatures.first)
        XCTAssertEqual(signature.index, 1)
        XCTAssertEqual(signature.kind, "PAdES")
        XCTAssertEqual(signature.status, "invalid")
        XCTAssertFalse(signature.contentIntact)
        XCTAssertFalse(signature.signatureValid)
        XCTAssertFalse(signature.chainTrusted)
        // A PDF's own /Name and the validator's placeholders cannot supply certificate metadata.
        let entry = try XCTUnwrap((fields["signatures"] as? [[String: Any]])?.first)
        XCTAssertTrue(Set(entry.keys).isSubset(of: ["index", "kind", "level", "status", "content_intact",
                                                   "signature_valid", "chain_trusted"]))
        XCTAssertNil(session.review.job)
    }

    func testVerificationLimitsDetailsWithoutUndercountingSignatures() async throws {
        let session = try session()
        for count in [100, 101] {
            let bytes = invalidSignatures(count)
            try bytes.write(to: directory.appendingPathComponent("review.pdf"))
            let fields = try await session.object("verify_pdf", file)
            let report = try verification(fields, pdf: bytes)
            XCTAssertEqual(report.status, "invalid")
            XCTAssertEqual(report.signatureCount, String(count))
            XCTAssertEqual(report.signatures.map(\.index), Array(1...100))
            XCTAssertEqual(report.signaturesTruncated, count > 100 ? true : nil)
        }
        XCTAssertNil(session.review.job)
    }

    func testReadOnlyFolderAllowsVerificationWithoutPromptingToSign() async throws {
        let session = try session()
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        try XCTSkipIf(manager.isWritableFile(atPath: directory.path), "Test process can override folder permissions")
        let fields = try await session.object("verify_pdf", file)
        let report = try verification(fields, pdf: original)
        XCTAssertEqual(report.status, "no_recognized_signature")
        let signing = try await session.call("prepare_signing", file)
        XCTAssertEqual(signing, ["error": "FOLDER_NOT_WRITABLE"])
        XCTAssertNil(session.review.job)
    }

    func testStatusDeadlineReturnsPendingWithoutCancellingOrResubmitting() async throws {
        let s = try session()
        let id = try await prepare(s)
        let start = ContinuousClock.now
        let status = try await s.call("get_job", ["job_id": id, "wait_seconds": 1])
        let elapsed = start.duration(to: .now)
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(900))
        XCTAssertLessThan(elapsed, .seconds(5))
        XCTAssertEqual(status, pending(id))
        XCTAssertEqual(s.review.job?.state, "awaiting_user")
        XCTAssertEqual(s.review.cancellations, 0)
        s.review.finish()
        let result = try await s.call("get_job", ["job_id": id])
        XCTAssertEqual(result, ["job_id": id, "state": "cancelled", "input_sha256": digest(original)])
    }

    func testRevocationDuringStatusWaitReturnsUnauthorizedWithoutAReceipt() async throws {
        let s = try session()
        let id = try await prepare(s)
        let revoke = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(100))
            s.jobs.updateClients([s.other.0])
        }
        defer { revoke.cancel() }
        let start = ContinuousClock.now
        let (status, data) = try await s.post("get_job", ["job_id": id])
        XCTAssertLessThan(start.duration(to: .now), .seconds(5))
        XCTAssertEqual(status, 401)
        XCTAssertNil(data)
        XCTAssertEqual(s.review.cancellations, 1)
        s.review.finish()
    }

    func testOneReviewAtATimeAndCancellationWaitsForAcknowledgement() async throws {
        let session = try session()
        let arguments = file
        async let first = session.call("prepare_signing", arguments)
        async let second = session.call("prepare_signing", arguments)
        let results = try await [first, second]
        XCTAssertEqual(results.filter { $0["error"] != nil }, [["error": "BUSY"]])
        let id = try XCTUnwrap(results.first { $0["state"] == "pending" }?["job_id"])
        await fulfillment(of: [session.review.presented], timeout: 5)
        XCTAssertEqual(session.review.job?.state, "awaiting_user")
        let busy = try await session.call("prepare_signing", file, token: session.other.1)
        XCTAssertEqual(busy, ["error": "BUSY"])
        for tool in ["cancel_job", "get_job", "cancel_job"] {
            var arguments: [String: Any] = ["job_id": id]
            if tool == "get_job" { arguments["wait_seconds"] = 0 }
            let result = try await session.call(tool, arguments)
            XCTAssertEqual(result, pending(id))
            XCTAssertEqual(session.review.job?.state, "cancelling")
        }
        XCTAssertEqual(session.review.cancellations, 1)
        XCTAssertEqual(session.review.job?.authorized, false)
        session.review.finish()
        let result = try await session.waitForState("cancelled", id: id)
        XCTAssertEqual(result, ["job_id": id, "state": "cancelled", "input_sha256": digest(original)])
        let throttled = try await session.call("prepare_signing", file)
        XCTAssertEqual(throttled, ["error": "BUSY"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["review.pdf"])
    }

    func testTimeoutWithdrawsReviewAndDiscardsUnapprovedBytes() async throws {
        let session = try session(timeout: .seconds(1))
        let id = try await prepare(session)
        await fulfillment(of: [session.review.withdrawn], timeout: 5)
        let status = try await session.call("get_job", ["job_id": id, "wait_seconds": 0])
        XCTAssertEqual(status, pending(id))
        XCTAssertEqual(session.review.job?.state, "cancelling")
        XCTAssertEqual(session.review.job?.authorized, false)
        session.review.finish(.success(original))
        let expired = try await session.waitForState("expired", id: id)
        XCTAssertEqual(expired, ["job_id": id, "state": "expired", "input_sha256": digest(original)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["review.pdf"])
    }

    func testConcurrentPhoneApprovalPreservesSignedOriginalEvenIfFileWasReplaced() async throws {
        let session = try session()
        let id = try await prepare(session)
        let input = directory.appendingPathComponent("review.pdf")
        let replacement = Data("%PDF-1.7\nreplacement\n%%EOF\n".utf8)
        try replacement.write(to: input, options: .atomic)
        let awaiting = try await session.call("get_job", ["job_id": id, "wait_seconds": 0])
        XCTAssertEqual(awaiting, pending(id))
        let cancelling = try await session.call("cancel_job", ["job_id": id])
        XCTAssertEqual(session.review.job?.state, "cancelling")
        XCTAssertEqual(cancelling, awaiting)
        session.review.job?.signingStarted()
        let signing = try await session.call("cancel_job", ["job_id": id])
        XCTAssertEqual(session.review.job?.state, "signing")
        XCTAssertEqual(signing, awaiting)
        XCTAssertEqual(session.review.cancellations, 1)
        let captured = try XCTUnwrap(session.review.bytes)
        XCTAssertEqual(captured, original)
        let signed = captured + Data("synthetic signature\n%%EOF\n".utf8)
        session.review.finish(.success(signed))
        let result = try await session.waitForState("completed", id: id)
        let output = "review-semnat-\(id).pdf"
        let summary = ["job_id": id, "state": "completed", "input_sha256": digest(original),
                       "output_filename": output, "output_sha256": digest(signed)]
        var status = result
        try checkPath(status.removeValue(forKey: "output_path"), matches: directory.appendingPathComponent(output))
        let hint = try XCTUnwrap(status.removeValue(forKey: "next_step"))
        XCTAssertTrue(hint.contains("output_sha256"))
        XCTAssertEqual(status, summary)
        XCTAssertEqual(try Data(contentsOf: input), replacement)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(output)), signed)
        let terminal = try await session.call("cancel_job", ["job_id": id])
        XCTAssertEqual(terminal, summary)
        let hidden = try await session.call("get_job", ["job_id": id], token: session.other.1)
        XCTAssertEqual(hidden, ["error": "JOB_NOT_FOUND"])
    }

    func testCompletedJobRechecksOutputPathWithoutLosingProofOfSigning() async throws {
        let session = try session()
        let id = try await prepare(session)
        let signed = original + Data("synthetic signature\n%%EOF\n".utf8)
        session.review.job?.signingStarted()
        session.review.finish(.success(signed))
        let result = try await session.waitForState("completed", id: id)
        let name = try XCTUnwrap(result["output_filename"])
        let output = directory.appendingPathComponent(name)
        try checkPath(result["output_path"], matches: output)
        let manager = FileManager.default
        let moved = root.appendingPathComponent("Moved")

        func checkUnavailable() async throws {
            let status = try await session.call("get_job", ["job_id": id])
            let hint = try XCTUnwrap(status["next_step"])
            XCTAssertTrue(hint.lowercased().contains("folder"))
            XCTAssertTrue(hint.lowercased().contains("sign"))
            XCTAssertFalse(hint.contains(root.path))
            XCTAssertEqual(status, ["job_id": id, "state": "completed", "input_sha256": digest(original),
                                    "output_filename": name, "output_sha256": digest(signed), "next_step": hint])
        }

        try manager.moveItem(at: directory, to: moved)
        try await checkUnavailable()
        // Even identical output bytes in a new directory are outside the grant.
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        try signed.write(to: output)
        try await checkUnavailable()
        try manager.removeItem(at: directory)
        try manager.moveItem(at: moved, to: directory)
        let restored = try await session.call("get_job", ["job_id": id])
        try checkPath(restored["output_path"], matches: output)
        let relocated = root.appendingPathComponent(name)
        try manager.moveItem(at: output, to: relocated)
        try await checkUnavailable()
        try manager.createSymbolicLink(at: output, withDestinationURL: relocated)
        try await checkUnavailable()
    }

    func testOutputCollisionPreservesExistingFileWithoutRetry() async throws {
        let session = try session()
        let id = try await prepare(session)
        let output = directory.appendingPathComponent("review-semnat-\(id).pdf")
        let existing = Data("already here".utf8)
        try existing.write(to: output)
        session.review.job?.signingStarted()
        session.review.finish(.success(original))
        let result = try await session.waitForState("failed", id: id)
        XCTAssertEqual(result, ["job_id": id, "state": "failed", "input_sha256": digest(original),
                                "error": "SIGNED_OUTPUT_NOT_SAVED"])
        XCTAssertEqual(try Data(contentsOf: output), existing)
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)),
                       ["review.pdf", output.lastPathComponent])
    }

    func testDeclinedReviewReturnsOnlyCancellationMetadata() async throws {
        let session = try session()
        let id = try await prepare(session)
        session.review.finish(.failure(CancellationError()))
        let result = try await session.waitForState("cancelled", id: id)
        XCTAssertEqual(result, ["job_id": id, "state": "cancelled", "input_sha256": digest(original)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["review.pdf"])
    }

    func testReaderFailureBeforeSigningDoesNotRevealDeviceOrPromptAgain() async throws {
        try await checkPrivateFailure(started: false, domain: "NO_CARD", detail: "USB Reader Fixture-A")
    }

    func testPhoneFailureAfterSigningStartedDoesNotRevealDeviceOrPromptAgain() async throws {
        try await checkPrivateFailure(started: true, domain: "PHONE_DISCONNECTED", detail: "Bluetooth Phone Fixture-B")
    }

    private func checkPrivateFailure(started: Bool, domain: String, detail: String) async throws {
        let session = try session()
        let id = try await prepare(session)
        let awaiting = try await session.call("get_job", ["job_id": id, "wait_seconds": 0])
        XCTAssertEqual(awaiting, pending(id))
        if started { session.review.job?.signingStarted() }
        XCTAssertEqual(session.review.job?.state, started ? "signing" : "awaiting_user")
        let status = try await session.call("get_job", ["job_id": id, "wait_seconds": 0])
        XCTAssertEqual(status, awaiting)
        let error = NSError(domain: domain, code: 42, userInfo: [
            NSLocalizedDescriptionKey: "\(detail) PIN_INCORRECT for Fictional Signer",
            NSLocalizedFailureReasonErrorKey: "Private certificate CN=Fictional Signer"
        ])
        session.review.finish(.failure(error))
        let result = try await session.waitForState("failed", id: id)
        XCTAssertEqual(result, ["job_id": id, "state": "failed", "input_sha256": digest(original),
                                "error": "SIGNING_NOT_CONFIRMED"])
        for tool in ["get_job", "cancel_job"] {
            let repeated = try await session.call(tool, ["job_id": id])
            XCTAssertEqual(repeated, result)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["review.pdf"])
    }
}
#endif
