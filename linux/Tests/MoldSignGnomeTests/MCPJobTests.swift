import CoreFoundation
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
    private var reviewCount = 0
    private var batch: [MCPDocument] = []
    private var mayStart: (() -> Bool)?
    private var save: ((Int, Data) throws -> Void)?
    private var completeBatch: ((Error?) -> Void)?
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
        let review: MCPJobs.SignBatch = { [weak self] job, documents, mayStart, save, done in
            self?.reviewCount += 1
            self?.job = job
            self?.batch = documents
            self?.mayStart = mayStart
            self?.save = save
            self?.completeBatch = done
            job.cancelReview = { [weak self] in self?.cancelled = true }
        }
        jobs = MCPJobs(folder: folder, clients: [owner.0, second.0], signBatch: review) { [weak self] job, pdf, done in
            self?.reviewCount += 1
            self?.job = job
            self?.preview = pdf
            self?.finish = done
            job.cancelReview = { [weak self] in self?.cancelled = true }
        }
    }

    private func call(_ tool: String, _ args: [String: Any], credential: String? = nil,
                      status: Int = 200) throws -> [String: String] {
        let result = try request(tool, args, credential: credential, status: status)
        return try XCTUnwrap(result as? [String: String])
    }

    private func request(_ tool: String, _ args: [String: Any], credential: String? = nil,
                         status: Int = 200) throws -> [String: Any] {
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
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testGetJobReturnsImmediatelyOnRequestAndOtherwiseWaitsForCompletion() throws {
        let pending = try call("prepare_signing", ["filename": "test.pdf"])
        let job = try XCTUnwrap(job)
        let hint = try XCTUnwrap(pending["next_step"])
        XCTAssertTrue(hint.contains("get_job"))
        XCTAssertTrue(hint.contains("15 seconds"))
        XCTAssertTrue(hint.contains("Do not sleep"))
        let immediate = try call("get_job", ["job_id": job.id.uuidString, "wait_seconds": 0])
        XCTAssertEqual(immediate, pending)
        let signed = try Data(contentsOf: file) + Data("\n% signed".utf8)
        after(milliseconds: 120) { [weak self] in
            job.signingStarted()
            self?.finish?(.success(signed))
        }
        let completed = try call("get_job", ["job_id": job.id.uuidString])
        XCTAssertEqual(completed["state"], "completed")
        XCTAssertEqual(completed["output_sha256"], signed.sha256().hexString)
        XCTAssertTrue(try XCTUnwrap(completed["next_step"]).contains("output_sha256"))
        XCTAssertEqual(reviewCount, 1)
    }

    func testRevokingClientDuringGetJobWithholdsTheResponse() throws {
        let pending = try call("prepare_signing", ["filename": "test.pdf"])
        let id = try XCTUnwrap(pending["job_id"])
        let other = try XCTUnwrap(second).0
        after(milliseconds: 120) { [weak self] in self?.jobs.updateClients([other]) }
        _ = try call("get_job", ["job_id": id], status: 401)
        XCTAssertTrue(cancelled)
        finish?(.failure(CancellationError()))
        XCTAssertEqual(reviewCount, 1)
    }

    func testAttachmentDiscoveryCollisionAndHashVerificationBeforeReview() throws {
        _ = try call("get_pdf_folder", [:], credential: "invalid", status: 401)
        let original = try Data(contentsOf: file)
        let attachment = original + Data("\n% requested attachment".utf8)
        let hash = attachment.sha256().hexString
        let missing = try call("prepare_signing", ["filename": "missing.pdf"])
        XCTAssertEqual(missing["error"], "PDF_UNAVAILABLE")
        XCTAssertTrue(try XCTUnwrap(missing["next_step"]).contains("get_pdf_folder"))
        let info = try call("get_pdf_folder", [:])
        XCTAssertEqual(info["folder_path"], root.path)
        XCTAssertEqual(info["max_pdf_bytes"], "33554432")
        XCTAssertTrue(try XCTUnwrap(info["next_step"]).contains("expected_sha256"))
        XCTAssertThrowsError(try attachment.write(to: file, options: .withoutOverwriting))
        let mismatch = try call("prepare_signing", ["filename": "test.pdf", "expected_sha256": hash])
        XCTAssertEqual(mismatch["error"], "PDF_MISMATCH")
        XCTAssertNil(mismatch["job_id"])
        XCTAssertNil(job)
        XCTAssertEqual(reviewCount, 0)
        let name = "unique-attachment.pdf"
        try attachment.write(to: root.appendingPathComponent(name), options: .withoutOverwriting)
        let pending = try call("prepare_signing", ["filename": name, "expected_sha256": hash.uppercased()])
        XCTAssertEqual(pending["state"], "pending")
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(preview, attachment)
        XCTAssertEqual(reviewCount, 1)
        finish?(.failure(CancellationError()))
        jobs.updateClients([second.0])
        _ = try call("get_pdf_folder", [:], status: 401)
    }

    func testStaleGrantCannotExposeReplacementFolderOrOutput() throws {
        _ = try call("prepare_signing", ["filename": "test.pdf"])
        let job = try XCTUnwrap(job)
        job.signingStarted()
        finish?(.success(try Data(contentsOf: file)))
        XCTAssertTrue(GTKTest.pump(until: { job.state == "completed" }, timeout: 4))
        let other = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        try manager.moveItem(at: root, to: other)
        defer {
            try? manager.removeItem(at: root)
            try? manager.moveItem(at: other, to: root)
        }
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        let stale = try call("get_pdf_folder", [:])
        XCTAssertEqual(stale["error"], "FOLDER_UNAVAILABLE")
        XCTAssertNil(stale["folder_path"])
        XCTAssertFalse(stale.description.contains(root.path))
        let result = try call("get_job", ["job_id": job.id.uuidString])
        XCTAssertEqual(result["state"], "completed")
        XCTAssertNil(result["output_path"])
        XCTAssertNotNil(result["output_sha256"])
        XCTAssertTrue(try XCTUnwrap(result["next_step"]).contains("Never sign again"))
    }

    func testVerifyPDFReturnsAnOfflineReportWithoutOpeningAReview() throws {
        let args = ["filename": "test.pdf"]
        _ = try request("verify_pdf", args, credential: "invalid", status: 401)
        let verify = try request("verify_pdf", args)
        XCTAssertEqual(verify["status"] as? String, "no_recognized_signature")
        XCTAssertEqual(verify["signature_count"] as? String, "0")
        XCTAssertEqual(verify["input_sha256"] as? String, try Data(contentsOf: file).sha256().hexString)
        XCTAssertEqual(verify["mode"] as? String, "offline")
        for key in ["revocation_checked", "timestamp_signature_checked"] {
            let checked = try XCTUnwrap(verify[key] as? NSNumber)
            XCTAssertEqual(CFGetTypeID(checked), CFBooleanGetTypeID())
            XCTAssertFalse(checked.boolValue)
        }
        let signatures = try XCTUnwrap(verify["signatures"] as? [[String: Any]])
        XCTAssertTrue(signatures.isEmpty)
        XCTAssertNil(verify["job_id"])
        XCTAssertNil(job)
        XCTAssertEqual(reviewCount, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["test.pdf"])
    }

    func testStampValidationAndFrozenBytesAreSharedWithApprovalAndOutput() throws {
        let original = try Data(contentsOf: file)
        let hash = original.sha256().hexString
        let bad = try call("prepare_signing", ["filename": "test.pdf", "stamp": ["pages": "3"]])
        XCTAssertEqual(bad, ["error": "INVALID_STAMP"])
        XCTAssertNil(job)
        let pending = try call("prepare_signing", ["filename": "test.pdf", "stamp": ["pages": "all"]])
        let job = try XCTUnwrap(job)
        let hint = try XCTUnwrap(pending["next_step"])
        XCTAssertTrue(hint.contains("get_job"))
        XCTAssertEqual(pending, ["state": "pending", "job_id": job.id.uuidString,
                                 "input_sha256": hash, "next_step": hint])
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
        let target = root.appendingPathComponent(output)
        XCTAssertEqual(final["output_path"], target.path)
        XCTAssertTrue(try XCTUnwrap(final["next_step"]).contains("output_sha256"))
        let args = ["job_id": job.id.uuidString]
        XCTAssertNil(try call("cancel_job", args)["output_path"])
        XCTAssertEqual(try call("get_job", args, credential: second.1), ["error": "JOB_NOT_FOUND"])
        let manager = FileManager.default
        let extra = root.appendingPathComponent("copy.pdf")
        try manager.linkItem(at: target, to: extra)
        XCTAssertNil(try call("get_job", args)["output_path"])
        try manager.removeItem(at: target)
        XCTAssertNil(try call("get_job", args)["output_path"])
        try manager.createSymbolicLink(at: target, withDestinationURL: extra)
        XCTAssertNil(try call("get_job", args)["output_path"])
        try manager.removeItem(at: target)
        try signed.write(to: target)
        XCTAssertNil(try call("get_job", args)["output_path"])
    }

    func testBatchPreflightsAllInputsBeforeOneReviewAndReturnsOrderedOutputs() throws {
        let next = try Fixtures.pdf(pages: 1, in: root, name: "second.pdf")
        let original = try Data(contentsOf: file)
        let another = try Data(contentsOf: next)
        try Data("%PDF-1.7\ninvalid pages\n%%EOF".utf8).write(to: root.appendingPathComponent("invalid.pdf"))
        let first: [String: Any] = ["filename": "test.pdf", "stamp": ["pages": "2"]]
        let other: [String: Any] = ["filename": "second.pdf", "expected_sha256": another.sha256().hexString.lowercased()]
        for (bad, code) in [
            (["filename": "missing.pdf"] as [String: Any], "PDF_UNAVAILABLE"),
            (["filename": "invalid.pdf"], "PDF_UNAVAILABLE"),
            (["filename": "second.pdf", "expected_sha256": original.sha256().hexString], "PDF_MISMATCH"),
            (["filename": "second.pdf", "stamp": ["pages": "2"]], "INVALID_STAMP")
        ] {
            let result = try call("prepare_signing_batch", ["documents": [first, bad]])
            XCTAssertEqual(result["error"], code)
            XCTAssertNil(result["job_id"])
        }
        let handle = try FileHandle(forWritingTo: next)
        try handle.truncate(atOffset: UInt64(MCPFolder.inputLimit - original.count + 1))
        try handle.close()
        XCTAssertEqual(try call("prepare_signing_batch", ["documents": [first, other]])["error"], "PDF_UNAVAILABLE")
        XCTAssertNil(job)
        XCTAssertEqual(reviewCount, 0)
        try another.write(to: next, options: .atomic)
        let pending = try request("prepare_signing_batch", ["documents": [first, other]])
        let job = try XCTUnwrap(job)
        let hint = try XCTUnwrap(pending["next_step"] as? String)
        XCTAssertTrue(hint.contains("get_job"))
        let args = ["job_id": job.id.uuidString]
        XCTAssertEqual(pending["job_id"] as? String, args["job_id"])
        XCTAssertNil(pending["input_sha256"])
        let items = try XCTUnwrap(pending["documents"] as? [[String: String]])
        XCTAssertEqual(items.map { $0["filename"] }, ["test.pdf", "second.pdf"])
        XCTAssertEqual(items.map { $0["input_sha256"] }, [original.sha256().hexString, another.sha256().hexString])
        XCTAssertEqual(reviewCount, 1)
        XCTAssertNil(preview)
        XCTAssertEqual(batch.first?.stamp?.documentSHA256, original.sha256().hexString)
        XCTAssertEqual(try call("prepare_signing", ["filename": "test.pdf"])["error"], "BUSY")
        XCTAssertEqual(try call("get_job", args, credential: second.1)["error"], "JOB_NOT_FOUND")
        try FileManager.default.removeItem(at: next)
        XCTAssertEqual(batch.map(\.bytes), [original, another])
        job.signingStarted()
        XCTAssertThrowsError(try publish(1, another))
        try publish(0, original)
        XCTAssertThrowsError(try publish(0, original))
        let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(entries.filter { $0.contains("-semnat-") }.count, 1)
        for tool in ["get_job", "cancel_job"] {
            var arguments: [String: Any] = args
            if tool == "get_job" { arguments["wait_seconds"] = 0 }
            let partial = try request(tool, arguments)
            XCTAssertEqual(partial["state"] as? String, "pending")
            XCTAssertEqual(partial["documents"] as? [[String: String]], items)
            XCTAssertEqual(partial["next_step"] as? String, hint)
        }
        XCTAssertEqual(mayStart?(), true)
        try publish(1, another)
        XCTAssertEqual(mayStart?(), false)
        completeBatch?(nil)
        completeBatch?(nil)
        XCTAssertThrowsError(try publish(1, another))
        XCTAssertTrue(GTKTest.pump(until: { job.state == "completed" }, timeout: 4))
        let final = try request("get_job", args)
        XCTAssertEqual(final["state"] as? String, "completed")
        XCTAssertNil(final["output_path"])
        let outputs = try XCTUnwrap(final["documents"] as? [[String: String]])
        XCTAssertEqual(outputs.count, 2)
        let repeated = try request("get_job", args)
        XCTAssertEqual(repeated["documents"] as? [[String: String]], outputs)
        let terminal = try request("cancel_job", args)
        let records = try XCTUnwrap(terminal["documents"] as? [[String: String]])
        XCTAssertTrue(records.allSatisfy { $0["output_path"] == nil })
        let saved = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.contains("-semnat-") }
        XCTAssertEqual(saved.count, 2)
        for (item, bytes) in zip(outputs, [original, another]) {
            let url = root.appendingPathComponent(try XCTUnwrap(item["output_filename"]))
            XCTAssertEqual(url.path, item["output_path"])
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(item["output_sha256"], bytes.sha256().hexString)
        }
    }

    private func publish(_ index: Int, _ bytes: Data) throws {
        let write = try XCTUnwrap(save)
        var response: Result<Void, Error>?
        DispatchQueue.global().async {
            let result = Result { try write(index, bytes) }
            onMain { response = result }
        }
        XCTAssertTrue(GTKTest.pump(until: { response != nil }, timeout: 4))
        try XCTUnwrap(response).get()
    }

    private func startBatch() throws -> MCPJob {
        _ = try Fixtures.pdf(pages: 1, in: root, name: "second.pdf")
        _ = try request("prepare_signing_batch", ["documents": [["filename": "test.pdf"], ["filename": "second.pdf"]]])
        return try XCTUnwrap(job)
    }

    func testBatchCancelsOneReview() throws {
        let job = try startBatch()
        let args = ["job_id": job.id.uuidString]
        XCTAssertEqual(try request("cancel_job", args)["state"] as? String, "pending")
        XCTAssertTrue(cancelled)
        XCTAssertEqual(mayStart?(), false)
        completeBatch?(CancellationError())
        XCTAssertEqual(try request("get_job", args)["state"] as? String, "cancelled")
        XCTAssertEqual(reviewCount, 1)
    }

    func testBatchPreservesPartialOutputsOnCancellation() throws {
        try checkPartialBatch(error: CancellationError(), state: "cancelled")
    }

    func testBatchPreservesPartialOutputsOnFailure() throws {
        try checkPartialBatch(error: AppController.AgentSigningError.phone("PRIVATE_DETAIL"), state: "failed")
    }

    func testRevocationKeepsInFlightOutputButDeniesFurtherSignaturesAndAccess() throws {
        let job = try startBatch()
        job.signingStarted()
        XCTAssertEqual(mayStart?(), true)
        jobs.updateClients([second.0])
        XCTAssertEqual(mayStart?(), false)
        XCTAssertThrowsError(try publish(0, batch[0].bytes))
        completeBatch?(CancellationError())
        XCTAssertEqual(job.state, "cancelled")
        _ = try call("get_job", ["job_id": job.id.uuidString], status: 401)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let saved = files.filter { $0.lastPathComponent.contains("-semnat-") }
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(saved.first)), batch[0].bytes)
    }

    func testBatchRejectsPublicationBeforeApprovalAndStopsOnWriteFailure() throws {
        let job = try startBatch()
        XCTAssertThrowsError(try publish(0, batch[0].bytes))
        job.signingStarted()
        XCTAssertThrowsError(try publish(0, Data()))
        XCTAssertEqual(mayStart?(), false)
        XCTAssertThrowsError(try publish(1, batch[1].bytes))
        completeBatch?(CancellationError())
        XCTAssertTrue(GTKTest.pump(until: { job.state == "failed" }, timeout: 4))
        let final = try request("get_job", ["job_id": job.id.uuidString])
        XCTAssertEqual(final["error"] as? String, "SIGNED_OUTPUT_NOT_SAVED")
        let outputs = try XCTUnwrap(final["documents"] as? [[String: String]])
        XCTAssertNil(outputs.first?["output_path"])
        XCTAssertNil(outputs.last?["output_sha256"])
        XCTAssertNil(outputs.last?["output_path"])
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(files.contains { $0.contains("-semnat-") })
        XCTAssertEqual(reviewCount, 1)
    }

    func testWriteFailureKeepsPreviouslyPublishedFilesAndReturnsOnlyTheirPaths() throws {
        let job = try startBatch()
        job.signingStarted()
        try publish(0, batch[0].bytes)
        XCTAssertThrowsError(try publish(1, Data()))
        XCTAssertEqual(mayStart?(), false)
        completeBatch?(CancellationError())
        let final = try request("get_job", ["job_id": job.id.uuidString])
        XCTAssertEqual(final["state"] as? String, "failed")
        XCTAssertEqual(final["error"] as? String, "SIGNED_OUTPUT_NOT_SAVED")
        let outputs = try XCTUnwrap(final["documents"] as? [[String: String]])
        let path = try XCTUnwrap(outputs.first?["output_path"])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), batch[0].bytes)
        XCTAssertEqual(outputs.first?["output_sha256"], batch[0].hash)
        XCTAssertNil(outputs.last?["output_path"])
        XCTAssertNil(outputs.last?["output_sha256"])
    }

    private func checkPartialBatch(error: Error, state: String) throws {
        let job = try startBatch()
        job.signingStarted()
        try publish(0, batch[0].bytes)
        completeBatch?(error)
        XCTAssertTrue(GTKTest.pump(until: { job.state == state }, timeout: 4))
        let final = try request("get_job", ["job_id": job.id.uuidString])
        XCTAssertFalse(final.description.contains("PRIVATE_DETAIL"))
        XCTAssertEqual(final["state"] as? String, state)
        let outputs = try XCTUnwrap(final["documents"] as? [[String: String]])
        XCTAssertEqual(outputs.count, 2)
        XCTAssertNotNil(outputs.first?["output_path"])
        XCTAssertNil(outputs.last?["output_path"])
        XCTAssertTrue(try XCTUnwrap(final["next_step"] as? String).contains("Never sign again"))
        XCTAssertEqual(reviewCount, 1)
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
