import Foundation

extension PhoneSigner {
    /// Bluetooth LE profile (spec/phone-signer.md §4). One fixed service for every phone: a per-pairing
    /// identifier in advertisements would let a bystander recognise a particular phone.
    public static let bluetoothService = "C19EFC63-1BA4-46FF-BB2F-55999BBA8864"
    /// Computer → phone, write with response.
    public static let bluetoothToPhone = "1CD9562E-5253-4A96-9CE7-3913EEC4552F"
    /// Phone → computer, notifications.
    public static let bluetoothToComputer = "008CA4F3-59A5-403D-9C3F-425C69157B08"
}

/// A link that also says whether the connection under it is still there. A refused conversation (`0F`)
/// leaves a Bluetooth connection open, so the computer can try its next paired phone's key over it.
public protocol PhoneSignerCarrierLink: PhoneSignerLink {
    var isOpen: Bool { get }
}

/// One conversation over a carrier's connection. The owner (central or peripheral) feeds received bytes
/// in and provides `write`, which delivers one framed record in order.
public final class PhoneSignerRecordLink: PhoneSignerCarrierLink, @unchecked Sendable {
    private let incoming = PhoneSignerRecordQueue()
    private let lock = NSLock()
    private var stream = PhoneSignerRecordStream()
    private var closed = false
    private let write: @Sendable (Data) async throws -> Void
    private let closing: @Sendable () -> Void

    /// `closing` runs once, when either side ends the conversation.
    public init(write: @escaping @Sendable (Data) async throws -> Void, closing: @escaping @Sendable () -> Void) {
        self.write = write
        self.closing = closing
    }

    public var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return !closed }

    /// Bytes from the other device, in arrival order.
    public func received(_ bytes: Data) {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        let records: [Data]
        do { records = try stream.append(bytes) }
        catch { lock.unlock(); close(); return }
        lock.unlock()
        records.forEach(incoming.push)
    }

    public func send(_ record: Data) async throws {
        guard isOpen else { throw PhoneSignerLinkFailure.closed }
        try await write(try PhoneSignerRecordStream.frame(record))
    }

    public func receive() async throws -> Data { try await incoming.next() }

    public func close() {
        lock.lock()
        let first = !closed
        closed = true
        lock.unlock()
        guard first else { return }
        incoming.finish()
        closing()
    }
}

/// Position of each document in the batch the phone approves once.
public final class PhoneSignerBatch: @unchecked Sendable {
    private let id = UUID().uuidString
    private let names: [String]
    private let lock = NSLock()
    private var position = 0

    public init(documents: [String]) { names = documents }

    /// Batches larger than one approval may list are split; each part is approved on its own.
    public func next() -> (batch: String, index: Int, documents: [String]) {
        lock.lock()
        let current = position
        position += 1
        lock.unlock()
        let size = PhoneSigner.maxDocuments
        let part = current / size
        let start = min(part * size, names.count)
        let slice = Array(names[start..<min(start + size, names.count)])
        return ("\(id)-\(part)", current - part * size, slice)
    }
}

extension PhoneSignerComputerSession {
    /// The card signature for one document of `batch`, from the connected phone. Blocks the calling thread
    /// (document builders are synchronous); `stage` follows the phone and ends with nil.
    public func signature(for digestInfo: Data, certificateDER: Data, batch: PhoneSignerBatch,
                          stage: @escaping @Sendable (PhoneSignerStage?) -> Void) throws -> Data {
        defer { stage(nil) }
        let place = batch.next()
        let request = PhoneSignerSignRequest(batch: place.batch, index: place.index, documents: place.documents,
                                             certificateSHA256: certificateDER.sha256().hexString, digestInfo: digestInfo)
        return try signAndWait(request, certificateDER: certificateDER) { stage($0) }
    }
}
