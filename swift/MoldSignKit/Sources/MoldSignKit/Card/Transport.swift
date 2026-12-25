import Foundation
#if canImport(CryptoTokenKit)
import CryptoTokenKit
#endif
import CPCSC

/// Raw APDU pipe to a card (docs/09 §3.1). The response includes SW1 SW2;
/// `CosmoXCard` handles `61xx` GET RESPONSE itself.
public protocol CardTransport: AnyObject {
    var readerName: String { get }
    /// PIN management is restricted to a card in a local reader. NFC and other
    /// transports can sign without gaining permission to change a card's PIN.
    var isLocalReader: Bool { get }
    /// Answer-to-reset of the card, when the transport knows it (token recognition, TOK-04). nil by default.
    var atr: Data? { get }
    /// Only raw PC/SC T=0 needs case-4 commands without Le. Other transports take the full APDU.
    var usesPCSCT0: Bool { get }
    func transmit(_ apdu: Data) throws -> Data
    func disconnect()
    /// Require an isolated reader session and clear token login state on disconnect.
    func prepareForTokenSigning() throws
    /// Takes power from the card and gives it back, as removing and inserting it does (card recovery, X-06).
    /// False when the transport cannot do it (NFC) or the card did not come back. Default: false.
    func powerCycle() -> Bool
}

extension CardTransport {
    public var isLocalReader: Bool { false }
    public var atr: Data? { nil }
    public var usesPCSCT0: Bool { false }
    public func prepareForTokenSigning() throws {}
    public func powerCycle() -> Bool { false }
}

public enum CardTransports {
    /// The proven transport per platform: PC/SC on macOS and Linux, CryptoTokenKit on iOS.
    public static func connectDefault() throws -> CardTransport {
        try connect(reader: nil)
    }

    /// `reader` nil → the first reader that holds a card.
    public static func connect(reader: String?) throws -> CardTransport {
        #if os(macOS) || os(Linux)
        return try PCSCTransport(readerName: reader)
        #else
        return try TKSmartCardTransport.connect(slotName: reader)
        #endif
    }

    /// Readers currently holding a card that answers (several eID cards can be connected at once).
    public static func readersWithCards() -> [String] {
        #if os(macOS) || os(Linux)
        return PCSCTransport.readerStates().filter { $0.cardPresent && !$0.mute }.map(\.name)
        #elseif canImport(CryptoTokenKit)
        guard let manager = TKSmartCardSlotManager.default else { return [] }
        return manager.slotNames.filter { manager.slotNamed($0)?.state == .validCard }
        #else
        return []
        #endif
    }
}

// MARK: - PC/SC (macOS PCSC.framework, Linux pcsc-lite)

#if os(macOS) || os(Linux)
public final class PCSCTransport: CardTransport {
    public var isLocalReader: Bool { true }

    public struct ReaderState: Equatable, Sendable {
        public let name: String
        public let cardPresent: Bool
        /// Card inserted but not answering to reset.
        public let mute: Bool
        /// Card insert/remove counter from the upper 16 bits of `dwEventState` (pcsc-lite). A change means the
        /// card was removed and reinserted (or swapped) even if both happened between two polls. 0 where the
        /// stack doesn't report it (macOS's PC/SC shim), so hosts also watch `cardPresent`.
        public let eventCount: Int
    }

    public let readerName: String
    public private(set) var activeProtocol: UInt32 = 0
    public var usesPCSCT0: Bool { activeProtocol == 1 } // SCARD_PROTOCOL_T0
    private var ctx: Int64 = 0
    private var hCard: Int64 = 0
    private var shareMode: UInt32 = 2
    /// The card session is a PC/SC transaction: no other program's commands land between ours.
    private var inTransaction = false

    /// Names of all PC/SC readers currently attached.
    public static func readerNames() -> [String] {
        var ctx: Int64 = 0
        guard c_scard_establish(0, &ctx) == 0 else { return [] }
        defer { _ = c_scard_release(&ctx) }
        var bufLen: UInt32 = 4096
        var buf = [CChar](repeating: 0, count: Int(bufLen))
        guard c_scard_list_readers(&ctx, &buf, &bufLen) == 0, bufLen > 1 else { return [] }
        // multi-string: "a\0b\0\0"
        return buf.prefix(Int(bufLen)).split(separator: 0).map { String(cString: Array($0) + [0]) }
    }

    /// The PC/SC service answers (Linux: `pcscd` running). False → "service unavailable", distinct from "no reader".
    public static func isServiceAvailable() -> Bool {
        var ctx: Int64 = 0
        guard c_scard_establish(0, &ctx) == 0 else { return false }
        _ = c_scard_release(&ctx)
        return true
    }

    /// Readers and card presence without connecting (SCardGetStatusChange, timeout 0). Used for
    /// hot-plug polling where CryptoTokenKit is unavailable (Linux, LNX-08).
    public static func readerStates() -> [ReaderState] {
        var ctx: Int64 = 0
        guard c_scard_establish(0, &ctx) == 0 else { return [] }
        defer { _ = c_scard_release(&ctx) }
        var bufLen: UInt32 = 4096
        var buf = [CChar](repeating: 0, count: Int(bufLen))
        guard c_scard_list_readers(&ctx, &buf, &bufLen) == 0, bufLen > 1 else { return [] }
        let names = buf.prefix(Int(bufLen)).split(separator: 0).map { String(cString: Array($0) + [0]) }
        return names.map { name in
            var state: UInt32 = 0
            _ = c_scard_reader_state(&ctx, name, &state)
            return ReaderState(name: name, cardPresent: state & 0x20 != 0, mute: state & 0x200 != 0,
                               eventCount: Int(state >> 16))
        }
    }

    /// ATR of the card in `reader`, read without connecting (no APDU reaches the card). nil if absent.
    public static func atr(reader: String) -> Data? {
        var ctx: Int64 = 0
        guard c_scard_establish(0, &ctx) == 0 else { return nil }
        defer { _ = c_scard_release(&ctx) }
        return atr(context: &ctx, reader: reader)
    }

    private static func atr(context: inout Int64, reader: String) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 40)
        var length = UInt32(buffer.count)
        guard c_scard_reader_atr(&context, reader, &buffer, &length) == 0, length > 0 else { return nil }
        return Data(buffer.prefix(Int(length)))
    }

    public var atr: Data? { Self.atr(context: &ctx, reader: readerName) }

    enum ConnectionError: Error { case readerBusy }

    /// Automation and Mac identity reads need exclusive ownership. Signing remains shared.
    public init(readerName: String? = nil, exclusive: Bool = false) throws {
        shareMode = exclusive ? 1 : 2
        var ctx: Int64 = 0
        let rv = c_scard_establish(0, &ctx) // SCARD_SCOPE_USER = 0
        guard rv == 0 else { throw CardError.noReader }
        self.ctx = ctx

        let name: String
        if let readerName {
            name = readerName
        } else if let withCard = Self.readerStates().first(where: { $0.cardPresent && !$0.mute }) {
            name = withCard.name     // several readers: take the one holding a card
        } else {
            var bufLen: UInt32 = 4096
            var readersBuf = [CChar](repeating: 0, count: Int(bufLen))
            let rv2 = c_scard_list_readers(&ctx, &readersBuf, &bufLen)
            guard rv2 == 0, bufLen > 1 else { _ = c_scard_release(&self.ctx); throw CardError.noReader }
            name = String(cString: readersBuf)
        }
        self.readerName = name
        MSLog.info("Reader: \(name)")

        var hCard: Int64 = 0
        var proto: UInt32 = 0
        let rv3 = c_scard_connect(&ctx, name, shareMode, 3, &hCard, &proto)
        guard rv3 == 0 else {
            _ = c_scard_release(&self.ctx)
            // SCARD_E_SHARING_VIOLATION. Never downgrade an exclusive request to shared access.
            if exclusive, UInt32(bitPattern: rv3) == 0x8010000B { throw ConnectionError.readerBusy }
            throw CardError.noCard
        }
        self.hCard = hCard
        self.activeProtocol = proto
        MSLog.info("Connected, protocol: \(proto)")
        beginTransaction()
    }

    /// A shared connection lets every program send commands to the card. One of them in the middle of mutual
    /// authentication (the system's own token probing after a session ends is enough) makes the card refuse
    /// with 6985. A transaction keeps the others waiting until this session ends (X-06).
    private func beginTransaction() {
        guard shareMode == 2, hCard != 0, !inTransaction else { return }
        var result = c_scard_begin_transaction(&hCard)
        if result != 0 {
            // Another program reset the card since the connection: take the card again, once.
            var proto: UInt32 = 0
            if c_scard_reconnect(&hCard, shareMode, 3, 0, &proto) == 0 {
                activeProtocol = proto
                result = c_scard_begin_transaction(&hCard)
            }
        }
        inTransaction = result == 0
        if !inTransaction { MSLog.info("PC/SC transaction refused: \(String(UInt32(bitPattern: result), radix: 16))") }
    }

    private func endTransaction() {
        guard inTransaction else { return }
        // Drop token authentication before another client can acquire this shared reader.
        _ = c_scard_end_transaction(&hCard, unpowerOnDisconnect ? 2 : 0)
        inTransaction = false
    }

    /// Cold reset (SCARD_UNPOWER_CARD), inside the transaction where the PC/SC stack allows it. A warm reset
    /// did not clear a refused authentication on this card, so it is only the fallback.
    public func powerCycle() -> Bool {
        guard hCard != 0 else { return false }
        var proto: UInt32 = 0
        func reconnect() -> Bool {
            c_scard_reconnect(&hCard, shareMode, 3, 2, &proto) == 0 || c_scard_reconnect(&hCard, shareMode, 3, 1, &proto) == 0
        }
        var done = reconnect()
        if !done, inTransaction {
            endTransaction()
            done = reconnect()
        }
        guard done else { return false }
        activeProtocol = proto
        beginTransaction()
        return true
    }

    deinit { disconnect() }

    /// Warm reset (SCARD_RESET_CARD): drops stale SM state left by a crashed session.
    /// TODO(MAC-12): docs/01 says to always do this on connect; verify on device before making it default.
    public func reset() throws {
        var proto: UInt32 = 0
        guard c_scard_reconnect(&hCard, shareMode, 3, 1, &proto) == 0 else { throw CardError.cardNotResponding }
        activeProtocol = proto
    }

    public func transmit(_ apdu: Data) throws -> Data {
        let sendBytes = [UInt8](apdu)
        var recvBuf = [UInt8](repeating: 0, count: 65536)
        var recvLen: UInt32 = UInt32(recvBuf.count)
        let rv = c_scard_transmit(&hCard, activeProtocol, sendBytes, UInt32(sendBytes.count), &recvBuf, &recvLen)
        guard rv == 0, recvLen >= 2 else { throw CardError.cardNotResponding }
        return Data(recvBuf[0..<Int(recvLen)])
    }

    public func prepareForTokenSigning() throws {
        guard hCard != 0, shareMode == 1 || inTransaction else { throw ConnectionError.readerBusy }
        unpowerOnDisconnect = true
    }

    /// End a token login even after an interrupted signing operation.
    var unpowerOnDisconnect = false

    public func disconnect() {
        if hCard != 0 { endTransaction(); _ = c_scard_disconnect(&hCard, unpowerOnDisconnect ? 2 : 0); hCard = 0 }
        if ctx != 0 { _ = c_scard_release(&ctx); ctx = 0 }
    }
}
#endif

// MARK: - CryptoTokenKit (iOS; macOS needs the com.apple.security.smartcard entitlement)

#if canImport(CryptoTokenKit)
/// USB CCID readers on iPhone/iPad (USB-C or Lightning camera adapter) and, with the entitlement, on macOS.
/// The core is synchronous, so TK's async replies are bridged with semaphores: never call from the main thread.
public final class TKSmartCardTransport: CardTransport {
    public var isLocalReader: Bool { true }
    public let readerName: String
    private let card: TKSmartCard
    private let timeout: TimeInterval
    private var sessionOpen = true

    private init(readerName: String, card: TKSmartCard, timeout: TimeInterval) {
        self.readerName = readerName
        self.card = card
        self.timeout = timeout
    }

    /// A busy reader can grant a session after our deadline. Whichever side sees both
    /// the timeout and a successful grant must balance it with exactly one endSession.
    private final class SessionStart: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var timedOut = false
        private var granted = false

        func begin(_ card: TKSmartCard, timeout: TimeInterval) -> Bool {
            card.beginSession { [self] success, _ in
                let release = lock.withLock {
                    granted = success
                    return timedOut && success
                }
                if release { card.endSession() }
                done.signal()
            }
            if done.wait(timeout: .now() + timeout) == .success {
                return lock.withLock { granted }
            }
            let release = lock.withLock {
                timedOut = true
                return granted
            }
            if release { card.endSession() }
            return false
        }
    }

    /// Opens an exclusive session on the named slot or the first responsive card.
    /// For a chip identity read, opt into CryptoTokenKit resets at the session boundaries
    /// so the travel application can be selected first on a fresh connection.
    public static func connect(slotName: String? = nil, timeout: TimeInterval = 15,
                               sensitive: Bool = false) throws -> TKSmartCardTransport {
        guard let manager = TKSmartCardSlotManager.default else { throw CardError.noReader }
        let names = slotName.map { [$0] } ?? manager.slotNames
        guard !names.isEmpty else { throw CardError.noReader }
        for name in names {
            guard let slot = manager.slotNamed(name), slot.state == .validCard,
                  let card = slot.makeSmartCard() else { continue }
            card.isSensitive = sensitive
            guard SessionStart().begin(card, timeout: timeout) else { throw CardError.cardNotResponding }
            MSLog.info("Reader: \(name)")
            return TKSmartCardTransport(readerName: name, card: card, timeout: timeout)
        }
        throw CardError.noCard
    }

    public func transmit(_ apdu: Data) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        var response: Data?
        card.transmit(apdu) { reply, _ in response = reply; done.signal() }
        guard done.wait(timeout: .now() + timeout) == .success,
              let response, response.count >= 2 else { throw CardError.cardNotResponding }
        return response
    }

    public var atr: Data? { card.slot.atr?.bytes }

    public func prepareForTokenSigning() throws {
        guard sessionOpen else { throw CardError.noCard }
        card.isSensitive = true
    }

    public func disconnect() {
        guard sessionOpen else { return }
        sessionOpen = false
        card.endSession()
    }

    /// CryptoTokenKit resets the card when a sensitive session ends; the next session starts after that reset.
    public func powerCycle() -> Bool {
        guard sessionOpen else { return false }
        let wasSensitive = card.isSensitive
        card.isSensitive = true
        card.endSession()
        card.isSensitive = wasSensitive
        sessionOpen = false
        guard SessionStart().begin(card, timeout: timeout) else { return false }
        sessionOpen = true
        return true
    }
}
#endif
