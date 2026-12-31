import Foundation

/// One hand-over from the share extension to the app: ShareInbox/<delivery>/<item>/<file>, then `.ready` last.
/// Files are copied by the file system, never read into memory (R-06), and what waits for the app is bounded.
struct SharedDelivery {
    static let groupID = "group.md.esemnbun.shared"
    static let marker = ".ready"
    static let maximumFiles = 100
    static let maximumBytes: Int64 = 512 * 1_024 * 1_024
    /// A delivery without its marker belongs to an extension that was ended while it copied.
    static let abandonedAfter: TimeInterval = 60 * 60

    enum Failure: Error { case overLimit, notAFile }

    let directory: URL
    private var files: Int
    private var bytes: Int64
    private let fm: FileManager

    static func inbox(fileManager fm: FileManager = .default) -> URL? {
        fm.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("ShareInbox", isDirectory: true)
    }

    /// Whatever already waits in the inbox counts towards the limits.
    init(inbox: URL, fileManager fm: FileManager = .default) throws {
        self.fm = fm
        Self.removeAbandoned(in: inbox, fileManager: fm)
        (files, bytes) = Self.usage(of: inbox, fileManager: fm)
        directory = inbox.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Copies one file and returns the name it is kept under.
    mutating func add(_ source: URL, suggestedName: String?) throws -> String {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw Failure.notAFile }
        guard files < Self.maximumFiles, Int64(size) <= Self.maximumBytes - bytes else { throw Failure.overLimit }
        let name = Self.safeName(suggestedName, source: source)
        let item = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: item, withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: item.appendingPathComponent(name))
        files += 1
        bytes += Int64(size)
        return name
    }

    func commit() throws { try Data().write(to: directory.appendingPathComponent(Self.marker), options: .atomic) }
    func cancel() { try? fm.removeItem(at: directory) }

    static func safeName(_ suggested: String?, source: URL) -> String {
        // Not through URL: that resolves ".." against the working folder.
        let last = ((suggested ?? source.lastPathComponent) as NSString).lastPathComponent
        let name = ["", ".", "..", "/"].contains(last) ? "document" : last
        guard (name as NSString).pathExtension.isEmpty, !source.pathExtension.isEmpty else { return name }
        return name + "." + source.pathExtension
    }

    static func removeAbandoned(in inbox: URL, now: Date = Date(), fileManager fm: FileManager = .default) {
        let deliveries = (try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for delivery in deliveries where !fm.fileExists(atPath: delivery.appendingPathComponent(marker).path) {
            guard let changed = try? delivery.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(changed) > abandonedAfter else { continue }
            try? fm.removeItem(at: delivery)
        }
    }

    private static func usage(of inbox: URL, fileManager fm: FileManager) -> (Int, Int64) {
        guard let all = fm.enumerator(at: inbox, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return (0, 0) }
        var files = 0, bytes: Int64 = 0
        for case let url as URL in all where url.lastPathComponent != marker {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
        }
        return (files, bytes)
    }
}
