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
