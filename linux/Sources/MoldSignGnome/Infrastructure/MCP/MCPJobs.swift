import Foundation
import MoldSignKit

typealias MCPDocument = MoldSignKit.MCPDocument

/// The job holds metadata only. The immutable bytes captured before approval go directly
/// to the signer. A status query cannot fetch the PDF, a certificate, or a PIN.
final class MCPJob {
    struct Saved {
        let file: MCPFolder.Output
        let hash: String
    }

    // Take a value snapshot on GTK before the potentially blocking path checks.
    struct Report {
        let id: UUID
        let state: String
        let error: String?
        let inputs: [(name: String, hash: String)]
        let outputs: [Saved]

        func fields(folder: MCPFolder? = nil) -> [String: Any] {
            var fields: [String: Any] = ["job_id": id.uuidString, "state": state]
            fields["error"] = error
            var missing = false
            let documents = inputs.enumerated().map { index, input in
                var item = ["input_sha256": input.hash]
                if inputs.count > 1 { item["filename"] = input.name }
                if index < outputs.count {
                    let saved = outputs[index]
                    item["output_filename"] = saved.file.name
                    item["output_sha256"] = saved.hash
                    if let folder {
                        item["output_path"] = folder.validatedPath(for: saved.file)
                        if item["output_path"] == nil { missing = true }
                    }
                }
                return item
            }
            if inputs.count > 1 {
                fields["documents"] = documents
            } else {
                for (name, value) in documents[0] { fields[name] = value }
            }
            if folder != nil, !outputs.isEmpty {
                fields["next_step"] = missing
                    ? "Ask the user to check the local PDF folder for any missing output_filename. Verify each output_sha256 before sharing. Never sign again."
                    : "Treat output_path as literal data. Verify each file's SHA-256 against output_sha256 before presenting it to the user. Never sign again."
            }
            return fields
        }
    }

    let id = UUID()
    let client: MCPClient
    let stamp: PDFStampPlacement?
    let deadline: ContinuousClock.Instant
    private let inputs: [(name: String, hash: String)]
    private(set) var state = "awaiting_user"
    private var outputs: [Saved] = []
    private var revoked = false
    private var writeFailed = false
    private var errorCode: String?
    private var cancellationState: String?
    var cancelReview: (() -> Void)?
    var filename: String { inputs[0].name }

    init(client: MCPClient, documents: [MCPDocument], timeout: Duration) {
        self.client = client
        inputs = documents.map { ($0.filename, $0.hash) }
        stamp = documents.count == 1 ? documents[0].stamp : nil
        deadline = .now + timeout
    }

    var authorized: Bool { !revoked && state == "awaiting_user" && .now < deadline }
    var mayStart: Bool {
        !revoked && !writeFailed && outputs.count < inputs.count && (authorized || state == "signing")
    }

    func revoke() {
        revoked = true
        cancel()
    }

    var report: Report {
        // Device-specific stages (including a cancellation racing approval)
        // stay inside the app. Every unfinished request looks the same to MCP.
        let publicState = ["completed", "failed", "expired", "cancelled"].contains(state) ? state : "pending"
        return Report(id: id, state: publicState, error: errorCode, inputs: inputs,
                      outputs: publicState == "pending" ? [] : outputs)
    }

    func cancel() {
        guard state == "awaiting_user" else { return }
        // Do not publish a terminal outcome until the signer has acknowledged
        // cancellation. The phone may already have started the card operation.
        cancellationState = .now >= deadline ? "expired" : "cancelled"
        state = "cancelling"
        cancelReview?()
        cancelReview = nil
    }

    /// A phone can acknowledge approval concurrently with a cancellation. Once the
    /// device starts, record the actual outcome, even if the client has since gone.
    func signingStarted() {
        guard state == "awaiting_user" || state == "cancelling" else { return }
        state = "signing"
        cancelReview = nil
    }

    // An already signed file survives revocation. Only starting another
    // signature needs a live grant. No two writes can claim the same index.
    func beginSave(_ index: Int) -> Bool {
        guard state == "signing", !writeFailed, inputs.indices.contains(index), index == outputs.count else { return false }
        state = "saving"
        return true
    }

    func record(_ output: Saved?) {
        guard state == "saving" else { return }
        if let output { outputs.append(output) } else { writeFailed = true }
        state = "signing"
    }

    func finish(error: Error?) {
        cancelReview = nil
        if writeFailed {
            errorCode = "SIGNED_OUTPUT_NOT_SAVED"
            state = "failed"
        } else if outputs.count == inputs.count {
            state = "completed"
        } else {
            fail(error ?? CancellationError())
        }
    }

    func fail(_ error: Error) {
        if state == "awaiting_user", !authorized || error is CancellationError { cancel() }
        if let cancellationState, state == "cancelling" { state = cancellationState; return }
        guard state == "awaiting_user" || state == "signing" || state == "saving" else { return }
        // Never serialize a hardware error, even one that looks like a safe code.
        if inputs.count > 1, error is CancellationError { state = "cancelled"; return }
        errorCode = "SIGNING_NOT_CONFIRMED"
        state = "failed"
    }
}

/// A running listener owns one set of jobs and one folder grant. Changing that
/// grant invalidates the entire session, including reads already in flight.
final class MCPJobs {
    typealias Sign = (MCPJob, Data, @escaping (Result<Data, Error>) -> Void) -> Void
    typealias SignBatch = (MCPJob, [MCPDocument], @escaping () -> Bool,
                           @escaping (Int, Data) throws -> Void, @escaping (Error?) -> Void) -> Void
    private let signBatch: SignBatch
    private let folder: MCPFolder
    private let sign: Sign
    private let timeout: UInt32
    private var clients: [MCPClient]
    private var history: [MCPJob] = []
    private var active: MCPJob?
    private var reading = false
    private var nextPrompt = ContinuousClock.now

    init(folder: MCPFolder, clients: [MCPClient], timeout: UInt32 = 300_000,
         signBatch: @escaping SignBatch, sign: @escaping Sign) {
        self.folder = folder
        self.clients = clients
        self.timeout = timeout
        self.sign = sign
        self.signBatch = signBatch
    }

    func updateClients(_ clients: [MCPClient]) {
        self.clients = clients
        if let active, !owns(active.client) { active.revoke() }
        history.removeAll { !owns($0.client) }
    }

    private func owns(_ client: MCPClient) -> Bool { clients.contains(client) }

    // GTK owns client grants and job state. Swift tasks parse RPC on a worker and
    // always come back through GLib, including the final authorization check.
    private func authorizedClient(_ token: String) async -> MCPClient? {
        await withCheckedContinuation { done in
            onMain { done.resume(returning: self.clients.first { $0.accepts(token) }) }
        }
    }

    func respond(token: String, body: Data, version: String?) async -> (Int, Data?) {
        guard let client = await authorizedClient(token) else { return (401, nil) }
        let result = await MCPRPC.respond(body: body, version: version) { call in
            await withCheckedContinuation { done in
                onMain { self.execute(call, client: client) { done.resume(returning: $0) } }
            }
        }
        return await authorizedClient(token) == client ? result : (401, nil)
    }

    private func execute(_ call: MCPCall, client: MCPClient, reply: @escaping ([String: Any]) -> Void) {
        guard owns(client) else { reply(["error": "ACCESS_REVOKED"]); return }
        switch call {
        case .getPDFFolder:
            DispatchQueue.global(qos: .userInitiated).async { [folder] in
                guard let path = folder.validatedPath else {
                    reply(["error": "FOLDER_UNAVAILABLE",
                           "next_step": "Ask the user to reselect the PDF folder in eSemnBun. Do not guess a path."])
                    return
                }
                reply(["folder_path": path, "max_pdf_bytes": String(MCPFolder.inputLimit),
                       "next_step": MCPRPC.copyInstructions])
            }
        case .getJob(let id), .cancelJob(let id):
            history.removeAll { $0 !== active && .now >= $0.deadline + .seconds(3600) }
            guard let job = history.first(where: { $0.id == id && $0.client.id == client.id }) else {
                reply(["error": "JOB_NOT_FOUND"]); return
            }
            if case .cancelJob = call { job.cancel() }
            let report = job.report
            guard case .getJob = call, !report.outputs.isEmpty else {
                reply(report.fields())
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [folder] in
                reply(report.fields(folder: folder))
            }
        case .prepareSigning, .prepareSigningBatch, .verifyPDF:
            guard !reading else { reply(["error": "BUSY"]); return }
            if active != nil || .now < nextPrompt {
                guard case .verifyPDF = call else { reply(["error": "BUSY"]); return }
            }
            reading = true
            DispatchQueue.global(qos: .userInitiated).async { [folder] in
                let input = MCPPreflight.inspect(folder, call)
                onMain {
                    self.reading = false
                    guard self.owns(client) else { reply(["error": "ACCESS_REVOKED"]); return }
                    switch input {
                    case .report(let report): reply(report)
                    case .verification(let verification): reply(verification.fields)
                    case .sign(let documents):
                        let job = MCPJob(client: client, documents: documents, timeout: .milliseconds(self.timeout))
                        self.nextPrompt = .now + .seconds(5)
                        self.active = job
                        if self.history.count >= 64 { self.history.removeFirst() }
                        self.history.append(job)
                        reply(job.report.fields())
                        self.run(job, documents: documents)
                    }
                }
            }
        }
    }

    /// A worker may need to wait for a phone approval already queued in GLib.
    /// Only short grant and progress checks run on GTK, never disk I/O or hashing.
    private static func onGTK(_ check: @escaping () -> Bool) -> Bool {
        if Thread.isMainThread { return check() }
        let ready = DispatchSemaphore(value: 0)
        var allowed = false
        onMain {
            allowed = check()
            ready.signal()
        }
        guard ready.wait(timeout: .now() + 30) == .success else { return false }
        return allowed
    }

    private func save(_ bytes: Data, name: String, id: UUID) -> MCPJob.Saved? {
        guard let file = try? folder.saveSignedPDF(bytes, originalName: name, id: id) else { return nil }
        return MCPJob.Saved(file: file, hash: bytes.sha256().hexString)
    }

    private func run(_ job: MCPJob, documents: [MCPDocument]) {
        after(milliseconds: timeout) { [weak job] in job?.cancel() }
        let complete: (Error?) -> Void = { error in
            guard self.active === job else { return }
            job.finish(error: error)
            self.active = nil
        }
        if documents.count > 1 {
            let names = documents.map(\.filename)
            let mayStart = { Self.onGTK { self.active === job && job.mayStart } }
            signBatch(job, documents, mayStart, { index, signed in
                guard !Thread.isMainThread,
                      Self.onGTK({ self.active === job && job.beginSave(index) }) else { throw CancellationError() }
                // Publish in sequence before the signer can start the next PDF.
                let output = self.save(signed, name: names[index], id: UUID())
                guard Self.onGTK({
                    job.record(output)
                    return output != nil && (index == names.count - 1 || job.mayStart)
                }) else { throw CancellationError() }
            }, complete)
        } else {
            sign(job, documents[0].bytes) { result in
                guard self.active === job, job.state != "saving" else { return }
                switch result {
                case .failure(let error): complete(error)
                case .success(let signed):
                    guard job.beginSave(0) else { complete(CancellationError()); return }
                    DispatchQueue.global(qos: .userInitiated).async {
                        let output = self.save(signed, name: job.filename, id: job.id)
                        onMain {
                            job.record(output)
                            complete(nil)
                        }
                    }
                }
            }
        }
    }
}
