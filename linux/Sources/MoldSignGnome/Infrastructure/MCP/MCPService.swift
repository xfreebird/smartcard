import Foundation

struct MCPSettings: Codable, Equatable {
    var enabled = false
    var selection: MCPFolder.Selection?
    var clients: [MCPClient] = []

    func canAdd(_ name: String) -> Bool {
        guard selection != nil, clients.count < 16, let name = MCPClient.validatedName(name) else { return false }
        return !clients.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
}

/// The application owns exactly one loopback listener and one directory grant.
/// Disabling the service invalidates every outstanding approval before returning.
final class MCPService {
    private weak var controller: AppController?
    private var jobs: MCPJobs?
    private var listener: MCPListener?
    var running: Bool { listener != nil }
    var status: String {
        guard let controller, !controller.isDemo else { return L10n.text(.automation_mcp_demo) }
        if running { return L10n.text(.automation_mcp_running) }
        return L10n.text(controller.settings.mcp.enabled ? .automation_mcp_unavailable : .automation_mcp_off)
    }

    init(controller: AppController) {
        self.controller = controller
    }

    func start() {
        guard let controller, !controller.isDemo, controller.settings.mcp.enabled,
              let selection = controller.settings.mcp.selection else { return }
        if let jobs {
            jobs.updateClients(controller.settings.mcp.clients)
            return
        }
        guard let folder = try? MCPFolder(selection: selection), folder.canSave else { return }
        let batch: MCPJobs.SignBatch = { [weak controller] job, documents, mayStart, save, done in
            guard let controller else { done(CancellationError()); return }
            job.cancelReview = { [weak controller] in controller?.cancelAgentPreview() }
            controller.signAgentBatch(documents, folder: URL(fileURLWithPath: selection.path), client: job.client.name,
                                      authorized: { job.authorized }, willSign: { job.signingStarted() },
                                      mayStart: mayStart, save: save) { error in
                if let error, case AppController.AgentSigningError.cancelled = error {
                    done(CancellationError())
                } else {
                    done(error)
                }
            }
        }
        let session = MCPJobs(folder: folder, clients: controller.settings.mcp.clients,
                              signBatch: batch) { [weak controller] job, pdf, done in
            guard let controller else { done(.failure(CancellationError())); return }
            job.cancelReview = { [weak controller] in controller?.cancelAgentPreview() }
            controller.signAgentPDF(pdf, name: job.filename, stagingURL: URL(fileURLWithPath: selection.path)
                .appendingPathComponent(job.filename), client: job.client.name, suggestion: job.stamp,
                authorized: { job.authorized }, willSign: { job.signingStarted() }) { result in
                    if case .failure(AppController.AgentSigningError.cancelled) = result {
                        done(.failure(CancellationError()))
                    } else {
                        done(result)
                    }
                }
        }
        listener = try? MCPListener { token, body, version in
            await session.respond(token: token, body: body, version: version)
        }
        if running { jobs = session }
    }

    func stop() {
        jobs?.updateClients([])
        jobs = nil
        listener = nil
    }
}
