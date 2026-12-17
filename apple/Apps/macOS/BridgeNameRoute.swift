import MoldSignKit
import Network
import WebKit

/// The built-in browser's own way to the bridge. Pages call it as `localhost.cts.md`; a router with DNS rebind
/// protection drops that name's answer (127.0.0.1) and the page then finds no card. Requests for that one host
/// go through `BridgeNameRelay` on this Mac instead of asking the network. Every other site is untouched.
@MainActor
final class BridgeNameRoute {
    static let shared = BridgeNameRoute()

    private let relay = BridgeNameRelay()
    private var port: UInt16?
    private var starting = false

    /// Safe to call again: a relay that stopped listening is started on a new port.
    func start() {
        guard !starting else { return }
        starting = true
        relay.start { port in
            Task { @MainActor in
                let route = BridgeNameRoute.shared
                route.starting = false
                guard route.port != port else { return }
                route.port = port
                route.apply()
            }
        }
    }

    private func apply() {
        guard let port, let endpoint = NWEndpoint.Port(rawValue: port) else {
            WKWebsiteDataStore.default().proxyConfigurations = []
            return
        }
        var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: endpoint))
        proxy.matchDomains = [BridgeNameRelay.host]
        // Without the relay the page asks the network for the name, as it always did.
        proxy.allowFailover = true
        WKWebsiteDataStore.default().proxyConfigurations = [proxy]
    }
}
