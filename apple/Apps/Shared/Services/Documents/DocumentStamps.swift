import Foundation
import MoldSignKit

/// One stamp for every PDF of a batch, whichever place offers it: a file's stamp editor ("apply to all") or the
/// batch menu of a narrow screen. Both used to copy the stamp on their own, and only one of them looked at how
/// many pages the other documents have: pages 5–7 chosen on a long document were shown, and refused, on a
/// document of two pages.
enum DocumentBatchStamp {
    /// `stamp` was placed on the document `source`, which keeps it as it is, bound to its bytes. Every other
    /// document gets it without that binding and on the pages it has (`PDFStampPlacement.fitted`): pages it lacks
    /// are left out, and a stamp left without a page goes to the last one. `pageCount` answers nil for a file that
    /// cannot be read now; its stamp keeps the pages chosen and signing says what is wrong with the file.
    /// No stamp (`nil`) is no stamp for every document.
    static func stamps<ID: Equatable>(_ stamp: PDFStampPlacement?, placedOn source: ID, documents: [(id: ID, url: URL)],
                                      pageCount: (URL) -> Int? = DocumentBatchStamp.pageCount) -> [PDFStampPlacement?] {
        documents.map { document in
            guard let stamp else { return nil }
            if document.id == source { return stamp }
            guard !stamp.isHandwritten else { return nil }
            guard let count = pageCount(document.url) else {
                var unbound = stamp
                unbound.documentSHA256 = nil
                return unbound
            }
            return stamp.fitted(pageCount: count)
        }
    }

    /// The number of pages of a PDF, also one picked from Files or handed over by another app, which is readable
    /// only inside its security scope. Nil when the file cannot be read or is not a PDF a stamp can go on.
    static func pageCount(_ url: URL) -> Int? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return PDFStampDocument.pageSizes(data)?.count
    }
}

/// What the stamp editor does to a placement while a person works on it: where the stamp stands on each page
/// and what Save hands over. The view draws and reports gestures; the decisions are here.
struct StampEditing: Equatable {
    var placement: PDFStampPlacement
    /// Each page has a place of its own: a move changes the page worked on and no other.
    /// Off, the pages have no places of their own.
    private(set) var ownPlaces: Bool

    init(_ placement: PDFStampPlacement = PDFStampPlacement()) {
        self.placement = placement
        ownPlaces = !placement.pagePlaces.isEmpty
    }

    /// Where the stamp is drawn on `page`.
    func place(on page: Int) -> PDFStampRect { placement.place(on: page) }

    /// Puts the stamp of `page` at `rect`: that page alone when pages have their own places, else every page.
    mutating func set(_ rect: PDFStampRect, on page: Int) {
        if ownPlaces { placement = placement.placing(rect, on: page) } else { placement.place = rect }
    }

    /// "Same place on every page". Turned on, every page takes the place of the page in view; turned off,
    /// the pages stay where they are until one is moved.
    mutating func setSamePlace(_ same: Bool, pageInView: Int) {
        ownPlaces = !same
        if same { placement = placement.sharingPlace(of: pageInView) }
    }

    /// The stamp goes on one page: it has one place, the one it has on that page, and pages chosen again
    /// afterwards share it until the switch says otherwise.
    mutating func keepOnePage() { setSamePlace(true, pageInView: placement.page) }

    /// The page whose place every page takes when they share one again: the page worked on, or the first
    /// page of the list when that one is not in it. `listed`: as for `stampsSeveralPages`. The Mac editor
    /// names this page under the switch, because the page worked on last can be out of sight.
    func pageWorkedOn(listed: [Int]?) -> Int {
        guard !placement.allPages, let listed, !listed.contains(placement.page) else { return placement.page }
        return listed.first ?? placement.page
    }

    /// Whether the stamp is on more than one page, so that the switch has something to decide.
    /// `listed`: the pages of the list, nil when the stamp is on one page or on all of them.
    func stampsSeveralPages(listed: [Int]?, pageCount: Int) -> Bool {
        if placement.allPages { return pageCount > 1 }
        return Set(listed ?? []).count > 1
    }

    /// What Save hands over: the pages of the list, the one page, or all pages, each where it stands.
    func saved(listed: [Int]?) -> PDFStampPlacement {
        var stamp = placement
        stamp.otherPages = []
        if stamp.allPages { return stamp }
        return stamp.selecting(pages: listed ?? [stamp.page], preferred: stamp.page)
    }
}

/// Import only the selected file. A document from Files may be accessible only inside its security scope.
enum StampPictureImport {
    static func picture(at url: URL, svg: Bool) -> PDFStampEmblem? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = svg ? 512 * 1024 : PDFStampEmblem.maximumRasterBytes
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, (1...limit).contains(size),
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: limit + 1), data.count == size else { return nil }
        if svg { return PDFStampEmblem.canUse(svg: data) ? .svg(data) : nil }
        return PDFStampEmblem.normalizedRaster(data).map(PDFStampEmblem.raster)
    }
}

/// The last choices for the signature's reason and the stamp's look, in a preferences store. Preferences, not
/// secrets. The app reads and writes them through `StampPreferences`, which gives this its own store.
struct StampLookStore {
    let defaults: UserDefaults

    private static let reasonKey = "signatureReason"
    private static let emblemKey = "stampEmblem"
    private static let emblemFileKey = "stampEmblemSVG"
    private static let rasterKey = "stampEmblemPNG"
    private static let hidesAppLineKey = "stampHidesAppLine"

    /// Written into every PDF signature made in the app, with or without a stamp.
    var reason: PDFSignatureReason {
        get { PDFSignatureReason(storedValue: defaults.string(forKey: Self.reasonKey)) }
        nonmutating set { defaults.set(newValue.storedValue, forKey: Self.reasonKey) }
    }

    /// The SVG file chosen last, kept so that the choice survives the next stamp.
    var pictureFile: Data? { defaults.data(forKey: Self.emblemFileKey) }

    /// Keep one custom image available even when temporarily using another style.
    var customPicture: PDFStampEmblem? {
        if let png = defaults.data(forKey: Self.rasterKey) { return .raster(png) }
        return pictureFile.map(PDFStampEmblem.svg)
    }

    func removeCustomPicture() {
        if let customPicture, emblem == customPicture { emblem = .coatOfArms }
        defaults.removeObject(forKey: Self.rasterKey)
        defaults.removeObject(forKey: Self.emblemFileKey)
    }

    var emblem: PDFStampEmblem {
        get {
            switch defaults.string(forKey: Self.emblemKey) {
            case "none": return .none
            case "svg", "raster": return customPicture ?? .coatOfArms
            default: return .coatOfArms
            }
        }
        nonmutating set {
            switch newValue {
            case .coatOfArms: defaults.set("coat-of-arms", forKey: Self.emblemKey)
            case .none: defaults.set("none", forKey: Self.emblemKey)
            case .svg(let data):
                defaults.set(data, forKey: Self.emblemFileKey)
                defaults.removeObject(forKey: Self.rasterKey)
                defaults.set("svg", forKey: Self.emblemKey)
            case .raster(let png):
                defaults.set(png, forKey: Self.rasterKey)
                defaults.removeObject(forKey: Self.emblemFileKey)
                defaults.set("raster", forKey: Self.emblemKey)
            }
        }
    }

    /// The line "Signed with eSemnBun" at the bottom of the stamp.
    var showsAppName: Bool {
        get { !defaults.bool(forKey: Self.hidesAppLineKey) }
        nonmutating set { defaults.set(!newValue, forKey: Self.hidesAppLineKey) }
    }

    /// A new stamp made in the app starts from the last choices.
    func apply(to placement: inout PDFStampPlacement) {
        placement.reason = reason
        placement.emblem = emblem
        placement.showsAppName = showsAppName
    }

    /// The stamp a website's request starts with: the picture and the app's line chosen last, and no reason of
    /// its own. The reason of such a signature is the standard one unless the person picks another in the
    /// editor (spec/pdf/visible-signature.md); the reason kept for the app's own documents, which can be the
    /// person's own words, is neither shown for the request nor written into its signature. Starting from an
    /// empty stamp instead would put the coat of arms and the app's line back as the last choices on Apply.
    var requestStamp: PDFStampPlacement {
        var stamp = PDFStampPlacement()
        stamp.emblem = emblem
        stamp.showsAppName = showsAppName
        stamp.reason = nil
        return stamp
    }

    /// The choices a saved stamp leaves for the next one. A stamp without a reason of its own keeps the last one.
    func remember(_ placement: PDFStampPlacement) {
        guard !placement.isHandwritten else { return }
        if let chosen = placement.reason { reason = chosen }
        emblem = placement.emblem
        showsAppName = placement.showsAppName
    }
}
