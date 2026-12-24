#if os(macOS)
import LocalAuthentication
import XCTest
@testable import IdentityScan

/// The closure stands in for Keychain. It never evaluates a policy or opens an item.
@MainActor
final class IdentityUnlockSessionTests: XCTestCase {
    private let first = Data([1, 2, 3])
    private let second = Data([1, 2, 4])
    private enum Failure: Error { case unavailable }

    private final class Time {
        var now = ContinuousClock().now
        func advance(_ seconds: Int) { now = now.advanced(by: .seconds(seconds)) }
    }

    /// Reuse must still read the protected item, and must use the original context.
    @discardableResult
    private func read(_ session: IdentityUnlockSession, _ der: Data, account: String = "first",
                      reusing previous: LAContext? = nil, file: StaticString = #filePath,
                      line: UInt = #line) async throws -> LAContext {
        var observed: LAContext?
        let result = try await session.load(certificateDER: der, account: account) { context, reused in
            XCTAssertNil(observed, file: file, line: line)
            observed = context
            XCTAssertEqual(reused, previous != nil, file: file, line: line)
            if let previous { XCTAssertTrue(previous === context, file: file, line: line) }
            return reused ? "read again" : "first read"
        }
        XCTAssertEqual(result, previous == nil ? "first read" : "read again", file: file, line: line)
        return try XCTUnwrap(observed, file: file, line: line)
    }

    func testDefaultDeadlineIsFifteenMinutesFromFirstUnlock() async throws {
        let time = Time()
        let session = IdentityUnlockSession(now: { time.now })
        XCTAssertEqual(session.minutes, 15)
        var expired: [Data] = []
        session.onExpire = { expired.append($0) }
        let original = try await read(session, first)
        time.advance(899)
        session.expireDue()
        XCTAssertTrue(expired.isEmpty)
        try await read(session, first, reusing: original)
        time.advance(1)
        session.expireDue()
        session.expireDue()
        XCTAssertEqual(expired, [first])
        XCTAssertFalse(session.isUnlocked)
        XCTAssertFalse(session.contains(first))
        let next = try await read(session, first)
        XCTAssertFalse(original === next)
    }

    func testConfiguredDeadlineIsEnforcedEvenBeforeTimerRuns() async throws {
        for minutes in [1, 5, 30, 60] {
            let time = Time()
            let session = IdentityUnlockSession(minutes: minutes, now: { time.now })
            let original = try await read(session, first)
            time.advance(minutes * 60 - 1)
            try await read(session, first, reusing: original)
            time.advance(1)
            let next = try await read(session, first)
            XCTAssertFalse(original === next)
        }
        for invalid in [-2, 61, Int.max] {
            XCTAssertEqual(IdentityUnlockSession(minutes: invalid).minutes, 15)
        }
    }

    func testUntilLockSurvivesTimeButLockRevokesAllCards() async throws {
        let time = Time()
        let session = IdentityUnlockSession(minutes: -1, now: { time.now })
        let original = try await read(session, first)
        try await read(session, second, account: "second")
        time.advance(86_400)
        session.expireDue()
        try await read(session, first, reusing: original)
        XCTAssertTrue(session.contains(second))
        session.lock()
        XCTAssertFalse(session.isUnlocked)
        XCTAssertFalse(session.contains(first))
        XCTAssertFalse(session.contains(second))
        let next = try await read(session, first)
        XCTAssertFalse(original === next)
    }

    func testEveryTimeCreatesOnlyOneShotContexts() async throws {
        let session = IdentityUnlockSession(minutes: 0)
        let original = try await read(session, first)
        XCTAssertFalse(session.contains(first))
        let next = try await read(session, first)
        XCTAssertFalse(original === next)
        XCTAssertFalse(session.isUnlocked)
    }

    func testSameAccountDoesNotAuthorizeAnotherCertificate() async throws {
        let session = IdentityUnlockSession()
        let original = try await read(session, first)
        let other = try await read(session, second)
        XCTAssertFalse(original === other)
        session.forget(account: "first")
        XCTAssertFalse(session.contains(first))
        XCTAssertFalse(session.contains(second))
    }

    func testLocalCopyCannotUnlockLiveCardAndExpiresIndependently() async throws {
        let time = Time()
        let session = IdentityUnlockSession(minutes: 1, now: { time.now })
        var local: LAContext?
        var expired = [String]()
        session.onLocalCopyExpire = { expired.append($0) }
        _ = try await session.loadLocalCopy(account: "first") { context, reused in
            XCTAssertFalse(reused)
            local = context
            return "local"
        }
        do {
            _ = try await session.load(certificateDER: first, account: "first", silent: true) { _, _ in
                XCTFail("Local authorization used for a reader")
                return nil
            }
            XCTFail("An offline copy authorized a reader")
        } catch is CancellationError {}
        time.advance(30)
        let live = try await read(session, first)
        XCTAssertFalse(live === local)
        _ = try await session.loadLocalCopy(account: "first") { context, reused in
            XCTAssertTrue(reused && local === context)
            return "local"
        }
        time.advance(30)
        session.expireDue()
        XCTAssertEqual(expired, ["first"])
        try await read(session, first, reusing: live)
        session.forget(account: "first")
        XCTAssertFalse(session.isUnlocked)
    }

    func testLocalGrantRevokedByForgetAndLockRejectsLateReply() async throws {
        let session = IdentityUnlockSession()
        _ = try await session.loadLocalCopy(account: "first") { _, _ in "local" }
        session.forget(account: "first")
        XCTAssertFalse(session.isUnlocked)
        do {
            _ = try await session.loadLocalCopy(account: "first") { _, reused in
                XCTAssertFalse(reused)
                session.lock()
                return "late"
            }
            XCTFail("A local copy appeared after lock")
        } catch is CancellationError {}
        XCTAssertFalse(session.isUnlocked)
    }

    func testExpiryAndForgettingRespectOtherCards() async throws {
        let time = Time()
        let session = IdentityUnlockSession(minutes: 1, now: { time.now })
        var expired: [Data] = []
        session.onExpire = { expired.append($0) }
        try await read(session, first)
        time.advance(30)
        let other = try await read(session, second, account: "second")
        time.advance(30)
        session.expireDue()
        XCTAssertEqual(expired, [first])
        XCTAssertTrue(session.isUnlocked)
        try await read(session, second, account: "second", reusing: other)
        let newFirst = try await read(session, first)
        session.forget(account: "second")
        XCTAssertFalse(session.contains(second))
        try await read(session, first, reusing: newFirst)
    }

    func testDeclinedOrFailedReadCannotCreateAnUnlock() async throws {
        let session = IdentityUnlockSession()
        let declined = try await session.load(certificateDER: first, account: "first") { _, _ in nil }
        XCTAssertNil(declined)
        XCTAssertFalse(session.isUnlocked)
        do {
            _ = try await session.load(certificateDER: first, account: "first") { _, reused in
                XCTAssertFalse(reused)
                throw Failure.unavailable
            }
            XCTFail("Failed read appeared successful")
        } catch Failure.unavailable {}
        XCTAssertFalse(session.isUnlocked)
        try await read(session, first)
    }

    func testFailedReuseRevokesTheContextWithoutPromptingAgain() async throws {
        let session = IdentityUnlockSession()
        let original = try await read(session, first)
        var attempts = 0
        do {
            _ = try await session.load(certificateDER: first, account: "first") { context, reused in
                attempts += 1
                XCTAssertTrue(reused)
                XCTAssertTrue(original === context)
                throw Failure.unavailable
            }
            XCTFail("Failed silent read appeared successful")
        } catch Failure.unavailable {}
        XCTAssertEqual(attempts, 1)
        XCTAssertFalse(session.contains(first))
        let next = try await read(session, first)
        XCTAssertFalse(original === next)
    }

    func testLockRejectsLateAuthenticationResult() async throws {
        let session = IdentityUnlockSession()
        do {
            _ = try await session.load(certificateDER: first, account: "first") { _, _ in
                session.lock()
                return "late reply"
            }
            XCTFail("A delayed authentication reply reopened a locked session")
        } catch is CancellationError {}
        XCTAssertFalse(session.isUnlocked)
        try await read(session, first)
    }

    func testSilentRefreshNeverPromptsAfterExpiryOrOnAnotherAccount() async throws {
        let time = Time()
        let session = IdentityUnlockSession(minutes: 1, now: { time.now })
        let original = try await read(session, first)
        for account in ["second", "first"] {
            if account == "first" { time.advance(60) }
            do {
                _ = try await session.load(certificateDER: first, account: account, silent: true) { _, _ in
                    XCTFail("Silent refresh tried to access an unauthorized item")
                    return nil
                }
                XCTFail("Silent refresh succeeded without matching authorization")
            } catch is CancellationError {}
            if account == "second" { try await read(session, first, reusing: original) }
        }
        XCTAssertFalse(session.isUnlocked)
    }

    func testSilentRefreshCompletingAtTheDeadlineDiscardsTheResult() async throws {
        let time = Time()
        let session = IdentityUnlockSession(minutes: 1, now: { time.now })
        let original = try await read(session, first)
        var expired: [Data] = []
        session.onExpire = { expired.append($0) }
        do {
            _ = try await session.load(certificateDER: first, account: "first", silent: true) { context, reused in
                XCTAssertTrue(reused)
                XCTAssertTrue(original === context)
                time.advance(60)
                return "late reply"
            }
            XCTFail("Expired authorization still returned protected data")
        } catch is CancellationError {}
        XCTAssertEqual(expired, [first])
        XCTAssertFalse(session.isUnlocked)
    }

    func testChangingTheDurationRequiresFreshAuthentication() async throws {
        let session = IdentityUnlockSession()
        let original = try await read(session, first)
        session.configure(minutes: 15)
        try await read(session, first, reusing: original)
        session.configure(minutes: -1)
        XCTAssertFalse(session.isUnlocked)
        let next = try await read(session, first)
        XCTAssertFalse(original === next)
    }
}
#endif
