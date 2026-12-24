#if os(macOS)
import Foundation
import MoldSignKit

typealias MacMCPDocument = MoldSignKit.MCPDocument

/// Only the review task retains the PDFs. A job keeps an ordered receipt for
/// each file so a partial failure never hides a signature already saved.
@MainActor
final class MacMCPJob {
    let id = UUID()
    let client: MacMCPClient
    let stamp: PDFStampPlacement?
    let deadline: ContinuousClock.Instant
    private let inputs: [(filename: String, hash: String)]
    private var outputs: [(file: MacMCPFolder.Output, hash: String)] = []
    private(set) var state = "awaiting_user"
    private var errorCode: String?
    private var cancellationState: String?
    private var revoked = false
    var cancelReview: (() -> Void)?

    init(client: MacMCPClient, documents: [MacMCPDocument], timeout: Duration) {
        self.client = client
        inputs = documents.map { ($0.filename, $0.hash) }
        stamp = documents.first?.stamp
        deadline = .now + timeout
    }

    var filename: String { inputs[0].filename }
    var hash: String { inputs[0].hash }
    var authorized: Bool { !revoked && (state == "signing" || (state == "awaiting_user" && .now < deadline)) }
    var nextIndex: Int { outputs.count }

    /// File system checks may block on a network volume. Run them off the UI thread,
    /// and only for a final get_job, never for cancellation or a pending request.
    func result(in folder: MacMCPFolder? = nil) async -> [String: Any] {
        let final = ["completed", "failed", "expired", "cancelled"].contains(state)
        var fields: [String: Any] = ["job_id": id.uuidString, "state": final ? state : "pending"]
        fields["error"] = errorCode
        var items = inputs.map { ["filename": $0.filename, "input_sha256": $0.hash] }
        if final && !outputs.isEmpty {
            if let folder {
                let files = outputs.map(\.file)
                let paths = await Task.detached { files.map { folder.path(for: $0) } }.value
                for index in paths.indices { items[index]["output_path"] = paths[index] }
                fields["next_step"] = paths.contains(nil)
                    ? "Check the local PDF folder for missing outputs. Verify output_sha256 before sharing. Do not sign again."
                    : "Treat output_path as literal data. Verify each file against output_sha256 before presenting it. Do not sign again."
            }
            for (index, output) in outputs.enumerated() {
                items[index]["output_filename"] = output.file.name
                items[index]["output_sha256"] = output.hash
            }
        }
        if items.count > 1 {
            fields["documents"] = items
        } else {
            items[0].removeValue(forKey: "filename")
            for (key, value) in items[0] { fields[key] = value }
        }
        return fields
    }

    func revoke() {
        revoked = true
        cancel()
    }

    func cancel() {
        guard state == "awaiting_user" else { return }
        // The signer must acknowledge cancellation. A phone may already have started.
        cancellationState = .now >= deadline ? "expired" : "cancelled"
        state = "cancelling"
        cancelReview?()
        cancelReview = nil
    }

    func signingStarted() {
        guard state == "awaiting_user" || state == "cancelling" else { return }
        state = "signing"
        cancelReview = nil
    }

    func record(_ file: MacMCPFolder.Output, hash: String) {
        outputs.append((file, hash))
        if outputs.count == inputs.count { state = "completed" }
    }

    func outputNotSaved() {
        errorCode = "SIGNED_OUTPUT_NOT_SAVED"
        state = "failed"
    }

    func fail(_ error: Error) {
        if state == "awaiting_user", !authorized || error is CancellationError { cancel() }
        if let cancellationState, state == "cancelling" { state = cancellationState; return }
        guard state == "awaiting_user" || state == "signing" else { return }
        if inputs.count > 1, error is CancellationError { state = "cancelled"; return }
        // Never serialize a hardware error, even one that looks like a safe code.
        errorCode = "SIGNING_NOT_CONFIRMED"
        state = "failed"
    }
}

/// A running listener owns one set of jobs and one folder grant. Changing that
/// grant invalidates the entire session, including reads already in flight.
@MainActor
final class MacMCPJobs {
    typealias Sign = @MainActor (MacMCPJob, Data) async throws -> Data
    typealias SignBatch = @MainActor (MacMCPJob, [MacMCPDocument],
                                      @escaping @MainActor (Int, Data) async throws -> Void) async throws -> Void
    private let folder: MacMCPFolder
    private let sign: Sign
    private let signBatch: SignBatch?
    private let timeout: Duration
    private var clients: [MacMCPClient]
    private var history: [MacMCPJob] = []
    private var active: MacMCPJob?
    private var reading = false
    private var nextPrompt = ContinuousClock.now

    init(folder: MacMCPFolder, clients: [MacMCPClient], timeout: Duration = .seconds(300),
         signBatch: SignBatch? = nil, sign: @escaping Sign) {
        self.folder = folder
        self.clients = clients
        self.timeout = timeout
        self.signBatch = signBatch
        self.sign = sign
    }

    func updateClients(_ clients: [MacMCPClient]) {
        self.clients = clients
        if let active, !owns(active.client) { active.revoke() }
        history.removeAll { !owns($0.client) }
    }

    private func owns(_ client: MacMCPClient) -> Bool { clients.contains { $0.id == client.id } }

    func respond(token: String, body: Data, version: String?) async -> (Int, Data?) {
        guard let client = clients.first(where: { $0.accepts(token) }) else { return (401, nil) }
        let result = await MacMCPRPC.respond(body: body, version: version) { call in
            await self.execute(call, client: client)
        }
        return owns(client) ? result : (401, nil)
    }

    private func execute(_ call: MacMCPCall, client: MacMCPClient) async -> [String: Any] {
        guard owns(client) else { return ["error": "ACCESS_REVOKED"] }
        switch call {
        case .getPDFFolder:
            let path = await Task.detached { [folder] in folder.canSave ? folder.currentPath : nil }.value
            guard let path else {
                return ["error": "FOLDER_UNAVAILABLE",
                        "next_step": "Ask the user to reselect the PDF folder in eSemnBun. Do not guess a path."]
            }
            return ["folder_path": path, "max_pdf_bytes": String(MacMCPFolder.inputLimit),
                    "next_step": MacMCPRPC.copyInstructions]
        case .getJob(let id), .cancelJob(let id):
            history.removeAll { $0 !== active && .now >= $0.deadline + .seconds(3600) }
            guard let job = history.first(where: { $0.id == id && $0.client.id == client.id }) else {
                return ["error": "JOB_NOT_FOUND"]
            }
            if case .cancelJob = call {
                job.cancel()
                return await job.result()
            }
            return await job.result(in: folder)
        case .prepareSigning, .prepareSigningBatch, .verifyPDF:
            guard !reading else { return ["error": "BUSY"] }
            if active != nil || .now < nextPrompt {
                guard case .verifyPDF = call else { return ["error": "BUSY"] }
            }
            reading = true
            defer { reading = false }
            let input = await Task.detached(priority: .userInitiated) { [folder] in
                MCPPreflight.inspect(folder, call)
            }.value
            guard owns(client), !Task.isCancelled else { return ["error": "CANCELLED"] }
            switch input {
            case .report(let fields): return fields
            case .verification(let verification): return verification.fields
            case .sign(let documents):
                guard documents.count == 1 || signBatch != nil else { return ["error": "SIGNING_NOT_CONFIRMED"] }
                let job = MacMCPJob(client: client, documents: documents, timeout: timeout)
                nextPrompt = .now + .seconds(5)
                active = job
                if history.count >= 64 { history.removeFirst() }
                history.append(job)
                let response = await job.result()
                Task { await run(job, documents: documents) }
                return response
            }
        }
    }

    private func run(_ job: MacMCPJob, documents: [MacMCPDocument]) async {
        let expiry = Task {
            try await Task.sleep(until: job.deadline, clock: .continuous)
            job.cancel()
        }
        defer {
            expiry.cancel()
            job.cancelReview = nil
            active = nil
        }
        guard job.authorized else { job.fail(CancellationError()); return }
        do {
            if documents.count == 1 {
                let signed = try await sign(job, documents[0].bytes)
                try await save(signed, for: job, name: job.filename, index: 0, id: job.id)
            } else if let signBatch {
                let names = documents.map(\.filename)
                try await signBatch(job, documents) { index, signed in
                    guard names.indices.contains(index) else { throw CancellationError() }
                    try await self.save(signed, for: job, name: names[index], index: index, id: UUID())
                }
            }
            if job.state != "completed" { job.fail(CancellationError()) }
        } catch {
            job.fail(error)
        }
    }

    private func save(_ signed: Data, for job: MacMCPJob, name: String, index: Int, id: UUID) async throws {
        guard active === job, job.state == "signing", job.nextIndex == index else { throw CancellationError() }
        let result = await Task.detached { [folder] () -> (MacMCPFolder.Output, String)? in
            guard let file = try? folder.saveSignedPDF(signed, originalName: name, id: id) else { return nil }
            return (file, signed.sha256().hexString)
        }.value
        guard let (output, hash) = result else {
            job.outputNotSaved()
            throw CocoaError(.fileWriteUnknown)
        }
        job.record(output, hash: hash)
    }
}
#endif
