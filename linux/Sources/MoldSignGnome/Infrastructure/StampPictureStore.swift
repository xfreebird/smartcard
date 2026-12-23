import Foundation

/// Keep the published SVG path and use a sibling PNG for normalized raster images.
struct FileStampPictureStore: StampPictureStoring {
    var url = Store.stampPictureURL
    private var png: URL { url.deletingPathExtension().appendingPathExtension("png") }

    func load() -> Data? {
        let source = FileManager.default.fileExists(atPath: png.path) ? png : url
        guard let handle = try? FileHandle(forReadingFrom: source) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: StampPicture.sizeLimit + 1),
              data.count <= StampPicture.sizeLimit else { return nil }
        return data
    }

    func save(_ image: Data) {
        let raster: Bool
        if case .raster = StampPicture.emblem(image) { raster = true } else { raster = false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try image.write(to: raster ? png : url, options: .atomic)
            try? FileManager.default.removeItem(at: raster ? url : png)
        } catch { return }
    }
}

/// The demo's picture: never the real app's file.
final class MemoryStampPictureStore: StampPictureStoring {
    private var picture: Data?
    init(_ picture: Data? = nil) { self.picture = picture }
    func load() -> Data? { picture }
    func save(_ image: Data) { self.picture = image }
}
