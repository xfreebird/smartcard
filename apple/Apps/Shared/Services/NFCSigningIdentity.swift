import Foundation

/// The initial empty picker can inherit the first saved card. An explicit
/// "Use another card" must keep the next scan independent of saved credentials.
enum NFCCardChoice<Card> {
    case automatic, selected(Card), another

    func resolved(defaultCard: Card?) -> Card? {
        switch self {
        case .automatic: defaultCard
        case .selected(let card): card
        case .another: nil
        }
    }

    mutating func switchFromReader(_ card: Card?) {
        guard case .automatic = self, let card else { return }
        self = .selected(card)
    }

    mutating func forgotCard(selected: Bool, hasRemainingCards: Bool, wasDefault: Bool = false) {
        // Dropping the default can leave several candidates, then just one.
        // Inherit that last card unless the user chose "Use another card".
        if !hasRemainingCards || (selected && wasDefault) { self = .automatic }
        else if selected { self = .another }
    }
}

/// Pins the exact certificate for one NFC batch before any PIN command. A new card can bind once;
/// a remembered card or subsequent document must match, without replacing the original identity.
final class NFCSigningIdentity: @unchecked Sendable {
    private let lock = NSLock()
    private var certificate: Data?
    init(expectedCertificate: Data?) { certificate = expectedCertificate }
    var certificateDER: Data? { lock.lock(); defer { lock.unlock() }; return certificate }
    func bind(_ candidate: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let certificate { return certificate == candidate }
        certificate = candidate
        return true
    }
}
