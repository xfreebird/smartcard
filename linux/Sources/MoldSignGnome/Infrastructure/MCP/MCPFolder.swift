#if os(Linux)
import Glibc
#else
import Darwin
#endif
import Foundation
import MoldSignKit

/// The person chooses a directory in the app. A client can only name a single PDF in it.
/// Keep the directory open so a rename or replacement at the original path cannot redirect I/O.
final class MCPFolder: MCPInputFolder {
    private enum Failure: Error { case folderUnavailable, invalidPDF, saveFailed }
    struct Selection: Codable, Equatable {
        let path: String
        let device: UInt64
        let inode: UInt64
    }

    struct Output: Sendable {
        let name: String
        fileprivate let device: dev_t
        fileprivate let inode: ino_t
        fileprivate let size: off_t
    }

    static let inputLimit = MCPPreflight.inputLimit
    private let selection: Selection
    private let directory: Int32

    static func select(url: URL) throws -> Selection {
        guard url.isFileURL else { throw Failure.folderUnavailable }
        let fd = try openDirectory(url.path)
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, faccessat(fd, ".", W_OK | X_OK, 0) == 0 else {
            throw Failure.folderUnavailable
        }
        return Selection(path: url.path, device: UInt64(truncatingIfNeeded: info.st_dev), inode: UInt64(info.st_ino))
    }

    init(selection: Selection) throws {
        directory = try Self.openMatchingDirectory(selection)
        self.selection = selection
    }

    deinit { close(directory) }

    private static func openMatchingDirectory(_ selection: Selection) throws -> Int32 {
        let fd = try openDirectory(selection.path)
        var info = stat()
        guard fstat(fd, &info) == 0, UInt64(info.st_ino) == selection.inode,
              UInt64(truncatingIfNeeded: info.st_dev) == selection.device else {
            close(fd)
            throw Failure.folderUnavailable
        }
        return fd
    }

    // I/O stays on the original handle. Disclose a path only while it still
    // reaches that directory through physical components at the time of the call.
    var validatedPath: String? {
        guard let fd = try? Self.openMatchingDirectory(selection) else { return nil }
        defer { close(fd) }
        return faccessat(fd, ".", W_OK | X_OK, 0) == 0 ? selection.path : nil
    }

    func validatedPath(for output: Output) -> String? {
        var entry = stat()
        guard fstatat(directory, output.name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              entry.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), entry.st_nlink == 1,
              entry.st_dev == output.device, entry.st_ino == output.inode, entry.st_size == output.size,
              let path = validatedPath else { return nil }
        return path + (path.hasSuffix("/") ? "" : "/") + output.name
    }

    private static func openDirectory(_ path: String) throws -> Int32 {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Failure.folderUnavailable }
        #if !os(Linux)
        let path = path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
        #endif
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open("/", flags)
        guard fd >= 0 else { throw Failure.folderUnavailable }
        // Refuse symlinks in every component, including a replaced parent folder.
        for component in path.split(separator: "/") {
            guard component != "..", component != "." else { close(fd); throw Failure.folderUnavailable }
            let next = openat(fd, String(component), flags)
            close(fd)
            guard next >= 0 else { throw Failure.folderUnavailable }
            fd = next
        }
        return fd
    }

    private func changeTime(_ info: stat) -> timespec {
        #if os(Linux)
        info.st_ctim
        #else
        info.st_ctimespec
        #endif
    }

    static func isPDFName(_ name: String) -> Bool {
        MCPRPC.isPDFName(name)
    }

    var canSave: Bool { faccessat(directory, ".", W_OK | X_OK, 0) == 0 }

    func readPDF(named name: String, remainingBytes: Int = MCPFolder.inputLimit) throws -> Data {
        guard Self.isPDFName(name) else { throw Failure.invalidPDF }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.invalidPDF }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), before.st_nlink == 1,
              before.st_size > 0 else { throw Failure.invalidPDF }
        // Check the shared batch budget before reserving or reading any bytes.
        guard before.st_size <= min(Self.inputLimit, remainingBytes) else { throw Failure.invalidPDF }
        #if !os(Linux)
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard before.st_flags & UInt32(UF_HIDDEN) == 0, fcntl(fd, F_GETPATH, &path) == 0,
              (String(cString: path) as NSString).lastPathComponent == name else { throw Failure.invalidPDF }
        #endif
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
              changeTime(after).tv_sec == changeTime(before).tv_sec,
              changeTime(after).tv_nsec == changeTime(before).tv_nsec,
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
        defer {
            if belongsToOutput(temporary) { unlinkat(directory, temporary, 0) }
            close(fd)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        var written = stat()
        guard fstat(fd, &written) == 0, written.st_nlink == 1, written.st_mode & 0o777 == 0o600,
              belongsToOutput(temporary),
              linkat(directory, temporary, directory, name, 0) == 0
        else { throw Failure.saveFailed }
        guard belongsToOutput(name) else { throw Failure.saveFailed }
        return Output(name: name, device: written.st_dev, inode: written.st_ino, size: written.st_size)
    }
}
