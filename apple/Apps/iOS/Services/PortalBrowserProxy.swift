import CFNetwork
import Foundation
import Network
import WebKit

/// A manually configured Wi-Fi proxy would resolve the bridge name on the proxy machine.
/// Keep the portal on that proxy and let WebKit connect to the phone's bridge directly.
@MainActor
final class PortalBrowserProxy {
    static let shared = PortalBrowserProxy()

    private struct ManualProxy: Equatable {
        let host: String
        let port: UInt16
    }

    private let monitor = NWPathMonitor()
    private var applied: ManualProxy?

    private init() {
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        monitor.start(queue: DispatchQueue(label: "md.esemnbun.browser-network"))
    }

    func refresh() {
        // The bridge's own name goes through the relay in this app, whatever the network answers for it.
        BridgeNameRoute.shared.start()
        let proxy = Self.manualProxy()
        guard proxy != applied else { return }
        if let proxy {
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(proxy.host),
                                               port: NWEndpoint.Port(rawValue: proxy.port)!)
            var configuration = ProxyConfiguration(httpCONNECTProxy: endpoint)
            configuration.excludedDomains = ["localhost.cts.md", "localhost", "127.0.0.1", "::1"]
            BridgeNameRoute.shared.others = [configuration]
        } else {
            BridgeNameRoute.shared.others = []
        }
        applied = proxy
    }

    /// In the background iOS takes the relay's socket; a new one is opened by `refresh()` on return.
    func suspend() { BridgeNameRoute.shared.stop() }

    private static func manualProxy() -> ManualProxy? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() else { return nil }
        let values = settings as NSDictionary
        // An app-wide WebKit override cannot reproduce PAC, per-host exceptions or split
        // proxy policies. Leave those configurations under the system's control.
        guard (values[kCFNetworkProxiesHTTPEnable] as? NSNumber)?.boolValue == true,
              (values[kCFNetworkProxiesProxyAutoConfigEnable] as? NSNumber)?.boolValue != true,
              (values["ProxyAutoDiscoveryEnable"] as? NSNumber)?.boolValue != true,
              (values["ExcludeSimpleHostnames"] as? NSNumber)?.boolValue != true,
              (values["ExceptionsList"] as? [String] ?? []).isEmpty,
              let host = values[kCFNetworkProxiesHTTPProxy] as? String, !host.isEmpty,
              let portNumber = values[kCFNetworkProxiesHTTPPort] as? NSNumber,
              let port = UInt16(exactly: portNumber.intValue), port > 0 else { return nil }

        // Ask for the effective HTTPS route. It may already be DIRECT, or it may use
        // a different endpoint from the Wi-Fi HTTP proxy. This lookup performs no I/O.
        let bridge = URL(string: "https://localhost.cts.md:18443/")!
        let routes = CFNetworkCopyProxiesForURL(bridge as CFURL, settings).takeRetainedValue() as NSArray
        guard routes.count == 1, let route = routes.firstObject as? NSDictionary,
              let type = route[kCFProxyTypeKey] as? String,
              [kCFProxyTypeHTTP as String, kCFProxyTypeHTTPS as String].contains(type),
              route[kCFProxyHostNameKey] as? String == host,
              (route[kCFProxyPortNumberKey] as? NSNumber)?.intValue == Int(port) else { return nil }
        return ManualProxy(host: host, port: port)
    }
}
