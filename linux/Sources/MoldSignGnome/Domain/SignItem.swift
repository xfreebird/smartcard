import Foundation
import MoldSignKit

struct SignItem: Equatable {
    let id = UUID()
    let url: URL
    var format: SignFormat
    var stamp: PDFStampPlacement?
    /// App-approved local transactions preview the same immutable bytes later signed.
    var previewPDF: Data?
    var startsWithStamp = true
    /// The reason written into a PDF signature. A batch takes it from Preferences when it starts; a stamp
    /// that names its own reason overrides it.
    var reason: PDFSignatureReason = .standard
    var error: String?

    init(url: URL) {
        self.url = url
        format = .automatic(for: url)
    }

    var sizeText: String {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value else {
            return ""
        }
        return Format.bytes(size)
    }
}
