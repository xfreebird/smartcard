import Foundation
import CryptoTokenKit

/// Readers, cards, and card *changes*, via CryptoTokenKit (docs/09 §3.7, MAC-02).
/// macOS needs the `com.apple.security.smartcard` entitlement or `TKSmartCardSlotManager.default` is nil.
///
/// Every reader is reported (several eID cards can be connected). Each inserted card gets a new
/// `generation`. A quick remove + reinsert (or a swap) can coalesce the slot's state into "valid → valid",
/// so the monitor also holds a `TKSmartCard` per inserted card and watches its `valid` flag, which drops
/// when that physical card is removed. Hosts re-read the certificate whenever the generation changes.
protocol ReaderMonitoring: AnyObject {
    var onChange: ((ReaderMonitor.Snapshot) -> Void)? { get set }
    func start()
    func stop()
    /// Look at the readers again without losing a card that is still there.
    func refresh()
}

final class ReaderMonitor: ReaderMonitoring {
    struct Slot: Equatable {
        enum State: Equatable { case empty, probing, card, mute }
        let name: String
        var state: State
        /// Bumped on every card insertion in this reader.
        var generation: Int
    }

    struct Snapshot: Equatable {
        var available = true
        var slots: [Slot] = []
    }

    /// Called on the main queue.
    var onChange: ((Snapshot) -> Void)?

    private let queue = DispatchQueue(label: "reader-monitor")
    private var managerObservation: NSKeyValueObservation?
    private var names: [String] = []
    private var slots: [String: TKSmartCardSlot] = [:]
    private var slotObservations: [String: NSKeyValueObservation] = [:]
    private var states: [String: TKSmartCardSlot.State] = [:]
    private var cards: [String: TKSmartCard] = [:]
    private var cardObservations: [String: NSKeyValueObservation] = [:]
    private var generations: [String: Int] = [:]

    #if os(macOS)
    private var reset = ReaderResetWindow()

    /// Called only from the serialized, off-main PC/SC connection and reset calls.
    /// CryptoTokenKit invalidates its card object even for a host-initiated reset.
    func withExpectedReset<T>(reader: String, _ operation: () throws -> T) rethrows -> T {
        queue.sync {
            if states[reader] == .validCard { reset.begin(reader) }
        }
        defer {
            queue.sync {
                if reset.end(reader) {
                    states[reader] = .probing
                    emit()
                }
            }
        }
        return try operation()
    }
    #endif

    func start() {
        guard let manager = TKSmartCardSlotManager.default else {
            publish(Snapshot(available: false))
            return
        }
        managerObservation = manager.observe(\.slotNames, options: [.initial, .new]) { [weak self] manager, _ in
            self?.queue.async { self?.sync(names: manager.slotNames, manager: manager) }
        }
    }

    func stop() {
        managerObservation = nil
        slotObservations.removeAll()
        cardObservations.removeAll()
    }

    /// While the iPhone is locked a USB token can lose power and return under the same name. The slot held here is
    /// then dead and reports nothing more, so forget every slot without a live card and ask the system for a new one.
    func refresh() {
        guard managerObservation != nil, let manager = TKSmartCardSlotManager.default else { return }
        queue.async { [weak self] in
            guard let self else { return }
            for (name, slot) in self.slots
            where !(slot.state == .validCard && self.cards[name]?.isValid == true) { self.forget(name) }
            self.sync(names: manager.slotNames, manager: manager)
        }
    }

    private func forget(_ name: String) {
        #if os(macOS)
        reset.end(name)
        #endif
        slots[name] = nil; slotObservations[name] = nil; states[name] = nil
        cards[name] = nil; cardObservations[name] = nil
    }

    private func sync(names: [String], manager: TKSmartCardSlotManager) {
        self.names = names
        for (name, slot) in slots where !names.contains(name) || slot.state == .missing { forget(name) }
        for name in names where slots[name] == nil {
            guard let slot = manager.slotNamed(name) else { continue }
            slots[name] = slot
            slotObservations[name] = slot.observe(\.state, options: [.initial, .new]) { [weak self] slot, change in
                let state = change.newValue ?? slot.state
                self?.queue.async { self?.slotChanged(name, slot, state) }
            }
        }
        emit()
    }

    private func slotChanged(_ name: String, _ slot: TKSmartCardSlot, _ state: TKSmartCardSlot.State) {
        guard slots[name] === slot else { return }
        var sameInsertion = false
        #if os(macOS)
        if state == .probing, reset.observeProbe(name) {
            cards[name] = nil
            cardObservations[name] = nil
            return
        }
        if state == .validCard { sameInsertion = reset.restored(name) }
        else { reset.end(name) }
        #endif
        states[name] = state
        if state == .validCard {
            trackCard(in: name, slot, sameInsertion: sameInsertion)
        } else {
            cards[name] = nil
            cardObservations[name] = nil
        }
        emit()
    }

    /// A new physical card in `name`, unless the one we hold is still valid (same card, no change).
    private func trackCard(in name: String, _ slot: TKSmartCardSlot, sameInsertion: Bool = false) {
        if let card = cards[name], card.isValid { return }
        if !sameInsertion { generations[name, default: 0] += 1 }
        guard let card = slot.makeSmartCard() else { return }
        cards[name] = card
        cardObservations[name] = card.observe(\.isValid, options: [.new]) { [weak self] card, _ in
            guard !card.isValid else { return }
            self?.queue.async {
                // A removal from the previous insertion can arrive after its replacement.
                guard let self, self.cards[name] === card else { return }
                self.cards[name] = nil
                self.cardObservations[name] = nil
                // removed and (maybe) already replaced: a still-valid slot means a new card
                if let slot = self.slots[name], slot.state == .validCard { self.trackCard(in: name, slot) }
                self.emit()
            }
        }
    }

    private func emit() {
        let snapshot = Snapshot(slots: names.map { name in
            let state: Slot.State
            switch states[name] {
            case .validCard?: state = .card
            case .muteCard?: state = .mute
            case .probing?: state = .probing
            default: state = .empty
            }
            return Slot(name: name, state: state, generation: generations[name] ?? 0)
        })
        publish(snapshot)
    }

    private func publish(_ snapshot: Snapshot) {
        DispatchQueue.main.async { self.onChange?(snapshot) }
    }
}
