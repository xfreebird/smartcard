#if os(macOS)
import Foundation
import MoldSignKit

/// The job holds metadata only. The immutable bytes captured before approval go directly
/// to the signer. A status query cannot fetch the PDF, a certificate, or a PIN.
@MainActor
final class MacMCPJob {
    let id = UUID()
    let client: MacMCPClient
    let filename: String
    let hash: String
    let stamp: PDFStampPlacement?
    let deadline: ContinuousClock.Instant
    private(set) var state = "awaiting_user"
    private var outcome: [String: String] = [:]
    private var cancellationState: String?
    var cancelReview: (() -> Void)?

    init(client: MacMCPClient, filename: String, hash: String, timeout: Duration,
         stamp: PDFStampPlacement? = nil) {
        self.client = client
        self.filename = filename
        self.hash = hash
        self.stamp = stamp
        deadline = .now + timeout
    }

    var authorized: Bool { state == "awaiting_user" && .now < deadline }
    var result: [String: String] {
        var fields = outcome
        fields["job_id"] = id.uuidString
        // Device-specific stages (including a cancellation racing approval)
        // stay inside the app. Every unfinished request looks the same to MCP.
        switch state {
        case "completed", "failed", "expired", "cancelled": fields["state"] = state
        default: fields["state"] = "pending"
        }
        fields["input_sha256"] = hash
        return fields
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
        state = "signing"
        cancelReview = nil
    }

    func finish(output: String, hash: String) {
        state = "completed"
        outcome = ["output_filename": output, "output_sha256": hash]
    }

    func outputNotSaved() {
        outcome = ["error": "SIGNED_OUTPUT_NOT_SAVED"]
        state = "failed"
    }

    func fail(_ error: Error) {
        if state == "awaiting_user", !authorized || error is CancellationError { cancel() }
        if let cancellationState, state == "cancelling" { state = cancellationState; return }
        guard state == "awaiting_user" || state == "signing" else { return }
        // Never serialize a hardware error, even one that looks like a safe code.
        outcome = ["error": "SIGNING_NOT_CONFIRMED"]
        state = "failed"
    }
}

/// A running listener owns one set of jobs and one folder grant. Changing that
/// grant invalidates the entire session, including reads already in flight.
@MainActor
final class MacMCPJobs {
    typealias Sign = @MainActor (MacMCPJob, Data) async throws -> Data
    private let folder: MacMCPFolder
    private let sign: Sign
    private let timeout: Duration
    private var clients: [MacMCPClient]
    private var history: [MacMCPJob] = []
    private var active: MacMCPJob?
    private var reading = false
    private var nextPrompt = ContinuousClock.now

    init(folder: MacMCPFolder, clients: [MacMCPClient], timeout: Duration = .seconds(300),
         sign: @escaping Sign) {
        self.folder = folder
        self.clients = clients
        self.timeout = timeout
        self.sign = sign
    }

    func updateClients(_ clients: [MacMCPClient]) {
        self.clients = clients
        if let active, !owns(active.client) { active.cancel() }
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

    private func execute(_ call: MacMCPCall, client: MacMCPClient) async -> [String: String] {
        guard owns(client) else { return ["error": "ACCESS_REVOKED"] }
        switch call {
        case .getJob(let id), .cancelJob(let id):
            history.removeAll { $0 !== active && .now >= $0.deadline + .seconds(3600) }
            guard let job = history.first(where: { $0.id == id && $0.client.id == client.id }) else {
                return ["error": "JOB_NOT_FOUND"]
            }
            if case .cancelJob = call { job.cancel() }
            return job.result
        case .prepareSigning(let filename, _), .verifyPDF(let filename):
            // Bound both the number of live buffers and foreground approval prompts.
            guard !reading else { return ["error": "BUSY"] }
            if case .prepareSigning = call, active != nil || .now < nextPrompt { return ["error": "BUSY"] }
            reading = true
            defer { reading = false }
            let folder = folder
            let verify: Bool
            if case .verifyPDF = call { verify = true } else { verify = false }
            let read = await Task.detached(priority: .userInitiated) { () -> (Data, String, [String:String])? in
                guard let pdf = try? folder.readPDF(named: filename) else { return nil }
                let hash = pdf.sha256().hexString
                guard verify else { return (pdf, hash, [:]) }
                let reports = Validator.validatePDF(pdf)
                let status: String
                if reports.isEmpty { status = "no_recognized_signature" }
                else if reports.contains(where: { !$0.signatureValid || !$0.contentIntact }) { status = "invalid" }
                else { status = reports.allSatisfy(\.chainTrusted) ? "valid" : "unconfirmed" }
                return (pdf, hash, ["status": status, "signature_count": String(reports.count), "input_sha256": hash])
            }.value
            guard let (bytes, hash, report) = read else { return ["error": "PDF_UNAVAILABLE"] }
            guard owns(client), !Task.isCancelled else { return ["error": "CANCELLED"] }
            if verify { return report }
            guard folder.canSave else { return ["error": "FOLDER_NOT_WRITABLE"] }
            var stamp: PDFStampPlacement?
            if case .prepareSigning(_, let suggestion?) = call {
                // Resolve "last" and page ranges against the exact bytes to be reviewed.
                let count = await Task.detached(priority: .userInitiated) {
                    PDFStampDocument.pageSizes(bytes)?.count
                }.value
                guard owns(client), !Task.isCancelled else { return ["error": "CANCELLED"] }
                guard let count, var placement = suggestion.placement(pageCount: count) else {
                    return ["error": "INVALID_STAMP"]
                }
                placement.documentSHA256 = hash
                stamp = placement
            }
            let job = MacMCPJob(client: client, filename: filename, hash: hash, timeout: timeout, stamp: stamp)
            nextPrompt = .now + .seconds(5)
            active = job
            if history.count >= 64 { history.removeFirst() }
            history.append(job)
            Task { await run(job, bytes: bytes) }
            return job.result
        }
    }

    private func run(_ job: MacMCPJob, bytes: Data) async {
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
            let signed = try await sign(job, bytes)
            guard job.state == "signing" else { job.fail(CancellationError()); return }
            let (folder, name, id) = (folder, job.filename, job.id)
            let result = await Task.detached { () -> (String, String)? in
                guard let file = try? folder.saveSignedPDF(signed, originalName: name, id: id) else { return nil }
                return (file, signed.sha256().hexString)
            }.value
            guard let (output, hash) = result else { job.outputNotSaved(); return }
            job.finish(output: output, hash: hash)
        } catch {
            job.fail(error)
        }
    }
}
#endif
