import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Construct only after the user has approved all input paths and the destination.
/// The signer consumes the bytes from these handles, never a second lookup by name.
final class BridgeFiles {
    private enum Failure: Error { case invalidPath, unavailable, tooLarge, outputUnavailable }

    private struct Path {
        let folders: [String]
        let name: String
        var fileExtension: String { (name as NSString).pathExtension.lowercased() }

        init(_ path: String) throws {
            let forbidden = CharacterSet.controlCharacters.union(.newlines)
            guard path.hasPrefix("/"), path.utf8.count < Int(PATH_MAX),
                  !path.unicodeScalars.contains(where: { forbidden.contains($0) || $0.properties.isBidiControl })
            else { throw Failure.invalidPath }
            // Split at every POSIX separator, even one followed by a combining mark.
            var parts = path.utf8.dropFirst().split(separator: 0x2F, omittingEmptySubsequences: false)
                .map { String(decoding: $0, as: UTF8.self) }
            guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  let leaf = parts.popLast() else { throw Failure.invalidPath }
            #if canImport(Darwin)
            // Map only the two system aliases. Never resolve caller-controlled symlinks.
            if parts.first == "var" || parts.first == "tmp" { parts.insert("private", at: 0) }
            #endif
            folders = parts
            name = leaf
        }

        func openDirectory() throws -> FileHandle {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            var fd = open("/", flags)
            guard fd >= 0 else { throw Failure.unavailable }
            for part in folders {
                let next = openat(fd, part, flags)
                close(fd)
                guard next >= 0 else { throw Failure.unavailable }
                fd = next
            }
            return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
    }

    private let sources: [(file: FileHandle, size: Int)]
    private let destination: Path
    private let directory: FileHandle

    init(inputs: [String], output: String, pdf: Bool) throws {
        let paths = try inputs.map(Path.init)
        let target = try Path(output)
        guard let first = paths.first,
              first.folders.elementsEqual(target.folders, by: { $0.utf8.elementsEqual($1.utf8) }),
              pdf ? paths.count == 1 && first.fileExtension == "pdf" && target.fileExtension == "pdf"
                  : ["xml", "xades"].contains(target.fileExtension)
        else { throw Failure.invalidPath }

        let parent = try first.openDirectory()
        // Reject even dangling links before signing. Exclusive creation below also covers a later race.
        var entry = stat()
        guard fstatat(parent.fileDescriptor, target.name, &entry, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT
        else { throw Failure.outputUnavailable }

        var remaining = MoldSignServer.maxRequestBytes
        sources = try paths.enumerated().map { index, path in
            let folder = index == 0 ? parent : try path.openDirectory()
            // Do not open devices or FIFOs. Check the identity again on the opened handle.
            var entry = stat()
            let fd = try withExtendedLifetime(folder) {
                guard fstatat(folder.fileDescriptor, path.name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
                      entry.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw Failure.unavailable }
                return openat(folder.fileDescriptor, path.name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC | O_NOCTTY)
            }
            guard fd >= 0 else { throw Failure.unavailable }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  entry.st_dev == info.st_dev, entry.st_ino == info.st_ino,
                  info.st_nlink == 1, info.st_size >= 0 else { throw Failure.unavailable }
            guard info.st_size <= remaining else { throw Failure.tooLarge }
            remaining -= Int(info.st_size)
            return (file, Int(info.st_size))
        }
        destination = target
        directory = parent
    }

    func read() throws -> [Data] {
        try sources.map { file, size in
            var data = Data(capacity: size)
            while data.count < size {
                guard let chunk = try file.read(upToCount: min(64 * 1024, size - data.count)), !chunk.isEmpty
                else { throw Failure.unavailable }
                data.append(chunk)
            }
            var info = stat()
            guard fstat(file.fileDescriptor, &info) == 0, info.st_size == size, info.st_nlink == 1
            else { throw Failure.unavailable }
            return data
        }
    }

    func write(_ data: Data) throws {
        // A replaced parent must neither redirect creation nor yield a misleading result path.
        let current = try destination.openDirectory()
        defer { try? current.close() }
        var pinned = stat(), live = stat()
        guard fstat(directory.fileDescriptor, &pinned) == 0, fstat(current.fileDescriptor, &live) == 0,
              pinned.st_dev == live.st_dev, pinned.st_ino == live.st_ino else { throw Failure.outputUnavailable }
        let fd = openat(directory.fileDescriptor, destination.name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.outputUnavailable }
        defer { close(fd) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try output.write(contentsOf: data)
        try output.synchronize()
        var created = stat(), entry = stat()
        guard fstat(fd, &created) == 0, created.st_nlink == 1, created.st_size == data.count,
              fstatat(directory.fileDescriptor, destination.name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              created.st_dev == entry.st_dev, created.st_ino == entry.st_ino else { throw Failure.outputUnavailable }
    }
}
