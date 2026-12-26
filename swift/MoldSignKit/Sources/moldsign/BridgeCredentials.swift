#if os(Linux)
import Foundation
import Glibc
import MoldSignKit

/// Load all three credentials from the same private systemd user-service directory.
/// Neither a credential value nor a caller-controlled path belongs in the journal.
enum BridgeCredentials {
    private struct Unavailable: Error {}
    struct InvalidContents: Error {}

    static func configure(_ server: MoldSignServer) throws {
        let directory = try openDirectory()
        defer { close(directory) }
        var clients = try load("bridge-clients", in: directory, limit: 64 * 1024)
        defer { clients.resetBytes(in: clients.indices) }
        var pin = try load("bridge-pin", in: directory, limit: 64)
        defer { pin.resetBytes(in: pin.indices) }
        let der = try load("bridge-card.der", in: directory, limit: 16 * 1024)
        do {
            try server.configureUnattended(clients: clients, pin: pin, certificate: der)
        } catch {
            throw InvalidContents()
        }
    }

    private static func openDirectory() throws -> Int32 {
        guard let path = ProcessInfo.processInfo.environment["CREDENTIALS_DIRECTORY"],
              path.utf8.first == 0x2F, path.utf8.count < Int(PATH_MAX) else { throw Unavailable() }
        // O_NOFOLLOW protects only the final component of each open. Walk from /
        // byte by byte at separators, including slashes next to combining marks.
        let parts = path.utf8.split(separator: 0x2F).map { String(decoding: $0, as: UTF8.self) }
        guard !parts.isEmpty, !parts.contains("."), !parts.contains("..") else { throw Unavailable() }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open("/", flags)
        guard fd >= 0 else { throw Unavailable() }
        for part in parts {
            let next = openat(fd, part, flags)
            close(fd)
            guard next >= 0 else { throw Unavailable() }
            fd = next
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_mode & 0o500 == 0o500 else {
            close(fd)
            throw Unavailable()
        }
        return fd
    }

    private static func load(_ name: String, in directory: Int32, limit: Int) throws -> Data {
        var entry = stat()
        guard fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              entry.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw Unavailable() }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | O_NOCTTY)
        guard fd >= 0 else { throw Unavailable() }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == entry.st_dev, info.st_ino == entry.st_ino,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0, info.st_mode & 0o400 != 0,
              info.st_size > 0, info.st_size <= limit else { throw Unavailable() }

        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try file.read(upToCount: limit + 1), data.count == info.st_size,
              fstat(fd, &entry) == 0, entry.st_size == info.st_size, entry.st_mode == info.st_mode,
              entry.st_uid == info.st_uid, entry.st_nlink == 1 else { throw Unavailable() }
        return data
    }
}
#endif
