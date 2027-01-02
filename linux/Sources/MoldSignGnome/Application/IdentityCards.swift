import CAdwaita
import Dispatch
import Foundation
import MoldSignKit

/// Main-loop state shared by the wallet, Sign and Settings. Keyring operations
/// run on the same serial worker as PIN changes. Nothing here can sign a file.
final class IdentityCards {
    typealias Certificate = SigningService.CertificateSummary
    enum Source {
        case local
        case reader(String)
        case phone(PhoneSignerComputerSession)

        func matches(_ certificate: Certificate, cards: [CardSlot], phone: PhoneSignerComputerSession?) -> Bool {
            switch self {
            case .local: return true
            case .reader(let key): return cards.contains { $0.key == key && $0.certificate?.der == certificate.der }
            case .phone(let session):
                return session === phone && session.isOpen && session.certificate == certificate.der
            }
        }
    }
    struct Preview {
        let document: IdentityDocument
        let certificate: Certificate
        // Only the document and certificate are persisted. Opening a saved
        // copy offline needs neither the original insertion nor a phone.
        var source: Source = .local
    }

    private(set) var index: SavedCardIndex
    private(set) var tokenPINs: [SavedTokenPIN]
    /// ID cards and tokens together: what "Delete all PINs" deletes.
    var savedPINCount: Int { index.cards.filter(\.pin).count + tokenPINs.count }
    private(set) var busy = false
    private(set) var lockGeneration = 0
    private(set) var revision = 0
    private var previews = [String: Preview]()
    /// A Romanian card's photo and handwritten signature while they are shown: read from the card in a reader
    /// just now, or opened from the copies this computer keeps.
    private(set) var ceiImages: RomanianCEIImages?
    /// The reader insertion they were read from. Shown only while that card stays in; nil for a kept copy.
    private var ceiInsertion: String?
    private var ceiPhone: PhoneSignerComputerSession?
    private var connectedCards: [CardSlot] = []

    func hasCei(_ id: String, _ part: RomanianCEIImages.Part) -> Bool {
        index.cards.first { $0.id == id }?.cei?.contains(part.rawValue) == true
    }

    /// A copy of the card's photo or of its handwritten signature is kept on this computer.
    func hasCeiCopies(_ id: String) -> Bool {
        index.cards.first { $0.id == id }?.cei?.isEmpty == false
    }

    /// A saved card that said it is Romanian, also while it is away.
    func isRomanian(_ id: String) -> Bool {
        index.cards.first { $0.id == id.lowercased() }?.isRomanian == true
    }

    func revealCei(_ images: RomanianCEIImages, insertion: String? = nil, phone: PhoneSignerComputerSession? = nil) {
        ceiImages = images
        ceiPhone = phone
        ceiInsertion = phone == nil ? (insertion ?? connectedCards.first { $0.certificate?.der == images.certificate.der }?.key) : nil
        notify()
    }

    func lockCei() {
        guard ceiImages != nil else { return }
        ceiImages = nil
        ceiPhone = nil
        ceiInsertion = nil
        notify()
    }

    /// A kept copy, as it is written to Secret Service under `<certificate SHA-1>.<part>`.
    private struct CeiCopy: Codable {
        let der: Data
        let part: String
        let data: Data
    }

    /// Keeps one part of what is shown now: the photo with the details, or the handwritten signature.
    func saveCei(_ part: RomanianCEIImages.Part, completion: @escaping (Bool) -> Void) {
        guard let copies, let images = ceiImages, begin() else { return completion(false) }
        let id = images.certificate.sha1Hex
        queue.async { [weak self] in
            let saved: Bool
            do {
                let copy = CeiCopy(der: images.certificate.der, part: part.rawValue, data: try images.savedPreview(part))
                let secret = try PropertyListEncoder().encode(copy).base64EncodedString()
                try copies.save(secret, certID: id + "." + part.rawValue, holder: "")
                saved = true
            } catch { saved = false }
            onMain {
                guard let self else { return }
                self.finish()
                completion(saved && self.update { $0.setCei(id, part: part, saved: true) })
            }
        }
    }

    func unlockCei(_ id: String, expected: Data?, completion: @escaping (RomanianCEIImages?) -> Void) {
        let parts = RomanianCEIImages.Part.allCases.filter { hasCei(id, $0) }
        guard !parts.isEmpty, let copies, begin() else { return completion(nil) }
        let generation = lockGeneration
        queue.async { [weak self] in
            var der = expected
            var values: [RomanianCEIImages.Part: Data] = [:]
            for part in parts {
                guard case .found(let secret) = copies.load(certID: id + "." + part.rawValue),
                      secret.count <= 512 * 1024, let bytes = Data(base64Encoded: secret),
                      let copy = try? PropertyListDecoder().decode(CeiCopy.self, from: bytes),
                      copy.part == part.rawValue, der == nil || der == copy.der else { break }
                der = copy.der
                values[part] = copy.data
            }
            let result = der.flatMap { try? RomanianCEIImages.restore(certificateDER: $0, details: values[.details], signature: values[.signature]) }
            onMain {
                guard let self else { return }
                self.finish()
                guard self.lockGeneration == generation, values.count == parts.count,
                      let result, result.certificate.sha1Hex == id else { return completion(nil) }
                self.revealCei(result)
                completion(result)
            }
        }
    }

    func deleteCei(_ id: String, part: RomanianCEIImages.Part, completion: @escaping (Bool) -> Void) {
        guard hasCei(id, part), let copies, begin() else { return completion(false) }
        queue.async { [weak self] in
            let removed = Self.removeSecret(copies, id: id + "." + part.rawValue)
            onMain {
                guard let self else { return }
                self.finish()
                self.lockCei()
                completion(removed && self.update { $0.setCei(id, part: part, saved: false) })
            }
        }
    }
    // An approved phone transfer is a temporary grant, not a local copy.
    // Never return it to reader views or overwrite a saved copy on refresh.
    private var phoneDraft: (copy: Preview, token: UUID)?
    private(set) var demoCards = [Preview]()
    private var preferredInsertion: String?
    static let durations = [0, 1, 5, 15, 30, 60, -1]
    private var timers = [String: UUID]()
    private let schedule: (UInt32, @escaping () -> Void) -> Void
    private let pins: any PINStoring
    private let copies: (any PINStoring)?
    private let queue: DispatchQueue
    private let changed: () -> Void
    private let storageError: () -> Void
    private var lockMonitor: DesktopLockMonitor?

    init(pins: any PINStoring, previews: (any PINStoring)? = nil, queue: DispatchQueue,
         schedule: @escaping (UInt32, @escaping () -> Void) -> Void = after(milliseconds:_:),
         changed: @escaping () -> Void, storageError: @escaping () -> Void) {
        self.pins = pins
        self.queue = queue
        self.schedule = schedule
        self.changed = changed
        self.storageError = storageError
        // Demo and injected stores must never access real keyring data or settings.
        copies = pins is PinVault ? PinVault(previews: true) : previews
        index = pins is PinVault ? Store.loadCards() : SavedCardIndex()
        tokenPINs = pins is PinVault ? Store.loadTokenPINs() : []
    }

    func start() {
        guard pins is PinVault else { return }
        lockMonitor = DesktopLockMonitor { [weak self] in self?.lock() }
        refresh()
    }

    /// Only the first fictional card starts with a saved photo. The others
    /// demonstrate adding optional details to an existing signing card.
    func startDemo(_ samples: [Preview]) {
        guard pins is DemoPINStore else { return }
        demoCards = samples
        update { index in
            for (offset, sample) in samples.enumerated() {
                index.register(sample.certificate.sha1Hex, preview: offset == 0)
            }
        }
        if let first = samples.first { reveal(first) }
    }

    func refresh() {
        guard let vault = pins as? PinVault, let copies = copies as? PinVault else { return }
        let expectedRevision = revision
        queue.async { [weak self] in
            let ids = vault.accounts()
            let saved = copies.accounts()
            onMain {
                guard self?.revision == expectedRevision else { return }
                self?.update { $0.reconcile(pins: ids, previews: saved) }
                for id in ids ?? [] { self?.setTokenPIN(true, id: id) }
            }
        }
    }

    private func notify() {
        revision += 1
        changed()
    }

    @discardableResult
    private func update(_ edit: (inout SavedCardIndex) -> Void) -> Bool {
        var next = index
        edit(&next)
        guard next != index else { return true }
        if pins is PinVault, !Store.saveCards(next) {
            storageError()
            return false
        }
        index = next
        notify()
        return true
    }

    @discardableResult
    func register(_ id: String, pin: Bool? = nil, romanian: Bool = false) -> Bool {
        guard SavedCardIndex.valid(id) else { return false }
        return update { $0.register(id, pin: pin, romanian: romanian) }
    }

    /// Earlier versions listed every certificate a phone announced as an identity card, USB tokens too.
    /// Only an entry without a PIN or a preview goes: nothing saved is lost.
    func unregisterToken(_ id: String) {
        guard index.cards.contains(where: { $0.id == id.lowercased() && !$0.pin && !$0.preview }) else { return }
        update { $0.forget(id.lowercased()) }
    }

    func setPIN(_ saved: Bool, id: String) {
        if SavedTokenPIN(id: id) != nil { setTokenPIN(saved, id: id); return }
        if saved || index.cards.contains(where: { $0.id == id }) { register(id, pin: saved) }
    }

    func rememberToken(_ certificate: Certificate, account: String? = nil) {
        guard let entry = SavedTokenPIN(certificate, account: account) else { return }
        setTokenPIN(true, id: entry.id, metadata: entry)
    }

    private func setTokenPIN(_ saved: Bool, id: String, metadata: SavedTokenPIN? = nil) {
        guard let entry = metadata ?? SavedTokenPIN(id: id) else { return }
        var next = tokenPINs
        if let index = next.firstIndex(where: { $0.id == id }) {
            if !saved { next.remove(at: index) }
            else if metadata != nil { next[index] = entry }
        } else if saved { next.append(entry) }
        guard next != tokenPINs else { return }
        if pins is PinVault, !Store.saveTokenPINs(next) { storageError(); return }
        tokenPINs = next
        notify()
    }

    func clearPINFlags() {
        for entry in tokenPINs { setTokenPIN(false, id: entry.id) }
        update { index in
            for card in index.cards where card.pin { index.register(card.id, pin: false) }
        }
    }
    func prefer(_ id: String) { update { $0.prefer(id) } }
    func hasSaved(for id: String) -> Bool { index.cards.contains { $0.id == id && $0.preview } }
    func hasDetails(for id: String) -> Bool { previews[id] != nil }
    func portrait(for id: String) -> Data? {
        if ceiImages?.certificate.sha1Hex == id { return ceiImages?.portrait }
        return previews[id]?.document.portrait
    }
    func expiry(for id: String) -> String? { previews[id].map { CardDates.display($0.document.expiryDate, birth: false) } }
    func preview(_ id: String) -> Preview? { previews[id] }
    var unlocked: Bool { !previews.isEmpty || phoneDraft != nil || ceiImages != nil }

    func shared(on session: PhoneSignerComputerSession) -> Preview? {
        guard let copy = phoneDraft?.copy, session.supportsPreview,
              copy.source.matches(copy.certificate, cards: [], phone: session) else { return nil }
        return copy
    }

    func revealShared(_ copy: Preview) {
        guard case .phone(let session) = copy.source, session.supportsPreview,
              copy.source.matches(copy.certificate, cards: [], phone: session) else { return }
        let token = UUID()
        phoneDraft = (copy, token)
        if index.minutes > 0 {
            schedule(UInt32(min(60, index.minutes)) * 60_000) { [weak self] in
                guard let self, self.phoneDraft?.token == token else { return }
                self.clearShared()
            }
        }
        notify()
    }

    private func clearShared() {
        guard phoneDraft != nil else { return }
        phoneDraft = nil
        notify()
    }

    /// Respect a manual selection until a fresh insertion, even when reader
    /// discovery finishes out of order. Switching providers is not removal.
    func observe(cards: [CardSlot], phone: PhoneSignerComputerSession?, select: (String) -> Void) {
        for slot in cards where slot.hasStoredPIN {
            if let certificate = slot.certificate, certificate.isUSBToken {
                rememberToken(certificate)
            } else if let id = slot.certificate?.sha1Hex, !index.cards.contains(where: { $0.id == id && $0.pin }) {
                register(id, pin: true)
            }
        }
        // A saved card learns its country from the card itself, the first time it is seen in a reader.
        for slot in cards {
            guard let certificate = slot.certificate, !certificate.isUSBToken, certificate.country == .romania,
                  index.cards.contains(where: { $0.id == certificate.sha1Hex && !$0.isRomanian }) else { continue }
            register(certificate.sha1Hex, romanian: true)
        }
        // The same certificate can appear on both transports, or remain
        // cached while reconnecting. Neither extends a previous live grant.
        connectedCards = cards
        if let ceiPhone {
            if ceiPhone !== phone || !ceiPhone.isOpen || ceiPhone.certificate != ceiImages?.certificate.der { lockCei() }
        } else if ceiInsertion == nil, let der = ceiImages?.certificate.der {
            ceiInsertion = cards.first { $0.certificate?.der == der }?.key
        }
        if let key = ceiInsertion, !cards.contains(where: { $0.key == key && $0.certificate?.der == ceiImages?.certificate.der }) { lockCei() }
        let departed = previews.filter { !$0.value.source.matches($0.value.certificate, cards: cards, phone: phone) }
        for id in departed.keys { conceal(id) }
        if phone.flatMap({ shared(on: $0) }) == nil { clearShared() }
        guard let preferred = index.preferred, let slot = cards.first(where: { $0.certificate?.isUSBToken == false && $0.certificate?.sha1Hex == preferred }) else {
            preferredInsertion = nil
            return
        }
        guard preferredInsertion != slot.key else { return }
        preferredInsertion = slot.key
        select(slot.reader)
    }

    func setDuration(_ minutes: Int) {
        guard Self.durations.contains(minutes), minutes != index.minutes else { return }
        if update({ $0.minutes = minutes }) { lock() }
    }

    func lock() {
        ceiImages = nil
        ceiInsertion = nil
        phoneDraft = nil
        timers.removeAll()
        lockGeneration += 1
        previews.removeAll()
        notify()
    }

    private func conceal(_ id: String) {
        timers[id] = nil
        if previews.removeValue(forKey: id) != nil { notify() }
    }

    func previewClosed(_ id: String, shared: Bool = false) {
        guard index.minutes == 0 else { return }
        if !shared { conceal(id) }
        else if phoneDraft?.copy.certificate.sha1Hex == id { clearShared() }
    }

    func reveal(_ preview: Preview) {
        let id = preview.certificate.sha1Hex
        if case .phone(let session) = preview.source, shared(on: session) != nil { phoneDraft = nil }
        previews[id] = preview
        // A second card or a reconnect must not extend an existing grant.
        // 0 lasts for this sheet only, -1 lasts until a manual/session lock.
        if index.minutes != 0, index.minutes != -1, timers[id] == nil {
            let token = UUID()
            timers[id] = token
            schedule(UInt32(max(1, min(60, index.minutes))) * 60_000) { [weak self] in
                guard let self, self.timers[id] == token else { return }
                self.conceal(id)
            }
        }
        notify()
    }

    func begin() -> Bool {
        guard !busy else { return false }
        busy = true
        notify()
        return true
    }

    func finish() {
        busy = false
        notify()
    }

    func unlock(_ id: String, matching certificate: Data?, completion: @escaping (Preview?) -> Void) {
        if pins is DemoPINStore {
            let sample = demoCards.first { $0.certificate.sha1Hex == id && (certificate == nil || $0.certificate.der == certificate) }
            return completion(hasSaved(for: id) ? sample : nil)
        }
        guard let copies, begin() else { return completion(nil) }
        let generation = lockGeneration
        queue.async { [weak self] in
            var result: Preview?
            if case .found(let secret) = copies.load(certID: id),
               let (doc, cert) = try? SavedIdentity.open(secret, id: id, matching: certificate) {
                result = Preview(document: doc, certificate: cert)
            }
            onMain {
                guard let self else { return }
                self.finish()
                completion(self.lockGeneration == generation ? result : nil)
            }
        }
    }

    func save(_ preview: Preview, completion: @escaping (Bool) -> Void) {
        if pins is DemoPINStore {
            guard demoCards.contains(where: { $0.certificate.der == preview.certificate.der }) else { return completion(false) }
            return completion(update { $0.register(preview.certificate.sha1Hex, preview: true) })
        }
        guard let copies, begin() else { return completion(false) }
        let id = preview.certificate.sha1Hex
        queue.async { [weak self] in
            let saved: Bool
            do {
                let secret = try SavedIdentity(document: preview.document, certificate: preview.certificate).encode()
                try copies.save(secret, certID: id, holder: "")
                saved = true
            } catch { saved = false }
            onMain {
                guard let self else { return }
                self.finish()
                let indexed = saved && self.update { $0.register(id, preview: true) }
                completion(indexed)
            }
        }
    }

    func savePIN(_ pin: String, for cert: Certificate, pinSavePermit: PINSavePermit? = nil, completion: @escaping (Bool) -> Void) {
        guard !cert.isUSBToken, begin() else { return completion(false) }
        let pins = self.pins
        queue.async { [weak self] in
            let saved: Bool
            if let pinSavePermit {
                saved = pinSavePermit.perform { try pins.save(pin, certID: cert.sha1Hex, holder: cert.holder) }
            } else { saved = (try? pins.save(pin, certID: cert.sha1Hex, holder: cert.holder)) != nil }
            onMain {
                guard let self else { return }
                self.finish()
                let current = saved && pinSavePermit?.isCurrent != false
                if current { self.register(cert.sha1Hex, pin: true, romanian: cert.country == .romania) }
                completion(current)
            }
        }
    }

    private static func removeSecret(_ store: any PINStoring, id: String) -> Bool {
        switch store.load(certID: id) {
        case .missing: return true
        case .unavailable: return false
        case .found: return store.delete(certID: id)
        }
    }

    /// Never claim a card is gone while one of its secrets could remain.
    /// A partial failure leaves a retriable row and correct per-secret state.
    func remove(_ id: String, entireCard: Bool, completion: @escaping (Bool, Bool) -> Void) {
        if pins is DemoPINStore {
            conceal(id)
            let removed = update { index in
                if entireCard { index.forget(id) }
                else { index.register(id, preview: false) }
            }
            return completion(removed, false)
        }
        guard SavedCardIndex.valid(id), let copies, begin() else { return completion(false, false) }
        let pins = self.pins
        // A Romanian card keeps its photo and its handwritten signature as two copies of their own.
        let parts = RomanianCEIImages.Part.allCases.filter { hasCei(id, $0) }
        queue.async { [weak self] in
            var copyGone = Self.removeSecret(copies, id: id)
            var partsGone = [RomanianCEIImages.Part]()
            for part in parts {
                if Self.removeSecret(copies, id: id + "." + part.rawValue) { partsGone.append(part) } else { copyGone = false }
            }
            let pinGone = entireCard && Self.removeSecret(pins, id: id)
            onMain {
                guard let self else { return }
                self.finish()
                if self.phoneDraft?.copy.certificate.sha1Hex == id { self.clearShared() }
                if self.ceiImages?.certificate.sha1Hex == id { self.lockCei() }
                self.conceal(id)
                let persisted = self.update {
                    if entireCard && pinGone && copyGone { $0.forget(id); return }
                    $0.register(id, pin: pinGone ? false : nil, preview: copyGone ? false : nil)
                    for part in partsGone { $0.setCei(id, part: part, saved: false) }
                }
                completion(persisted && copyGone && (!entireCard || pinGone), pinGone)
            }
        }
    }
}

/// GNOME and the freedesktop screensaver notify on lock. The expiry timer and
/// explicit app lock also work on desktops without either service.
private final class DesktopLockMonitor {
    private let bus: OpaquePointer?
    private var subscriptions = [guint]()
    private final class Handler {
        let lock: () -> Void
        init(_ lock: @escaping () -> Void) { self.lock = lock }
    }

    init(_ lock: @escaping () -> Void) {
        bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nil, nil)
        guard let bus else { return }
        for name in ["org.gnome.ScreenSaver", "org.freedesktop.ScreenSaver"] {
            let data = Unmanaged.passRetained(Handler(lock)).toOpaque()
            let id = g_dbus_connection_signal_subscribe(bus, name, name, "ActiveChanged", nil, nil,
                GDBusSignalFlags(rawValue: 0), { _, _, _, _, _, parameters, data in
                    guard let data, let parameters, g_variant_n_children(parameters) == 1,
                          let active = g_variant_get_child_value(parameters, 0) else { return }
                    defer { g_variant_unref(active) }
                    if g_variant_classify(active) == G_VARIANT_CLASS_BOOLEAN && g_variant_get_boolean(active) != 0 {
                        Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue().lock()
                    }
                }, data, { if let data = $0 { Unmanaged<Handler>.fromOpaque(data).release() } })
            subscriptions.append(id)
        }
    }

    deinit {
        guard let bus else { return }
        for id in subscriptions { g_dbus_connection_signal_unsubscribe(bus, id) }
        g_object_unref(bus.raw)
    }
}
