import Foundation

/// How one NFC sheet serves a batch of documents.
///
/// A new sheet per document failed on the second document: the system refuses a sheet for a few seconds
/// after the previous one closed, and the card, still against the phone, is not found again reliably. So the
/// sheet stays up and the card stays connected until the last document has its signature. The system closes
/// a sheet after 60 seconds; a long batch asks for the card again before that, after a pause.
struct NFCBatchPlan: Sendable, Equatable {
    enum Connection: Equatable {
        /// No sheet is up. Wait this long first: the system may still be closing the previous one.
        case open(after: TimeInterval)
        /// The card of the previous document is still connected and there is time for another one.
        case reuse
        /// The sheet is too old for another document: close it, wait, and ask for the card again.
        case reopen(after: TimeInterval)
    }

    /// The system's limit for one sheet.
    static let sheetLimit: TimeInterval = 60
    /// No document starts later than this into a sheet: authentication, the PIN, the signature and its
    /// timestamp need the rest.
    static let startLimit: TimeInterval = 35
    /// From the moment a sheet closed until the system accepts the next one.
    static let pause: TimeInterval = 3

    let total: Int
    private(set) var signed = 0

    init(total: Int) { self.total = max(total, 1) }

    /// One-based number of the document being signed.
    var current: Int { min(signed + 1, total) }
    /// The card can be released as soon as this document has its signature.
    var isLastDocument: Bool { signed + 1 >= total }

    mutating func documentSigned() { signed = min(signed + 1, total) }

    static func wait(sinceLastSheetClosed elapsed: TimeInterval?) -> TimeInterval {
        guard let elapsed, elapsed >= 0 else { return 0 }
        return max(0, pause - elapsed)
    }

    /// `sheetAge`: seconds since the sheet in use was shown, nil when none is up or its card is gone.
    func connection(sheetAge: TimeInterval?, sinceLastSheetClosed: TimeInterval?) -> Connection {
        guard let sheetAge else { return .open(after: Self.wait(sinceLastSheetClosed: sinceLastSheetClosed)) }
        return sheetAge < Self.startLimit ? .reuse : .reopen(after: Self.pause)
    }
}
