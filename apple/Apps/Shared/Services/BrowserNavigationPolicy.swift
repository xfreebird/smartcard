import Foundation

/// Open web browsing stays available; redirects and new windows use the same scheme policy.
enum BrowserNavigationPolicy {
    /// Documents a page builds for its own frames. Cloudflare's check loads one as `about:srcdoc`;
    /// cancelling it leaves the check at "Verifying" for ever.
    static func isPageInternalDocument(_ url: URL) -> Bool {
        ["about:blank", "about:srcdoc"].contains(url.absoluteString)
    }

    static func allows(_ url: URL?) -> Bool {
        guard let url else { return false }
        if isPageInternalDocument(url) { return true }
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }
}
