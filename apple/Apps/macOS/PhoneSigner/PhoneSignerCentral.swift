import CoreBluetooth
import Foundation
import MoldSignKit

/// Computer side of the Bluetooth profile: finds phones that offer the phone-signer service and hands
/// each connected one over as a record link. Which phone is the owner's is decided above, by the
/// handshake; a phone that fails it is left alone for a while.
final class PhoneSignerCentral: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private final class Connection {
        let peripheral: CBPeripheral
        var service: CBService?
        var toPhone: CBCharacteristic?
        var toComputer: CBCharacteristic?
        var link: BluetoothRecordLink?
        var writes: [(chunks: [Data], done: CheckedContinuation<Void, Error>)] = []
        var writing = false
        init(_ peripheral: CBPeripheral) { self.peripheral = peripheral }
    }

    private let queue = DispatchQueue(label: "md.esemnbun.phone-signer.central")
    private var manager: CBCentralManager?
    private var wanted = false
    private var connection: Connection?
    private var ignoredUntil: [UUID: Date] = [:]
    private let availabilityChanged: @Sendable (PhoneSignerBluetooth.Availability) -> Void
    private let connected: @Sendable (BluetoothRecordLink, UUID) -> Void

    /// `connected` receives a phone whose characteristics are ready; nothing about it is trusted yet.
    init(availabilityChanged: @escaping @Sendable (PhoneSignerBluetooth.Availability) -> Void,
         connected: @escaping @Sendable (BluetoothRecordLink, UUID) -> Void) {
        self.availabilityChanged = availabilityChanged
        self.connected = connected
    }

    /// Creating the manager is what makes macOS ask for Bluetooth access, so it happens on first use.
    func start() {
        queue.async { [self] in
            wanted = true
            if manager == nil { manager = CBCentralManager(delegate: self, queue: queue) }
            scanIfIdle()
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            manager?.stopScan()
            if let current = connection { drop(current) }
        }
    }

    /// This phone did not complete the handshake: do not connect to it again before `seconds` pass.
    func ignore(_ phone: UUID, for seconds: TimeInterval) {
        queue.async { [self] in ignoredUntil[phone] = Date().addingTimeInterval(seconds) }
    }

    func resetDiscoveryBackoff() {
        queue.async { [self] in
            ignoredUntil.removeAll()
            // The active scan includes duplicate advertisements. The next one
            // is eligible immediately, without restarting the radio.
            scanIfIdle()
        }
    }

    // MARK: Scanning and connecting

    private func scanIfIdle() {
        guard wanted, connection == nil, let manager, manager.state == .poweredOn, !manager.isScanning else { return }
        // Duplicates are needed: a phone ignored a moment ago must be seen again when its time is up.
        manager.scanForPeripherals(withServices: [PhoneSignerBluetooth.service],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        availabilityChanged(PhoneSignerBluetooth.availability(central.state))
        if central.state == .poweredOn { scanIfIdle() } else if let current = connection { drop(current) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard wanted, connection == nil else { return }
        if let until = ignoredUntil[peripheral.identifier] {
            guard until < Date() else { return }
            ignoredUntil[peripheral.identifier] = nil
        }
        central.stopScan()
        let candidate = Connection(peripheral)
        connection = candidate
        peripheral.delegate = self
        central.connect(peripheral)
        // A phone that went out of range between advertisement and connection must not block the others.
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak candidate] in
            guard let self, let candidate, self.connection === candidate, candidate.link == nil else { return }
            self.ignoredUntil[candidate.peripheral.identifier] = Date().addingTimeInterval(5)
            self.drop(candidate)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard connection?.peripheral === peripheral else { return }
        peripheral.discoverServices([PhoneSignerBluetooth.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if let current = connection, current.peripheral === peripheral { drop(current) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let current = connection, current.peripheral === peripheral { drop(current) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let current = connection, current.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == PhoneSignerBluetooth.service }) else {
            // A cached advertisement may outlive the phone app going into the background.
            ignoredUntil[peripheral.identifier] = Date().addingTimeInterval(3)
            return drop(current)
        }
        current.service = service
        peripheral.discoverCharacteristics([PhoneSignerBluetooth.toPhone, PhoneSignerBluetooth.toComputer], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let current = connection, current.peripheral === peripheral, current.service === service else { return }
        let characteristics = service.characteristics ?? []
        guard error == nil, let toPhone = characteristics.first(where: { $0.uuid == PhoneSignerBluetooth.toPhone }),
              let toComputer = characteristics.first(where: { $0.uuid == PhoneSignerBluetooth.toComputer }) else {
            return drop(current)
        }
        current.toPhone = toPhone
        current.toComputer = toComputer
        peripheral.setNotifyValue(true, for: toComputer)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard let current = connection, current.peripheral === peripheral, current.toComputer === characteristic,
              current.link == nil else { return }
        guard error == nil, characteristic.isNotifying else { return drop(current) }
        let link = BluetoothRecordLink(write: { [weak self, weak current] framed in
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                guard let self else { return done.resume(throwing: PhoneSignerLinkFailure.closed) }
                self.queue.async {
                    guard let current, self.connection === current, current.toPhone != nil else {
                        return done.resume(throwing: PhoneSignerLinkFailure.closed)
                    }
                    // One ATT write per piece: the larger "with response" limit would use long writes.
                    let size = max(20, current.peripheral.maximumWriteValueLength(for: .withoutResponse))
                    current.writes.append((PhoneSignerBluetooth.pieces(framed, size: size), done))
                    self.pump(current)
                }
            }
        }, closing: { [weak self, weak current] in
            self?.queue.async { if let self, let current, self.connection === current { self.drop(current) } }
        })
        current.link = link
        connected(link, peripheral.identifier)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let current = connection, current.peripheral === peripheral,
              current.toComputer === characteristic, let value = characteristic.value else { return }
        current.link?.received(value)
    }

    /// The phone's services changed. With a live link, its app left the foreground and withdrew the
    /// service. While still setting up, this Mac was looking at what it remembered from last time:
    /// read the services again instead of starting over.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard let current = connection, current.peripheral === peripheral,
              invalidatedServices.contains(where: { $0.uuid == PhoneSignerBluetooth.service }) else { return }
        if current.link == nil {
            current.service = nil
            current.toPhone = nil
            current.toComputer = nil
            peripheral.discoverServices([PhoneSignerBluetooth.service])
        } else {
            drop(current)
        }
    }

    // MARK: Writing

    private func pump(_ current: Connection) {
        guard !current.writing, let toPhone = current.toPhone else { return }
        while let first = current.writes.first, first.chunks.isEmpty {
            current.writes.removeFirst()
            first.done.resume()
        }
        guard let chunk = current.writes.first?.chunks.first else { return }
        current.writes[0].chunks.removeFirst()
        current.writing = true
        current.peripheral.writeValue(chunk, for: toPhone, type: .withResponse)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let current = connection, current.peripheral === peripheral, current.toPhone === characteristic else { return }
        current.writing = false
        if error != nil { return drop(current) }
        pump(current)
    }

    private func drop(_ current: Connection) {
        guard connection === current else { return }
        connection = nil
        let waiting = current.writes
        current.writes = []
        current.toPhone = nil
        waiting.forEach { $0.done.resume(throwing: PhoneSignerLinkFailure.closed) }
        current.link?.close()
        manager?.cancelPeripheralConnection(current.peripheral)
        scanIfIdle()
    }
}

/// The central as the Bluetooth side of the core's `PhoneSignerComputerController`.
final class PhoneSignerScanner: PhoneSignerScanning, @unchecked Sendable {
    var radioChanged: ((PhoneSignerRadio) -> Void)?
    var connected: ((PhoneSignerCarrierLink, String) -> Void)?
    private lazy var central = PhoneSignerCentral(availabilityChanged: { [weak self] availability in
        self?.radioChanged?(PhoneSignerRadio(availability))
    }, connected: { [weak self] link, phone in
        guard let connected = self?.connected else { return link.close() }
        connected(link, phone.uuidString)
    })

    func start() { central.start() }
    func stop() { central.stop() }
    func resetDiscoveryBackoff() { central.resetDiscoveryBackoff() }
    func ignore(_ phone: String, for seconds: TimeInterval) {
        guard let id = UUID(uuidString: phone) else { return }
        central.ignore(id, for: seconds)
    }
}

extension PhoneSignerRadio {
    init(_ availability: PhoneSignerBluetooth.Availability) {
        switch availability {
        case .unknown: self = .unknown
        case .ready: self = .ready
        case .poweredOff: self = .poweredOff
        case .unauthorized: self = .unauthorized
        case .unsupported: self = .unsupported
        }
    }
}
