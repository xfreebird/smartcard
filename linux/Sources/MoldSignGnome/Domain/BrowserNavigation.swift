import Foundation

/// What the app's own browser does with an address a page asks for (LNX-17). The same rule as the Mac app's:
/// web pages load, a clicked mail or phone link goes to the desktop's program for it, nothing else starts a
/// program.
enum BrowserNavigation: Equatable {
    /// A web page, or a document the page builds for itself.
    case load
    /// `mailto:` or `tel:`, after a click: the desktop opens it.
    case handOver
    case refuse

    static func isWebAddress(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false
    }

    /// - Parameter clicked: the person clicked a link (a redirect or a script never hands an address over).
    static func decide(_ address: String?, clicked: Bool) -> BrowserNavigation {
        guard let address, let url = URL(string: address), let scheme = url.scheme?.lowercased() else { return .refuse }
        if isWebAddress(url) { return .load }
        // Documents a page builds for its own frames and downloads. Cloudflare's check loads `about:srcdoc`;
        // refusing it leaves the check at "Verifying" for ever.
        if ["about:blank", "about:srcdoc"].contains(address) || ["blob", "data"].contains(scheme) { return .load }
        if clicked, ["mailto", "tel"].contains(scheme) { return .handOver }
        return .refuse
    }
}
