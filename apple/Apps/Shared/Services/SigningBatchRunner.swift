import Foundation

/// Serializes one user-authorized batch across suspension points. Items and context are value
/// snapshots supplied by the caller; a credential stays local to this invocation and is never cached.
@MainActor
final class SigningBatchRunner {
    enum Outcome: Equatable { case completed, cancelled, alreadyRunning, failed }
    private(set) var isRunning = false

    func run<Item, Context, Credential, Output>(
        items: [Item], context: Context, authorizeEachItem: Bool = false,
        authorize: (Context, [Item]) async -> Credential?,
        sign: (Item, Context, Credential) async throws -> Output,
        didSign: (Item, Output, Credential) -> Void,
        didFail: (Item, Error) -> Void,
        shouldContinue: (Error) -> Bool = { _ in false }
    ) async -> Outcome {
        guard !isRunning else { return .alreadyRunning }
        isRunning = true
        defer { isRunning = false }
        var batchCredential: Credential?
        for item in items {
            guard !Task.isCancelled else { return .cancelled }
            let credential: Credential
            if let batchCredential {
                credential = batchCredential
            } else {
                guard let entry = await authorize(context, authorizeEachItem ? [item] : items) else { return .cancelled }
                if !authorizeEachItem { batchCredential = entry }
                credential = entry
            }
            guard !Task.isCancelled else { return .cancelled }
            do {
                let output = try await sign(item, context, credential)
                // A card/export operation may finish after its caller cancelled.
                // Its late output must not commit success or retain a credential.
                guard !Task.isCancelled else { return .cancelled }
                didSign(item, output, credential)
            } catch {
                didFail(item, error)
                if !authorizeEachItem && shouldContinue(error) { continue }
                return .failed
            }
        }
        return .completed
    }
}
