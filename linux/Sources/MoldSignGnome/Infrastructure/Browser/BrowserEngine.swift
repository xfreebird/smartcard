import CAdwaita
import Foundation

/// What the Browser page shows of the page that is open.
struct BrowserEngineState: Equatable {
    var address: String?
    var title: String?
    var canGoBack = false
    var canGoForward = false
    var loading = false
    /// 0...1 while `loading`.
    var progress = 0.0
}

/// What the Browser page needs from a web view. WebKitGTK provides it (`BrowserWebView`); tests use a fake.
protocol BrowserEngine: AnyObject {
    /// Stays the same widget for the engine's life, also when the page inside is replaced.
    var widget: Widget { get }
    var state: BrowserEngineState { get }
    /// `state` changed.
    var onState: (() -> Void)? { get set }
    /// Something the person should read (a download that failed), or nil to take it away.
    var onMessage: ((String?) -> Void)? { get set }

    func open(_ url: URL)
    func goBack()
    func goForward()
    func reload()
    func stop()
    /// Removes the chosen data. Cookies or history: the open page is closed, as on the other platforms.
    func clear(cache: Bool, cookies: Bool, history: Bool, finished: @escaping () -> Void)
    /// This network does not lead the bridge's name to this computer: give pages another way to it.
    func setBridgeNameBlocked(_ blocked: Bool)
}

/// The app's own browser beside the default one: how to make it, and which of the two the person chose.
struct BrowserEmbedding {
    var makeEngine: () -> BrowserEngine
    var isExternal: () -> Bool
    var setExternal: (Bool) -> Void
}
