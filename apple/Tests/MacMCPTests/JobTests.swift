#if os(macOS)
import CoreGraphics
import CryptoKit
import XCTest
@testable import MacMCPKit

@MainActor
final class JobTests: XCTestCase {
    private typealias Fields = [String: String]
    private let original = Data("%PDF-1.7\nsynthetic original\n%%EOF\n".utf8)
    private let file = ["filename": "review.pdf"]
    private let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02X", $0) }.joined()
    }

    // Receiving a cancellation and acknowledging it are separate events on the phone.
    @MainActor
    private final class Review {
        let presented = XCTestExpectation(description: "Review presented")
        let withdrawn = XCTestExpectation(description: "Cancellation requested")
        var job: MacMCPJob?
        var bytes: Data?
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
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Fields)
            XCTAssertEqual(content, [["type": "text", "text": text]])
            XCTAssertEqual(result["isError"] as? Bool, fields["error"] != nil)
            return fields
        }

        func waitForState(_ state: String, id: String) async throws -> Fields {
            let deadline = ContinuousClock.now + .seconds(5)
            while true {
                let result = try await call("get_job", ["job_id": id])
                if result["state"] == state || ContinuousClock.now >= deadline {
                    XCTAssertEqual(result["state"], state)
                    return result
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private func session(timeout: Duration = .seconds(300)) throws -> Session {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let review = Review()
        let url = directory
        addTeardownBlock {
            await review.finish()
            try FileManager.default.removeItem(at: url)
        }
        try original.write(to: directory.appendingPathComponent("review.pdf"))
        let folder = try MacMCPFolder(bookmark: MacMCPFolder.select(url: directory))
        // A display name grants no rights over another client's jobs.
        let owner = try MacMCPClient.issue(name: "Editor")
        let other = try MacMCPClient.issue(name: "Editor")
        let jobs = MacMCPJobs(folder: folder, clients: [owner.0, other.0], timeout: timeout, sign: review.sign)
        return Session(jobs: jobs, review: review, owner: owner, other: other)
    }

    private func pending(_ id: String) -> Fields {
        ["job_id": id, "state": "pending", "input_sha256": digest(original)]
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

    func testStampResolvesAgainstTheReviewedBytesAndIsPrivate() async throws {
        let session = try session()
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 300, height: 600)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 4, y: 4, width: 12, height: 12))
            context.endPDFPage()
        }
        context.closePDF()
        let original = data as Data
        let url = directory.appendingPathComponent("review.pdf")
        try original.write(to: url)
        let invalid = try await session.call("prepare_signing", ["filename": "review.pdf", "stamp": ["pages": "3"]])
        XCTAssertEqual(invalid, ["error": "INVALID_STAMP"])
        XCTAssertNil(session.review.job)
        let stamp: [String: Any] = ["pages": "1-2", "x": 0.15,
                                    "placements": [["page": 2, "x": 0.41, "y": 0.12, "width": 0.33]]]
        let fields = try await session.call("prepare_signing", ["filename": "review.pdf", "stamp": stamp])
        let id = try XCTUnwrap(fields["job_id"])
        XCTAssertEqual(fields, ["job_id": id, "state": "pending", "input_sha256": digest(original)])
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

    func testVerificationReturnsOnlyOfflineMetadataAndExtraArgumentsNeverPrompt() async throws {
        let session = try session()
        for key in ["pin", "output", "certificate", "approve", "method", "source", "reader", "phone"] {
            let fields = try await session.call("prepare_signing", ["filename": "review.pdf", key: "DO-NOT-ECHO"])
            XCTAssertEqual(fields, ["error": "Provide the filename string and optionally a stamp object."])
        }
        let missing = try await session.call("prepare_signing", ["filename": "missing.pdf"])
        XCTAssertEqual(missing, ["error": "PDF_UNAVAILABLE"])
        let unsigned = try await session.call("verify_pdf", file)
        XCTAssertEqual(unsigned, ["status": "no_recognized_signature", "signature_count": "0",
                                  "input_sha256": digest(original)])
        let invalid = Data("%PDF-1.7\n/Name (Synthetic) /ByteRange [0 1 9999 2]\n%%EOF\n".utf8)
        try invalid.write(to: directory.appendingPathComponent("review.pdf"))
        let report = try await session.call("verify_pdf", file)
        XCTAssertEqual(report, ["status": "invalid", "signature_count": "1", "input_sha256": digest(invalid)])
        XCTAssertNil(session.review.job)
    }

    func testReadOnlyFolderAllowsVerificationWithoutPromptingToSign() async throws {
        let session = try session()
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        try XCTSkipIf(manager.isWritableFile(atPath: directory.path), "Test process can override folder permissions")
        let verification = try await session.call("verify_pdf", file)
        XCTAssertEqual(verification["input_sha256"], digest(original))
        let signing = try await session.call("prepare_signing", file)
        XCTAssertEqual(signing, ["error": "FOLDER_NOT_WRITABLE"])
        XCTAssertNil(session.review.job)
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
            let result = try await session.call(tool, ["job_id": id])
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
        let status = try await session.call("get_job", ["job_id": id])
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
        let awaiting = try await session.call("get_job", ["job_id": id])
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
        XCTAssertEqual(result, ["job_id": id, "state": "completed", "input_sha256": digest(original),
                                "output_filename": output, "output_sha256": digest(signed)])
        XCTAssertEqual(try Data(contentsOf: input), replacement)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(output)), signed)
        let terminal = try await session.call("cancel_job", ["job_id": id])
        XCTAssertEqual(terminal, result)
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
        let awaiting = try await session.call("get_job", ["job_id": id])
        XCTAssertEqual(awaiting, pending(id))
        if started { session.review.job?.signingStarted() }
        XCTAssertEqual(session.review.job?.state, started ? "signing" : "awaiting_user")
        let status = try await session.call("get_job", ["job_id": id])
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
