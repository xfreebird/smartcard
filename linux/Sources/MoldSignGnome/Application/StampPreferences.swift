import Foundation
import MoldSignKit

/// Keeps the image chosen last for the stamp, so that the choice survives the next stamp.
protocol StampPictureStoring {
    func load() -> Data?
    func save(_ image: Data)
}

/// The last choices for the signature's reason and the stamp's look. Preferences, not secrets.
struct StampLook: Equatable {
    /// Written into every PDF signature made in the app, with or without a stamp.
    var reason: PDFSignatureReason = .standard
    var emblem: PDFStampEmblem = .coatOfArms
    var showsAppName = true

    init() {}

    /// `picture` is the custom image kept by `StampPictureStoring`. Without it the stamp falls back to the coat of arms.
    init(settings: AppSettings, picture: Data?) {
        reason = PDFSignatureReason(storedValue: settings.signatureReason)
        switch settings.stampPicture {
        case "none": emblem = .none
        case "svg", "raster": emblem = picture.map(StampPicture.emblem) ?? .coatOfArms
        default: emblem = .coatOfArms
        }
        showsAppName = settings.stampShowsAppName
    }

    /// A new stamp starts from the last choices.
    func apply(to placement: inout PDFStampPlacement) {
        placement.reason = reason
        placement.emblem = emblem
        placement.showsAppName = showsAppName
    }

    /// The choices a saved stamp leaves for the next one. A stamp without a reason of its own keeps the last one.
    func remembering(_ placement: PDFStampPlacement) -> StampLook {
        var look = self
        if let chosen = placement.reason { look.reason = chosen }
        look.emblem = placement.emblem
        look.showsAppName = placement.showsAppName
        return look
    }

    func write(to settings: inout AppSettings) {
        settings.signatureReason = reason.storedValue
        switch emblem {
        case .coatOfArms: settings.stampPicture = "coat-of-arms"
        case .none: settings.stampPicture = "none"
        case .svg: settings.stampPicture = "svg"
        case .raster: settings.stampPicture = "raster"
        }
        settings.stampShowsAppName = showsAppName
    }
}

/// What the stamp editor is given: the last choices, the SVG file kept from an earlier stamp, and where a
/// saved stamp leaves its choices for the next one.
struct StampEditorMemory {
    var look = StampLook()
    var picture: Data?
    var remember: (PDFStampPlacement) -> Void = { _ in }
}

/// An SVG or a normalized PNG. A selected JPEG is converted before it reaches storage.
enum StampPicture {
    static let sizeLimit = 512 * 1024

    static let filters = [(name: "PNG, JPEG, SVG", suffixes: ["png", "jpg", "jpeg", "svg"])]

    static func emblem(_ data: Data) -> PDFStampEmblem {
        data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) ? .raster(data) : .svg(data)
    }

    static func data(_ emblem: PDFStampEmblem) -> Data? {
        switch emblem {
        case .svg(let data), .raster(let data): return data
        case .coatOfArms, .none: return nil
        }
    }

    static func usable(_ data: Data) -> Data? {
        if let png = PDFStampEmblem.normalizedRaster(data) { return png }
        guard data.count <= sizeLimit, PDFStampEmblem.canUse(svg: data) else { return nil }
        return data
    }

    static func usable(at url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = url.pathExtension.lowercased() == "svg" ? sizeLimit : PDFStampEmblem.maximumRasterBytes
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return usable(data)
    }
}

/// Which pages show the stamp, as the editor holds the choice: one page, all of them, or a list such as
/// `1, 3, 5-7` typed like in a print dialog.
struct StampPageChoice: Equatable {
    enum Scope: Int, CaseIterable {
        case onePage, allPages, chosenPages
    }

    var scope: Scope
    /// The list as typed. Read only while `scope` is `chosenPages`.
    var text: String
    let pageCount: Int

    init(placement: PDFStampPlacement, pageCount: Int) {
        self.pageCount = pageCount
        if placement.allPages {
            scope = .allPages
            text = ""
        } else if !placement.otherPages.isEmpty {
            scope = .chosenPages
            text = PDFStampPages.text(placement.stampedPages(pageCount: 0))
        } else {
            scope = .onePage
            text = ""
        }
    }

    /// Zero-based, sorted; nil when the text is not a list of this document's pages.
    var chosenPages: [Int]? { PDFStampPages.parse(text, pageCount: pageCount) }

    /// False only for a list that cannot be read: such a stamp cannot be saved.
    var isValid: Bool { scope != .chosenPages || chosenPages != nil }

    /// The page shows the stamp. `primary` is the page that carries the signature field.
    func shows(_ index: Int, primary: Int) -> Bool {
        switch scope {
        case .allPages: return true
        case .chosenPages: return chosenPages?.contains(index) == true
        case .onePage: return index == primary
        }
    }

    /// Choosing "Chosen pages" with nothing usable typed starts the list with the page being worked on.
    mutating func select(_ scope: Scope, primary: Int) {
        self.scope = scope
        if scope == .chosenPages, chosenPages == nil { text = "\(primary + 1)" }
    }

    /// The person works on `index`: with a list of pages, a page that is not in it joins it.
    mutating func focus(_ index: Int) {
        guard scope == .chosenPages, var pages = chosenPages, !pages.contains(index) else { return }
        pages.append(index)
        text = PDFStampPages.text(pages)
    }

    /// The placement to save. `placement.page` stays the field's page when it is among the chosen ones.
    /// Pages keep the places they were given; a page that is not chosen loses its own, and a stamp on one
    /// page has one place, the one it has there.
    func applied(to placement: PDFStampPlacement) -> PDFStampPlacement {
        var stamp = placement
        stamp.allPages = scope == .allPages
        stamp.otherPages = []
        if scope == .chosenPages, let pages = chosenPages {
            stamp = stamp.selecting(pages: pages, preferred: placement.page)
        } else if scope == .onePage {
            stamp = stamp.sharingPlace(of: stamp.page)
        }
        return stamp
    }

    /// A stamp made on one document, for another one with `pageCount` pages ("Apply to all queued PDFs").
    /// The rule is the core's, shared with the other apps (spec/pdf/visible-signature.md): the pages the other
    /// document has keep their places.
    static func fitted(_ stamp: PDFStampPlacement, pageCount: Int) -> PDFStampPlacement {
        stamp.fitted(pageCount: pageCount)
    }

    /// The same for the PDF at `url`, and not bound to the bytes of the document the stamp was made on.
    /// A file whose pages cannot be counted keeps the stamp as it is: the signing code says what is wrong.
    static func fitted(_ stamp: PDFStampPlacement, toDocumentAt url: URL) -> PDFStampPlacement {
        var other = stamp
        other.documentSHA256 = nil
        guard let data = try? Data(contentsOf: url), let pages = PDFStampDocument.pageSizes(data)?.count else { return other }
        return fitted(other, pageCount: pages)
    }

    /// The Sign page's tag for a document's stamp.
    static func summary(_ stamp: PDFStampPlacement?) -> String {
        guard let stamp else { return L10n.text(.file_stamp_off) }
        if stamp.allPages { return L10n.text(.file_stamp_all) }
        if !stamp.otherPages.isEmpty {
            return localized(.file_stamp_pages, PDFStampPages.text(stamp.stampedPages(pageCount: 0)))
        }
        return "\(L10n.text(.file_stamp_page)) \(stamp.page + 1)"
    }
}

/// The stamp while a person works on it in the editor: the placement, the pages that show it, and whether
/// those pages share one place. What a press, a drag, a key, the switch and the choice of pages do to the
/// placement is decided here, in fractions of the page; the editor's window only measures and draws.
struct StampEditing {
    var placement: PDFStampPlacement
    var pages: StampPageChoice
    /// Poppler's displayed CropBox dimensions, after rotation. Previews and gestures share the same geometry.
    var displayedSizes: [Int: (width: Double, height: Double)] = [:]
    /// "Same place on every page". Off: what is moved, resized or clicked is the stamp of that page alone,
    /// and a page that was never touched stays at the shared place.
    private(set) var samePlace: Bool
    /// The stamp the pointer holds: its page, the corner held (nil: the stamp's body) and where it stood then.
    private var grip: Grip?

    private struct Grip {
        let page: Int
        let corner: Int?
        let start: PDFStampRect
    }

    /// A stamp opens with one place for every page, unless it was saved with places of single pages.
    init(placement: PDFStampPlacement, pageCount: Int) {
        self.placement = placement
        self.placement.preservesArtworkAspectRatio = true
        pages = StampPageChoice(placement: placement, pageCount: pageCount)
        samePlace = placement.pagePlaces.isEmpty
        // On one page a stamp has one place, whatever was kept for other pages. A list that cannot be read
        // (a page this document does not have) is left alone until it is put right.
        if pages.isValid, !offersOwnPlaces { shareOnePlace() }
    }

    /// The stamp is on more than one page: only then can its pages stand at different places, and only then
    /// is the switch shown.
    var offersOwnPlaces: Bool {
        switch pages.scope {
        case .onePage: return false
        case .allPages: return pages.pageCount > 1
        case .chosenPages: return (pages.chosenPages?.count ?? 0) > 1
        }
    }

    /// The switch is shown and off: the editor says that each page is moved by itself.
    var showsOwnPlaces: Bool { offersOwnPlaces && !samePlace }

    /// Page `index` shows the stamp.
    func shows(_ index: Int) -> Bool { pages.shows(index, primary: placement.page) }

    /// Where the stamp stands on page `index`, as that page's preview draws it.
    func place(on index: Int) -> PDFStampRect {
        guard let size = displayedSizes[index] else { return placement.place(on: index) }
        return placement.place(on: index, displayedSize: size)
    }

    /// The page whose place every page takes when they share one again: the page worked on last, or the
    /// first page of the list when that one is not in it.
    var pageWorkedOn: Int {
        if shows(placement.page) { return placement.page }
        return pages.chosenPages?.first ?? placement.page
    }

    /// The switch "Same place on every page". On: every page takes the place of the page worked on.
    /// Off: nothing moves, and from now on each page is moved by itself.
    mutating func setSamePlace(_ on: Bool) {
        guard on != samePlace else { return }
        if on { shareOnePlace() } else { samePlace = false }
    }

    /// Another choice in "Pages". A stamp put on one page has one place, the one it has there; pages chosen
    /// again afterwards share it until the switch says otherwise.
    mutating func select(_ scope: StampPageChoice.Scope) {
        pages.select(scope, primary: placement.page)
        if scope == .onePage { shareOnePlace() }
    }

    /// The pointer went down on the preview of page `index` at (`u`, `v`), fractions of the page. A corner of
    /// the stamp within `reachU` and `reachV` is held, else the stamp's body. That page is the one worked on
    /// from now: it carries the signature and, with a list of pages, joins the list. A press beside the
    /// stamp brings the stamp there, centred on the pointer.
    mutating func press(page index: Int, u: Double, v: Double, reachU: Double, reachV: Double) {
        placement.page = index
        pages.focus(index)
        var rect = place(on: index)
        let held = rect
        // Corner order: top-left, top-right, bottom-left, bottom-right.
        let corner = (0..<4).first { candidate in
            let cornerU = held.x + (candidate % 2 == 1 ? held.width : 0)
            let cornerV = held.y + (candidate >= 2 ? held.height : 0)
            return abs(u - cornerU) <= reachU && abs(v - cornerV) <= reachV
        }
        if corner == nil {
            let beside = u < rect.x || u > rect.x + rect.width || v < rect.y || v > rect.y + rect.height
            if beside { rect = rect.moved(toX: u - rect.width / 2, y: v - rect.height / 2) }
        }
        put(rect, on: index)
        grip = Grip(page: index, corner: corner, start: rect)
    }

    /// The pointer moved by (`du`, `dv`), fractions of the page, since it went down on page `index`: the
    /// stamp follows, or the corner that is held does.
    mutating func drag(page index: Int, du: Double, dv: Double) {
        guard let grip, grip.page == index else { return }
        let rect: PDFStampRect
        if let corner = grip.corner {
            rect = grip.start.resized(corner: corner, dx: du, dy: dv)
        } else {
            rect = grip.start.moved(toX: grip.start.x + du, y: grip.start.y + dv)
        }
        put(rect, on: index)
    }

    /// "+" and "−" on the preview of page `index`: the stamp grows or shrinks from its bottom-right corner
    /// by `delta` of the page's width. With one place for every page any preview resizes it. With places of
    /// their own the page must show the stamp: its stamp alone changes, and it is the page worked on.
    /// False when there was nothing to resize.
    mutating func resize(page index: Int, by delta: Double) -> Bool {
        guard samePlace || shows(index) else { return false }
        if !samePlace { placement.page = index }
        put(place(on: index).resized(corner: 3, dx: delta, dy: 0), on: index)
        return true
    }

    /// The placement to save: the chosen pages, each at its place.
    var saved: PDFStampPlacement { pages.applied(to: placement) }

    /// Puts the stamp of page `index` at `rect`: every page's while they share one place, else that page's
    /// alone. A stamp that did not move gets no place of its own.
    private mutating func put(_ rect: PDFStampRect, on index: Int) {
        if samePlace {
            placement.place = rect
        } else if rect != place(on: index) {
            placement = placement.placing(rect, on: index)
        }
    }

    private mutating func shareOnePlace() {
        placement = placement.sharingPlace(of: pageWorkedOn)
        samePlace = true
    }
}
