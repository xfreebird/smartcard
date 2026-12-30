import CAdwaita
import Foundation
import MoldSignKit

/// Computer side of the Bluetooth LE profile (spec/phone-signer.md §6) on Linux. Finds phones that advertise the
/// phone-signer service, connects to one at a time and hands it over as a record link. The phone is the
/// peripheral; Bluetooth pairing is not used, the records are already authenticated and encrypted above this
/// layer. Nothing scans or connects outside `start()`…`stop()`.
///
/// BlueZ, over the system D-Bus, says whether Bluetooth is on and which phones are in reach. The link itself is the
/// app's own (`ATTSocket`): a link BlueZ opens is also read by its battery plugin, an iPhone then demands a system
/// pairing nobody can confirm, and the link ends while the connection code is on screen (LNX-19). BlueZ's client
/// remains only for a phone whose attribute channel BlueZ already holds (one the owner paired in the system's
/// settings, where the battery is readable), and where the app may not open Bluetooth sockets.
///
/// Everything here runs on the GTK main thread: GDBus delivers replies and signals to the main loop that
/// made the call. Inside Flatpak the manifest grants `--system-talk-name=org.bluez`.
final class BlueZCentral: PhoneSignerScanning, @unchecked Sendable {
    private static let bluez = "org.bluez"
    private static let adapterInterface = "org.bluez.Adapter1"
    private static let deviceInterface = "org.bluez.Device1"
    private static let characteristicInterface = "org.bluez.GattCharacteristic1"
    private static let service = PhoneSigner.bluetoothService.lowercased()
    private static let toPhone = PhoneSigner.bluetoothToPhone.lowercased()
    private static let toComputer = PhoneSigner.bluetoothToComputer.lowercased()
    private static let connectTimeout: UInt32 = 10_000

    private typealias SignalHandler = (String, OpaquePointer) -> Void

    private final class Device {
        /// Advertises the phone-signer service.
        var offers = false
        /// Set up in the system's Bluetooth settings by the owner: never removed by this app.
        var keep = false
        /// Where the phone answers, and whether that address is "public" or "random".
        var address: String?, addressType = "random"
    }

    private struct Adapter {
        let path: String
        let address: String, addressType: String
    }

    private final class Connection: @unchecked Sendable {
        let device: String
        /// The app's own link; nil when BlueZ's client is used.
        var own: ATTSocket?
        var toPhone: String?
        var link: PhoneSignerRecordLink?
        var socket: Int32 = -1
        var source: guint = 0
        var packet = 20
        var ready = false
        var dropped = false
        var resolving = false
        var writes: [(piece: Data, last: Bool, done: (Bool) -> Void)] = []
        var writing = false
        init(device: String) { self.device = device }
    }

    var radioChanged: ((PhoneSignerRadio) -> Void)?
    var connected: ((PhoneSignerCarrierLink, String) -> Void)?

    private var bus: OpaquePointer?
    private var opening = false
    private var wanted = false
    private var radio: Adapter?
    private var adapter: String? { radio?.path }
    private var discovery: UUID?
    private var devices: [String: Device] = [:]
    private var backoffRound = UUID()
    private var ignoredUntil: [String: Date] = [:]
    private var retries: [String: guint] = [:]
    private var reconsider: Set<String> = []
    private var current: Connection?
    private var disconnecting = false

    deinit { cancelRetries() }

    /// Called on every refresh of the controller: only the first call after `stop()` looks at the system.
    func start() {
        guard !wanted else { return }
        wanted = true
        guard bus != nil else { return openBus() }
        readObjects()
    }

    func stop() {
        wanted = false
        cancelRetries()
        reconsider.removeAll()
        if let current { drop(current) }
        stopDiscovery()
    }

    func resetDiscoveryBackoff() {
        // Unlike CoreBluetooth, BlueZ may suppress repeated advertisements.
        // Reconsider a previously heard phone once, including after an ongoing
        // disconnect or the next start() if the previous dialog stopped us.
        backoffRound = UUID()
        reconsider.formUnion(ignoredUntil.keys)
        ignoredUntil.removeAll()
        cancelRetries()
        guard wanted, current == nil, !disconnecting else { return }
        if discovery != nil { reconsiderPhones() }
        else if bus != nil { readObjects() }
        else { openBus() }
    }

    private func cancelRetries() {
        for source in retries.values { g_source_remove(source) }
        retries.removeAll()
    }

    private func reconsiderPhones() {
        while wanted, current == nil, discovery != nil, let path = reconsider.popFirst() {
            seen(path)
        }
    }

    func ignore(_ phone: String, for seconds: TimeInterval) {
        ignoredUntil[phone] = Date().addingTimeInterval(seconds)
    }

    // MARK: Bus and adapter

    private func openBus() {
        guard !opening else { return }
        opening = true
        let (callback, data) = asyncReady { [weak self] result in
            var error: UnsafeMutablePointer<GError>?
            let bus = g_bus_get_finish(result, &error)
            let problem = takeError(error)
            guard let self else {
                if let bus { g_object_unref(UnsafeMutableRawPointer(bus)) }
                return
            }
            self.opening = false
            guard let bus else {
                logInfo("phone signer: no system D-Bus (\(problem ?? "-"))")
                self.radioChanged?(.unsupported)
                return
            }
            self.bus = bus
            self.subscribe("org.freedesktop.DBus.ObjectManager", "InterfacesAdded") { [weak self] _, parameters in
                self?.interfacesAdded(parameters)
            }
            self.subscribe("org.freedesktop.DBus.ObjectManager", "InterfacesRemoved") { [weak self] _, parameters in
                self?.interfacesRemoved(parameters)
            }
            self.subscribe("org.freedesktop.DBus.Properties", "PropertiesChanged") { [weak self] path, parameters in
                self?.propertiesChanged(path, parameters)
            }
            if self.wanted { self.readObjects() }
        }
        g_bus_get(G_BUS_TYPE_SYSTEM, nil, callback, data)
    }

    private func subscribe(_ interface: String, _ member: String, _ handler: @escaping SignalHandler) {
        guard let bus else { return }
        let data = Unmanaged.passRetained(Box<SignalHandler>(handler)).toOpaque()
        let callback: GDBusSignalCallback = { _, _, path, _, _, parameters, data in
            guard let data, let path, let parameters else { return }
            Unmanaged<Box<SignalHandler>>.fromOpaque(data).takeUnretainedValue().value(String(cString: path), parameters)
        }
        let destroy: GDestroyNotify = { data in
            if let data { Unmanaged<Box<SignalHandler>>.fromOpaque(data).release() }
        }
        // The subscriptions live as long as the app's one central.
        _ = g_dbus_connection_signal_subscribe(bus, Self.bluez, interface, member, nil, nil,
                                               GDBusSignalFlags(rawValue: 0), callback, data, destroy)
    }

    /// `completion` gets the reply (unreferenced afterwards) or the error text.
    private func call(_ path: String, _ interface: String, _ method: String, _ parameters: OpaquePointer? = nil,
                      timeout: Int32 = 10_000, completion: ((OpaquePointer?, String?) -> Void)? = nil) {
        guard let bus else {
            completion?(nil, "no bus")
            return
        }
        let (callback, data) = asyncReady { result in
            var error: UnsafeMutablePointer<GError>?
            let reply = g_dbus_connection_call_finish(bus, result, &error)
            completion?(reply, takeError(error))
            if let reply { g_variant_unref(reply) }
        }
        // `parameters` is floating: the call consumes it.
        g_dbus_connection_call(bus, Self.bluez, path, interface, method, parameters, nil,
                               GDBusCallFlags(rawValue: 0), timeout, nil, callback, data)
    }

    /// The adapter, whether it is on, and the devices BlueZ already knows.
    private func readObjects() {
        call("/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects") { [weak self] reply, error in
            guard let self, self.wanted else { return }
            guard let reply, let objects = g_variant_get_child_value(reply, 0) else {
                // No BlueZ on this system, or the sandbox may not talk to it.
                let denied = error?.contains("AccessDenied") ?? false
                logInfo("phone signer: BlueZ unavailable (\(error ?? "-"))")
                self.radio = nil
                self.radioChanged?(denied ? .unauthorized : .unsupported)
                return
            }
            defer { g_variant_unref(objects) }
            var adapter: Adapter?
            var powered = false
            self.devices = [:]
            Self.entries(objects) { path, interfaces in
                if adapter == nil, let properties = g_variant_lookup_value(interfaces, Self.adapterInterface, nil) {
                    adapter = Adapter(path: path, address: Self.string(properties, "Address") ?? "",
                                      addressType: Self.string(properties, "AddressType") ?? "public")
                    powered = Self.bool(properties, "Powered") ?? false
                    g_variant_unref(properties)
                }
                if let properties = g_variant_lookup_value(interfaces, Self.deviceInterface, nil) {
                    self.note(path, properties, known: true)
                    // A phone the system already holds a connection to may not advertise again: look at it once.
                    if Self.bool(properties, "Connected") == true { self.reconsider.insert(path) }
                    g_variant_unref(properties)
                }
            }
            self.radio = adapter
            guard adapter != nil else {
                self.radioChanged?(.unsupported)
                return
            }
            self.powerChanged(powered)
        }
    }

    private func powerChanged(_ powered: Bool) {
        guard powered else {
            discovery = nil
            if let current { drop(current) }
            radioChanged?(.poweredOff)
            return
        }
        radioChanged?(.ready)
        startDiscovery()
    }

    private func startDiscovery() {
        guard wanted, current == nil, !disconnecting, discovery == nil, let adapter else { return }
        let scan = UUID()
        discovery = scan
        call(adapter, Self.adapterInterface, "SetDiscoveryFilter", moldsign_bluez_filter(Self.service)) { [weak self] _, _ in
            guard let self, self.wanted, self.current == nil, self.discovery == scan else { return }
            self.call(adapter, Self.adapterInterface, "StartDiscovery") { [weak self] _, error in
                // "InProgress": this app's discovery is already running.
                guard let self, self.discovery == scan else { return }
                guard let error, !error.contains("InProgress") else { return self.reconsiderPhones() }
                self.discovery = nil
                logInfo("phone signer: discovery did not start (\(error))")
            }
        }
    }

    private func stopDiscovery() {
        guard discovery != nil, let adapter else { return }
        discovery = nil
        call(adapter, Self.adapterInterface, "StopDiscovery")
    }

    // MARK: Devices

    private func note(_ path: String, _ properties: OpaquePointer, known: Bool) {
        let device = devices[path] ?? Device()
        if let uuids = Self.strings(properties, "UUIDs") { device.offers = uuids.contains { $0.lowercased() == Self.service } }
        if let address = Self.string(properties, "Address") { device.address = address }
        if let type = Self.string(properties, "AddressType") { device.addressType = type }
        if known || devices[path] == nil {
            // Paired or trusted in the system's settings: the owner's own device entry, not ours to remove.
            device.keep = (Self.bool(properties, "Paired") ?? false) || (Self.bool(properties, "Trusted") ?? false)
                || (Self.bool(properties, "Bonded") ?? false)
        }
        devices[path] = device
    }

    private func interfacesAdded(_ parameters: OpaquePointer) {
        guard let pathValue = g_variant_get_child_value(parameters, 0),
              let interfaces = g_variant_get_child_value(parameters, 1) else { return }
        defer { g_variant_unref(pathValue); g_variant_unref(interfaces) }
        let path = String(cString: g_variant_get_string(pathValue, nil))
        if let properties = g_variant_lookup_value(interfaces, Self.adapterInterface, nil) {
            g_variant_unref(properties)
            if adapter == nil, wanted { readObjects() }   // a Bluetooth adapter was plugged in
        }
        if let properties = g_variant_lookup_value(interfaces, Self.deviceInterface, nil) {
            note(path, properties, known: false)
            g_variant_unref(properties)
            seen(path)
        }
    }

    private func interfacesRemoved(_ parameters: OpaquePointer) {
        guard let pathValue = g_variant_get_child_value(parameters, 0) else { return }
        defer { g_variant_unref(pathValue) }
        let path = String(cString: g_variant_get_string(pathValue, nil))
        if path == adapter {
            radio = nil
            discovery = nil
            if let current { drop(current) }
            if wanted { radioChanged?(.unsupported) }
            return
        }
        devices[path] = nil
        if let source = retries.removeValue(forKey: path) { g_source_remove(source) }
        if let current, current.device == path { drop(current) }
    }

    private func propertiesChanged(_ path: String, _ parameters: OpaquePointer) {
        guard let interfaceValue = g_variant_get_child_value(parameters, 0),
              let changed = g_variant_get_child_value(parameters, 1) else { return }
        defer { g_variant_unref(interfaceValue); g_variant_unref(changed) }
        switch String(cString: g_variant_get_string(interfaceValue, nil)) {
        case Self.adapterInterface where path == adapter:
            if let powered = Self.bool(changed, "Powered"), wanted { powerChanged(powered) }
        case Self.deviceInterface:
            if let current, current.device == path {
                if Self.bool(changed, "Connected") == false { return drop(current) }
                if Self.bool(changed, "ServicesResolved") == true { resolved(current) }
                return
            }
            guard devices[path] != nil || Self.strings(changed, "UUIDs") != nil else { return }
            note(path, changed, known: false)
            // A signal strength or new advertisement data: the device is in range now.
            seen(path)
        default:
            break
        }
    }

    /// A device that advertises the service was just heard.
    private func seen(_ path: String) {
        guard wanted, current == nil, discovery != nil, devices[path]?.offers == true else { return }
        reconsider.remove(path)
        if let until = ignoredUntil[path] {
            let wait = until.timeIntervalSinceNow
            if wait > 0 {
                // Its advertisements may not be reported again: look once more when the pause is over.
                if retries[path] == nil { scheduleRetry(path, after: wait) }
                return
            }
            ignoredUntil[path] = nil
        }
        if let source = retries.removeValue(forKey: path) { g_source_remove(source) }
        connect(path)
    }

    private func scheduleRetry(_ path: String, after wait: TimeInterval) {
        // All callbacks and cancellations run on the same GLib context. Keep
        // the source ID so a new offer removes the old timer and its closure.
        let retry: () -> Void = { [weak self] in
            guard let self else { return }
            self.retries[path] = nil
            self.seen(path)
        }
        let run: GSourceFunc = { data in
            if let data { Unmanaged<Box<() -> Void>>.fromOpaque(data).takeUnretainedValue().value() }
            return 0
        }
        let release: GDestroyNotify = { data in
            if let data { Unmanaged<Box<() -> Void>>.fromOpaque(data).release() }
        }
        retries[path] = g_timeout_add_full(G_PRIORITY_DEFAULT, UInt32(min(wait, 300) * 1000) + 100,
                                           run, Unmanaged.passRetained(Box(retry)).toOpaque(), release)
    }

    // MARK: Connection

    private func connect(_ path: String) {
        let connection = Connection(device: path)
        current = connection
        stopDiscovery()
        // A phone that went out of range between advertisement and connection must not block the others.
        let round = backoffRound
        after(milliseconds: Self.connectTimeout) { [weak self, weak connection] in
            guard let self, let connection, !connection.ready, !connection.dropped else { return }
            if self.backoffRound == round { self.ignore(path, for: 5) }
            self.drop(connection)
        }
        openOwnLink(connection)
    }

    /// Errors that say "not this way" rather than "not this phone": BlueZ holds the phone's attribute channel, or
    /// this system or sandbox gives the app no Bluetooth socket.
    private static let needsBlueZ: Set<Int32> = [EBUSY, EAFNOSUPPORT, EPROTONOSUPPORT, ESOCKTNOSUPPORT, EPERM, EACCES]

    private func openOwnLink(_ connection: Connection) {
        guard let radio, let device = devices[connection.device], let address = device.address,
              let client = ATTClient(service: Self.service, toPhone: Self.toPhone, toComputer: Self.toComputer) else {
            return connectThroughBlueZ(connection)
        }
        let socket = ATTSocket.open(adapter: radio.address, adapterType: radio.addressType,
                                    phone: address, phoneType: device.addressType)
        guard socket >= 0 else {
            logInfo("phone signer: no link of its own (\(String(cString: strerror(-socket))))")
            if Self.needsBlueZ.contains(-socket) { return connectThroughBlueZ(connection) }
            ignore(connection.device, for: 5)
            return drop(connection)
        }
        let own = ATTSocket(descriptor: socket, client: client)
        connection.own = own
        own.onReady = { [weak self, weak connection] packet in
            guard let self, let connection, !connection.dropped else { return }
            connection.packet = packet
            self.handOver(connection)
        }
        own.onData = { [weak connection] in connection?.link?.received($0) }
        let round = backoffRound
        own.onEnd = { [weak self, weak connection] reason in
            guard let self, let connection, !connection.dropped else { return }
            logInfo("phone signer: the link ended (\(reason))")
            // Refused before it was a link: do not ask again in a tight loop.
            if !connection.ready, self.backoffRound == round { self.ignore(connection.device, for: 5) }
            self.drop(connection)
        }
    }

    private func connectThroughBlueZ(_ connection: Connection) {
        let path = connection.device
        call(path, Self.deviceInterface, "Connect", timeout: 20_000) { [weak self, weak connection] _, error in
            guard let self, let connection, !connection.dropped else { return }
            // The reply may come after the services: a late complaint does not end a link that works.
            guard error == nil else { return connection.ready ? () : self.drop(connection) }
            // Services may be resolved already (the reply can come after the property change).
            self.call(path, "org.freedesktop.DBus.Properties", "Get",
                      moldsign_bluez_property(Self.deviceInterface, "ServicesResolved")) { [weak self, weak connection] reply, _ in
                guard let self, let connection, !connection.dropped, let reply,
                      let boxed = g_variant_get_child_value(reply, 0) else { return }
                defer { g_variant_unref(boxed) }
                guard let value = g_variant_get_variant(boxed) else { return }
                defer { g_variant_unref(value) }
                if g_variant_get_boolean(value) != 0 { self.resolved(connection) }
            }
        }
    }

    /// The phone's services are known: find the two characteristics and subscribe.
    private func resolved(_ connection: Connection) {
        guard connection.own == nil, !connection.resolving, !connection.ready, !connection.dropped else { return }
        connection.resolving = true
        call("/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects") { [weak self, weak connection] reply, _ in
            guard let self, let connection, !connection.dropped else { return }
            guard let reply, let objects = g_variant_get_child_value(reply, 0) else { return self.drop(connection) }
            defer { g_variant_unref(objects) }
            var toComputer: String?
            Self.entries(objects) { path, interfaces in
                guard path.hasPrefix(connection.device + "/"),
                      let properties = g_variant_lookup_value(interfaces, Self.characteristicInterface, nil) else { return }
                defer { g_variant_unref(properties) }
                switch Self.string(properties, "UUID")?.lowercased() {
                case Self.toPhone: connection.toPhone = path
                case Self.toComputer: toComputer = path
                default: break
                }
            }
            guard connection.toPhone != nil, let toComputer else { return self.drop(connection) }
            self.acquireNotifications(connection, toComputer)
        }
    }

    private func acquireNotifications(_ connection: Connection, _ characteristic: String) {
        guard let bus else { return drop(connection) }
        let (callback, data) = asyncReady { [weak self, weak connection] result in
            var error: UnsafeMutablePointer<GError>?
            var mtu: guint16 = 23
            let socket = moldsign_bluez_acquire_notify_finish(bus, result, &mtu, &error)
            let problem = takeError(error)
            guard let self, let connection, !connection.dropped, socket >= 0 else {
                if socket >= 0 { close(socket) }
                if let problem { logInfo("phone signer: notifications unavailable (\(problem))") }
                if let self, let connection { self.drop(connection) }
                return
            }
            connection.socket = socket
            // One ATT write carries the packet size minus its three header bytes, and never more than an
            // attribute value holds (512 bytes; a 517-byte packet would have room for 514).
            connection.packet = min(512, max(20, Int(mtu) - 3))
            self.opened(connection)
        }
        moldsign_bluez_acquire_notify(bus, characteristic, callback, data)
    }

    /// Subscribed: from here the phone's conversation runs over the link.
    private func handOver(_ connection: Connection) {
        let link = PhoneSignerRecordLink(write: { [weak self, weak connection] framed in
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                onMain {
                    guard let self, let connection, !connection.dropped else {
                        return done.resume(throwing: PhoneSignerLinkFailure.closed)
                    }
                    self.write(framed, to: connection) { sent in
                        if sent { done.resume() } else { done.resume(throwing: PhoneSignerLinkFailure.closed) }
                    }
                }
            }
        }, closing: { [weak self, weak connection] in
            onMain {
                guard let self, let connection else { return }
                self.drop(connection)
            }
        })
        connection.link = link
        connection.ready = true
        connected?(link, connection.device)
    }

    /// Reads the notification socket BlueZ handed out.
    private func opened(_ connection: Connection) {
        // Each notification is one packet on the socket, in order.
        let reader: (Int32) -> Bool = { [weak self, weak connection] socket in
            guard let self, let connection, !connection.dropped else { return false }
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = read(socket, &buffer, buffer.count)
            if count > 0 {
                connection.link?.received(Data(buffer[0..<count]))
                return true
            }
            if count < 0, errno == EAGAIN || errno == EINTR { return true }
            // The phone or BlueZ closed the notification socket: the link is gone.
            connection.source = 0
            self.drop(connection)
            return false
        }
        let thunk: GUnixFDSourceFunc = { socket, _, data in
            guard let data else { return 0 }
            return Unmanaged<Box<(Int32) -> Bool>>.fromOpaque(data).takeUnretainedValue().value(socket) ? 1 : 0
        }
        let release: GDestroyNotify = { data in
            if let data { Unmanaged<Box<(Int32) -> Bool>>.fromOpaque(data).release() }
        }
        // G_IO_IN | G_IO_ERR | G_IO_HUP
        connection.source = g_unix_fd_add_full(G_PRIORITY_DEFAULT, connection.socket, GIOCondition(rawValue: 1 | 8 | 16),
                                               thunk, Unmanaged.passRetained(Box(reader)).toOpaque(), release)
        handOver(connection)
    }

    /// One framed record, one ATT write per piece, each acknowledged by the phone before the next.
    private func write(_ framed: Data, to connection: Connection, done: @escaping (Bool) -> Void) {
        let size = connection.packet
        let starts = Array(stride(from: 0, to: framed.count, by: size))
        for (index, start) in starts.enumerated() {
            let piece = Data(framed[(framed.startIndex + start)..<(framed.startIndex + min(start + size, framed.count))])
            let last = index == starts.count - 1
            connection.writes.append((piece, last, last ? done : { _ in }))
        }
        if starts.isEmpty { done(true) }
        writeNext(connection)
    }

    private func writeNext(_ connection: Connection) {
        guard !connection.writing, !connection.writes.isEmpty else { return }
        guard !connection.dropped, connection.own != nil || connection.toPhone != nil else {
            let waiting = connection.writes
            connection.writes = []
            waiting.filter(\.last).forEach { $0.done(false) }
            return
        }
        connection.writing = true
        let next = connection.writes.removeFirst()
        send(next.piece, over: connection) { [weak self, weak connection] sent in
            guard let self, let connection else { return next.done(false) }
            connection.writing = false
            if !sent {
                // The rest of this record, and any record queued behind it, cannot be delivered either.
                let waiting = connection.writes
                connection.writes = []
                next.done(false)
                waiting.filter(\.last).forEach { $0.done(false) }
                return self.drop(connection)
            }
            next.done(true)
            self.writeNext(connection)
        }
    }

    private func send(_ piece: Data, over connection: Connection, done: @escaping (Bool) -> Void) {
        if let own = connection.own { return own.write(piece, done: done) }
        guard let characteristic = connection.toPhone else { return done(false) }
        let parameters = piece.withUnsafeBytes { bytes in
            moldsign_bluez_write(bytes.bindMemory(to: guint8.self).baseAddress, gsize(bytes.count))
        }
        call(characteristic, Self.characteristicInterface, "WriteValue", parameters) { _, error in done(error == nil) }
    }

    private func drop(_ connection: Connection) {
        guard !connection.dropped else { return }
        connection.dropped = true
        if current === connection { current = nil }
        if connection.source != 0 {
            g_source_remove(connection.source)
            connection.source = 0
        }
        if connection.socket >= 0 {
            close(connection.socket)
            connection.socket = -1
        }
        connection.own?.close()
        connection.link?.close()
        let waiting = connection.writes
        connection.writes = []
        waiting.filter(\.last).forEach { $0.done(false) }

        let path = connection.device
        let keep = devices[path]?.keep ?? true
        let adapter = adapter
        disconnecting = true
        if keep, connection.own != nil {
            // The owner's own device may be in use for something else: closing our channel is enough, and the
            // kernel ends the radio link two seconds after its last user.
            return after(milliseconds: 2_500) { [weak self] in
                self?.disconnecting = false
                self?.startDiscovery()
            }
        }
        call(path, Self.deviceInterface, "Disconnect") { [weak self] _, _ in
            self?.disconnecting = false
            // BlueZ keeps a device it once connected to. Ours was never set up by the owner: take it out of
            // the system's device list again. A device they paired or trusted themselves is left alone.
            if !keep, let adapter { self?.call(adapter, Self.adapterInterface, "RemoveDevice", moldsign_bluez_object(path)) }
            guard let self, self.wanted, self.current == nil else { return }
            self.startDiscovery()
        }
    }

    // MARK: GVariant readers (replies are read with the typed getters; see BackgroundPortal)

    /// Calls `body` for each `{o a{sa{sv}}}` entry of GetManagedObjects.
    private static func entries(_ objects: OpaquePointer, _ body: (String, OpaquePointer) -> Void) {
        for index in 0..<g_variant_n_children(objects) {
            guard let entry = g_variant_get_child_value(objects, index) else { continue }
            defer { g_variant_unref(entry) }
            guard let pathValue = g_variant_get_child_value(entry, 0),
                  let interfaces = g_variant_get_child_value(entry, 1) else { continue }
            defer { g_variant_unref(pathValue); g_variant_unref(interfaces) }
            body(String(cString: g_variant_get_string(pathValue, nil)), interfaces)
        }
    }

    private static func bool(_ properties: OpaquePointer, _ name: String) -> Bool? {
        guard let value = g_variant_lookup_value(properties, name, nil) else { return nil }
        defer { g_variant_unref(value) }
        guard g_variant_classify(value) == G_VARIANT_CLASS_BOOLEAN else { return nil }
        return g_variant_get_boolean(value) != 0
    }

    private static func string(_ properties: OpaquePointer, _ name: String) -> String? {
        guard let value = g_variant_lookup_value(properties, name, nil) else { return nil }
        defer { g_variant_unref(value) }
        guard g_variant_classify(value) == G_VARIANT_CLASS_STRING else { return nil }
        return String(cString: g_variant_get_string(value, nil))
    }

    private static func strings(_ properties: OpaquePointer, _ name: String) -> [String]? {
        guard let value = g_variant_lookup_value(properties, name, nil) else { return nil }
        defer { g_variant_unref(value) }
        guard g_variant_classify(value) == G_VARIANT_CLASS_ARRAY else { return nil }
        return (0..<g_variant_n_children(value)).compactMap { index in
            guard let item = g_variant_get_child_value(value, index) else { return nil }
            defer { g_variant_unref(item) }
            guard g_variant_classify(item) == G_VARIANT_CLASS_STRING else { return nil }
            return String(cString: g_variant_get_string(item, nil))
        }
    }
}
