import Foundation

extension Notification.Name {
    static let sharedDocumentsImported = Notification.Name("md.esemnbun.sharedDocumentsImported")
}

/// Moves complete share-extension deliveries into a private folder of the app and deletes each copy once it
/// is no longer in the signing queue. Signed documents are written elsewhere (`CoreDocumentSigner`).
/// "Shared Imports" in Documents, used up to 0.2.27, is visible in Files and is never touched.
enum SharedDocumentInbox {
    static var imports: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Shared Documents", isDirectory: true)
    }

    /// The queue is not kept between launches, so a copy that is not in `queued` is left over.
    static func takeDocuments(queued: [URL] = []) -> [URL] {
        guard let imports else { return [] }
        removeCopies(in: imports, except: queued)
        guard let inbox = SharedDelivery.inbox() else { return [] }
        SharedDelivery.removeAbandoned(in: inbox)
        let taken = takeDocuments(from: inbox, into: imports)
        if !taken.isEmpty {
            var folder = imports, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
        return taken
    }

    /// Moves every delivery folder that carries a `.ready` marker from `inbox` into `destination` and
    /// returns the files inside it. Incomplete deliveries stay where they are for a later launch.
    static func takeDocuments(from inbox: URL, into destination: URL, fileManager fm: FileManager = .default) -> [URL] {
        guard let deliveries = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return [] }
        var result: [URL] = []
        for delivery in deliveries where fm.fileExists(atPath: delivery.appendingPathComponent(SharedDelivery.marker).path) {
            let target = destination.appendingPathComponent(delivery.lastPathComponent, isDirectory: true)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                try fm.moveItem(at: delivery, to: target)
                let folders = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: [.isDirectoryKey])
                for folder in folders where folder.lastPathComponent != SharedDelivery.marker {
                    result.append(contentsOf: (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                }
                try? fm.removeItem(at: target.appendingPathComponent(SharedDelivery.marker))
            } catch { continue }
        }
        return result
    }

    static func removeCopies(notIn queued: [URL]) {
        if let imports { removeCopies(in: imports, except: queued) }
    }

    /// `imports`/<delivery>/<item>/<file>: an item goes when its file is not queued, a delivery when it is empty.
    static func removeCopies(in imports: URL, except queued: [URL], fileManager fm: FileManager = .default) {
        let kept = Set(queued.map { $0.deletingLastPathComponent().resolvingSymlinksInPath().path })
        for delivery in (try? fm.contentsOfDirectory(at: imports, includingPropertiesForKeys: nil)) ?? [] {
            for item in (try? fm.contentsOfDirectory(at: delivery, includingPropertiesForKeys: nil)) ?? []
            where !kept.contains(item.resolvingSymlinksInPath().path) {
                try? fm.removeItem(at: item)
            }
            if (try? fm.contentsOfDirectory(atPath: delivery.path))?.isEmpty == true { try? fm.removeItem(at: delivery) }
        }
    }
}
