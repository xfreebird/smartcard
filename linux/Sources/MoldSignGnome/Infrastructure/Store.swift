import Foundation

/// Small JSON files under the XDG base directories (no GSettings schema to install, so the binary
/// runs straight from `.build/`). Inside Flatpak these resolve to `~/.var/app/md.moldsign.MoldSign/…`.
enum Store {
    /// `$XDG_CONFIG_HOME/moldsign/settings.json`
    static var settingsURL: URL {
        URL(fileURLWithPath: userConfigDir).appendingPathComponent("moldsign/settings.json")
    }

    /// `$XDG_DATA_HOME/moldsign/activity.json`
    static var activityURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/activity.json")
    }

    /// Independent library: clearing or truncating activity must not discard signed outputs.
    static var signedDocumentsURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/signed-documents.json")
    }

    static func loadSignedDocuments(from libraryURL: URL = signedDocumentsURL, historyURL: URL = activityURL) -> [ActivityItem] {
        if FileManager.default.fileExists(atPath: libraryURL.path) {
            return load([ActivityItem].self, from: libraryURL) ?? []
        }
        // One-time migration while the original history still contains its signing records.
        var seen = Set<String>()
        let migrated = (load([ActivityItem].self, from: historyURL) ?? []).filter {
            guard $0.isSavedDocument, $0.isShowable, let path = $0.filePath else { return false }
            return seen.insert(path).inserted
        }
        saveSignedDocuments(migrated, to: libraryURL)
        return migrated
    }

    @discardableResult
    static func saveSignedDocuments(_ documents: [ActivityItem], to url: URL = signedDocumentsURL) -> Bool {
        write(documents, to: url)
    }

    static var bookmarksURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/bookmarks.json")
    }

    /// The built-in browser's cookies and site data (`$XDG_DATA_HOME/moldsign/browser`) and its cache
    /// (`$XDG_CACHE_HOME/moldsign/browser`), LNX-17.
    static var browserDataURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/browser")
    }

    static var browserCacheURL: URL {
        URL(fileURLWithPath: userCacheDir).appendingPathComponent("moldsign/browser")
    }

    static var bridgeIdentityURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/localhost.p12")
    }

    /// The SVG file chosen last as the stamp's picture (`StampLook`).
    static var stampPictureURL: URL {
        URL(fileURLWithPath: userDataDir).appendingPathComponent("moldsign/stamp-picture.svg")
    }

    /// The diagnostic log a person turns on in Preferences (`$XDG_STATE_HOME/moldsign`, spec/diagnostics.md §1).
    static var diagnosticLogURL: URL {
        URL(fileURLWithPath: userStateDir).appendingPathComponent("moldsign/esemnbun-diagnostics.jsonl")
    }

    private static var cardIndexURL: URL {
        settingsURL.deletingLastPathComponent().appendingPathComponent("cards.json")
    }

    static func loadCards() -> SavedCardIndex { load(SavedCardIndex.self, from: cardIndexURL) ?? SavedCardIndex() }

    static func saveCards(_ index: SavedCardIndex) -> Bool { write(index, to: cardIndexURL) }

    /// Public token labels live separately from eID identities and their optional saved previews.
    private static var tokenPINIndexURL: URL {
        settingsURL.deletingLastPathComponent().appendingPathComponent("token-pins.json")
    }

    static func loadTokenPINs() -> [SavedTokenPIN] {
        (load([SavedTokenPIN].self, from: tokenPINIndexURL) ?? []).filter(\.valid)
    }

    static func saveTokenPINs(_ entries: [SavedTokenPIN]) -> Bool { write(entries, to: tokenPINIndexURL) }

    static let activityLimit = 100

    static func loadSettings() -> AppSettings {
        load(AppSettings.self, from: settingsURL) ?? AppSettings()
    }

    static func save(_ settings: AppSettings) {
        write(settings, to: settingsURL)
    }

    static func loadActivity() -> [ActivityItem] {
        load([ActivityItem].self, from: activityURL) ?? []
    }

    static func save(_ activity: [ActivityItem]) {
        write(Array(activity.prefix(activityLimit)), to: activityURL)
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    @discardableResult
    private static func write<T: Encodable>(_ value: T, to url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(value)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }
}
