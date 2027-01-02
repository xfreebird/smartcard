import Foundation
import MoldSignKit

final class GatedCardTransport: CardTransport {
    private let base: CardTransport
    private let gate: DemoHardwareGate
    private var connected = true
    var readerName: String { base.readerName }
    var isLocalReader: Bool { connected && base.isLocalReader }
    var atr: Data? { connected ? base.atr : nil }
    var usesPCSCT0: Bool { connected && base.usesPCSCT0 }
    init(base: CardTransport, gate: DemoHardwareGate) { self.base = base; self.gate = gate }
    func prepareForTokenSigning() throws {
        guard connected else { throw CardError.noCard }
        try base.prepareForTokenSigning()
    }
    func transmit(_ apdu: Data) throws -> Data {
        guard connected else { throw CardError.noCard }
        return try base.transmit(apdu)
    }
    func disconnect() {
        guard connected else { return }
        connected = false
        base.disconnect()
        gate.end()
    }
    deinit { disconnect() }
}

#if os(macOS)
extension GatedCardTransport: TravelDocumentResetting {
    func reset() throws {
        guard connected else { throw CardError.noCard }
        try (base as? TravelDocumentResetting)?.reset()
    }
}
#endif

#if os(macOS) && !APP_STORE
/// Reserve the contact reader for one identity operation. Only the synchronous calls that
/// change card power can cause an expected probe. Keep removal detection live during I/O.
final class IdentityReaderTransport: TravelDocumentResetting {
    private let base: PCSCTransport
    private let monitor: ReaderMonitor
    var readerName: String { base.readerName }
    var isLocalReader: Bool { base.isLocalReader }
    var atr: Data? { base.atr }

    init(reader: String, monitor: ReaderMonitor) throws {
        self.monitor = monitor
        base = try monitor.withExpectedReset(reader: reader) {
            try PCSCTransport(readerName: reader, exclusive: true)
        }
    }

    func reset() throws {
        try monitor.withExpectedReset(reader: readerName) { try base.reset() }
    }

    func transmit(_ apdu: Data) throws -> Data { try base.transmit(apdu) }
    func disconnect() { base.disconnect() }
}
#endif
