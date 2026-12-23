import Foundation
import MoldSignKit
import XCTest
@testable import MoldSignGnome

/// Exercise the real GLib/Swift task boundary with synthetic PDFs and a fake approval UI.
final class MCPJobTests: GnomeTestCase {
    private var root: URL!
    private var file: URL!
    private var jobs: MCPJobs!
    private var job: MCPJob?
    private var preview: Data?
    private var finish: ((Result<Data, Error>) -> Void)?
    private var cancelled = false
    private var owner: (MCPClient, String)!
    private var second: (MCPClient, String)!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = TestEnvironment.directory()
        file = try Fixtures.pdf(pages: 2, in: root, name: "test.pdf")
        owner = try MCPClient.issue(name: "Editor")
        second = try MCPClient.issue(name: "Other app")
        let folder = try MCPFolder(selection: MCPFolder.select(url: root))
        jobs = MCPJobs(folder: folder, clients: [owner.0, second.0]) { [weak self] job, pdf, done in
            self?.job = job
            self?.preview = pdf
            self?.finish = done
            job.cancelReview = { [weak self] in self?.cancelled = true }
        }
    }

    private func call(_ tool: String, _ args: [String: Any], credential: String? = nil,
                      status: Int = 200) throws -> [String: String] {
        let params: [String: Any] = ["name": tool, "arguments": args]
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params]
        let data = try JSONSerialization.data(withJSONObject: request)
        var response: (Int, Data?)?
        let token = credential ?? owner.1
        let jobs = try XCTUnwrap(self.jobs)
        Task {
            let result = await jobs.respond(token: token, body: data, version: nil)
            onMain { response = result }
        }
        XCTAssertTrue(GTKTest.pump(until: { response != nil }, timeout: 4))
        let (code, body) = try XCTUnwrap(response)
        XCTAssertEqual(code, status)
        if code != 200 { XCTAssertNil(body); return [:] }
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(body)) as? [String: Any])
        let result = try XCTUnwrap(envelope["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: String]])
        let text = try XCTUnwrap(content.first?["text"])
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
    }

    func testStampValidationAndFrozenBytesAreSharedWithApprovalAndOutput() throws {
        let original = try Data(contentsOf: file)
        let hash = original.sha256().hexString
        let verify = try call("verify_pdf", ["filename": "test.pdf"])
        XCTAssertEqual(verify, ["status": "no_recognized_signature", "signature_count": "0", "input_sha256": hash])
        let bad = try call("prepare_signing", ["filename": "test.pdf", "stamp": ["pages": "3"]])
        XCTAssertEqual(bad, ["error": "INVALID_STAMP"])
        XCTAssertNil(job)
        let pending = try call("prepare_signing", ["filename": "test.pdf", "stamp": ["pages": "all"]])
        let job = try XCTUnwrap(job)
        XCTAssertEqual(pending, ["state": "pending", "job_id": job.id.uuidString, "input_sha256": hash])
        XCTAssertEqual(job.stamp?.documentSHA256, hash)
        XCTAssertEqual(job.stamp?.allPages, true)
        XCTAssertEqual(try call("prepare_signing", ["filename": "test.pdf"]), ["error": "BUSY"])
        try Data("replaced".utf8).write(to: file, options: .atomic)
        XCTAssertEqual(preview, original)
        job.signingStarted()
        let signed = original + Data("test signature".utf8)
        finish?(.success(signed))
        XCTAssertTrue(GTKTest.pump(until: { job.state == "completed" }, timeout: 4))
        let final = try call("get_job", ["job_id": job.id.uuidString])
        let output = try XCTUnwrap(final["output_filename"])
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(output)), signed)
        XCTAssertEqual(final["output_sha256"], signed.sha256().hexString)
    }

    func testOnlyOwnerCanCancelAndRevocationRejectsOldToken() throws {
        let pending = try call("prepare_signing", ["filename": "test.pdf"])
        let args = ["job_id": try XCTUnwrap(pending["job_id"])]
        XCTAssertEqual(try call("cancel_job", args, credential: second.1), ["error": "JOB_NOT_FOUND"])
        XCTAssertFalse(cancelled)
        jobs.updateClients([second.0])
        XCTAssertTrue(cancelled)
        XCTAssertFalse(try XCTUnwrap(job).authorized)
        finish?(.failure(CancellationError()))
        XCTAssertEqual(job?.state, "cancelled")
        _ = try call("get_job", args, status: 401)
    }

    func testCancellationDoesNotExposeMethodOrPrematurelyReportSuccess() throws {
        let pending = try call("prepare_signing", ["filename": "test.pdf"])
        let args = ["job_id": try XCTUnwrap(pending["job_id"])]
        XCTAssertEqual(try call("cancel_job", args), pending)
        XCTAssertTrue(cancelled)
        job?.signingStarted()
        finish?(.failure(AppController.AgentSigningError.phone("PRIVATE_DEVICE_INFO")))
        let result = try call("get_job", args)
        XCTAssertEqual(result["state"], "failed")
        XCTAssertEqual(result["error"], "SIGNING_NOT_CONFIRMED")
        XCTAssertFalse(result.description.contains("PRIVATE_DEVICE_INFO"))
    }
}
