import CAdwaita
import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// The few system calls behind the link. Linux has Bluetooth sockets in every kernel with Bluetooth; the names
/// they need are written out here, so the build needs no BlueZ development package.
enum PacketSocket {
    /// A connecting, non-blocking socket on the low-energy attribute channel, or a negative error number.
    /// Addresses are six bytes, last byte first.
    static func connectAttributes(from adapter: [UInt8], random adapterRandom: Bool,
                                  to phone: [UInt8], random phoneRandom: Bool) -> Int32 {
        #if os(Linux)
        let family: Int32 = 31                                  // AF_BLUETOOTH
        let kind: Int32 = 5 | 0o4000 | 0o2000000                // SOCK_SEQPACKET, SOCK_NONBLOCK, SOCK_CLOEXEC
        let descriptor = socket(family, kind, 0)                // BTPROTO_L2CAP
        guard descriptor >= 0 else { return -errno }
        // Low: no encryption is asked for and no system pairing starts. Never raised afterwards.
        let security: [UInt8] = [1, 0]                          // struct bt_security: BT_SECURITY_LOW, key size
        let made = with(address(adapter, random: adapterRandom)) { bind(descriptor, $0, $1) } == 0
            && setsockopt(descriptor, 274, 4, security, 2) == 0  // SOL_BLUETOOTH, BT_SECURITY
            && (with(address(phone, random: phoneRandom)) { connect(descriptor, $0, $1) } == 0 || errno == EINPROGRESS)
        guard !made else { return descriptor }
        let problem = errno
        close(descriptor)
        return -problem
        #else
        return -EAFNOSUPPORT
        #endif
    }

    #if os(Linux)
    /// struct sockaddr_l2: family, no port, address, the attribute protocol's fixed channel (4), address type.
    private static func address(_ bytes: [UInt8], random: Bool) -> [UInt8] {
        let family = withUnsafeBytes(of: UInt16(31)) { Array($0) }
        var result = family + [0, 0]
        result += bytes
        result += [4, 0, random ? 2 : 1, 0]
        return result
    }

    private static func with(_ address: [UInt8], _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        address.withUnsafeBytes { call($0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t($0.count)) }
    }
    #endif

    /// The outcome of a non-blocking connect: 0 or an error number.
    static func error(_ descriptor: Int32) -> Int32 {
        var problem: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &problem, &size) == 0 ? problem : errno
    }

    /// One packet; false when the socket did not take all of it. No signal when the other side is gone.
    static func send(_ packet: Data, _ descriptor: Int32) -> Bool {
        #if os(Linux)
        let flags: Int32 = 0x4000   // MSG_NOSIGNAL
        return packet.withUnsafeBytes { Glibc.send(descriptor, $0.baseAddress, $0.count, flags) } == packet.count
        #else
        return packet.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) } == packet.count
        #endif
    }

    static func close(_ descriptor: Int32) {
        #if os(Linux)
        _ = Glibc.close(descriptor)
        #else
        _ = Darwin.close(descriptor)
        #endif
    }
}

/// Runs `ATTClient` over a packet socket on the GTK main loop: one packet per read, one per write.
/// The socket is owned here and closed exactly once. `onEnd` is the last thing that is called, and not at all
/// after `close()`.
final class ATTSocket {
    /// A phone that leaves a request unanswered for this long is gone (the protocol itself allows 30 s).
    static let replyTimeout: UInt32 = 10_000

    var onReady: ((_ packet: Int) -> Void)?
    var onData: ((Data) -> Void)?
    var onEnd: ((_ reason: String) -> Void)?

    private var client: ATTClient
    private let descriptor: Int32
    private var source: guint = 0
    private var closed = false
    private var written: ((Bool) -> Void)?
    private var writes = 0
    private let replyTimeout: UInt32

    /// `descriptor` may still be connecting: its first writability or error decides.
    init(descriptor: Int32, client: ATTClient, replyTimeout: UInt32 = ATTSocket.replyTimeout) {
        self.descriptor = descriptor
        self.client = client
        self.replyTimeout = replyTimeout
        watch(Self.out) { [weak self] in self?.opened() ?? false }
    }

    deinit { close() }

    /// Opens the attribute channel to a phone, without raising the security of the link. The kernel gives a
    /// link's attribute channel to whoever opened the link, so the system's Bluetooth service leaves it alone.
    /// Returns a connecting socket, or the error number as a negative value.
    static func open(adapter: String, adapterType: String, phone: String, phoneType: String) -> Int32 {
        guard let from = address(adapter), let to = address(phone) else { return -EINVAL }
        return PacketSocket.connectAttributes(from: from, random: adapterType == "random",
                                              to: to, random: phoneType == "random")
    }

    /// "AA:BB:CC:DD:EE:FF" as the kernel stores it: last byte first.
    static func address(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        for part in parts.reversed() {
            guard part.count == 2, part.allSatisfy(\.isHexDigit), let byte = UInt8(part, radix: 16) else { return nil }
            bytes.append(byte)
        }
        return bytes
    }

    /// One attribute write; the next one after `done`.
    func write(_ value: Data, done: @escaping (Bool) -> Void) {
        guard !closed, written == nil else { return done(false) }
        written = done
        writes += 1
        let number = writes
        after(milliseconds: replyTimeout) { [weak self] in
            guard let self, self.written != nil, self.writes == number else { return }
            self.end("no reply")
        }
        run(client.write(value))
    }

    func close() {
        guard !closed else { return }
        closed = true
        if source != 0 { g_source_remove(source); source = 0 }
        PacketSocket.close(descriptor)
        let waiting = written
        written = nil
        waiting?(false)
    }

    private func end(_ reason: String) {
        guard !closed else { return }
        let onEnd = onEnd
        close()
        onEnd?(reason)
    }

    // G_IO_IN, G_IO_OUT; errors and hang-ups are always reported.
    private static let input: UInt32 = 1, out: UInt32 = 4, trouble: UInt32 = 8 | 16

    private func watch(_ condition: UInt32, _ body: @escaping () -> Bool) {
        let thunk: GUnixFDSourceFunc = { _, _, data in
            guard let data else { return 0 }
            return Unmanaged<Box<() -> Bool>>.fromOpaque(data).takeUnretainedValue().value() ? 1 : 0
        }
        let release: GDestroyNotify = { data in
            if let data { Unmanaged<Box<() -> Bool>>.fromOpaque(data).release() }
        }
        source = g_unix_fd_add_full(G_PRIORITY_DEFAULT, descriptor, GIOCondition(rawValue: condition | Self.trouble),
                                    thunk, Unmanaged.passRetained(Box(body)).toOpaque(), release)
    }

    /// The connection was made or refused. Always ends this watch.
    private func opened() -> Bool {
        source = 0
        guard !closed else { return false }
        let problem = PacketSocket.error(descriptor)
        guard problem == 0 else {
            end(String(cString: strerror(problem)))
            return false
        }
        watch(Self.input) { [weak self] in self?.readable() ?? false }
        run(client.start())
        return false
    }

    /// False ends the watch; `close` may already have removed it.
    private func readable() -> Bool {
        guard !closed else { return false }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = read(descriptor, &buffer, buffer.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return true }
        guard count > 0 else {
            let problem = count < 0 ? String(cString: strerror(errno)) : "closed by the phone"
            source = 0
            end(problem)
            return false
        }
        run(client.received(Data(buffer[0..<count])))
        return !closed
    }

    private func run(_ actions: [ATTClient.Action]) {
        for action in actions {
            guard !closed else { return }
            switch action {
            case .send(let packet):
                // One request at a time is far below what the socket buffers: a packet it does not take means trouble.
                guard PacketSocket.send(packet, descriptor) else { return end("the packet was not sent") }
            case .ready(let packet): onReady?(packet)
            case .received(let data): onData?(data)
            case .written:
                let done = written
                written = nil
                done?(true)
            case .failed(let failure): end(failure.rawValue)
            }
        }
    }
}
