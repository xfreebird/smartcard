import Foundation
import MoldSignKit

/// Keeps the SVG file chosen last for the stamp, so that the choice survives the next stamp.
protocol StampPictureStoring {
    func load() -> Data?
    func save(_ svg: Data)
}

/// The last choices for the signature's reason and the stamp's look. Preferences, not secrets.
struct StampLook: Equatable {
    /// Written into every PDF signature made in the app, with or without a stamp.
    var reason: PDFSignatureReason = .standard
    var emblem: PDFStampEmblem = .coatOfArms
    var showsAppName = true

    init() {}

    /// `picture` is the SVG file kept by `StampPictureStoring`. Without it "SVG file" falls back to the coat of arms.
    init(settings: AppSettings, picture: Data?) {
        reason = PDFSignatureReason(storedValue: settings.signatureReason)
        switch settings.stampPicture {
        case "none": emblem = .none
        case "svg": emblem = picture.map { .svg($0) } ?? .coatOfArms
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

/// An SVG file a person chooses as the stamp's picture.
enum StampPicture {
    static let sizeLimit = 512 * 1024

    /// The file's bytes when the stamp can draw it. The size is checked before the file is read into memory.
    static func usable(at url: URL) -> Data? {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
        guard let size, size <= sizeLimit, let data = try? Data(contentsOf: url), data.count <= sizeLimit,
              PDFStampEmblem.canUse(svg: data) else { return nil }
        return data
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
    func applied(to placement: PDFStampPlacement) -> PDFStampPlacement {
        var stamp = placement
        stamp.allPages = scope == .allPages
        stamp.otherPages = []
        if scope == .chosenPages, let pages = chosenPages {
            stamp = stamp.selecting(pages: pages, preferred: placement.page)
        }
        return stamp
    }

    /// A stamp made on one document, for another one with `pageCount` pages ("Apply to all queued PDFs").
    /// The rule is the core's, shared with the other apps (spec/pdf/visible-signature.md).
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
