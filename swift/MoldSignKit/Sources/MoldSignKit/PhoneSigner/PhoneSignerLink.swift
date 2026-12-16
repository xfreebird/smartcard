import Foundation

public enum PhoneSignerLinkFailure: Error, Equatable {
    /// The other device went away or the link was closed locally.
    case closed
    /// A second reader asked for records while one was already waiting.
    case busy
    /// Nothing arrived in time.
    case timedOut
}

/// An ordered, reliable pipe of whole records between one computer and one phone. Bluetooth today
/// (PS-03); the protocol above it does not depend on the carrier.
public protocol PhoneSignerLink: AnyObject, Sendable {
    func send(_ record: Data) async throws
    /// The next whole record. Throws `PhoneSignerLinkFailure.closed` once the link has ended.
    func receive() async throws -> Data
    /// Ends the link; a waiting `receive` throws. Safe to call more than once.
    func close()
}

/// Hands records from a delegate callback to one async reader. Carriers and tests share it.
public final class PhoneSignerRecordQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var failure: Error?

    public init() {}

    public func push(_ record: Data) {
        lock.lock()
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: record)
            return
        }
        if failure == nil { records.append(record) }
        lock.unlock()
    }

    /// Records already received are still delivered; after them every `next` throws `error`.
    public func finish(_ error: Error = PhoneSignerLinkFailure.closed) {
        lock.lock()
        if failure == nil { failure = error }
        let waiting = waiter
        waiter = nil
        lock.unlock()
        waiting?.resume(throwing: error)
    }

    /// Cancelling the waiting task makes it throw `CancellationError`; no record is lost.
    public func next() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if !records.isEmpty {
                    let record = records.removeFirst()
                    lock.unlock()
                    continuation.resume(returning: record)
                } else if let failure {
                    lock.unlock()
                    continuation.resume(throwing: failure)
                } else if waiter != nil {
                    lock.unlock()
                    continuation.resume(throwing: PhoneSignerLinkFailure.busy)
                } else if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiter = continuation
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            let waiting = waiter
            waiter = nil
            lock.unlock()
            waiting?.resume(throwing: CancellationError())
        }
    }
}

/// Closes `link` if `operation` has not finished in time, which makes its pending `receive` throw.
func phoneSignerDeadline<T>(_ seconds: TimeInterval, closing link: PhoneSignerLink,
                            _ operation: () async throws -> T) async throws -> T {
    let watchdog = Task {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        if !Task.isCancelled { link.close() }
    }
    defer { watchdog.cancel() }
    return try await operation()
}
