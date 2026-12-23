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

/// The last choices for the signature's reason and the stamp's look, in a preferences store. Preferences, not
/// secrets. The app reads and writes them through `StampPreferences`, which gives this its own store.
struct StampLookStore {
    let defaults: UserDefaults

    private static let reasonKey = "signatureReason"
    private static let emblemKey = "stampEmblem"
    private static let emblemFileKey = "stampEmblemSVG"
    private static let hidesAppLineKey = "stampHidesAppLine"

    /// Written into every PDF signature made in the app, with or without a stamp.
    var reason: PDFSignatureReason {
        get { PDFSignatureReason(storedValue: defaults.string(forKey: Self.reasonKey)) }
        nonmutating set { defaults.set(newValue.storedValue, forKey: Self.reasonKey) }
    }

    /// The SVG file chosen last, kept so that the choice survives the next stamp.
    var pictureFile: Data? { defaults.data(forKey: Self.emblemFileKey) }

    var emblem: PDFStampEmblem {
        get {
            switch defaults.string(forKey: Self.emblemKey) {
            case "none": return .none
            case "svg": return pictureFile.map { .svg($0) } ?? .coatOfArms
            default: return .coatOfArms
            }
        }
        nonmutating set {
            switch newValue {
            case .coatOfArms: defaults.set("coat-of-arms", forKey: Self.emblemKey)
            case .none: defaults.set("none", forKey: Self.emblemKey)
            case .svg(let data):
                defaults.set("svg", forKey: Self.emblemKey)
                defaults.set(data, forKey: Self.emblemFileKey)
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
        if let chosen = placement.reason { reason = chosen }
        emblem = placement.emblem
        showsAppName = placement.showsAppName
    }
}
