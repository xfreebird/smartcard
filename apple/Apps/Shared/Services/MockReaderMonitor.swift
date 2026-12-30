import Foundation

/// Explicitly injected reader source for host tests and previews; no CryptoTokenKit observer is started.
final class MockReaderMonitor: ReaderMonitoring {
    var onChange: ((ReaderMonitor.Snapshot) -> Void)?
    var snapshot: ReaderMonitor.Snapshot
    init(snapshot: ReaderMonitor.Snapshot = .init()) { self.snapshot = snapshot }
    func start() { onChange?(snapshot) }
    func stop() {}
    private(set) var refreshes = 0
    func refresh() { refreshes += 1; onChange?(snapshot) }
    func send(_ snapshot: ReaderMonitor.Snapshot) { self.snapshot = snapshot; onChange?(snapshot) }
}
