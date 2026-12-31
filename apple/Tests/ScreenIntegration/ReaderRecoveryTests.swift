#if DEBUG && os(iOS)
import XCTest
@testable import MoldSignKit

private actor LockedPhoneReader: CertificateReading {
    private(set) var reads = 0
    private var works = false
    private let certificate: SigningService.CertificateSummary
    init(_ certificate: SigningService.CertificateSummary) { self.certificate = certificate }
    func unlock() { works = true }
    func readCertificates(reader: String) async throws -> [SigningService.CertificateSummary] {
        reads += 1
        guard works else { throw CardError.noCard }
        return [certificate]
    }
}

/// A token that lost power or could not be read while the phone was locked is found again without replugging it.
extension TokenSettingsFixtureTests {
    @MainActor private func wait(_ what: String, until condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail(what)
    }

    @MainActor func testReturningToTheAppFindsTheTokenAgain() async throws {
        let certificate = try fixture().1, reader = LockedPhoneReader(certificate), monitor = MockReaderMonitor()
        let model = try fixture(monitor: monitor, certificateReader: reader).0
        model.start()
        func slot(_ state: ReaderMonitor.Slot.State, _ generation: Int) -> ReaderMonitor.Snapshot {
            .init(slots: [.init(name: "USB token", state: state, generation: generation)])
        }
        // The read fails while the phone is locked, and the token stays in place.
        monitor.send(slot(.card, 1))
        try await wait("The failed read is shown") { model.cards.first?.problemText != nil }
        await reader.unlock()
        model.recoverReaders(after: [.zero, .milliseconds(20)])
        try await wait("The certificate is read again") { model.cards.first?.certificate == certificate }
        XCTAssertNil(model.cards.first?.problemText)
        XCTAssertGreaterThanOrEqual(monitor.refreshes, 1)

        // A token that is still there is not read again.
        let reads = await reader.reads
        model.recoverReaders(after: [.zero, .milliseconds(20)])
        try await Task.sleep(for: .milliseconds(100))
        let after = await reader.reads
        XCTAssertEqual(after, reads)

        // It lost power and returns only after the first look.
        monitor.send(slot(.empty, 1))
        XCTAssertTrue(model.cards.isEmpty)
        model.recoverReaders(after: [.zero, .milliseconds(100)])
        try await Task.sleep(for: .milliseconds(30))
        monitor.snapshot = slot(.card, 2)
        try await wait("The later look finds it") { model.cards.first?.certificate == certificate }

        // Leaving again stops looking.
        let looks = monitor.refreshes
        model.recoverReaders(after: [.milliseconds(50)])
        model.pauseReaderRecovery()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(monitor.refreshes, looks)
    }
}
#endif
