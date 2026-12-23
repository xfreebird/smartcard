#if os(macOS)
import Foundation
import LocalAuthentication
import Observation

/// Reuse only the owner's authorization. Each presentation still reads the protected
/// item from Keychain and validates the saved document against the live certificate.
@MainActor @Observable
final class IdentityUnlockSession {
    private struct Grant {
        let account: String
        let context: LAContext
        let deadline: ContinuousClock.Instant?
    }

    private(set) var minutes: Int
    private var grants: [Data: Grant] = [:]
    @ObservationIgnored private var pending: (account: String, context: LAContext)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored var onExpire: ((Data) -> Void)?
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

    var isUnlocked: Bool { grants.keys.contains(where: { contains($0) }) }

    func contains(_ der: Data) -> Bool {
        guard let grant = grants[der] else { return false }
        return grant.deadline.map { $0 > now() } ?? true
    }

    /// The caller serializes document operations. A silent read is never allowed to
    /// turn into an interactive prompt if its authorization has just expired.
    func load(certificateDER der: Data, account: String, silent: Bool = false,
              read: @MainActor (LAContext, Bool) async throws -> String?) async throws -> String? {
        try Task.checkCancellation()
        expireDue()
        guard !der.isEmpty, !account.isEmpty, pending == nil else { throw CancellationError() }
        let prior = grants[der]
        guard prior == nil || prior?.account == account, !silent || prior != nil else { throw CancellationError() }
        let context = prior?.context ?? LAContext()
        pending = (account, context)
        var keep = false
        defer {
            if pending?.context === context { pending = nil }
            if !keep {
                context.invalidate()
                if grants[der]?.context === context {
                    grants[der] = nil
                    scheduleExpiration()
                    onExpire?(der)
                }
            }
        }

        let value = try await read(context, prior != nil)
        try Task.checkCancellation()
        guard pending?.context === context else { throw CancellationError() }
        guard let value else { return nil }
        if prior != nil {
            guard grants[der]?.context === context, contains(der) else { throw CancellationError() }
        } else if minutes != 0 {
            // A reconnect or a background refresh must never extend the original deadline.
            let deadline = minutes > 0 ? now().advanced(by: .seconds(minutes * 60)) : nil
            grants[der] = Grant(account: account, context: context, deadline: deadline)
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
        for (der, grant) in grants where grant.account == account {
            grant.context.invalidate()
            grants[der] = nil
        }
        scheduleExpiration()
    }

    func expireDue() {
        let instant = now()
        for (der, grant) in grants {
            guard let deadline = grant.deadline, deadline <= instant else { continue }
            grant.context.invalidate()
            if pending?.context === grant.context { pending = nil }
            grants[der] = nil
            onExpire?(der)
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
