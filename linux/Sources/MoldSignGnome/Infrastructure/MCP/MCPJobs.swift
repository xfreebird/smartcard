import Foundation
import MoldSignKit

/// The job holds metadata only. The immutable bytes captured before approval go directly
/// to the signer. A status query cannot fetch the PDF, a certificate, or a PIN.
final class MCPJob {
    let id = UUID()
    let client: MCPClient
    let filename: String
    let hash: String
    let stamp: PDFStampPlacement?
    let deadline: ContinuousClock.Instant
    private(set) var state = "awaiting_user"
    private var outcome: [String: String] = [:]
    private var cancellationState: String?
    var cancelReview: (() -> Void)?

    init(client: MCPClient, filename: String, hash: String, timeout: Duration,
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
final class MCPJobs {
    typealias Sign = (MCPJob, Data, @escaping (Result<Data, Error>) -> Void) -> Void
    private let folder: MCPFolder
    private let sign: Sign
    private let timeout: UInt32
    private var clients: [MCPClient]
    private var history: [MCPJob] = []
    private var active: MCPJob?
    private var reading = false
    private var nextPrompt = ContinuousClock.now

    init(folder: MCPFolder, clients: [MCPClient], timeout: UInt32 = 300_000,
         sign: @escaping Sign) {
        self.folder = folder
        self.clients = clients
        self.timeout = timeout
        self.sign = sign
    }

    func updateClients(_ clients: [MCPClient]) {
        self.clients = clients
        if let active, !owns(active.client) { active.cancel() }
        history.removeAll { !owns($0.client) }
    }

    private func owns(_ client: MCPClient) -> Bool { clients.contains { $0.id == client.id } }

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

    private func execute(_ call: MCPCall, client: MCPClient, reply: @escaping ([String: String]) -> Void) {
        guard owns(client) else { reply(["error": "ACCESS_REVOKED"]); return }
        switch call {
        case .getJob(let id), .cancelJob(let id):
            history.removeAll { $0 !== active && .now >= $0.deadline + .seconds(3600) }
            guard let job = history.first(where: { $0.id == id && $0.client.id == client.id }) else {
                reply(["error": "JOB_NOT_FOUND"]); return
            }
            if case .cancelJob = call { job.cancel() }
            reply(job.result)
        case .prepareSigning(let filename, _), .verifyPDF(let filename):
            guard !reading else { reply(["error": "BUSY"]); return }
            if case .prepareSigning = call, active != nil || .now < nextPrompt { reply(["error": "BUSY"]); return }
            reading = true
            DispatchQueue.global(qos: .userInitiated).async { [folder] in
                let input = Self.inspect(folder, filename, call)
                onMain {
                    self.reading = false
                    guard self.owns(client) else { reply(["error": "ACCESS_REVOKED"]); return }
                    switch input {
                    case .report(let report): reply(report)
                    case .sign(let bytes, let hash, let stamp):
                        let job = MCPJob(client: client, filename: filename, hash: hash,
                                         timeout: .milliseconds(self.timeout), stamp: stamp)
                        self.nextPrompt = .now + .seconds(5)
                        self.active = job
                        if self.history.count >= 64 { self.history.removeFirst() }
                        self.history.append(job)
                        reply(job.result)
                        self.run(job, bytes: bytes)
                    }
                }
            }
        }
    }

    private enum Input {
        case report([String: String])
        case sign(Data, String, PDFStampPlacement?)
    }

    private static func inspect(_ folder: MCPFolder, _ filename: String, _ call: MCPCall) -> Input {
        guard let pdf = try? folder.readPDF(named: filename) else { return .report(["error": "PDF_UNAVAILABLE"]) }
        let hash = pdf.sha256().hexString
        if case .verifyPDF = call {
            let reports = Validator.validatePDF(pdf)
            let status: String
            if reports.isEmpty { status = "no_recognized_signature" }
            else if reports.contains(where: { !$0.signatureValid || !$0.contentIntact }) { status = "invalid" }
            else { status = reports.allSatisfy(\.chainTrusted) ? "valid" : "unconfirmed" }
            return .report(["status": status, "signature_count": String(reports.count), "input_sha256": hash])
        }
        guard folder.canSave else { return .report(["error": "FOLDER_NOT_WRITABLE"]) }
        var stamp: PDFStampPlacement?
        if case .prepareSigning(_, let suggestion?) = call {
            guard let count = PDFStampDocument.pageSizes(pdf)?.count,
                  var placement = suggestion.placement(pageCount: count) else {
                return .report(["error": "INVALID_STAMP"])
            }
            placement.documentSHA256 = hash
            stamp = placement
        }
        return .sign(pdf, hash, stamp)
    }

    private func run(_ job: MCPJob, bytes: Data) {
        after(milliseconds: timeout) { [weak job] in job?.cancel() }
        sign(job, bytes) { result in
            job.cancelReview = nil
            switch result {
            case .failure(let error):
                job.fail(error)
                self.active = nil
            case .success(let signed):
                guard job.state == "signing" else {
                    job.fail(CancellationError()); self.active = nil; return
                }
                DispatchQueue.global(qos: .userInitiated).async { [folder = self.folder] in
                    let output = try? folder.saveSignedPDF(signed, originalName: job.filename, id: job.id)
                    let hash = signed.sha256().hexString
                    onMain {
                        if let output { job.finish(output: output, hash: hash) } else { job.outputNotSaved() }
                        self.active = nil
                    }
                }
            }
        }
    }
}
