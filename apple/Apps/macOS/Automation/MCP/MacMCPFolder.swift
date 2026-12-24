#if os(macOS)
import Darwin
import Foundation
import MoldSignKit

/// The person chooses a directory in the app. A client can only name a single PDF in it.
/// Keep the directory open so a rename or replacement at the original path cannot redirect I/O.
final class MacMCPFolder: MCPInputFolder {
    private enum Failure: Error { case folderUnavailable, invalidPDF, saveFailed }
    private struct Selection: Codable {
        let bookmark: Data
        let inode: ino_t
    }

    struct Output: Sendable {
        let name: String
        fileprivate let device: dev_t
        fileprivate let inode: ino_t
        fileprivate let size: off_t
        fileprivate let modified: timespec
    }

    static let inputLimit = MCPPreflight.inputLimit
    private let directory: Int32
    let url: URL

    static func select(url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let fd = try openDirectory(url)
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure.folderUnavailable }
        #if APP_STORE
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        let bookmark = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        return try PropertyListEncoder().encode(Selection(bookmark: bookmark, inode: info.st_ino))
    }

    init(bookmark: Data) throws {
        let selection = try PropertyListDecoder().decode(Selection.self, from: bookmark)
        var stale = false
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        #if APP_STORE
        options.insert(.withSecurityScope)
        #endif
        let folder = try URL(resolvingBookmarkData: selection.bookmark, options: options,
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw Failure.folderUnavailable }
        #if APP_STORE
        guard folder.startAccessingSecurityScopedResource() else { throw Failure.folderUnavailable }
        #endif
        do {
            let fd = try Self.openDirectory(folder)
            var info = stat()
            // A bookmark can fall back to a path if the original directory no longer exists.
            guard fstat(fd, &info) == 0, info.st_ino == selection.inode else {
                close(fd)
                throw Failure.folderUnavailable
            }
            directory = fd
            url = folder
        } catch {
            #if APP_STORE
            folder.stopAccessingSecurityScopedResource()
            #endif
            throw error
        }
    }

    deinit {
        close(directory)
        #if APP_STORE
        url.stopAccessingSecurityScopedResource()
        #endif
    }

    private static func openDirectory(_ url: URL) throws -> Int32 {
        var path = url.path
        guard url.isFileURL, !path.utf8.contains(0) else { throw Failure.folderUnavailable }
        // Foundation strips /private from these system paths even after resolvingSymlinksInPath().
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { path = "/private" + path }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.folderUnavailable }
        return fd
    }

    static func isPDFName(_ name: String) -> Bool {
        MacMCPRPC.isPDFName(name)
    }

    // A bookmark may outlive the path a client would use. Verify the public path
    // against the pinned directory, even though app I/O still uses its descriptor.
    var currentPath: String? {
        guard url.path.hasPrefix("/"), let current = try? Self.openDirectory(url) else { return nil }
        defer { close(current) }
        var pinned = stat(), live = stat()
        guard fstat(directory, &pinned) == 0, fstat(current, &live) == 0,
              pinned.st_dev == live.st_dev, pinned.st_ino == live.st_ino else { return nil }
        return url.path
    }

    func path(for output: Output) -> String? {
        var entry = stat()
        guard fstatat(directory, output.name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              entry.st_mode & S_IFMT == S_IFREG, entry.st_nlink == 1, entry.st_flags & UInt32(UF_HIDDEN) == 0,
              entry.st_dev == output.device, entry.st_ino == output.inode, entry.st_size == output.size,
              entry.st_mtimespec.tv_sec == output.modified.tv_sec, entry.st_mtimespec.tv_nsec == output.modified.tv_nsec,
              currentPath != nil else { return nil }
        return url.appendingPathComponent(output.name).path
    }

    var canSave: Bool { faccessat(directory, ".", W_OK | X_OK, 0) == 0 }

    func readPDF(named name: String, remainingBytes: Int = MacMCPFolder.inputLimit) throws -> Data {
        guard Self.isPDFName(name) else { throw Failure.invalidPDF }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.invalidPDF }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1, before.st_flags & UInt32(UF_HIDDEN) == 0,
              before.st_size > 0, before.st_size <= min(remainingBytes, Self.inputLimit) else { throw Failure.invalidPDF }
        // APFS commonly accepts a different case. Check the actual spelling on the opened file.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0,
              (String(cString: path) as NSString).lastPathComponent == name else { throw Failure.invalidPDF }

        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let size = Int(before.st_size)
        var data = Data(capacity: size)
        while data.count < size {
            guard let chunk = try handle.read(upToCount: min(64 * 1024, size - data.count)), !chunk.isEmpty else {
                throw Failure.invalidPDF
            }
            data.append(chunk)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == before.st_size, after.st_nlink == 1,
              after.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
              after.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec,
              data.starts(with: "%PDF-".utf8) else { throw Failure.invalidPDF }
        return data
    }

    func saveSignedPDF(_ data: Data, originalName: String, id: UUID) throws -> Output {
        // Only the app's signer supplies these bytes. A stamp on many pages can
        // legitimately add several MiB to an input already at the read limit.
        guard Self.isPDFName(originalName), data.starts(with: "%PDF-".utf8) else { throw Failure.invalidPDF }
        let suffix = "-semnat-\(id.uuidString).pdf"
        let stem = originalName.dropLast(4)
        let name = (stem.utf8.count + suffix.utf8.count <= 255 ? String(stem) : "document") + suffix
        let temporary = ".esemnbun-\(UUID().uuidString).tmp"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.saveFailed }
        func belongsToOutput(_ path: String) -> Bool {
            var output = stat()
            var entry = stat()
            return fstat(fd, &output) == 0 && fstatat(directory, path, &entry, AT_SYMLINK_NOFOLLOW) == 0 &&
                entry.st_dev == output.st_dev && entry.st_ino == output.st_ino
        }
        var published = false
        defer {
            if !published && belongsToOutput(temporary) { unlinkat(directory, temporary, 0) }
            close(fd)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        var written = stat()
        guard fstat(fd, &written) == 0, written.st_nlink == 1, written.st_mode & 0o777 == 0o600,
              belongsToOutput(temporary),
              renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0
        else { throw Failure.saveFailed }
        published = true
        guard belongsToOutput(name) else { throw Failure.saveFailed }
        return Output(name: name, device: written.st_dev, inode: written.st_ino,
                      size: written.st_size, modified: written.st_mtimespec)
    }
}
#endif
