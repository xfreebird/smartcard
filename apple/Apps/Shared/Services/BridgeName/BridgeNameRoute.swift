import MoldSignKit
import Network
import WebKit

/// The built-in browser's own way to the bridge. Pages call it as `localhost.cts.md`; a router with DNS rebind
/// protection drops that name's answer (127.0.0.1) and the page then finds no card. Requests for that one host
/// go through `BridgeNameRelay` in this app instead of asking the network. Every other site is untouched.
@MainActor
final class BridgeNameRoute {
    static let shared = BridgeNameRoute()

    /// Where the proxies go: the store every built-in browser page uses. Tests record them instead.
    var install: ([ProxyConfiguration]) -> Void = { WKWebsiteDataStore.default().proxyConfigurations = $0 }

    private var relay = BridgeNameRelay()
    private(set) var port: UInt16?
    private var starting = false
    private var generation = 0

    /// Proxies for every other host, tried after the relay's (the iPhone's manual Wi-Fi proxy).
    var others: [ProxyConfiguration] = [] {
        didSet { apply() }
    }

    /// Safe to call again: a relay that stopped listening is started on a new port.
    func start() {
        guard !starting else { return }
        starting = true
        let generation = generation
        relay.stopped = {
            Task { @MainActor in
                let route = BridgeNameRoute.shared
                guard route.generation == generation else { return }
                route.port = nil
                route.apply()
                route.start()
            }
        }
        relay.start { port in
            Task { @MainActor in
                let route = BridgeNameRoute.shared
                guard route.generation == generation else { return }
                route.starting = false
                guard route.port != port else { return }
                route.port = port
                route.apply()
            }
        }
    }

    /// The iPhone app stops listening when it leaves the screen; pages then ask the network, as before.
    func stop() {
        generation += 1
        relay.stop()
        relay = BridgeNameRelay()
        starting = false
        guard port != nil else { return }
        port = nil
        apply()
    }

    private func apply() {
        var proxies = others
        if let port, let endpoint = NWEndpoint.Port(rawValue: port) {
            var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: endpoint))
            proxy.matchDomains = [BridgeNameRelay.host]
            // Without the relay the page asks the network for the name, as it always did.
            proxy.allowFailover = true
            proxies.insert(proxy, at: 0)
        }
        install(proxies)
    }
}
