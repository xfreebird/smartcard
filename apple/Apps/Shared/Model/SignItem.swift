import SwiftUI
import MoldSignKit

struct SignItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var format: SignFormat
    var stamp: PDFStampPlacement?
    var signingError: String?
    /// `signingError` is about the missing timestamp.
    var needsInternet = false

    init(url: URL) {
        self.url = url
        format = .automatic(for: url)
    }

    var sizeText: String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return L10n.text(.ui_content_size_unknown)
        }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

extension Array where Element == SignItem {
    /// The stamp placed on `source` for every PDF of the list, each on the pages it has (`DocumentBatchStamp`).
    mutating func stampEveryPDF(_ stamp: PDFStampPlacement?, placedOn source: SignItem.ID) {
        let pdfs = indices.filter { self[$0].format.xades == nil }
        let stamps = DocumentBatchStamp.stamps(stamp, placedOn: source, documents: pdfs.map { (id: self[$0].id, url: self[$0].url) })
        for (index, stamp) in zip(pdfs, stamps) { self[index].stamp = stamp }
    }
}
