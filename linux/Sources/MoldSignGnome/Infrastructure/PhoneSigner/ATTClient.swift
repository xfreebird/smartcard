import Foundation

/// The computer's half of the attribute protocol (Bluetooth Core, Vol 3 Part F) as far as the phone-signer
/// profile needs it (spec/phone-signer.md §6): find the phone's service, subscribe, write with response.
///
/// No socket and no clock here: `start`, `received` and `write` return what has to happen next. The app talks to
/// the phone itself because BlueZ's own client also reads the iPhone's battery level; the iPhone refuses that
/// without a system pairing, BlueZ starts one nobody asked for, and the link ends (LNX-19). This client asks for
/// nothing that needs a pairing and never answers a refusal by raising the security of the link.
///
/// Everything the phone sends is untrusted: lengths and handles are checked before use, and a reply that does
/// not fit the question ends the link.
struct ATTClient {
    enum Failure: String, Equatable {
        case malformed = "malformed packet"
        case unexpected = "unexpected reply"
        case noService = "the phone-signer service is not offered"
        case refused = "the phone refused a request"
        case withdrawn = "the phone withdrew the service"
    }

    enum Action: Equatable {
        case send(Data)
        /// Subscribed; `packet` is the most one write may carry.
        case ready(packet: Int)
        case received(Data)
        /// The phone acknowledged the write.
        case written
        /// Nothing more is sent; the link has to be closed.
        case failed(Failure)
    }

    /// The largest packet this side takes. An attribute value never holds more than 512 bytes.
    static let maximumPacket = 517
    static let minimumPacket = 23
    private static let restartLimit = 4

    private enum Opcode {
        static let error: UInt8 = 0x01
        static let mtuRequest: UInt8 = 0x02, mtuResponse: UInt8 = 0x03
        static let findInformation: UInt8 = 0x04, findInformationResponse: UInt8 = 0x05
        static let findByTypeValue: UInt8 = 0x06, findByTypeValueResponse: UInt8 = 0x07
        static let readByType: UInt8 = 0x08, readByTypeResponse: UInt8 = 0x09
        static let read: UInt8 = 0x0A, readResponse: UInt8 = 0x0B
        static let readBlob: UInt8 = 0x0C
        static let readByGroupType: UInt8 = 0x10
        static let write: UInt8 = 0x12, writeResponse: UInt8 = 0x13
        static let notification: UInt8 = 0x1B
        static let indication: UInt8 = 0x1D, confirmation: UInt8 = 0x1E
        /// Replies to requests this client never makes.
        static let otherResponses: Set<UInt8> = [0x0D, 0x0F, 0x11, 0x17, 0x19, 0x21]
        static let command: UInt8 = 0x40
    }

    private enum ErrorCode {
        static let invalidHandle: UInt8 = 0x01
        static let invalidPacket: UInt8 = 0x04
        static let notSupported: UInt8 = 0x06
        static let notFound: UInt8 = 0x0A
    }

    /// Attribute types, in the byte order of the wire.
    private enum Kind {
        static let primaryService: [UInt8] = [0x00, 0x28]
        static let characteristic: [UInt8] = [0x03, 0x28]
        static let configuration: [UInt8] = [0x02, 0x29]
        static let attributeService: [UInt8] = [0x01, 0x18]
        static let serviceChanged: [UInt8] = [0x05, 0x2A]
    }

    private struct Characteristic {
        let declaration: UInt16
        let value: UInt16
        let uuid: [UInt8]
    }

    /// What the phone was asked. One request at a time, as the protocol demands.
    private enum Request {
        case mtu
        case service, characteristics, descriptors, subscribe
        case write
        /// The phone said its services changed on a live link: is ours still there, and still subscribed?
        case serviceAgain, subscriptionAgain

        var opcode: UInt8 {
            switch self {
            case .mtu: return Opcode.mtuRequest
            case .service, .serviceAgain: return Opcode.findByTypeValue
            case .characteristics: return Opcode.readByType
            case .descriptors: return Opcode.findInformation
            case .subscribe, .write: return Opcode.write
            case .subscriptionAgain: return Opcode.read
            }
        }
    }

    /// "Service Changed" first (how the phone says it withdrew the service), then the phone-signer service.
    private enum Target { case changes, phone }

    private let serviceUUID: [UInt8], toPhoneUUID: [UInt8], toComputerUUID: [UInt8]

    private var inFlight: Request?
    private var target = Target.changes
    private var started = false, live = false, ended = false
    private var mtu = ATTClient.minimumPacket

    private var serviceStart: UInt16 = 0, serviceEnd: UInt16 = 0
    private var characteristics: [Characteristic] = []
    private var next: UInt16 = 0
    private var descriptorEnd: UInt16 = 0
    private var toPhone: UInt16 = 0, toComputer: UInt16 = 0, changes: UInt16 = 0
    private var configuration: UInt16 = 0

    private var restart = false, restarts = 0
    private var checkAgain = false
    private var queued: Data?

    /// Nil when an identifier is not a 128-bit UUID.
    init?(service: String, toPhone: String, toComputer: String) {
        guard let service = Self.wire(service), let toPhone = Self.wire(toPhone),
              let toComputer = Self.wire(toComputer) else { return nil }
        serviceUUID = service
        toPhoneUUID = toPhone
        toComputerUUID = toComputer
    }

    /// Largest value of one write, once `ready`.
    var packet: Int { min(512, mtu - 3) }

    // MARK: Driving it

    mutating func start() -> [Action] {
        guard !started, !ended else { return [] }
        started = true
        return ask(.mtu, Self.number(UInt16(Self.maximumPacket)))
    }

    /// One write at a time: the next one after `written`.
    mutating func write(_ value: Data) -> [Action] {
        guard live, !ended, queued == nil, value.count <= packet else { return fail(.unexpected) }
        queued = value
        return proceed()
    }

    /// One whole packet from the phone.
    mutating func received(_ data: Data) -> [Action] {
        guard !ended else { return [] }
        let packet = [UInt8](data)
        guard let opcode = packet.first, packet.count <= Self.maximumPacket else { return fail(.malformed) }
        switch opcode {
        case Opcode.notification:
            guard packet.count >= 3 else { return fail(.malformed) }
            guard live, Self.number(packet, 1) == toComputer else { return [] }
            return [.received(Data(packet[3...]))]
        case Opcode.indication:
            guard packet.count >= 3 else { return fail(.malformed) }
            let confirm = Action.send(Data([Opcode.confirmation]))
            guard changes != 0, Self.number(packet, 1) == changes else { return [confirm] }
            guard packet.count == 7 else { return fail(.malformed) }
            return [confirm] + servicesChanged(from: Self.number(packet, 3), to: Self.number(packet, 5))
        case Opcode.error:
            guard packet.count == 5 else { return fail(.malformed) }
            guard let request = inFlight, packet[1] == request.opcode else { return fail(.unexpected) }
            inFlight = nil
            return refused(request, code: packet[4])
        case Opcode.mtuResponse, Opcode.findInformationResponse, Opcode.findByTypeValueResponse,
             Opcode.readByTypeResponse, Opcode.readResponse, Opcode.writeResponse:
            // Every reply is its request's number plus one.
            guard let request = inFlight, opcode == request.opcode + 1 else { return fail(.unexpected) }
            inFlight = nil
            return answered(request, packet)
        case _ where Opcode.otherResponses.contains(opcode):
            return fail(.unexpected)
        default:
            return answer(packet)
        }
    }

    // MARK: The phone's own questions

    /// Phones look at the computer's attributes on the same link and give the link up after 30 s without a
    /// reply. This side has none to show, which is a valid answer.
    private mutating func answer(_ packet: [UInt8]) -> [Action] {
        let opcode = packet[0]
        // Commands, confirmations and multiple notifications want no reply.
        guard opcode & Opcode.command == 0, opcode & 1 == 0, opcode != Opcode.confirmation else { return [] }
        func error(_ code: UInt8, handle: UInt16 = 0) -> [Action] {
            var reply: [UInt8] = [Opcode.error, opcode]
            reply += Self.number(handle)
            reply.append(code)
            return [.send(Data(reply))]
        }
        switch opcode {
        case Opcode.mtuRequest:
            guard packet.count == 3 else { return error(ErrorCode.invalidPacket) }
            // Both directions settle on the smaller of the two sizes, whoever asked. Fixed once data flows.
            if !live { agree(on: Self.number(packet, 1)) }
            return [.send(Data([Opcode.mtuResponse] + Self.number(UInt16(Self.maximumPacket))))]
        case Opcode.findInformation, Opcode.findByTypeValue, Opcode.readByType, Opcode.readByGroupType:
            guard packet.count >= 5 else { return error(ErrorCode.invalidPacket) }
            let from = Self.number(packet, 1), to = Self.number(packet, 3)
            guard from > 0, from <= to else { return error(ErrorCode.invalidHandle, handle: from) }
            return error(ErrorCode.notFound, handle: from)
        case Opcode.read, Opcode.readBlob, Opcode.write:
            guard packet.count >= 3 else { return error(ErrorCode.invalidPacket) }
            return error(ErrorCode.invalidHandle, handle: Self.number(packet, 1))
        default:
            return error(ErrorCode.notSupported)
        }
    }

    // MARK: Setting up

    private mutating func answered(_ request: Request, _ packet: [UInt8]) -> [Action] {
        switch request {
        case .mtu:
            guard packet.count == 3 else { return fail(.malformed) }
            agree(on: Self.number(packet, 1))
            return look(for: .changes)
        case .service:
            guard let found = Self.firstRange(packet) else { return fail(.malformed) }
            if let again = startOver() { return again }
            (serviceStart, serviceEnd) = found
            characteristics = []
            next = serviceStart
            return askCharacteristics()
        case .characteristics:
            guard let more = Self.characteristics(packet, from: next, to: serviceEnd), let last = more.last else {
                return fail(.malformed)
            }
            if let again = startOver() { return again }
            characteristics += more
            // `last` lies inside the service, so this cannot run past the end of the handles.
            guard last.declaration < serviceEnd else { return characteristicsKnown() }
            next = last.declaration + 1
            return askCharacteristics()
        case .descriptors:
            guard let more = Self.descriptors(packet, from: next, to: descriptorEnd), let last = more.last else {
                return fail(.malformed)
            }
            if let again = startOver() { return again }
            if let found = more.first(where: { $0.uuid == Kind.configuration }) {
                configuration = found.handle
                // 1 asks for notifications, 2 for indications.
                return ask(.subscribe, Self.number(found.handle) + Self.number(target == .phone ? 1 : 2))
            }
            guard last.handle < descriptorEnd else { return skip(.noService) }
            next = last.handle + 1
            return askDescriptors()
        case .subscribe:
            guard packet.count == 1 else { return fail(.malformed) }
            if let again = startOver() { return again }
            if target == .changes { return look(for: .phone) }
            live = true
            return [.ready(packet: self.packet)]
        case .write:
            guard packet.count == 1 else { return fail(.malformed) }
            return [.written] + proceed()
        case .serviceAgain:
            guard let found = Self.firstRange(packet) else { return fail(.malformed) }
            guard found == (serviceStart, serviceEnd) else { return fail(.withdrawn) }
            return ask(.subscriptionAgain, Self.number(configuration))
        case .subscriptionAgain:
            guard packet.count == 3 else { return fail(.withdrawn) }
            guard Self.number(packet, 1) & 1 == 1 else { return fail(.withdrawn) }
            return proceed()
        }
    }

    private mutating func refused(_ request: Request, code: UInt8) -> [Action] {
        switch request {
        case .mtu:
            return look(for: .changes)   // a phone that only knows the smallest packet
        case .service:
            if let again = startOver() { return again }
            return skip(.noService)
        case .characteristics:
            if let again = startOver() { return again }
            return code == ErrorCode.notFound ? characteristicsKnown() : skip(.refused)
        case .descriptors:
            if let again = startOver() { return again }
            return skip(code == ErrorCode.notFound ? .noService : .refused)
        case .subscribe:
            if let again = startOver() { return again }
            return skip(.refused)
        case .write:
            return fail(.refused)
        case .serviceAgain, .subscriptionAgain:
            return fail(.withdrawn)
        }
    }

    /// Without "Service Changed" the link still works; without the phone's service there is no link.
    private mutating func skip(_ failure: Failure) -> [Action] {
        guard target == .changes else { return fail(failure) }
        changes = 0
        return look(for: .phone)
    }

    private mutating func look(for target: Target) -> [Action] {
        self.target = target
        return askService(target == .phone ? serviceUUID : Kind.attributeService, .service)
    }

    private mutating func characteristicsKnown() -> [Action] {
        func find(_ uuid: [UInt8]) -> Characteristic? { characteristics.first { $0.uuid == uuid } }
        let notifying: Characteristic
        if target == .phone {
            guard let write = find(toPhoneUUID), let notify = find(toComputerUUID) else { return fail(.noService) }
            toPhone = write.value
            toComputer = notify.value
            notifying = notify
        } else {
            guard let changed = find(Kind.serviceChanged) else { return skip(.noService) }
            changes = changed.value
            notifying = changed
        }
        // Its descriptors end where the next characteristic begins.
        let following = characteristics.first { $0.declaration > notifying.declaration }
        descriptorEnd = following.map { $0.declaration - 1 } ?? serviceEnd
        guard notifying.value < descriptorEnd else { return skip(.noService) }
        next = notifying.value + 1
        return askDescriptors()
    }

    private mutating func servicesChanged(from: UInt16, to: UInt16) -> [Action] {
        guard live else {
            restart = true   // after the reply that is on its way
            return []
        }
        guard from <= serviceEnd, to >= serviceStart else { return [] }
        checkAgain = true
        return proceed()
    }

    /// The services changed while they were being read: what was read so far may be wrong.
    private mutating func startOver() -> [Action]? {
        guard restart else { return nil }
        restart = false
        restarts += 1
        guard restarts <= Self.restartLimit else { return fail(.withdrawn) }
        return look(for: .phone)
    }

    /// The next request of a live link.
    private mutating func proceed() -> [Action] {
        guard live, !ended, inFlight == nil else { return [] }
        if checkAgain {
            checkAgain = false
            return askService(serviceUUID, .serviceAgain)
        }
        guard let value = queued else { return [] }
        queued = nil
        return ask(.write, Self.number(toPhone) + [UInt8](value))
    }

    // MARK: Requests

    private mutating func ask(_ request: Request, _ body: [UInt8]) -> [Action] {
        inFlight = request
        return [.send(Data([request.opcode] + body))]
    }

    private mutating func askService(_ uuid: [UInt8], _ request: Request) -> [Action] {
        var body = Self.number(1)
        body += Self.number(0xFFFF)
        body += Kind.primaryService
        body += uuid
        return ask(request, body)
    }

    private mutating func askCharacteristics() -> [Action] {
        var body = Self.number(next)
        body += Self.number(serviceEnd)
        body += Kind.characteristic
        return ask(.characteristics, body)
    }

    private mutating func askDescriptors() -> [Action] {
        ask(.descriptors, Self.number(next) + Self.number(descriptorEnd))
    }

    private mutating func fail(_ failure: Failure) -> [Action] {
        guard !ended else { return [] }
        ended = true
        live = false
        inFlight = nil
        queued = nil
        return [.failed(failure)]
    }

    private mutating func agree(on size: UInt16) {
        mtu = max(Self.minimumPacket, min(Self.maximumPacket, Int(size)))
    }

    // MARK: Reading packets

    private static func number(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }

    /// The caller checked that two bytes are there.
    private static func number(_ packet: [UInt8], _ at: Int) -> UInt16 { UInt16(packet[at]) | UInt16(packet[at + 1]) << 8 }

    private static func firstRange(_ packet: [UInt8]) -> (UInt16, UInt16)? {
        guard packet.count >= 5, (packet.count - 1) % 4 == 0 else { return nil }
        let start = number(packet, 1), end = number(packet, 3)
        return start > 0 && start <= end ? (start, end) : nil
    }

    /// Handles must rise within what was asked for: that also makes the reading end.
    private static func characteristics(_ packet: [UInt8], from: UInt16, to: UInt16) -> [Characteristic]? {
        guard packet.count > 2 else { return nil }
        let size = Int(packet[1])
        // Handle, properties, value handle, then a 16-bit or a 128-bit identifier.
        guard size == 7 || size == 21, (packet.count - 2) % size == 0 else { return nil }
        var found: [Characteristic] = []
        var lowest = from
        for at in stride(from: 2, to: packet.count, by: size) {
            let declaration = number(packet, at), value = number(packet, at + 3)
            guard declaration >= lowest, declaration < value, value <= to else { return nil }
            found.append(Characteristic(declaration: declaration, value: value, uuid: Array(packet[(at + 5)..<(at + size)])))
            lowest = value   // the next declaration lies behind this value
        }
        return found
    }

    private static func descriptors(_ packet: [UInt8], from: UInt16, to: UInt16) -> [(handle: UInt16, uuid: [UInt8])]? {
        guard packet.count > 2, packet[1] == 1 || packet[1] == 2 else { return nil }
        let size = packet[1] == 1 ? 4 : 18
        guard (packet.count - 2) % size == 0 else { return nil }
        var found: [(handle: UInt16, uuid: [UInt8])] = []
        var previous = from - 1   // `from` is behind a characteristic's value, never 0
        for at in stride(from: 2, to: packet.count, by: size) {
            let handle = number(packet, at)
            guard handle > previous, handle <= to else { return nil }
            found.append((handle, Array(packet[(at + 2)..<(at + size)])))
            previous = handle
        }
        return found
    }

    /// The bytes of a 128-bit identifier as they travel: last byte first.
    private static func wire(_ uuid: String) -> [UInt8]? {
        guard let id = UUID(uuidString: uuid) else { return nil }
        return withUnsafeBytes(of: id.uuid) { Array($0.reversed()) }
    }
}
