import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Tells whether a browser on this computer can find the bridge by its name.
///
/// Portals call the bridge as `https://localhost.cts.md:18443`. Public DNS answers that name with 127.0.0.1,
/// but a router with DNS rebind protection (FRITZ!Box by default) drops answers that point to the computer
/// itself. The bridge then runs, and a site opened in Safari, Chrome or Firefox still lists no card. The apps
/// ask the system resolver, the same one those browsers use, and tell the person what to change.
public enum BridgeNameCheck {
    public enum Result: Equatable, Sendable {
        /// The name leads to this computer: browsers reach the bridge.
        case reachable
        /// The network answers other names but not this one, or answers it with another computer's address.
        case blocked
        /// No name resolves now (offline): nothing can be said about this network.
        case unknown
    }

    /// The name portals use for the bridge.
    public static let host = "localhost.cts.md"
    /// A name every network that reaches the portals answers: tells "this name is dropped" from "offline".
    public static let controlHost = "msign.gov.md"
    /// The line that makes the name resolve without the network, for the system's hosts file.
    public static let hostsLine = "127.0.0.1 \(host)"

    /// Numeric addresses of a name, or nil when the lookup fails.
    public typealias Resolver = @Sendable (String) -> [String]?

    /// Asks the resolver. Blocks for as long as the lookups take (seconds on a slow network): not for the main thread.
    public static func run(resolver: Resolver = systemResolver) -> Result {
        evaluate(bridge: resolver(host), control: { resolver(controlHost) })
    }

    /// `control` is asked only when the bridge's name has no answer.
    public static func evaluate(bridge: [String]?, control: () -> [String]?) -> Result {
        if let bridge, !bridge.isEmpty {
            return bridge.allSatisfy(isLoopback) ? .reachable : .blocked
        }
        guard let other = control(), !other.isEmpty else { return .unknown }
        return .blocked
    }

    /// 127.0.0.0/8, ::1 and the IPv4-mapped form of the former.
    public static func isLoopback(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            return UInt32(bigEndian: v4.s_addr) >> 24 == 127
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }
        return bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
    }

    /// `getaddrinfo`: the system's resolver with its hosts file, as browsers without their own DNS see it.
    public static let systemResolver: Resolver = { name in
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var results: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &results) == 0, let first = results else { return nil }
        defer { freeaddrinfo(results) }
        var addresses: [String] = []
        var candidate: UnsafeMutablePointer<addrinfo>? = first
        while let entry = candidate {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                // A scoped IPv6 address ("fe80::1%en0") is not a loopback address either way.
                addresses.append(String(cString: text))
            }
            candidate = entry.pointee.ai_next
        }
        return addresses
    }
}
