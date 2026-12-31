import Foundation

/// MPass omits its electronic-signature links from the mobile methods page. As on Android,
/// request that page once with a desktop user agent after its original POST has completed.
/// The instrument page and every other site keep the normal mobile browser.
struct MobilePortalLoginPolicy {
    enum Device { case eid, ePass2003, idPrime, unsupported }
    enum Step: Equatable { case none, requestDesktop(URL), restoreStock }
    private enum Phase { case stock, requested, loading }
    private var phase = Phase.stock
    private var served: String?

    static func available(device: Device, nativeTokensEnabled: Bool, ready: Bool) -> Bool {
        guard ready else { return false }
        switch device {
        case .eid: return true
        case .ePass2003, .idPrime: return nativeTokensEnabled
        case .unsupported: return false
        }
    }

    static func methodList(_ url: URL) -> String? {
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(),
              ["mpass.gov.md", "testmpass.gov.md", "mpass.staging.egov.md"].contains(host),
              ["/login", "/login/saml"].contains(path) else { return nil }
        return host
    }

    mutating func started() { if phase == .requested { phase = .loading } }

    mutating func finished(_ url: URL, available: Bool) -> Step {
        guard available else { return reset() }
        switch phase {
        case .requested: return .none
        case .loading:
            phase = .stock
            return .restoreStock
        case .stock:
            guard let service = Self.methodList(url) else { served = nil; return .none }
            guard served != service else { return .none }
            served = service
            phase = .requested
            return .requestDesktop(url)
        }
    }

    func usesDesktop(for url: URL?) -> Bool {
        phase != .stock && url.flatMap(Self.methodList) != nil
    }

    @discardableResult mutating func reset() -> Step {
        served = nil
        let restoring = phase != .stock
        phase = .stock
        return restoring ? .restoreStock : .none
    }
}
