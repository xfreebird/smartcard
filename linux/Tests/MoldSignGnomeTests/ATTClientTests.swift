import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// A phone's attribute table and the replies a phone gives. Counts what a computer must never ask for.
private final class FakePhone {
    struct Attribute { let handle: UInt16, type: [UInt8]; var value: [UInt8]; var needsPairing = false }
    var attributes: [Attribute] = []
    var mtu: UInt16 = 517
    var refusesMTU = false
    private(set) var writes: [Data] = []
    private(set) var refusedForPairing = 0
    private(set) var toPhone: UInt16 = 0, toComputer: UInt16 = 0, changed: UInt16 = 0

    static let service = wire(PhoneSigner.bluetoothService), write = wire(PhoneSigner.bluetoothToPhone)
    static let notify = wire(PhoneSigner.bluetoothToComputer)
    static func wire(_ uuid: String) -> [UInt8] { withUnsafeBytes(of: UUID(uuidString: uuid)!.uuid) { Array($0.reversed()) } }
    static func bytes(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    static func number(_ packet: [UInt8], _ at: Int) -> UInt16 { UInt16(packet[at]) + UInt16(packet[at + 1]) * 256 }

    /// Like an iPhone: "Service Changed", a battery that wants a pairing, then the app's service.
    init(serviceChanged: Bool = true, phoneService: Bool = true, descriptor: Bool = true) {
        add([0x00, 0x28], [0x01, 0x18])
        if serviceChanged {
            changed = characteristic([0x05, 0x2A], properties: 0x20)
            add([0x02, 0x29], [0, 0])
        }
        add([0x00, 0x28], [0x0F, 0x18])
        _ = characteristic([0x19, 0x2A], properties: 0x12)
        attributes[attributes.count - 1].needsPairing = true
        add([0x02, 0x29], [0, 0])
        if phoneService { addPhoneService(descriptor: descriptor) }
    }

    func addPhoneService(descriptor: Bool = true) {
        add([0x00, 0x28], Self.service)
        toPhone = characteristic(Self.write, properties: 0x08)
        toComputer = characteristic(Self.notify, properties: 0x10)
        if descriptor { add([0x02, 0x29], [0, 0]) }
    }

    func removePhoneService() {
        guard let start = attributes.firstIndex(where: { $0.value == Self.service }) else { return }
        attributes.removeSubrange(start...)
    }

    var isSubscribed: Bool { attributes.last?.type == [0x02, 0x29] && attributes.last?.value == [1, 0] }
    var hearsChanges: Bool { attributes.first { $0.handle == changed + 1 }?.value == [2, 0] }

    private func add(_ type: [UInt8], _ value: [UInt8]) {
        attributes.append(Attribute(handle: (attributes.last?.handle ?? 0) + 1, type: type, value: value))
    }

    private func characteristic(_ uuid: [UInt8], properties: UInt8) -> UInt16 {
        let value = (attributes.last?.handle ?? 0) + 2
        add([0x03, 0x28], [properties] + Self.bytes(value) + uuid)
        add(uuid, [0x64])
        return value
    }

    /// Where the service that starts at `index` ends.
    private func end(_ index: Int) -> UInt16 {
        let next = attributes[(index + 1)...].first { $0.type == [0x00, 0x28] }
        return next.map { $0.handle - 1 } ?? attributes.last!.handle
    }

    func reply(to data: Data) -> Data? {
        let packet = [UInt8](data)
        func refuse(_ code: UInt8, _ handle: UInt16) -> Data { Data([0x01, packet[0]] + Self.bytes(handle) + [code]) }
        switch packet[0] {
        case 0x02:
            return refusesMTU ? refuse(0x06, 0) : Data([0x03] + Self.bytes(mtu))
        case 0x04:
            let from = Self.number(packet, 1), to = Self.number(packet, 3)
            guard let first = attributes.first(where: { $0.handle >= from && $0.handle <= to }) else { return refuse(0x0A, from) }
            return Data([0x05, first.type.count == 2 ? 1 : 2] + Self.bytes(first.handle) + first.type)
        case 0x06:
            let wanted = Array(packet[7...])
            guard let index = attributes.firstIndex(where: { $0.type == [0x00, 0x28] && $0.value == wanted }) else { return refuse(0x0A, 1) }
            return Data([0x07] + Self.bytes(attributes[index].handle) + Self.bytes(end(index)))
        case 0x08:
            let from = Self.number(packet, 1), to = Self.number(packet, 3)
            guard let first = attributes.first(where: { $0.handle >= from && $0.handle <= to && $0.type == Array(packet[5...]) }) else {
                return refuse(0x0A, from)
            }
            return Data([0x09, UInt8(2 + first.value.count)] + Self.bytes(first.handle) + first.value)
        case 0x0A:
            let handle = Self.number(packet, 1)
            guard let found = attributes.first(where: { $0.handle == handle }) else { return refuse(0x01, handle) }
            if found.needsPairing { refusedForPairing += 1; return refuse(0x05, handle) }
            return Data([0x0B] + found.value)
        case 0x12:
            let handle = Self.number(packet, 1), value = Array(packet[3...])
            guard let index = attributes.firstIndex(where: { $0.handle == handle }) else { return refuse(0x01, handle) }
            if handle == toPhone { writes.append(Data(value)) } else { attributes[index].value = value }
            return Data([0x13])
        default:
            return nil   // confirmations and replies to the phone's own questions
        }
    }
}

/// The app's own attribute link to the phone (LNX-19), without Bluetooth.
final class ATTClientTests: GnomeTestCase {
    private func client() -> ATTClient {
        ATTClient(service: PhoneSigner.bluetoothService, toPhone: PhoneSigner.bluetoothToPhone,
                  toComputer: PhoneSigner.bluetoothToComputer)!
    }

    /// Lets both sides talk until neither has anything to say. Returns everything but the packets.
    @discardableResult
    private func talk(_ client: inout ATTClient, _ phone: FakePhone, _ first: [ATTClient.Action],
                      before: ((Data, inout ATTClient) -> [ATTClient.Action])? = nil) -> [ATTClient.Action] {
        var waiting = first
        var seen: [ATTClient.Action] = []
        var steps = 0
        while !waiting.isEmpty, steps < 500 {
            steps += 1
            let action = waiting.removeFirst()
            guard case .send(let packet) = action else { seen.append(action); continue }
            if let before { waiting += before(packet, &client) }
            if let answer = phone.reply(to: packet) { waiting += client.received(answer) }
        }
        XCTAssertLessThan(steps, 500, "The conversation ends")
        return seen
    }

    private func connected(_ phone: FakePhone = FakePhone()) -> ATTClient {
        var client = client()
        let start = client.start()
        XCTAssertEqual(talk(&client, phone, start).count, 1)
        XCTAssertTrue(phone.isSubscribed)
        return client
    }

    // MARK: Setting up

    func testFindsTheServiceAndSubscribesWithoutAskingForAnythingThatNeedsAPairing() {
        let phone = FakePhone()
        var client = client()
        let start = client.start()
        XCTAssertEqual(start, [.send(Data([0x02, 0x05, 0x02]))], "517 bytes at most")
        XCTAssertEqual(talk(&client, phone, start), [.ready(packet: 512)])
        XCTAssertTrue(phone.isSubscribed)
        XCTAssertTrue(phone.hearsChanges)
        XCTAssertEqual(phone.refusedForPairing, 0, "The battery is left alone")
        XCTAssertEqual(client.start(), [], "Starts once")
    }

    func testWorksWithoutServiceChangedAndWithTheSmallestPacket() {
        for phone in [FakePhone(serviceChanged: false), FakePhone()] {
            phone.refusesMTU = true
            var client = client()
            let start = client.start()
            XCTAssertEqual(talk(&client, phone, start), [.ready(packet: 20)])
        }
        for (offered, packet) in [(UInt16(5), 20), (23, 20), (185, 182), (515, 512), (517, 512), (65_535, 512)] {
            let phone = FakePhone()
            phone.mtu = offered
            var client = client()
            let start = client.start()
            XCTAssertEqual(talk(&client, phone, start), [.ready(packet: packet)], "\(offered)")
        }
    }

    func testAPhoneWithoutTheServiceOrItsDescriptorEndsTheLink() {
        for phone in [FakePhone(phoneService: false), FakePhone(descriptor: false)] {
            var client = client()
            let start = client.start()
            XCTAssertEqual(talk(&client, phone, start), [.failed(.noService)])
            XCTAssertEqual(client.received(Data([0x1B, 1, 0, 9])), [], "Nothing follows the end")
        }
    }

    func testServicesThatChangeDuringTheSetUpAreReadAgain() {
        let phone = FakePhone()
        var client = client()
        var moved = false
        let start = client.start()
        let seen = talk(&client, phone, start) { packet, client in
            // The app's service moves to other handles while its characteristics are being asked for.
            guard !moved, packet[0] == 0x08, phone.hearsChanges else { return [] }
            moved = true
            phone.removePhoneService()
            phone.attributes.append(.init(handle: 60, type: [0x00, 0x28], value: [0x0A, 0x18]))
            phone.addPhoneService()
            let change = Data([0x1D] + FakePhone.bytes(phone.changed) + [0x01, 0x00, 0xFF, 0xFF])
            return client.received(change)
        }
        XCTAssertTrue(moved)
        XCTAssertEqual(seen, [.ready(packet: 512)])
        XCTAssertGreaterThan(phone.toPhone, 60)
        XCTAssertTrue(phone.isSubscribed)
    }

    // MARK: Data

    func testWritesOneAtATimeAndTakesNotificationsInOrder() {
        let phone = FakePhone()
        var client = connected(phone)
        let first = client.write(Data([1, 2, 3]))
        XCTAssertEqual(first, [.send(Data([0x12] + FakePhone.bytes(phone.toPhone) + [1, 2, 3]))])
        // The phone's answer may overtake its acknowledgement.
        let note = [0x1B] + FakePhone.bytes(phone.toComputer)
        XCTAssertEqual(client.received(Data(note + [7])), [.received(Data([7]))])
        XCTAssertEqual(client.received(Data(note + [8, 9])), [.received(Data([8, 9]))])
        XCTAssertEqual(client.received(Data(note)), [.received(Data())])
        XCTAssertEqual(client.received(Data([0x1B, 0x03, 0x00, 9])), [], "Another attribute is not our data")
        XCTAssertEqual(talk(&client, phone, first), [.written])
        let full = Data(repeating: 5, count: 512)
        let second = client.write(full)
        XCTAssertEqual(talk(&client, phone, second), [.written])
        XCTAssertEqual(phone.writes, [Data([1, 2, 3]), full])
        XCTAssertEqual(client.write(Data(count: 513)), [.failed(.unexpected)])
    }

    func testARefusedWriteEndsTheLinkAndIsNotRepeated() {
        let phone = FakePhone()
        for code in [UInt8(0x05), 0x0F, 0x03] {   // authentication, encryption, not permitted
            var client = connected(phone)
            _ = client.write(Data([1]))
            XCTAssertEqual(client.received(Data([0x01, 0x12] + FakePhone.bytes(phone.toPhone) + [code])), [.failed(.refused)])
        }
    }

    // MARK: The phone's own questions

    func testAnswersThePhonesQuestionsAlsoInTheMiddleOfItsOwn() {
        let questions: [([UInt8], [UInt8])] = [
            ([0x02, 0x05, 0x02], [0x03, 0x05, 0x02]),
            ([0x10, 0x01, 0x00, 0xFF, 0xFF, 0x00, 0x28], [0x01, 0x10, 0x01, 0x00, 0x0A]),
            ([0x08, 0x01, 0x00, 0xFF, 0xFF, 0x00, 0x2A], [0x01, 0x08, 0x01, 0x00, 0x0A]),
            ([0x06, 0x01, 0x00, 0xFF, 0xFF, 0x00, 0x28, 0x01, 0x18], [0x01, 0x06, 0x01, 0x00, 0x0A]),
            ([0x04, 0x05, 0x00, 0x09, 0x00], [0x01, 0x04, 0x05, 0x00, 0x0A]),
            ([0x04, 0x00, 0x00, 0x09, 0x00], [0x01, 0x04, 0x00, 0x00, 0x01]),
            ([0x04, 0x09, 0x00, 0x05, 0x00], [0x01, 0x04, 0x09, 0x00, 0x01]),
            ([0x0A, 0x03, 0x00], [0x01, 0x0A, 0x03, 0x00, 0x01]),
            ([0x12, 0x03, 0x00, 0x01], [0x01, 0x12, 0x03, 0x00, 0x01]),
            ([0x0E, 0x03, 0x00, 0x04, 0x00], [0x01, 0x0E, 0x00, 0x00, 0x06]),
            ([0x02], [0x01, 0x02, 0x00, 0x00, 0x04]),
            ([0x10, 0x01], [0x01, 0x10, 0x00, 0x00, 0x04]),
            ([0x1D, 0x40, 0x00, 0x01], [0x1E]),
        ]
        let phone = FakePhone()
        var client = client()
        let start = client.start()
        // Before every single packet of this side, the phone asks everything.
        let seen = talk(&client, phone, start) { _, client in
            for (question, answer) in questions {
                XCTAssertEqual(client.received(Data(question)), [.send(Data(answer))], "\(question)")
            }
            XCTAssertEqual(client.received(Data([0x52, 0x03, 0x00, 0x01])), [], "A command wants no reply")
            return []
        }
        XCTAssertEqual(seen, [.ready(packet: 512)])
        let write = client.write(Data([4]))
        XCTAssertEqual(client.received(Data([0x02, 0x17, 0x00])), [.send(Data([0x03, 0x05, 0x02]))])
        XCTAssertEqual(client.packet, 512, "The size is fixed once data flows")
        XCTAssertEqual(talk(&client, phone, write), [.written])
    }

    // MARK: A phone that withdraws the service

    func testAChangedServiceIsCheckedAndOnlyALostOneEndsTheLink() {
        func change(_ phone: FakePhone, _ from: UInt16, _ to: UInt16) -> Data {
            Data([0x1D] + FakePhone.bytes(phone.changed) + FakePhone.bytes(from) + FakePhone.bytes(to))
        }
        let phone = FakePhone()
        var client = connected(phone)
        XCTAssertEqual(client.received(change(phone, 1, 2)), [.send(Data([0x1E]))], "Not our service")
        let same = client.received(change(phone, 1, 0xFFFF))
        XCTAssertEqual(same.count, 2)
        XCTAssertEqual(talk(&client, phone, same), [], "Still there and still subscribed")

        // During a write: first the reply, then the check, then the next write.
        let write = client.write(Data([1]))
        XCTAssertEqual(client.received(change(phone, 1, 0xFFFF)), [.send(Data([0x1E]))])
        XCTAssertEqual(talk(&client, phone, write), [.written])
        let next = client.write(Data([2]))
        XCTAssertEqual(talk(&client, phone, next), [.written])

        // Offered again at the same place, but the subscription is gone.
        phone.attributes[phone.attributes.count - 1].value = [0, 0]
        var unsubscribed = client
        let lost = unsubscribed.received(change(phone, 1, 0xFFFF))
        XCTAssertEqual(talk(&unsubscribed, phone, lost), [.failed(.withdrawn)])

        phone.removePhoneService()
        let gone = client.received(change(phone, 1, 0xFFFF))
        XCTAssertEqual(talk(&client, phone, gone), [.failed(.withdrawn)])
    }

    // MARK: Packets that do not fit

    func testMalformedAndUnaskedPacketsEndTheLink() {
        let phone = FakePhone()
        let broken: [[UInt8]] = [[], [0x1B], [0x1B, 1], [0x1D, 1], [0x01, 0x12, 0, 0], [0x13], [0x03, 23, 0], [0x0B, 1],
                                 [0x11, 6], [0x01, 0x12, 0, 0, 5], [UInt8](repeating: 0x1B, count: 518),
                                 [0x1D] + FakePhone.bytes(phone.changed) + [1, 0]]
        for packet in broken {
            var client = connected(phone)
            guard case .failed? = client.received(Data(packet)).first else { XCTFail("\(packet.prefix(8))"); continue }
            XCTAssertEqual(client.write(Data([1])), [])
        }
        // Replies cut short, of the wrong shape, or pointing outside what was asked.
        let replies: [(UInt8, [[UInt8]])] = [
            (0x02, [[0x03], [0x03, 5], [0x03, 5, 2, 0], [0x05, 1, 1, 0, 0, 0x28], [0x01, 0x08, 0, 0, 6]]),
            (0x06, [[0x07], [0x07, 1, 0, 9], [0x07, 0, 0, 9, 0], [0x07, 9, 0, 1, 0], [0x07, 1, 0, 9, 0, 1]]),
            (0x08, [[0x09], [0x09, 7], [0x09, 0, 1], [0x09, 5, 2, 0, 1, 3, 0], [0x09, 7, 2, 0, 1, 3, 0, 5],
                    [0x09, 7, 0, 0, 1, 3, 0, 5, 0x2A], [0x09, 7, 2, 0, 1, 2, 0, 5, 0x2A],
                    [0x09, 7, 2, 0, 1, 0xFF, 0xFF, 5, 0x2A],
                    [0x09, 7, 3, 0, 1, 4, 0, 5, 0x2A, 2, 0, 1, 3, 0, 5, 0x2A]]),
            (0x04, [[0x05], [0x05, 1], [0x05, 3, 4, 0, 2, 0x29], [0x05, 1, 4, 0, 2], [0x05, 1, 0, 0, 2, 0x29],
                    [0x05, 1, 0xFF, 0xFF, 2, 0x29], [0x05, 2, 4, 0, 2, 0x29]]),
        ]
        for (request, wrong) in replies {
            for reply in wrong {
                let phone = FakePhone()
                var client = client()
                var waiting = client.start(), ended = false
                while !waiting.isEmpty, !ended {
                    guard case .send(let packet) = waiting.removeFirst() else { continue }
                    if packet[0] == request {
                        guard case .failed? = client.received(Data(reply)).first else { XCTFail("\(request): \(reply)"); break }
                        ended = true
                    } else if let answer = phone.reply(to: packet) { waiting += client.received(answer) }
                }
                XCTAssertTrue(ended, "\(request): \(reply)")
            }
        }
    }

    func testRandomPacketsNeverCrashOrLoop() {
        var seed: UInt64 = 19
        func random(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(limit))
        }
        for _ in 0..<20_000 {
            var client = client()
            _ = client.start()
            for _ in 0..<6 {
                var packet = (0..<random(30)).map { _ in UInt8(random(random(2) == 0 ? 8 : 256)) }
                if let first = packet.first { packet[0] = first % 0x24 }
                XCTAssertLessThanOrEqual(client.received(Data(packet)).count, 3)
            }
        }
    }

    // MARK: Over a socket

    func testAddressesAreReadStrictly() {
        XCTAssertEqual(ATTSocket.address("01:23:45:67:89:aB"), [0xAB, 0x89, 0x67, 0x45, 0x23, 0x01])
        for wrong in ["", "01:23:45:67:89", "01:23:45:67:89:AB:CD", "1:23:45:67:89:AB", "+1:23:45:67:89:AB", "01:23:45:67:89:GG", "::::::"] {
            XCTAssertNil(ATTSocket.address(wrong), wrong)
        }
        XCTAssertEqual(ATTSocket.open(adapter: "", adapterType: "public", phone: "01:23:45:67:89:AB", phoneType: "random"), -EINVAL)
    }

    /// Both ends of a packet socket: the app's side and what the phone reads and writes.
    private func pair() throws -> (app: Int32, phone: Int32) {
        var ends: [Int32] = [-1, -1]
        #if os(Linux)
        let kind: Int32 = 5   // SOCK_SEQPACKET
        #else
        let kind = SOCK_DGRAM   // macOS has no packet streams here; one datagram is one packet
        #endif
        try XCTSkipIf(socketpair(AF_UNIX, kind, 0, &ends) != 0, "No packet sockets here")
        for end in ends { _ = fcntl(end, F_SETFL, O_NONBLOCK) }
        return (ends[0], ends[1])
    }

    private func serve(_ phone: FakePhone, _ end: Int32) {
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = read(end, &buffer, buffer.count)
            guard count > 0 else { return }
            if let answer = phone.reply(to: Data(buffer[0..<count])) { send(answer, end) }
        }
    }

    private func send(_ packet: Data, _ end: Int32) {
        _ = PacketSocket.send(packet, end)
    }

    func testALinkOverASocketCarriesRecordsUntilThePhoneGoesAway() throws {
        let ends = try pair()
        let phone = FakePhone()
        let link = ATTSocket(descriptor: ends.app, client: client())
        var packets: [Int] = [], data: [Data] = [], reasons: [String] = [], sent: [Bool] = []
        link.onReady = { packets.append($0) }
        link.onData = { data.append($0) }
        link.onEnd = { reasons.append($0) }
        XCTAssertTrue(GTKTest.pump(until: { self.serve(phone, ends.phone); return !packets.isEmpty }))
        XCTAssertEqual(packets, [512])
        // From the acknowledgement of one piece straight to the next, as the central does.
        link.write(Data([1])) { sent.append($0); link.write(Data([2])) { sent.append($0) } }
        link.write(Data([3])) { sent.append($0) }
        XCTAssertEqual(sent, [false], "One write at a time")
        XCTAssertTrue(GTKTest.pump(until: { self.serve(phone, ends.phone); return sent.count == 3 }))
        XCTAssertEqual(sent, [false, true, true])
        XCTAssertEqual(phone.writes, [Data([1]), Data([2])])
        for value in [UInt8(1), 2, 3] { send(Data([0x1B] + FakePhone.bytes(phone.toComputer) + [value]), ends.phone) }
        XCTAssertTrue(GTKTest.pump(until: { data.count == 3 }))
        XCTAssertEqual(data, [Data([1]), Data([2]), Data([3])])

        // The code is on screen, nothing is said for a while: the link stays.
        GTKTest.pump(0.4)
        XCTAssertEqual(reasons, [])
        link.write(Data([4])) { sent.append($0) }
        PacketSocket.close(ends.phone)
        #if os(Linux)
        XCTAssertTrue(GTKTest.pump(until: { !reasons.isEmpty }))
        XCTAssertEqual(reasons.count, 1)
        XCTAssertEqual(sent.last, false, "The waiting write is told")
        #endif
        link.close()
        link.write(Data([5])) { sent.append($0) }
        XCTAssertEqual(sent.last, false)
        XCTAssertLessThanOrEqual(reasons.count, 1)
    }

    func testAPhoneThatStopsAnsweringEndsTheLinkAndCloseIsSilent() throws {
        let ends = try pair()
        defer { PacketSocket.close(ends.phone) }
        let phone = FakePhone()
        let link = ATTSocket(descriptor: ends.app, client: client(), replyTimeout: 150)
        var ready = false, reasons: [String] = [], sent: [Bool] = []
        link.onReady = { _ in ready = true }
        link.onEnd = { reasons.append($0) }
        XCTAssertTrue(GTKTest.pump(until: { self.serve(phone, ends.phone); return ready }))
        link.write(Data([1])) { sent.append($0) }
        XCTAssertTrue(GTKTest.pump(until: { self.serve(phone, ends.phone); return sent == [true] }))
        GTKTest.pump(0.3)
        XCTAssertEqual(reasons, [], "The answered write's limit is over")
        link.write(Data([2])) { sent.append($0) }
        XCTAssertTrue(GTKTest.pump(until: { !reasons.isEmpty }))
        XCTAssertEqual(reasons, ["no reply"])
        XCTAssertEqual(sent, [true, false])

        let others = try pair()
        defer { PacketSocket.close(others.phone) }
        let quiet = ATTSocket(descriptor: others.app, client: client())
        quiet.onEnd = { reasons.append($0) }
        quiet.close()
        GTKTest.pump(0.1)
        XCTAssertEqual(reasons.count, 1, "Closing it ourselves is not news")
    }
}
