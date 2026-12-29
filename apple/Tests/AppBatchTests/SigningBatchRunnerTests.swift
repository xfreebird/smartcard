import XCTest
@testable import AppBatch

@MainActor
final class SigningBatchRunnerTests: XCTestCase {
    struct Context: Equatable { let reader: String; let certificate: String }
    enum Failure: Error { case rejectedPIN, disconnected }

    func testPerFileAuthorizationStopsOnFailureAndDoesNotReuseAPreviousCredential() async {
        let runner = SigningBatchRunner()
        var prompted: [[Int]] = []
        var completed: [Int] = []
        let outcome = await runner.run(items: [1, 2, 3], context: (), authorizeEachItem: true,
            authorize: { _, files in
                prompted.append(files)
                return prompted.count
            }, sign: { item, _, credential in
                XCTAssertEqual(item, credential)
                if item == 2 { throw Failure.rejectedPIN }
                return item
            }, didSign: { item, _, _ in completed.append(item) },
            didFail: { item, _ in XCTAssertEqual(item, 2) }, shouldContinue: { _ in true })
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(prompted, [[1], [2]])
        XCTAssertEqual(completed, [1])
    }

    func testDocumentFailureContinuesWithoutRepeatingAuthorization() async {
        let runner = SigningBatchRunner()
        var prompts = 0
        var completed: [Int] = []
        var failures: [Int] = []
        _ = await runner.run(items: [1, 2, 3], context: (), authorize: { _, _ in
            prompts += 1
            return "mock-credential"
        }, sign: { item, _, _ in
            if item == 2 { throw Failure.disconnected }
            return item
        }, didSign: { item, _, _ in completed.append(item) },
        didFail: { item, _ in failures.append(item) }, shouldContinue: { _ in true })
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(completed, [1, 3])
        XCTAssertEqual(failures, [2])
    }

    func testSuspendedAuthorizationFreezesFilesAndCardAndRejectsSecondStart() async {
        let runner = SigningBatchRunner()
        var queue = [1, 2]
        var context = Context(reader: "original-reader", certificate: "original-cert")
        var prompt: CheckedContinuation<String?, Never>?
        let entered = expectation(description: "authorization pending")
        var authorizationCount = 0
        var signed: [(Int, Context)] = []
        let first = Task {
            await runner.run(items: queue, context: context, authorize: { _, items in
                authorizationCount += 1
                XCTAssertEqual(items, [1, 2])
                return await withCheckedContinuation { prompt = $0; entered.fulfill() }
            }, sign: { item, snapshot, credential in
                XCTAssertEqual(credential, "mock-credential")
                signed.append((item, snapshot))
                return item
            }, didSign: { _, _, _ in }, didFail: { _, _ in XCTFail("Unexpected error") })
        }
        await fulfillment(of: [entered], timeout: 2)
        queue = [99]
        context = Context(reader: "replacement-reader", certificate: "replacement-cert")
        let second = await runner.run(items: queue, context: context, authorize: { _, _ in
            authorizationCount += 1
            return "other-credential"
        }, sign: { item, _, _ in item }, didSign: { _, _, _ in XCTFail("Second batch must not sign") }, didFail: { _, _ in })
        XCTAssertEqual(second, .alreadyRunning)
        XCTAssertTrue(runner.isRunning)
        prompt?.resume(returning: "mock-credential")
        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .completed)
        XCTAssertEqual(authorizationCount, 1)
        XCTAssertEqual(signed.map(\.0), [1, 2])
        XCTAssertEqual(signed.map(\.1), Array(repeating: Context(reader: "original-reader", certificate: "original-cert"), count: 2))
        XCTAssertFalse(runner.isRunning)
    }

    func testCancellationReleasesScopeAndNextBatchRequiresNewAuthorization() async {
        let runner = SigningBatchRunner()
        var prompts = 0
        var signed: [Int] = []
        let cancelled = await runner.run(items: [1, 2], context: (), authorize: { _, _ -> String? in
            prompts += 1
            return nil
        }, sign: { item, _, _ in item }, didSign: { item, _, _ in signed.append(item) }, didFail: { _, _ in })
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertFalse(runner.isRunning)
        XCTAssertTrue(signed.isEmpty)
        let completed = await runner.run(items: [3, 4], context: (), authorize: { _, _ in
            prompts += 1
            return "new-mock-credential"
        }, sign: { item, _, _ in item }, didSign: { item, _, _ in signed.append(item) }, didFail: { _, _ in })
        XCTAssertEqual(completed, .completed)
        XCTAssertEqual(prompts, 2)
        XCTAssertEqual(signed, [3, 4])
    }

    func testRejectedPINStopsAtFirstFileWithoutRetryAndRequiresFreshAuthorization() async {
        let runner = SigningBatchRunner()
        var prompts = 0
        var attempts: [Int] = []
        var failures: [Int] = []
        let failed = await runner.run(items: [1, 2, 3], context: (), authorize: { _, _ in
            prompts += 1
            return "mock-credential"
        }, sign: { item, _, _ -> Int in
            attempts.append(item)
            throw Failure.rejectedPIN
        }, didSign: { _, _, _ in XCTFail("Rejected credential must never succeed") }, didFail: { item, _ in failures.append(item) })
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(attempts, [1])
        XCTAssertEqual(failures, [1])
        XCTAssertFalse(runner.isRunning)
        let next = await runner.run(items: [4], context: (), authorize: { _, _ in
            prompts += 1
            return "fresh-mock-credential"
        }, sign: { item, _, _ in item }, didSign: { _, _, _ in }, didFail: { _, _ in })
        XCTAssertEqual(next, .completed)
        XCTAssertEqual(prompts, 2)
    }

    func testPartialFailureKeepsCompletedItemsDistinctFromUnprocessedQueue() async {
        let runner = SigningBatchRunner()
        var queue = [1, 2, 3]
        var signed: [Int] = []
        let outcome = await runner.run(items: queue, context: (), authorize: { _, _ in
            queue.append(99) // Added after the user began this batch.
            return "mock-credential"
        }, sign: { item, _, _ in
            if item == 2 { throw Failure.disconnected }
            return item
        }, didSign: { item, _, _ in signed.append(item); queue.removeAll { $0 == item } }, didFail: { _, _ in })
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(signed, [1])
        XCTAssertEqual(queue, [2, 3, 99])
    }

    func testCancellationRejectsAnAuthorizationThatReturnsLate() async {
        let runner = SigningBatchRunner()
        let pending = expectation(description: "authorization pending")
        var continuation: CheckedContinuation<String?, Never>?
        var signs = 0
        let operation = Task {
            await runner.run(items: [1], context: (), authorize: { _, _ in
                await withCheckedContinuation { continuation = $0; pending.fulfill() }
            }, sign: { item, _, _ in signs += 1; return item },
            didSign: { _, _, _ in XCTFail("Cancelled authorization cannot commit success") },
            didFail: { _, _ in XCTFail("No signing operation should start") })
        }
        await fulfillment(of: [pending], timeout: 2)
        operation.cancel()
        continuation?.resume(returning: "synthetic credential")
        let outcome = await operation.value
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(signs, 0)
        XCTAssertFalse(runner.isRunning)
    }

    func testCancellationRejectsLateSuccessfulSigningBeforePersistenceCallback() async {
        let runner = SigningBatchRunner()
        let pending = expectation(description: "signing pending")
        var continuation: CheckedContinuation<Int, Never>?
        var attempts: [Int] = []
        var committed: [Int] = []
        let operation = Task {
            await runner.run(items: [1, 2], context: (), authorize: { _, _ in "synthetic credential" },
                sign: { item, _, _ in
                    attempts.append(item)
                    return await withCheckedContinuation { continuation = $0; pending.fulfill() }
                }, didSign: { item, _, _ in committed.append(item) },
                didFail: { _, _ in XCTFail("The non-cooperative signer returns success") })
        }
        await fulfillment(of: [pending], timeout: 2)
        operation.cancel()
        continuation?.resume(returning: 1)
        let outcome = await operation.value
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(attempts, [1])
        XCTAssertTrue(committed.isEmpty, "Late success cannot save a PIN or verify metadata")
        XCTAssertFalse(runner.isRunning)
    }

    func testCancellationStillDeliversAKnownPINFailureForInvalidation() async {
        let runner = SigningBatchRunner()
        let pending = expectation(description: "PIN operation pending")
        var continuation: CheckedContinuation<Void, Never>?
        var failures: [Int] = []
        let operation = Task {
            await runner.run(items: [1, 2], context: (), authorize: { _, _ in "synthetic credential" },
                sign: { _, _, _ -> Int in
                    await withCheckedContinuation { continuation = $0; pending.fulfill() }
                    throw Failure.rejectedPIN
                }, didSign: { _, _, _ in XCTFail("A refused PIN cannot succeed") },
                didFail: { item, _ in failures.append(item) })
        }
        await fulfillment(of: [pending], timeout: 2)
        operation.cancel()
        continuation?.resume()
        let outcome = await operation.value
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(failures, [1], "Cancellation cannot suppress a known failure's credential invalidation")
        XCTAssertFalse(runner.isRunning)
    }
}
