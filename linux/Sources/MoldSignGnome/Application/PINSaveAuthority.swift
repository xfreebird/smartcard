import Dispatch
import Foundation

/// Revokes a pending Remember choice without cancelling the user's approved signature.
/// Actual saves and deletions share the controller's vault queue. A deletion therefore follows any
/// save already in progress; a queued late save checks its captured generation before writing.
/// A write that becomes revoked or returns an uncertain failure is rolled back on the same queue.
final class PINSaveAuthority {
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var accounts: [String: UInt64] = [:]

    init(queue: DispatchQueue) {
        self.queue = queue
        queue.setSpecific(key: queueKey, value: true)
    }

    func permit(for account: String) -> PINSavePermit {
        lock.lock(); defer { lock.unlock() }
        if accounts[account] == nil { accounts[account] = 0 }
        return PINSavePermit(authority: self, account: account, generation: generation,
                             accountGeneration: accounts[account, default: 0])
    }

    func revoke(where matches: (String) -> Bool) {
        lock.lock(); defer { lock.unlock() }
        for account in Array(accounts.keys) where matches(account) { accounts[account, default: 0] &+= 1 }
    }

    func revoke(_ account: String) {
        lock.lock(); defer { lock.unlock() }
        accounts[account, default: 0] &+= 1
    }

    func revokeAll() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        accounts.removeAll()
    }

    fileprivate func isCurrent(_ permit: PINSavePermit) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == permit.generation && accounts[permit.account, default: 0] == permit.accountGeneration
    }

    fileprivate func perform(_ permit: PINSavePermit, save: @escaping () throws -> Void,
                             rollback: @escaping () -> Void) -> Bool {
        let work = {
            guard self.isCurrent(permit) else { return false }
            do { try save() } catch { rollback(); return false }
            guard self.isCurrent(permit) else { rollback(); return false }
            return true
        }
        if DispatchQueue.getSpecific(key: queueKey) == true { return work() }
        return queue.sync(execute: work)
    }
}

final class PINSavePermit {
    fileprivate let authority: PINSaveAuthority
    fileprivate let account: String
    fileprivate let generation: UInt64
    fileprivate let accountGeneration: UInt64

    fileprivate init(authority: PINSaveAuthority, account: String, generation: UInt64, accountGeneration: UInt64) {
        self.authority = authority
        self.account = account
        self.generation = generation
        self.accountGeneration = accountGeneration
    }

    var isCurrent: Bool { authority.isCurrent(self) }
    func perform(_ save: @escaping () throws -> Void, ifRevoked rollback: @escaping () -> Void = {}) -> Bool {
        authority.perform(self, save: save, rollback: rollback)
    }
}
