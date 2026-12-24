import CoreBluetooth
import Foundation
import MoldSignKit

/// Phone side of the Bluetooth profile. While the app is in the foreground and at least one computer is
/// paired (or a pairing code was just accepted) it offers the phone-signer service. Every computer that
/// connects gets a conversation; the handshake above decides whether it is answered.
final class PhoneSignerPeripheral: NSObject, CBPeripheralManagerDelegate, @unchecked Sendable {
    private final class Computer {
        let central: CBCentral
        var link: BluetoothRecordLink?
        var conversations = 0
        init(_ central: CBCentral) { self.central = central }
    }

    /// A stranger may connect, but not keep the phone busy: conversations per connection are limited.
    private static let conversationLimit = 8

    private let queue = DispatchQueue(label: "md.esemnbun.phone-signer.peripheral")
    private var manager: CBPeripheralManager?
    private var wanted = false
    private var publication = PhoneAdvertisingCycle()
    private var service: CBMutableService?
    private var toComputer: CBMutableCharacteristic?
    private var computers: [UUID: Computer] = [:]
    private var outgoing: [(computer: Computer, link: BluetoothRecordLink?, chunks: [Data], done: CheckedContinuation<Void, Error>)] = []
    private let availabilityChanged: @Sendable (PhoneSignerBluetooth.Availability, Bool) -> Void
    private let accepted: @Sendable (BluetoothRecordLink) -> Void

    /// `accepted` receives each new conversation; nothing about the computer is trusted yet.
    init(availabilityChanged: @escaping @Sendable (PhoneSignerBluetooth.Availability, Bool) -> Void,
         accepted: @escaping @Sendable (BluetoothRecordLink) -> Void) {
        self.availabilityChanged = availabilityChanged
        self.accepted = accepted
    }

    /// Creating the manager is what makes iOS ask for Bluetooth access, so it happens on first use.
    func start(retryFailure: Bool = false) {
        queue.async { [self] in
            wanted = true
            if manager == nil { manager = CBPeripheralManager(delegate: self, queue: queue) }
            publish(retryFailure: retryFailure)
        }
    }

    /// Withdraws the service, which tells a connected computer at once that the phone is gone.
    func stop() {
        queue.async { [self] in
            wanted = false
            withdraw()
        }
    }

    /// Ends every conversation; computers reconnect and learn the phone's current card.
    func restart() {
        queue.async { [self] in
            guard wanted else { return }
            withdraw()
            publish()
        }
    }

    // MARK: Service

    private func publish(retryFailure: Bool = false) {
        guard wanted, let manager, manager.state == .poweredOn else { return }
        if publication.phase == .live && !manager.isAdvertising { withdraw() }
        guard publication.begin(retryFailure: retryFailure) else { return }
        availabilityChanged(.unknown, false)
        let toPhone = CBMutableCharacteristic(type: PhoneSignerBluetooth.toPhone, properties: [.write], value: nil,
                                              permissions: [.writeable])
        let toComputer = CBMutableCharacteristic(type: PhoneSignerBluetooth.toComputer, properties: [.notify], value: nil,
                                                 permissions: [.readable])
        let service = CBMutableService(type: PhoneSignerBluetooth.service, primary: true)
        service.characteristics = [toPhone, toComputer]
        self.toComputer = toComputer
        self.service = service
        manager.add(service)
        // Neither a missing didAdd nor a missing advertising callback should leave the
        // phone looking for the computer until the entire pairing request times out.
        queue.asyncAfter(deadline: .now() + 5) { [weak self, weak service] in
            guard let self, let service, self.wanted, self.service === service,
                  self.publication.phase == .adding || self.publication.phase == .starting else { return }
            self.publicationFailed()
        }
    }

    private func withdraw(reset: Bool = true) {
        if reset { publication = PhoneAdvertisingCycle() }
        service = nil
        toComputer = nil
        if let manager, manager.state == .poweredOn {
            manager.stopAdvertising()
            manager.removeAllServices()
        }
        let links = computers.values.compactMap(\.link)
        computers = [:]
        links.forEach { $0.close() }
        let waiting = outgoing
        outgoing = []
        waiting.forEach { $0.done.resume(throwing: PhoneSignerLinkFailure.closed) }
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state == .poweredOn {
            publish()
        } else {
            withdraw()
            availabilityChanged(PhoneSignerBluetooth.availability(peripheral.state), false)
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        // A callback queued before leaving for Camera may belong to the previous service.
        guard wanted, self.service === service, publication.phase == .adding else { return }
        guard error == nil else { return publicationFailed() }
        publication.serviceAdded()
        // No device name in the advertisement: the service alone is enough for a paired computer.
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [PhoneSignerBluetooth.service]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard wanted, publication.phase == .starting, peripheral.state == .poweredOn else { return }
        guard error == nil, peripheral.isAdvertising else { return publicationFailed() }
        publication.advertised()
        availabilityChanged(.ready, false)
    }

    private func publicationFailed() {
        withdraw(reset: false)
        guard let token = publication.failed() else { return availabilityChanged(.unknown, true) }
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.wanted, self.publication.retry(token) else { return }
            self.publish()
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didSubscribeTo characteristic: CBCharacteristic) {
        guard characteristic.uuid == PhoneSignerBluetooth.toComputer else { return }
        if computers[central.identifier] == nil { computers[central.identifier] = Computer(central) }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                           didUnsubscribeFrom characteristic: CBCharacteristic) {
        guard characteristic.uuid == PhoneSignerBluetooth.toComputer,
              let computer = computers.removeValue(forKey: central.identifier) else { return }
        computer.link?.close()
    }

    // MARK: Records

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        guard service != nil, requests.allSatisfy({ $0.characteristic.uuid == PhoneSignerBluetooth.toPhone }) else {
            return peripheral.respond(to: first, withResult: .requestNotSupported)
        }
        peripheral.respond(to: first, withResult: .success)
        // The bytes form one stream: the parts of a long write arrive here in order and are simply appended.
        for request in requests {
            // A computer that has not subscribed could not receive an answer: nothing to do for it.
            guard let value = request.value, let computer = computers[request.central.identifier] else { continue }
            if computer.link?.isOpen != true {
                guard computer.conversations < Self.conversationLimit else { continue }
                computer.conversations += 1
                let link = makeLink(for: computer)
                computer.link = link
                accepted(link)
            }
            computer.link?.received(value)
        }
    }

    private func makeLink(for computer: Computer) -> BluetoothRecordLink {
        // The link refers to itself only through this box, so its own records are told apart from a
        // later conversation with the same computer.
        final class Box: @unchecked Sendable { weak var link: BluetoothRecordLink? }
        let box = Box()
        let link = BluetoothRecordLink(write: { [weak self, weak computer] framed in
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                guard let self else { return done.resume(throwing: PhoneSignerLinkFailure.closed) }
                self.queue.async {
                    guard let computer, self.service != nil, self.computers[computer.central.identifier] === computer,
                          let link = box.link, computer.link === link else {
                        return done.resume(throwing: PhoneSignerLinkFailure.closed)
                    }
                    let size = max(20, computer.central.maximumUpdateValueLength)
                    self.outgoing.append((computer, link, PhoneSignerBluetooth.pieces(framed, size: size), done))
                    self.pump()
                }
            }
        }, closing: { [weak self, weak computer] in
            self?.queue.async {
                guard let self, let computer, let link = box.link else { return }
                if computer.link === link { computer.link = nil }
                let abandoned = self.outgoing.filter { $0.link === link }
                self.outgoing.removeAll { $0.link === link }
                abandoned.forEach { $0.done.resume(throwing: PhoneSignerLinkFailure.closed) }
            }
        })
        box.link = link
        return link
    }

    private func pump() {
        guard let manager, let toComputer else { return }
        while let first = outgoing.first {
            guard let chunk = first.chunks.first else {
                outgoing.removeFirst()
                first.done.resume()
                continue
            }
            // False means the system queue is full; `peripheralManagerIsReady` continues from here.
            guard manager.updateValue(chunk, for: toComputer, onSubscribedCentrals: [first.computer.central]) else { return }
            outgoing[0].chunks.removeFirst()
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) { pump() }
}
