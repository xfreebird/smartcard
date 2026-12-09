import Foundation

struct BrowserBookmark: Codable, Equatable {
    let id: String
    var title: String
    var url: URL
    var icon: String

    /// Only web addresses may be handed to the operating system's URI dispatcher.
    static func webURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\\"), !text.contains(where: { $0.isWhitespace }),
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let scheme = URLComponents(string: text)?.scheme
        let candidate = scheme == nil ? "https://" + text : text
        guard var parts = URLComponents(string: candidate),
              let proto = parts.scheme?.lowercased(), ["http", "https"].contains(proto),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = proto
        parts.host = host.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        return parts.url
    }
}

struct BrowserCatalog {
    struct Service: Decodable {
        let id: String
        let title: String
        let url: URL
        let icon: String
    }

    let directory: URL
    let services: [Service]

    /// Packaged installations resolve beside their own prefix (/usr, /app, ~/.local).
    /// SwiftPM development builds run directly in the checkout.
    static func bundled() -> BrowserCatalog {
        let prefix = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let installed = prefix?.appendingPathComponent("share/moldsign/browser")
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let source = root.appendingPathComponent("spec/browser")
        let directory = [installed, source].compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("services.json").path)
        } ?? source
        let data = try? Data(contentsOf: directory.appendingPathComponent("services.json"))
        return BrowserCatalog(directory: directory, services: data.flatMap { try? JSONDecoder().decode([Service].self, from: $0) } ?? [])
    }

    var defaults: [BrowserBookmark] {
        services.map { BrowserBookmark(id: $0.id, title: $0.title, url: $0.url, icon: "website") }
    }

    func artwork(for id: String) -> URL? {
        guard let service = services.first(where: { $0.id == id }) else { return nil }
        return directory.appendingPathComponent("icons").appendingPathComponent(service.icon + ".png")
    }
}

/// A nil storage URL provides an isolated in-memory library for a demo window.
final class BrowserBookmarks {
    enum Failure: Error {
        case invalid, duplicate, storage
    }

    let catalog: BrowserCatalog
    private let storageURL: URL?
    private(set) var items: [BrowserBookmark]
    private(set) var loadFailed = false

    init(catalog: BrowserCatalog = .bundled(), storageURL: URL?) {
        self.catalog = catalog
        self.storageURL = storageURL
        self.items = catalog.defaults
        if let storageURL, FileManager.default.fileExists(atPath: storageURL.path) {
            do {
                items = try JSONDecoder().decode([BrowserBookmark].self, from: Data(contentsOf: storageURL))
            } catch {
                // Keep a damaged library intact; the bundled shortcuts can still be opened.
                loadFailed = true
            }
        }
    }

    func save(existing: BrowserBookmark?, title: String, address: String, icon: String) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let url = BrowserBookmark.webURL(address) else { throw Failure.invalid }
        guard !items.contains(where: { $0.id != existing?.id && BrowserBookmark.webURL($0.url.absoluteString) == url }) else { throw Failure.duplicate }
        var next = items
        let item = BrowserBookmark(id: existing?.id ?? UUID().uuidString, title: name, url: url, icon: icon)
        if let existing {
            guard let index = next.firstIndex(where: { $0.id == existing.id }) else { throw Failure.invalid }
            next[index] = item
        } else {
            next.append(item)
        }
        try commit(next)
    }

    func remove(_ bookmark: BrowserBookmark) throws {
        try commit(items.filter { $0.id != bookmark.id })
    }

    private func commit(_ next: [BrowserBookmark]) throws {
        guard !loadFailed else { throw Failure.storage }
        if let storageURL {
            do {
                try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                                                       withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(next).write(to: storageURL, options: .atomic)
            } catch { throw Failure.storage }
        }
        items = next
    }
}
