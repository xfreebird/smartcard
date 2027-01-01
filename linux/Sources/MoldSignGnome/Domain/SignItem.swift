import Foundation
import MoldSignKit

struct SignItem: Equatable {
    let id = UUID()
    let url: URL
    var format: SignFormat
    var stamp: PDFStampPlacement?
    /// The card (certificate SHA-1) a handwritten-signature stamp was read from. Such a stamp belongs to that
    /// card only: it is dropped when another card is about to sign.
    var handwritingCard: String?
    /// The country of the card that signs this document, as far as it is known: the stamp editor shows
    /// what that card's stamp can show (a Romanian card's has no Moldovan coat of arms).
    var signerCountry: CardCountry = .moldova
    /// App-approved local transactions preview the same immutable bytes later signed.
    var previewPDF: Data?
    var startsWithStamp = true
    /// The reason written into a PDF signature. A batch takes it from Preferences when it starts; a stamp
    /// that names its own reason overrides it.
    var reason: PDFSignatureReason = .standard
    var error: String?

    /// `country`: the card the Sign page shows when the file is added. It decides the format a file starts with.
    init(url: URL, country: CardCountry = .moldova) {
        self.url = url
        format = .automatic(for: url, country: country)
    }

    var sizeText: String {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value else {
            return ""
        }
        return Format.bytes(size)
    }
}
