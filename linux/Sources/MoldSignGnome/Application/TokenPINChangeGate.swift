import Foundation
import MoldSignKit

/// Decides once, between the main thread and the card queue, whether a token's PIN change may still be stopped.
/// `pass(.changing)` closes the gate, removes the saved PINs and only then lets the core send the PIN.
final class TokenPINChangeGate {
    enum State: Equatable { case open, cancelled, removing, savedPINKept, released }
    struct Stop: Error {}

    private let lock = NSLock()
    private var current = State.open
    private var removedAccounts = Set<String>()

    var state: State { lock.withLock { current } }
    var removed: Set<String> { lock.withLock { removedAccounts } }

    @discardableResult func cancel() -> Bool {
        lock.withLock {
            guard current == .open else { return current == .cancelled }
            current = .cancelled
            return true
        }
    }

    func pass(_ step: TokenPINChangeStep, removeSaved: () -> (removed: Set<String>, kept: Bool)) throws {
        try lock.withLock {
            if current == .cancelled { throw Stop() }
            if step == .changing { current = .removing }
        }
        guard step == .changing else { return }
        let result = removeSaved()   // outside the lock: the main thread asks for the state meanwhile
        try lock.withLock {
            removedAccounts = result.removed
            current = result.kept ? .savedPINKept : .released
            if result.kept { throw Stop() }
        }
    }
}
