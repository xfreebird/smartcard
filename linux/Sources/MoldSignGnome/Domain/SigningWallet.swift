/// Sign can browse a saved account without changing the reader used by the
/// bridge. A disconnected page has no reader, PIN or signing authority.
struct SigningWallet {
    enum Page: Equatable {
        case reader(CardSlot)
        case saved(String)

        var key: String {
            switch self {
            case .reader(let slot): return "reader:" + slot.key
            case .saved(let id): return "saved:" + id
            }
        }

        var account: String? {
            switch self {
            case .reader(let slot):
                guard let certificate = slot.certificate, !certificate.isEPass2003 else { return nil }
                return certificate.sha1Hex.lowercased()
            case .saved(let id): return id
            }
        }
    }

    let pages: [Page]
    let selected: Page?

    /// Keep every live reader, including those with pending reads or errors.
    /// A registered account needs a separate page only while it is disconnected.
    init(readers: [CardSlot], active: CardSlot?, directory: SavedCardIndex? = nil, preview: String? = nil) {
        var pages = readers.map(Page.reader)
        var seen = Set(pages.compactMap(\.account))
        if let directory {
            for card in directory.cards where seen.insert(card.id).inserted {
                pages.append(.saved(card.id))
            }
        }
        self.pages = pages
        if let preview, pages.contains(.saved(preview)) {
            selected = .saved(preview)
        } else if let active {
            selected = .reader(active)
        } else if let preferred = directory?.preferred, pages.contains(.saved(preferred)) {
            selected = .saved(preferred)
        } else {
            selected = pages.first
        }
    }
}
