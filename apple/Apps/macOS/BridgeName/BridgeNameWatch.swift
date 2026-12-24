import Foundation
import Network
import Observation
import MoldSignKit

/// Whether browsers outside the app can find the bridge on this network (MAC-24).
///
/// Sites call the bridge as `localhost.cts.md`. A router with DNS Rebind Protection does not answer that name,
/// and Safari, Chrome or Firefox then list no card although the bridge runs. The app's own Browser does not
/// depend on it (`BridgeNameRoute`). This asks the system resolver while the bridge runs, again whenever the
/// network changes, and the menu bar and Settings tell the person what to change.
@MainActor @Observable
final class BridgeNameWatch {
    static let shared = BridgeNameWatch()

    /// Tests answer for the network; the app asks the system resolver.
    init(resolver: @escaping BridgeNameCheck.Resolver = BridgeNameCheck.systemResolver) {
        self.resolver = resolver
    }

    @ObservationIgnored private let resolver: BridgeNameCheck.Resolver

    /// The bridge runs and this network does not lead its name to this Mac.
    private(set) var blocked = false
    private(set) var checking = false

    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var run = 0
    /// Debug fixtures show the notice without a router that causes it.
    @ObservationIgnored private var fixture: Bool?

    /// The bridge started: check now and after every network change.
    func start() {
        guard monitor == nil else { check(); return }
        let monitor = NWPathMonitor()
        // Also called once right after `start` with the current network: that is the first check.
        monitor.pathUpdateHandler = { [weak self] _ in Task { @MainActor in self?.check() } }
        monitor.start(queue: .global(qos: .utility))
        self.monitor = monitor
    }

    /// The bridge stopped: nothing to say about browsers.
    func stop() {
        monitor?.cancel()
        monitor = nil
        run += 1
        blocked = false
        checking = false
    }

    /// Fictional state for isolated Debug previews; no lookup is made.
    func showFixture(blocked: Bool) {
        fixture = blocked
        self.blocked = blocked
    }

    func check() {
        if let fixture { blocked = fixture; return }
        guard monitor != nil else { return }
        run += 1
        let current = run
        checking = true
        Task.detached(priority: .utility) { [resolver] in
            let result = BridgeNameCheck.run(resolver: resolver)
            await MainActor.run {
                guard current == self.run else { return }
                self.checking = false
                // Offline says nothing about the router: no notice.
                self.blocked = result == .blocked
            }
        }
    }
}

/// Which Settings tab to show: lets the menu bar open Settings at the browser connection.
@MainActor @Observable
final class SettingsSelection {
    enum Tab: Hashable { case general, pins, stamp, browser, about }
    static let shared = SettingsSelection()
    var tab: Tab = .general
}
