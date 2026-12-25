import MoldSignKit

/// Sign can display a registered identity without inventing an attached reader.
/// The certificate bytes (not a holder name or a reader slot) identify a match.
enum HomeCard: Identifiable, Equatable {
    typealias Certificate = SigningService.CertificateSummary
    case inserted(CardSlot)
    case saved(Certificate)

    var id: String {
        switch self {
        case .inserted(let slot): "reader:" + slot.reader
        case .saved(let card): "saved:" + card.sha1Hex
        }
    }

    var certificate: Certificate? {
        switch self {
        case .inserted(let slot): slot.certificate
        case .saved(let card): card
        }
    }

    func matches(_ card: Certificate) -> Bool {
        certificate?.sha1Hex == card.sha1Hex && certificate?.der == card.der
    }

    static func pages(slots: [CardSlot], saved: [Certificate]) -> [HomeCard] {
        // Two physical readers remain individually selectable, even when both
        // present the same certificate. Only the redundant saved copy is hidden.
        let live = slots.map(HomeCard.inserted)
        return live + saved.filter { card in !live.contains { $0.matches(card) } }.map(HomeCard.saved)
    }
}
