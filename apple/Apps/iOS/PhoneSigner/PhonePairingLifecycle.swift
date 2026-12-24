import Foundation
import MoldSignKit

/// One explicit acceptance of one scan. Scanning even the same QR again starts a
/// new round. Only the conversation that requested the code can finish the round.
struct PhonePairingAttempt {
    let pairing: PhoneSignerPairingOffer
    let id = UUID()
    let accepted = Date()
    private(set) var link: ObjectIdentifier?

    init(_ pairing: PhoneSignerPairingOffer) { self.pairing = pairing }

    mutating func claim(_ candidate: ObjectIdentifier, round: UUID?) -> Bool {
        guard round == id, link == nil || link == candidate else { return false }
        link = candidate
        return true
    }

    func owns(_ candidate: ObjectIdentifier, round: UUID?) -> Bool {
        round == id && link == candidate
    }
}

/// Core Bluetooth reports service registration and advertising separately.
/// A timer from an earlier publication must never restart a stopped service.
struct PhoneAdvertisingCycle {
    enum Phase: Equatable { case idle, adding, starting, live, retry(UUID), failed }
    private(set) var phase = Phase.idle
    private var retries = 0

    mutating func begin(retryFailure: Bool) -> Bool {
        if retryFailure && phase == .failed { self = Self() }
        guard phase == .idle else { return false }
        phase = .adding
        return true
    }

    mutating func serviceAdded() {
        guard phase == .adding else { return }
        phase = .starting
    }

    mutating func advertised() {
        guard phase == .starting else { return }
        phase = .live
        retries = 0
    }

    mutating func failed() -> UUID? {
        guard retries < 2 else { phase = .failed; return nil }
        retries += 1
        let token = UUID()
        phase = .retry(token)
        return token
    }

    mutating func retry(_ token: UUID) -> Bool {
        guard phase == .retry(token) else { return false }
        phase = .idle
        return true
    }
}
