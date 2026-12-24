import Foundation
import Observation
import MoldSignKit

/// The Mac app owns this endpoint. It has no dependency on the CLI, the standalone
/// request directory or the website bridge. All three have independent opt-ins.
@MainActor @Observable
final class MacMCPService {
    static let shared = MacMCPService()
    static let maxClients = 16
    enum Status { case off, starting, running, unavailable }
    private static let key = "macLocalMCP.v1"
    private struct Configuration: Codable {
        var enabled = false
        var bookmark: Data?
        var clients: [MacMCPClient] = []
    }
    private enum ConfigurationError: Error { case unavailable, invalidClient }
    private let defaults = AppPreferencesStore.defaults
    private let listener = MacMCPListener()
    private weak var model: AppModel?
    private var jobs: MacMCPJobs?
    private var config: Configuration
    private(set) var folderURL: URL?
    // The saved switch can be on while the listener is still binding its port.
    private(set) var status: Status = .off
    var hasFolder: Bool { config.bookmark != nil }
    var enabled: Bool { config.enabled }
    var clients: [MacMCPClient] { config.clients }

    private init() {
        config = defaults.data(forKey: Self.key).flatMap {
            try? PropertyListDecoder().decode(Configuration.self, from: $0)
        } ?? Configuration()
        if let bookmark = config.bookmark {
            folderURL = try? MacMCPFolder(bookmark: bookmark).url
        }
    }

    func start(model: AppModel) {
        self.model = model
        refresh()
    }

    func stop() {
        jobs?.updateClients([])
        jobs = nil
        listener.stop()
        status = .off
    }

    func refresh() {
        stop()
        guard let model, !model.demoMode, enabled, let bookmark = config.bookmark else { return }
        status = .starting
        do {
            let folder = try MacMCPFolder(bookmark: bookmark)
            folderURL = folder.url
            let session = MacMCPJobs(folder: folder, clients: clients, signBatch: { [weak model] job, documents, save in
                try await Self.withReview(model, job: job) { review in
                    try await review.signBatch(documents: documents, client: job.client.name,
                                               authorized: { job.authorized },
                                               willSign: { job.signingStarted() }, signed: save)
                }
            }) { [weak model] job, pdf in
                try await Self.withReview(model, job: job) { review in
                    try await review.sign(pdf: pdf, name: job.filename, hash: job.hash,
                                          client: job.client.name, stamp: job.stamp,
                                          authorized: { job.authorized },
                                          willSign: { job.signingStarted() })
                }
            }
            jobs = session
            try listener.start(onState: { [weak self, weak session] ready in
                guard let self, let session, self.jobs === session else { return }
                if !ready { self.stop() }
                self.status = ready ? .running : .unavailable
            }, handler: { [weak session] token, data, version in
                guard let session else { return (401, nil) }
                return await session.respond(token: token, body: data, version: version)
            })
        } catch {
            if jobs == nil { folderURL = nil }
            stop()
            status = .unavailable
        }
    }

    private static func withReview<Result>(_ model: AppModel?, job: MacMCPJob,
                                           _ body: (MacAgentApproval) async throws -> Result) async throws -> Result {
        guard let model, !model.demoMode else { throw CancellationError() }
        let review = MacAgentApproval(model: model)
        job.cancelReview = { review.cancel() }
        defer { job.cancelReview = nil }
        do {
            return try await body(review)
        } catch AppModel.AgentSigningError.cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if case AppModel.AgentSigningError.noCard = error {
                model.lastError = PresentedError(messageText: .localized(.automation_mcp_no_signer),
                                                 recoveryText: .verbatim(""))
            }
            // Only the local app may see the original signing error.
            throw ConfigurationError.unavailable
        }
    }

    private func persist(_ next: Configuration) throws {
        let data = try PropertyListEncoder().encode(next)
        defaults.set(data, forKey: Self.key)
        config = next
    }

    func setEnabled(_ enabled: Bool) {
        guard !enabled || (folderURL != nil && model?.demoMode == false) else { return }
        var next = config
        next.enabled = enabled
        do {
            try persist(next)
            refresh()
        } catch { forgetFolder() }
    }

    func chooseFolder(_ url: URL) throws {
        guard model?.demoMode == false else { throw ConfigurationError.unavailable }
        let bookmark = try MacMCPFolder.select(url: url)
        let folder = try MacMCPFolder(bookmark: bookmark)
        try persist(Configuration(bookmark: bookmark))
        stop()
        folderURL = folder.url
    }

    func forgetFolder() {
        stop()
        defaults.removeObject(forKey: Self.key)
        config = Configuration()
        folderURL = nil
    }

    func availableClientName(_ raw: String) -> String? {
        guard let name = MacMCPClient.validatedName(raw),
              !clients.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return name
    }

    func createClient(name: String) throws -> String {
        guard model?.demoMode == false, folderURL != nil, clients.count < Self.maxClients,
              let name = availableClientName(name) else {
            throw ConfigurationError.invalidClient
        }
        let (client, token) = try MacMCPClient.issue(name: name)
        var next = config
        next.clients.append(client)
        try persist(next)
        jobs?.updateClients(clients)
        return token
    }

    func revoke(_ id: UUID) {
        var next = config
        next.clients.removeAll { $0.id == id }
        do {
            try persist(next)
            jobs?.updateClients(clients)
        } catch { forgetFolder() }
    }
}
