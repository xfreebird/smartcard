#if os(macOS)
import MoldSignKit
import PDFKit
import XCTest

/// Pass framed messages through the listener's HTTP decoder and the app's job
/// dispatcher in memory. No socket, desktop approval window or signer is opened.
@MainActor
final class MacMCPTests: XCTestCase {
    private typealias Object = [String: Any]
    private typealias Fields = [String: String]
    private let file = ["filename": "review.pdf"]

    @MainActor
    private final class Review {
        var job: MacMCPJob?
        var reviewedBytes: Data?
        var filenames = [String]()
        var cancellations = 0
        var reply: CheckedContinuation<Data, Error>?

        func review(_ job: MacMCPJob, _ bytes: Data) async throws -> Data {
            XCTAssertEqual(job.hash, bytes.sha256().hexString)
            reviewedBytes = bytes
            return try await decision(job)
        }

        func decision(_ job: MacMCPJob) async throws -> Data {
            guard self.job == nil else {
                XCTFail("A second review was opened")
                throw CancellationError()
            }
            self.job = job
            job.cancelReview = { [weak self] in self?.cancellations += 1 }
            return try await withCheckedThrowingContinuation { reply = $0 }
        }

        func finish(_ result: Result<Data, Error> = .failure(CancellationError())) {
            reply?.resume(with: result)
            reply = nil
        }
    }

    @MainActor
    private struct Session {
        let folder: URL
        let jobs: MacMCPJobs
        let review: Review
        let token: String
        let other: (MacMCPClient, String)

        func post(_ message: Object, as credential: String? = nil) async throws -> (Int, Data?) {
            let body = try JSONSerialization.data(withJSONObject: message)
            let header = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\nAuthorization: Bearer \(credential ?? token)\r\n" +
                "Content-Type: application/json; charset=utf-8\r\nMCP-Protocol-Version: 2025-11-25\r\n" +
                "Content-Length: \(body.count)\r\n\r\n"
            var decoder = MacMCPHTTP(port: 18481)
            let bytes = Data(header.utf8) + body
            XCTAssertNil(try decoder.append(Data(bytes.prefix(header.utf8.count - 1))))
            XCTAssertNil(try decoder.append(Data(bytes.dropFirst(header.utf8.count - 1).dropLast())))
            let request = try XCTUnwrap(decoder.append(Data(bytes.suffix(1))))
            XCTAssertEqual(request.version, "2025-11-25")
            XCTAssertEqual(request.body, body)
            let response = await jobs.respond(token: request.bearer, body: request.body, version: request.version)
            let wire = MacMCPHTTP.response(response.0, body: response.1)
            let text = String(decoding: wire, as: UTF8.self)
            XCTAssertTrue(text.hasPrefix("HTTP/1.1 \(response.0) "))
            XCTAssertTrue(text.contains("Cache-Control: no-store\r\n"))
            XCTAssertFalse(text.contains(token))
            return response
        }

        func tool(_ name: String, _ args: Object, as credential: String? = nil) async throws -> Fields {
            let result = try await object(name, args, as: credential)
            return try XCTUnwrap(result as? Fields)
        }

        func object(_ name: String, _ args: Object, as credential: String? = nil) async throws -> Object {
            let (status, data) = try await post(["jsonrpc": "2.0", "id": "review-ș", "method": "tools/call",
                                                  "params": ["name": name, "arguments": args]], as: credential)
            XCTAssertEqual(status, 200)
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? Object)
            XCTAssertEqual(envelope["id"] as? String, "review-ș")
            let result = try XCTUnwrap(envelope["result"] as? Object)
            let content = try XCTUnwrap(result["content"] as? [Fields])
            let text = try XCTUnwrap(content.first?["text"])
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object)
            XCTAssertEqual(result["isError"] as? Bool, fields["error"] != nil)
            return fields
        }

        func waitUntil(_ ready: () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(4)
            while !ready() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(ready())
        }
    }

    private func session() throws -> Session {
        try MacScreenFixture.prepare(demo: true)
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let review = Review()
        addTeardownBlock {
            await review.finish()
            try FileManager.default.removeItem(at: url)
        }
        let pdf = PDFDocument()
        for size in [CGSize(width: 300, height: 600), CGSize(width: 600, height: 300)] {
            let page = PDFPage()
            page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
            pdf.insert(page, at: pdf.pageCount)
        }
        try XCTUnwrap(pdf.dataRepresentation()).write(to: url.appendingPathComponent("review.pdf"))
        let folder = try MacMCPFolder(bookmark: MacMCPFolder.select(url: url))
        let owner = try MacMCPClient.issue(name: "Editor")
        let other = try MacMCPClient.issue(name: "Editor")
        let jobs = MacMCPJobs(folder: folder, clients: [owner.0, other.0], signBatch: { job, documents, _ in
            review.filenames = documents.map(\.filename)
            _ = try await review.decision(job)
            XCTFail("The batch cancellation fixture must never sign")
        }, sign: review.review)
        return Session(folder: url, jobs: jobs, review: review, token: owner.1, other: other)
    }

    func testCancellingTheWholeBatchWithdrawsOneReviewAndWritesNothing() async throws {
        let s = try session()
        let annex = "Anexă două.pdf"
        let source = s.folder.appendingPathComponent("review.pdf")
        let bytes = try Data(contentsOf: source)
        try bytes.write(to: s.folder.appendingPathComponent(annex))
        let names = [annex, "review.pdf"]
        let docs = names.map { ["filename": $0] }
        let pending = try await s.object("prepare_signing_batch", ["documents": docs])
        let lookup = ["job_id": try XCTUnwrap(pending["job_id"] as? String)]
        let summary = names.map { ["filename": $0, "input_sha256": bytes.sha256().hexString] }
        XCTAssertEqual(pending["documents"] as? [Fields], summary)
        try await s.waitUntil { s.review.reply != nil }
        XCTAssertEqual(s.review.filenames, names)
        XCTAssertNil(s.review.reviewedBytes)
        let denied = try await s.tool("cancel_job", lookup, as: s.other.1)
        XCTAssertEqual(denied, ["error": "JOB_NOT_FOUND"])
        XCTAssertEqual(s.review.cancellations, 0)
        let cancelling = try await s.object("cancel_job", lookup)
        XCTAssertEqual(cancelling["documents"] as? [Fields], summary)
        XCTAssertEqual(s.review.cancellations, 1)
        s.review.finish()
        try await s.waitUntil { s.review.job?.state == "cancelled" }
        let result = try await s.object("get_job", lookup)
        XCTAssertEqual(result["state"] as? String, "cancelled")
        XCTAssertEqual(result["documents"] as? [Fields], summary)
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: s.folder.path)), Set(names))
    }

    func testClientStagesAnAttachmentInTheDiscoveredFolderAndReviewsOnlyMatchingBytes() async throws {
        let s = try session()
        let info = try await s.tool("get_pdf_folder", [:])
        let path = try XCTUnwrap(info["folder_path"])
        XCTAssertTrue(path.hasPrefix("/"))
        let folder = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        guard folder.path == s.folder.path else { return XCTFail("Unexpected staging folder") }
        XCTAssertEqual(info["max_pdf_bytes"], "33554432")
        XCTAssertFalse(try XCTUnwrap(info["next_step"]).isEmpty)

        let name = "Contract școlar 100%.pdf"
        let attachment = try Data(contentsOf: s.folder.appendingPathComponent("review.pdf"))
        let digest = attachment.sha256().hexString
        let args: Object = ["filename": name, "expected_sha256": digest.lowercased(), "stamp": ["pages": "last"]]
        let target = folder.appendingPathComponent(name)
        let wrong = Data("%PDF-1.7\ndifferent attachment\n%%EOF\n".utf8)
        try wrong.write(to: target)
        let mismatch = try await s.tool("prepare_signing", args)
        XCTAssertEqual(Set(mismatch.keys), ["error", "next_step"])
        XCTAssertEqual(mismatch["error"], "PDF_MISMATCH")
        XCTAssertFalse(try XCTUnwrap(mismatch["next_step"]).isEmpty)
        XCTAssertNil(s.review.job)

        try attachment.write(to: target, options: .atomic)
        let pending = try await s.tool("prepare_signing", args)
        XCTAssertEqual(pending["state"], "pending")
        XCTAssertEqual(pending["input_sha256"], digest)
        try wrong.write(to: target, options: .atomic)
        try await s.waitUntil { s.review.reply != nil }
        let job = try XCTUnwrap(s.review.job)
        XCTAssertEqual(job.filename, name)
        XCTAssertEqual(job.stamp?.stampedPages(pageCount: 2), [1])
        XCTAssertEqual(job.stamp?.documentSHA256, digest)
        XCTAssertEqual(s.review.reviewedBytes, attachment)
        s.review.finish()
        try await s.waitUntil { job.state == "cancelled" }
        XCTAssertEqual(try Data(contentsOf: target), wrong)
    }

    func testValidationFailuresAndUnsignedVerificationDoNotOpenReview() async throws {
        let s = try session()
        let message: Object = ["jsonrpc": "2.0", "method": "tools/call",
                               "params": ["name": "prepare_signing", "arguments": file]]
        let unauthorized = try await s.post(message, as: "invalid")
        XCTAssertEqual(unauthorized.0, 401)
        XCTAssertNil(unauthorized.1)
        let notification = try await s.post(message)
        XCTAssertEqual(notification.0, 202)
        XCTAssertNil(notification.1)
        let checks: [Object] = [
            ["filename": "subfolder/review.pdf"], ["filename": "review.pdf", "reader": "specific"],
            ["filename": "review.pdf", "expected_sha256": String(repeating: "0", count: 63)],
            ["filename": "review.pdf", "expected_sha256": String(repeating: "F", count: 65)],
            ["filename": "review.pdf", "expected_sha256": String(repeating: "Ａ", count: 64)],
            ["filename": "review.pdf", "expected_sha256": String(repeating: "X", count: 64)],
            ["filename": "review.pdf", "stamp": ["pages": "1,1"]],
            ["filename": "review.pdf", "stamp": ["width": 0.75, "x": 0.5]]
        ]
        for args in checks {
            let result = try await s.tool("prepare_signing", args)
            XCTAssertNotNil(result["error"])
            XCTAssertNotEqual(result["error"], "PDF_MISMATCH", "Malformed input should fail before file comparison")
        }
        let outside = try await s.tool("prepare_signing", ["filename": "review.pdf", "stamp": ["pages": "3"]])
        XCTAssertEqual(outside, ["error": "INVALID_STAMP"])
        let missing = try await s.tool("verify_pdf", ["filename": "absent.pdf"])
        XCTAssertEqual(Set(missing.keys), ["error", "next_step"])
        XCTAssertEqual(missing["error"], "PDF_UNAVAILABLE")
        let hint = try XCTUnwrap(missing["next_step"])
        XCTAssertTrue(hint.contains("get_pdf_folder"))
        XCTAssertFalse(hint.contains(s.folder.path))
        let report = try await s.object("verify_pdf", file)
        let bytes = try Data(contentsOf: s.folder.appendingPathComponent("review.pdf"))
        XCTAssertEqual(report["input_sha256"] as? String, bytes.sha256().hexString)
        XCTAssertEqual(report["signature_count"] as? String, "0")
        XCTAssertEqual(report["status"] as? String, "no_recognized_signature")
        XCTAssertEqual(report["mode"] as? String, "offline")
        XCTAssertEqual(report["revocation_checked"] as? Bool, false)
        XCTAssertEqual(report["timestamp_signature_checked"] as? Bool, false)
        XCTAssertTrue(try XCTUnwrap(report["signatures"] as? [Object]).isEmpty)
        XCTAssertNil(report["signatures_truncated"])
        XCTAssertNil(s.review.job)
    }

    func testReviewDenialIsPrivateAndCannotBeRetriedWhileBusy() async throws {
        let s = try session()
        let response = try await s.tool("prepare_signing", file)
        let lookup = ["job_id": try XCTUnwrap(response["job_id"])]
        try await s.waitUntil { s.review.reply != nil }
        let competing = try await s.tool("prepare_signing", file, as: s.other.1)
        XCTAssertEqual(competing, ["error": "BUSY"])
        for tool in ["get_job", "cancel_job"] {
            let hidden = try await s.tool(tool, lookup, as: s.other.1)
            XCTAssertEqual(hidden, ["error": "JOB_NOT_FOUND"])
        }
        XCTAssertEqual(s.review.cancellations, 0)
        s.review.finish()
        try await s.waitUntil { s.review.job?.state == "cancelled" }
        let denied = try await s.tool("get_job", lookup)
        XCTAssertEqual(denied["state"], "cancelled")
        XCTAssertEqual(Set(denied.keys), ["state", "input_sha256", "job_id"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: s.folder.path), ["review.pdf"])
    }

    func testCancellationRacingWithSignerAcknowledgmentReportsActualOutput() async throws {
        let s = try session()
        let pending = try await s.tool("prepare_signing", ["filename": "review.pdf", "stamp": ["pages": "last"]])
        let lookup = ["job_id": try XCTUnwrap(pending["job_id"])]
        try await s.waitUntil { s.review.reply != nil }
        let job = try XCTUnwrap(s.review.job)
        XCTAssertEqual(job.stamp?.stampedPages(pageCount: 2), [1])
        XCTAssertEqual(job.stamp?.documentSHA256, pending["input_sha256"])
        for _ in 0..<2 {
            let result = try await s.tool("cancel_job", lookup)
            XCTAssertEqual(result, pending)
        }
        XCTAssertEqual(s.review.cancellations, 1)
        job.signingStarted()
        let signing = try await s.tool("get_job", ["job_id": try XCTUnwrap(lookup["job_id"]), "wait_seconds": 0])
        XCTAssertEqual(signing, pending)
        let synthetic = Data("%PDF-1.7\nfixture output\n%%EOF\n".utf8)
        s.review.finish(.success(synthetic))
        try await s.waitUntil { job.state == "completed" }
        let completed = try await s.tool("get_job", lookup)
        XCTAssertEqual(completed["state"], "completed")
        XCTAssertEqual(completed["output_sha256"], synthetic.sha256().hexString)
        let name = try XCTUnwrap(completed["output_filename"])
        XCTAssertNotEqual(name, "review.pdf")
        let output = s.folder.appendingPathComponent(name)
        let path = try XCTUnwrap(completed["output_path"])
        XCTAssertTrue(path.hasPrefix("/"))
        XCTAssertEqual(URL(fileURLWithPath: path).resolvingSymlinksInPath().path, output.resolvingSymlinksInPath().path)
        XCTAssertTrue(try XCTUnwrap(completed["next_step"]).contains("output_sha256"))
        XCTAssertEqual(try Data(contentsOf: output), synthetic)
        let cancellation = try await s.tool("cancel_job", lookup)
        XCTAssertEqual(cancellation["state"], "completed")
        XCTAssertNil(cancellation["output_path"])
        try FileManager.default.removeItem(at: output)
        let missing = try await s.tool("get_job", lookup)
        XCTAssertEqual(missing["state"], "completed")
        XCTAssertEqual(missing["output_filename"], name)
        XCTAssertEqual(missing["output_sha256"], synthetic.sha256().hexString)
        XCTAssertNil(missing["output_path"])
        XCTAssertFalse(try XCTUnwrap(missing["next_step"]).contains(s.folder.path))
    }

    func testRevocationCancelsPendingReviewAndInvalidatesItsCredential() async throws {
        let s = try session()
        _ = try await s.tool("prepare_signing", file)
        try await s.waitUntil { s.review.reply != nil }
        s.jobs.updateClients([s.other.0])
        XCTAssertEqual(s.review.cancellations, 1)
        s.review.finish()
        try await s.waitUntil { s.review.job?.state == "cancelled" }
        let discovery: Object = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                 "params": ["name": "get_pdf_folder", "arguments": Object()]]
        for credential in [s.token, "invalid"] {
            let response = try await s.post(discovery, as: credential)
            XCTAssertEqual(response.0, 401)
            XCTAssertNil(response.1)
        }
    }

    func testListenerRejectsInvalidFramingBeforeDispatch() {
        let base = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:18481\r\nAuthorization: Bearer synthetic\r\n" +
            "Content-Type: application/json\r\nContent-Length: 2\r\n"
        let cases: [(String, MacMCPHTTP.Failure)] = [
            (base + "Origin: null\r\n", .forbidden),
            (base + "Content-Length: 2\r\n", .badRequest),
            (base.replacingOccurrences(of: "Bearer", with: "Basic"), .unauthorized),
            (base.replacingOccurrences(of: "POST", with: "GET"), .methodNotAllowed),
            (base.replacingOccurrences(of: "/mcp", with: "/other"), .notFound),
            (base.replacingOccurrences(of: "application/json", with: "text/plain"), .unsupportedType),
            (base.replacingOccurrences(of: "Length: 2", with: "Length: 65537"), .tooLarge),
            (String(repeating: "X", count: 16 * 1024), .headersTooLarge)
        ]
        for (header, expected) in cases {
            var decoder = MacMCPHTTP(port: 18481)
            XCTAssertThrowsError(try decoder.append(Data((header + "\r\n{}").utf8))) {
                XCTAssertEqual($0 as? MacMCPHTTP.Failure, expected)
            }
        }
    }
}
#endif
