import Foundation

struct BrowserBookmark: Codable, Equatable, Identifiable {
    let id: String
    var title: String
    var url: URL
    var icon: String
    var assetName: String?

    static let icons = ["globe", "bookmark", "document", "person", "building", "star"]
    var symbol: String { Self.symbol(for: icon) }
    static func symbol(for icon: String) -> String {
        switch icon {
        case "document": return "doc.text"
        case "person": return "person.crop.circle"
        case "building": return "building.2"
        case "star": return "star"
        case "bookmark": return "bookmark"
        default: return "globe"
        }
    }

    static func webURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        if let scheme = URLComponents(string: text)?.scheme, !["https", "http"].contains(scheme.lowercased()) {
            return nil
        }
        let candidate = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: candidate), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// A host-only address and its slash form load the same document. Preserve paths,
    /// queries and fragments: government portals use hash routes for distinct pages.
    func links(to address: URL) -> Bool {
        func normalized(_ value: URL) -> URLComponents? {
            guard var parts = URLComponents(url: value, resolvingAgainstBaseURL: false) else { return nil }
            parts.scheme = parts.scheme?.lowercased()
            parts.host = parts.host?.lowercased()
            if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
                parts.port = nil
            }
            if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
            return parts
        }
        return normalized(url) == normalized(address)
    }

    static func make(id: String = UUID().uuidString, title: String, address: String, icon: String) -> BrowserBookmark? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let url = webURL(address), icons.contains(icon) else { return nil }
        return .init(id: id, title: title, url: url, icon: icon)
    }
}

protocol BookmarkCloudStore: AnyObject {
    func data(forKey defaultName: String) -> Data?
    func set(_ value: Any?, forKey defaultName: String)
    @discardableResult func synchronize() -> Bool
    var changeNotificationObject: AnyObject { get }
}

extension NSUbiquitousKeyValueStore: BookmarkCloudStore {
    var changeNotificationObject: AnyObject { self }
}

/// Persists an explicit empty collection so removing the last bookmark never re-seeds defaults.
/// The iCloud key-value store is deliberately limited to bookmark records: browser history, cookies and page data
/// remain local to the device. A last completed edit wins if the same bookmark collection is changed concurrently.
final class BookmarkRepository {
    let preferences: UserDefaults
    private let key: String
    private let cloud: (any BookmarkCloudStore)?
    private var mpassDefault: BrowserBookmark?
    private var mpassMigrationKey: String { key + ".includesMPass" }
    private var changeObserver: NSObjectProtocol?

    init(preferences: UserDefaults, cloud: (any BookmarkCloudStore)? = NSUbiquitousKeyValueStore.default, key: String = "browserBookmarks.v1") {
        self.preferences = preferences
        self.cloud = cloud
        self.key = key
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    func load(defaults: [BrowserBookmark]) -> [BrowserBookmark] {
        mpassDefault = defaults.first { $0.id == "mpass" }
        cloud?.synchronize()
        if let cloudItems = decoded(cloud?.data(forKey: key)) {
            let items = updatingCatalog(cloudItems, fromCloud: true)
            persistLocally(items)
            return items
        }
        if let localItems = decoded(preferences.data(forKey: key)) {
            let items = updatingCatalog(localItems, fromCloud: false)
            persistInCloud(items)
            return items
        }
        save(defaults)
        return defaults
    }

    func observeChanges(_ handler: @escaping ([BrowserBookmark]) -> Void) {
        guard let cloud else { return }
        changeObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloud.changeNotificationObject,
            queue: .main
        ) { [weak self] _ in
            guard let self, let items = self.decoded(self.cloud?.data(forKey: self.key)) else { return }
            let migrated = self.updatingCatalog(items, fromCloud: true)
            self.persistLocally(migrated)
            handler(migrated)
        }
    }

    private func decoded(_ data: Data?) -> [BrowserBookmark]? {
        guard let data, let items = try? JSONDecoder().decode([BrowserBookmark].self, from: data) else { return nil }
        var seen = Set<String>()
        let valid = items.filter { item in
            !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && BrowserBookmark.webURL(item.url.absoluteString) != nil
                && BrowserBookmark.icons.contains(item.icon)
                && seen.insert(item.id).inserted
        }
        return valid.count == items.count ? valid : nil
    }

    /// Existing nonempty libraries gain the new default once. The migration marker
    /// travels with cloud preferences so removing MPass is respected on other devices.
    private func updatingCatalog(_ items: [BrowserBookmark], fromCloud: Bool) -> [BrowserBookmark] {
        guard let mpassDefault else { return items }
        let migrated = fromCloud ? cloud?.data(forKey: mpassMigrationKey) != nil
                                 : preferences.bool(forKey: mpassMigrationKey)
        guard !migrated else { return items }
        var result = items
        if !items.isEmpty && !items.contains(where: { $0.id == mpassDefault.id || $0.links(to: mpassDefault.url) }) {
            result.append(mpassDefault)
        }
        save(result)
        return result
    }

    func save(_ items: [BrowserBookmark]) {
        persistLocally(items)
        persistInCloud(items)
    }

    private func persistLocally(_ items: [BrowserBookmark]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        preferences.set(data, forKey: key)
        if mpassDefault != nil { preferences.set(true, forKey: mpassMigrationKey) }
    }

    private func persistInCloud(_ items: [BrowserBookmark]) {
        guard let cloud, let data = try? JSONEncoder().encode(items) else { return }
        cloud.set(data, forKey: key)
        if mpassDefault != nil { cloud.set(Data([1]), forKey: mpassMigrationKey) }
        cloud.synchronize()
    }
}
