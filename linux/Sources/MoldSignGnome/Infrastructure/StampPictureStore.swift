import Foundation

/// The stamp's own picture as a file beside the app's other data (`$XDG_DATA_HOME/moldsign/stamp-picture.svg`).
struct FileStampPictureStore: StampPictureStoring {
    var url = Store.stampPictureURL

    func load() -> Data? {
        // A file that grew past the limit behind the app's back is not read into memory.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
        guard let size, size <= StampPicture.sizeLimit else { return nil }
        return try? Data(contentsOf: url)
    }

    func save(_ svg: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? svg.write(to: url, options: .atomic)
    }
}

/// The demo's picture: never the real app's file.
final class MemoryStampPictureStore: StampPictureStoring {
    private var svg: Data?
    init(_ svg: Data? = nil) { self.svg = svg }
    func load() -> Data? { svg }
    func save(_ svg: Data) { self.svg = svg }
}
