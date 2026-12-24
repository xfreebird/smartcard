#if os(macOS)
import Foundation
import LocalAuthentication
import Observation

/// Each presentation still reads the protected item from Keychain. A Settings
/// grant for an older, disconnected copy can never authorize a live card.
@MainActor @Observable
final class IdentityUnlockSession {
    typealias Reader = @MainActor (LAContext, Bool) async throws -> String?

    private enum Scope: Hashable {
        case certificate(Data)
        case localCopy(String)
    }

    private struct Grant {
        let account: String
        let context: LAContext
        let deadline: ContinuousClock.Instant?
    }

    private(set) var minutes: Int
    private var grants: [Scope: Grant] = [:]
    @ObservationIgnored private var pending: (account: String, context: LAContext)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored var onExpire: ((Data) -> Void)?
    @ObservationIgnored var onLocalCopyExpire: ((String) -> Void)?
    private let now: () -> ContinuousClock.Instant

    init(minutes: Int = 15, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.minutes = Self.duration(minutes)
        self.now = now
    }

    static func duration(_ minutes: Int) -> Int {
        [-1, 0, 1, 5, 15, 30, 60].contains(minutes) ? minutes : 15
    }

    func configure(minutes: Int) {
        let duration = Self.duration(minutes)
        guard duration != self.minutes else { return }
        lock()
        self.minutes = duration
    }

    var isUnlocked: Bool { grants.keys.contains(where: { active($0) }) }

    func contains(_ der: Data) -> Bool { active(.certificate(der)) }

    private func active(_ scope: Scope) -> Bool {
        guard let grant = grants[scope] else { return false }
        return grant.deadline.map { $0 > now() } ?? true
    }

    private func expired(_ scope: Scope) {
        switch scope {
        case .certificate(let der): onExpire?(der)
        case .localCopy(let account): onLocalCopyExpire?(account)
        }
    }

    /// Explicit Settings action only. There is no silent or reader-based entry point.
    func loadLocalCopy(account: String, read: Reader) async throws -> String? {
        try await load(scope: .localCopy(account), account: account, silent: false, read: read)
    }

    /// The caller serializes document operations. A silent read is never allowed to
    /// turn into an interactive prompt if its authorization has just expired.
    func load(certificateDER der: Data, account: String, silent: Bool = false,
              read: Reader) async throws -> String? {
        guard !der.isEmpty else { throw CancellationError() }
        return try await load(scope: .certificate(der), account: account, silent: silent, read: read)
    }

    private func load(scope: Scope, account: String, silent: Bool,
                      read: Reader) async throws -> String? {
        try Task.checkCancellation()
        expireDue()
        guard !account.isEmpty, pending == nil else { throw CancellationError() }
        let prior = grants[scope]
        guard prior == nil || prior?.account == account, !silent || prior != nil else { throw CancellationError() }
        let context = prior?.context ?? LAContext()
        pending = (account, context)
        var keep = false
        defer {
            if pending?.context === context { pending = nil }
            if !keep {
                context.invalidate()
                if grants[scope]?.context === context {
                    grants[scope] = nil
                    scheduleExpiration()
                    expired(scope)
                }
            }
        }

        let value = try await read(context, prior != nil)
        try Task.checkCancellation()
        guard pending?.context === context else { throw CancellationError() }
        guard let value else { return nil }
        if prior != nil {
            guard grants[scope]?.context === context, active(scope) else { throw CancellationError() }
        } else if minutes != 0 {
            // A reconnect or a background refresh must never extend the original deadline.
            let deadline = minutes > 0 ? now().advanced(by: .seconds(minutes * 60)) : nil
            grants[scope] = Grant(account: account, context: context, deadline: deadline)
            scheduleExpiration()
        }
        keep = minutes != 0
        return value
    }

    func lock() {
        timer?.cancel()
        timer = nil
        pending?.context.invalidate()
        pending = nil
        for grant in grants.values { grant.context.invalidate() }
        grants.removeAll()
    }

    func forget(account: String) {
        if pending?.account == account {
            pending?.context.invalidate()
            pending = nil
        }
        for (scope, grant) in grants where grant.account == account {
            grant.context.invalidate()
            grants[scope] = nil
        }
        scheduleExpiration()
    }

    func expireDue() {
        let instant = now()
        for (scope, grant) in grants {
            guard let deadline = grant.deadline, deadline <= instant else { continue }
            grant.context.invalidate()
            if pending?.context === grant.context { pending = nil }
            grants[scope] = nil
            expired(scope)
        }
        scheduleExpiration()
    }

    private func scheduleExpiration() {
        timer?.cancel()
        timer = nil
        guard let earliest = grants.values.compactMap(\.deadline).min() else { return }
        let delay = now().duration(to: earliest)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.expireDue()
        }
    }
}
#endif
