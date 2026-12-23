import Foundation
import Observation

/// One foreground scene's unlocked copy. No link to the PIN, NFC transport or signing pipeline.
/// The automatic request is attempted once. Cancelling Face ID must not make it appear again.
@MainActor @Observable
final class MobileIdentityPreview {
    typealias Copy = MobileIdentityVault.Copy
    private(set) var copy: Copy?
    private(set) var accounts: [String] = []
    // An unchecked index must not briefly offer setup to returning cardholders.
    private(set) var checkedAccounts = false
    private(set) var unlocking = false
    @ObservationIgnored private var automaticAttempted = false
    @ObservationIgnored private var operation: Task<Void, Never>?

    func refresh(_ saved: [String]) {
        accounts = saved
        checkedAccounts = true
        if let copy, !saved.contains(copy.account) { self.copy = nil }
    }

    func show(_ result: Copy, accounts saved: [String]) {
        cancel()
        automaticAttempted = true
        refresh(saved)
        if saved.contains(result.account) { copy = result }
    }

    /// A certificate with a missing or different holder cannot borrow another card's portrait.
    func matching(requiresHolder: Bool, holder: String?) -> Copy? {
        guard let copy else { return nil }
        guard requiresHolder else { return copy }
        guard let holder, !holder.isEmpty, copy.document.personalNumber == holder else { return nil }
        return copy
    }

    func check(saved: [String], load: @escaping @MainActor (String) async throws -> Copy?) {
        refresh(saved)
        guard !automaticAttempted, !unlocking, copy == nil, saved.count == 1, let account = saved.first else { return }
        automaticAttempted = true
        unlocking = true
        operation = Task { @MainActor [weak self] in
            let result = try? await load(account)
            guard let self, !Task.isCancelled else { return }
            self.operation = nil
            self.unlocking = false
            guard self.accounts == [account], result?.account == account else { return }
            self.copy = result
        }
    }

    func cancel() {
        operation?.cancel()
        operation = nil
        unlocking = false
    }

    /// Closing a computer's request must not trigger a second, unrelated Face ID prompt.
    func suppressAutomaticUnlock() {
        cancel()
        automaticAttempted = true
    }

    func clear() {
        cancel()
        copy = nil
        accounts = []
        checkedAccounts = false
        automaticAttempted = false
    }
}
