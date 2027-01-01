import Foundation

/// Closed, trusted stamp wording shared by the PDF output and native previews.
/// Unsupported locales use Romanian, matching the application's default language.
public enum PDFStampLanguage: String, Sendable, CaseIterable {
    case ro, en, ru

    public init(localeIdentifier: String) {
        self = Self(rawValue: String(localeIdentifier.lowercased().prefix(2))) ?? .ro
    }
    public static var current: Self { Self(localeIdentifier: Locale.current.identifier) }

    /// The stamp's lines, top to bottom. The last one names the app and is left out when `showsAppName` is false.
    public func lines(holder: String, date: Date, reason: String = PDFSignatureReason.standardText,
                      showsAppName: Bool = true, country: CardCountry = .moldova) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // Named, because a formatter on Linux otherwise takes ICU's guess of the zone: for a computer set to
        // Chisinau that is Istanbul, and the stamp showed winter time an hour ahead, as GMT+3.
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy.MM.dd HH:mm:ss z"
        let timestamp = formatter.string(from: date)
        let lines: [String]
        switch self {
        case .ro:
            lines = ["Semnat digital de \(holder)", "Data: \(timestamp)", "Motiv: \(reason)", "Locație: Moldova", "MOLDOVA EUROPEANĂ", "Semnat cu eSemnBun"]
        case .en:
            lines = ["Digitally signed by \(holder)", "Date: \(timestamp)", "Reason: \(reason)", "Location: Moldova", "EUROPEAN MOLDOVA", "Signed with eSemnBun"]
        case .ru:
            lines = ["Подписано электронной подписью: \(holder)", "Дата: \(timestamp)", "Причина: \(reason)", "Место: Молдова", "ЕВРОПЕЙСКАЯ МОЛДОВА", "Подписано с eSemnBun"]
        }
        let selected = country == .romania ? Array(lines.prefix(3)) + [lines[5]] : lines
        return showsAppName ? selected : Array(selected.dropLast())
    }
}

/// Why the document is signed: written to the signature (/Reason) and shown on the stamp.
/// `standard` is the text every signature had before; the other presets are the ones the owner asked for.
public enum PDFSignatureReason: Sendable, Equatable {
    case standard
    case approved
    case endorsed
    case custom(String)

    public static let standardText = "MoldSign Signature"
    public static let presets: [PDFSignatureReason] = [.standard, .approved, .endorsed]
    public static let maximumLength = 80

    public func forCountry(_ country: CardCountry, language: PDFStampLanguage) -> PDFSignatureReason {
        guard country == .romania, self == .standard else { return self }
        switch language {
        case .ro: return .custom("Semnătură electronică")
        case .en: return .custom("Electronic signature")
        case .ru: return .custom("Электронная подпись")
        }
    }

    /// The text in the stamp's language. An empty custom reason is the standard one.
    public func text(_ language: PDFStampLanguage) -> String {
        switch self {
        case .standard:
            return Self.standardText
        case .approved:
            switch language { case .ro: return "Aprobat"; case .en: return "Approved"; case .ru: return "Утверждено" }
        case .endorsed:
            switch language { case .ro: return "Avizat"; case .en: return "Endorsed"; case .ru: return "Согласовано" }
        case .custom(let text):
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? Self.standardText : String(line.prefix(Self.maximumLength))
        }
    }

    /// For preferences: "standard", "approved", "endorsed" or "custom:<text>".
    public var storedValue: String {
        switch self {
        case .standard: return "standard"
        case .approved: return "approved"
        case .endorsed: return "endorsed"
        case .custom(let text): return "custom:" + text
        }
    }

    public init(storedValue: String?) {
        switch storedValue {
        case "approved"?: self = .approved
        case "endorsed"?: self = .endorsed
        case let value? where value.hasPrefix("custom:"): self = .custom(String(value.dropFirst(7)))
        default: self = .standard
        }
    }
}

/// The picture on the right side of the stamp.
public enum PDFStampEmblem: Sendable, Equatable {
    /// The coat of arms of the Republic of Moldova.
    case coatOfArms
    case none
    /// An SVG file chosen by the user (plain shapes and paths; see `SVGEmblem`).
    case svg(Data)
    #if os(Linux) || (canImport(ImageIO) && canImport(CoreGraphics))
    /// A PNG or JPEG logo. Use normalizedRaster(_:) before saving it in preferences.
    case raster(Data)
    #endif
}

/// Pages chosen as text, the way a print dialog takes them: "1, 3, 5-7". Page numbers start at 1 here and
/// at 0 in `PDFStampPlacement`.
public enum PDFStampPages {
    /// Sorted, without repeats; nil when the text names no page, a page outside the document or is not a list.
    public static func parse(_ text: String, pageCount: Int) -> [Int]? {
        var pages = Set<Int>()
        let parts = text.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty, pageCount > 0 else { return nil }
        for part in parts {
            let bounds = part.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == "–" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...2).contains(bounds.count), let first = Int(bounds[0]), let last = Int(bounds[bounds.count - 1]),
                  bounds.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  first >= 1, last >= first, last <= pageCount else { return nil }
            for page in first...last { pages.insert(page - 1) }
        }
        return pages.sorted()
    }

    public static func text(_ pages: [Int]) -> String {
        var parts: [String] = []
        var start: Int?
        var previous = 0
        for page in Set(pages).sorted() {
            if let first = start, page == previous + 1 { previous = page; _ = first; continue }
            if let first = start { parts.append(first == previous ? "\(first + 1)" : "\(first + 1)-\(previous + 1)") }
            start = page
            previous = page
        }
        if let first = start { parts.append(first == previous ? "\(first + 1)" : "\(first + 1)-\(previous + 1)") }
        return parts.joined(separator: ", ")
    }
}

/// Where a stamp stands on a page: fractions of the displayed CropBox, measured from its top-left.
public struct PDFStampRect: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    /// Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions.
    public func resized(corner: Int, dx: Double, dy: Double) -> Self {
        guard (0..<4).contains(corner), dx.isFinite, dy.isFinite, width > 0, height > 0 else { return self }
        let right = corner % 2 == 1, bottom = corner >= 2, ratio = height / width
        let horizontal = (right ? dx : -dx), vertical = (bottom ? dy : -dy) / ratio
        let delta = abs(horizontal) >= abs(vertical) ? horizontal : vertical
        let limit = min(right ? 1-x : x+width, (bottom ? 1-y : y+height) / ratio)
        let w = min(limit, max(min(0.1, limit), width + delta)), h = w * ratio
        var copy = self
        copy.x = right ? x : x+width-w; copy.y = bottom ? y : y+height-h
        copy.width = w; copy.height = h
        return copy
    }
    /// The same size with its top-left corner at (`x`, `y`), kept inside the page.
    public func moved(toX x: Double, y: Double) -> Self {
        guard x.isFinite, y.isFinite else { return self }
        var copy = self
        copy.x = min(max(0, x), max(0, 1 - width)); copy.y = min(max(0, y), max(0, 1 - height))
        return copy
    }
    var fitsThePage: Bool {
        guard [x, y, width, height].allSatisfy(\.isFinite), x >= 0, y >= 0, width > 0, height > 0 else { return false }
        return x + width <= 1.000001 && y + height <= 1.000001
    }
}

/// Coordinates are fractions of the displayed CropBox, measured from its top-left.
/// The selection belongs to one input document; pages are zero-based. Nil means invisible signing.
/// `page` carries the signature field. `allPages`, or else `otherPages`, name the pages that show a copy.
/// The copies stand where the field's stamp stands (`x`, `y`, `width`, `height`), except on the pages that
/// `pagePlaces` gives a place of their own.
public struct PDFStampPlacement: Sendable, Equatable {
    /// Chip handwriting is a document-only appearance. It never enters the saved picture preferences.
    struct Handwriting: Equatable, Sendable {
        let image: Data
        let certificateSHA256: Data
        let holder: String
    }
    var handwriting: Handwriting?
    public var isHandwritten: Bool { handwriting != nil }
    public var handwrittenHolder: String? { handwriting?.holder }
    public var handwritingPreviewKey: Int? { handwriting?.image.hashValue }
    public var country: CardCountry = .moldova
    public var language: PDFStampLanguage
    public var documentSHA256: String?
    public var page: Int
    public var allPages: Bool
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Interactive editors size the artwork by width. Explicit rectangles from callers
    /// that supply both dimensions retain the exact dimensions they requested.
    public var preservesArtworkAspectRatio = false
    public var otherPages: [Int] = []
    /// Nil: the reason the signing call was given.
    public var reason: PDFSignatureReason?
    public var emblem: PDFStampEmblem = .coatOfArms
    /// The line "Signed with eSemnBun" at the bottom of the stamp.
    public var showsAppName = true
    /// Pages whose stamp stands somewhere else than the shared place (zero-based page: its own place).
    /// Empty: the same place on every stamped page.
    public var pagePlaces: [Int: PDFStampRect] = [:]
    public init(page: Int = 0, allPages: Bool = false, x: Double = 0.06, y: Double = 0.72,
                width: Double = 0.40, height: Double = 0.113, language: PDFStampLanguage = .current,
                otherPages: [Int] = [], reason: PDFSignatureReason? = nil, emblem: PDFStampEmblem = .coatOfArms,
                showsAppName: Bool = true, pagePlaces: [Int: PDFStampRect] = [:]) {
        self.language = language
        self.page = page; self.allPages = allPages; self.x = x; self.y = y
        self.width = width; self.height = height
        self.otherPages = otherPages; self.reason = reason; self.emblem = emblem; self.showsAppName = showsAppName
        self.pagePlaces = pagePlaces
    }
    /// The place shared by every page that has none of its own.
    public var place: PDFStampRect {
        get { PDFStampRect(x: x, y: y, width: width, height: height) }
        set { x = newValue.x; y = newValue.y; width = newValue.width; height = newValue.height }
    }
    /// Where the stamp stands on `page`.
    public func place(on page: Int) -> PDFStampRect { pagePlaces[page] ?? place }
    /// Resolve the shared or page-specific place in the rotated CropBox. A page-relative
    /// height cannot be transferred between pages whose aspect ratios differ.
    public func place(on page: Int, displayedSize: (width: Double, height: Double)) -> PDFStampRect {
        var rect = place(on: page)
        guard preservesArtworkAspectRatio, rect.fitsThePage,
              displayedSize.width > 0, displayedSize.height > 0 else { return rect }
        let height = PDFStampDocument.height(forWidth: rect.width, page: displayedSize)
        guard height.isFinite, height > 0 else { return rect }
        // Keep the selected width, even near an edge. Shrink only if the artwork
        // would be taller than the entire page, then move it just far enough to fit.
        if height > 1 { rect.width /= height }
        rect.height = min(1, height)
        return rect.moved(toX: rect.x, y: rect.y)
    }

    /// The stamp of `page` put at `rect`. Every other page keeps its place.
    public func placing(_ rect: PDFStampRect, on page: Int) -> Self {
        var copy = self
        copy.pagePlaces[page] = rect
        return copy
    }
    /// One place for every page again: the one `page` has now.
    public func sharingPlace(of page: Int) -> Self {
        var copy = self
        copy.place = place(on: page)
        copy.pagePlaces = [:]
        return copy
    }
    /// Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions.
    /// Resizes the shared place; `PDFStampRect.resized` does the same for a page's own.
    public func resized(corner: Int, dx: Double, dy: Double) -> Self {
        var copy = self
        copy.place = place.resized(corner: corner, dx: dx, dy: dy)
        return copy
    }
    /// The pages that show the stamp, `page` first.
    public func stampedPages(pageCount: Int) -> [Int] {
        let others = allPages ? Array(0..<max(pageCount, 0)) : otherPages
        return [page] + Set(others).subtracting([page]).sorted()
    }
    /// Chooses `pages` (zero-based). The field goes to `preferred` when it is among them, else to the first.
    /// A page that is not chosen loses its own place, and a stamp on one page has one place: that page's.
    public func selecting(pages: [Int], preferred: Int? = nil) -> Self {
        let chosen = Set(pages.filter { $0 >= 0 }).sorted()
        guard let first = chosen.first else { return self }
        var copy = self
        copy.allPages = false
        copy.page = preferred.flatMap { chosen.contains($0) ? $0 : nil } ?? first
        copy.otherPages = chosen.filter { $0 != copy.page }
        copy.pagePlaces = pagePlaces.filter { chosen.contains($0.key) }
        return chosen.count == 1 ? copy.sharingPlace(of: copy.page) : copy
    }
    /// A stamp made on one document, for another one with `pageCount` pages (the same stamp on every queued
    /// file): pages the other document does not have are left out, and a stamp left without a page goes to
    /// its last. The result is not bound to the bytes of the document the stamp was made on.
    /// Pages keep their own places; the places of pages the other document does not have go with them, and
    /// a stamp moved to the last page stands where it stood on the page it was made on.
    public func fitted(pageCount: Int) -> Self {
        var copy = self
        copy.documentSHA256 = nil
        guard pageCount > 0 else { return copy }
        if allPages {
            copy.page = min(max(page, 0), pageCount - 1)
            copy.pagePlaces = pagePlaces.filter { $0.key >= 0 && $0.key < pageCount }
            return copy
        }
        let pages = stampedPages(pageCount: pageCount).filter { $0 >= 0 && $0 < pageCount }
        guard !pages.isEmpty else {
            copy = copy.sharingPlace(of: page)
            copy.page = pageCount - 1
            copy.otherPages = []
            return copy
        }
        return copy.selecting(pages: pages, preferred: page)
    }
    public func bound(to document: Data) -> Self {
        var copy = self; copy.documentSHA256 = document.sha256().hexString; return copy
    }
    func validate(document: Data) throws {
        if let documentSHA256, documentSHA256 != document.sha256().hexString {
            throw CardError.signFailed("The PDF changed after stamp placement. Open the preview again")
        }
    }
    func validate() throws {
        guard page >= 0, otherPages.allSatisfy({ $0 >= 0 }), place.fitsThePage,
              pagePlaces.allSatisfy({ $0.key >= 0 && $0.value.fitsThePage }) else {
            throw CardError.signFailed("The signature stamp must fit inside the page")
        }
    }
}

extension PDFStampPlacement {
    /// The stamp alone as a one-page PDF (240 × 96 points), for an editor's preview: the reason, the
    /// picture and the lines exactly as a signed document shows them.
    public func preview(holder: String, date: Date = Date()) throws -> Data {
        try StampPDF.preview(placement: self, holder: holder, date: date)
    }
}

public enum PDFStampDecision: Sendable {
    case cancel
    case proceed(PDFStampPlacement?)
}

/// Page geometry and the stamp's objects, read through `PDFStructure`: pages kept in object streams,
/// inherited boxes and indirect arrays are all supported. Encryption, rotations that are not a multiple
/// of 90 degrees and user units fail closed.
enum StampPDF {
    struct Page {
        let number: Int
        let dict: PDFDict
        let box: [Double]
        let rotation: Int
        var displayedSize: (width: Double, height: Double) {
            let w = box[2] - box[0], h = box[3] - box[1]
            return rotation % 180 == 0 ? (w, h) : (h, w)
        }
    }

    static func pages(_ document: PDFStructure, catalog: PDFDict) throws -> [Page] {
        guard !document.isEncrypted, case .ref(let root, _)? = catalog["/Pages"] else { throw fail() }
        var visited = Set<Int>()
        var result: [Page] = []
        func rectangle(_ value: PDFValue?) throws -> [Double] {
            guard let items = try document.resolve(value)?.arrayValue, items.count == 4 else { throw fail() }
            let numbers = try items.compactMap { try document.resolve($0)?.doubleValue }
            guard numbers.count == 4, numbers.allSatisfy(\.isFinite) else { throw fail() }
            // Some writers give the corners in another order.
            let box = [min(numbers[0], numbers[2]), min(numbers[1], numbers[3]), max(numbers[0], numbers[2]), max(numbers[1], numbers[3])]
            guard box[2] > box[0], box[3] > box[1] else { throw fail() }
            return box
        }
        func walk(_ number: Int, _ inherited: [String: PDFValue], _ depth: Int) throws {
            guard depth < 100, visited.insert(number).inserted, result.count < 100_000,
                  let dict = try document.object(number).dictValue else { throw fail() }
            var properties = inherited
            for key in ["/MediaBox", "/CropBox", "/Rotate", "/UserUnit"] {
                if let value = dict[key] { properties[key] = value }
            }
            let type = dict["/Type"]?.nameValue
            if type == "/Pages" || (type == nil && dict["/Kids"] != nil) {
                guard let kids = try document.resolve(dict["/Kids"])?.arrayValue else { throw fail() }
                for kid in kids {
                    guard case .ref(let child, _) = kid else { throw fail() }
                    try walk(child, properties, depth + 1)
                }
                return
            }
            guard type == "/Page" || type == nil, let box = properties["/CropBox"] ?? properties["/MediaBox"] else { throw fail() }
            var numbers = try rectangle(box)
            if let media = properties["/MediaBox"] {
                let bounds = try rectangle(media)
                numbers = [max(numbers[0], bounds[0]), max(numbers[1], bounds[1]), min(numbers[2], bounds[2]), min(numbers[3], bounds[3])]
            }
            let rotation = try document.resolve(properties["/Rotate"]).map { $0.intValue ?? -1 } ?? 0
            let unit = try document.resolve(properties["/UserUnit"]).map { $0.doubleValue ?? 0 } ?? 1
            guard numbers[2] > numbers[0], numbers[3] > numbers[1], rotation % 90 == 0, unit == 1 else { throw fail() }
            result.append(Page(number: number, dict: dict, box: numbers, rotation: (rotation % 360 + 360) % 360))
        }
        try walk(root, [:], 0)
        guard !result.isEmpty else { throw fail() }
        return result
    }

    /// Number of pages, or nil when the document cannot be stamped.
    static func pageCount(_ data: Data) -> Int? {
        guard let document = try? PDFStructure(data), let catalog = try? document.catalog() else { return nil }
        return (try? pages(document, catalog: catalog))?.count
    }

    static func canApply(_ placement: PDFStampPlacement, to data: Data) -> Bool {
        guard let count = pageCount(data) else { return false }
        return placement.stampedPages(pageCount: count).allSatisfy { (0..<count).contains($0) }
    }

    /// A placement kept for a batch of documents, for another document of it; nil when the person must be
    /// asked again. A stamp on all pages fits any document: the copy keeps the field on its page when the
    /// document has that page, else moves it to the last one, and leaves out the places of pages the
    /// document does not have. A stamp on chosen pages is reused only for a document that has them all.
    /// The placement given is not changed, so a longer document after a shorter one has every place again.
    static func reusable(_ placement: PDFStampPlacement, for data: Data) -> PDFStampPlacement? {
        guard !placement.isHandwritten, let count = pageCount(data) else { return nil }
        var candidate = placement
        if placement.allPages, placement.page >= 0, count > 0 { candidate = placement.fitted(pageCount: count) }
        guard candidate.stampedPages(pageCount: count).allSatisfy({ (0..<count).contains($0) }) else { return nil }
        return candidate
    }

    static func fail() -> CardError { .signFailed("This PDF cannot be stamped safely (unsupported page structure)") }

    static func resource(_ name: String, _ ext: String) throws -> Data {
        #if os(Linux)
        for folder in [Bundle.main.bundleURL.appendingPathComponent("PDFStamp"),
                       Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("share/moldsign/PDFStamp"),
                       URL(fileURLWithPath: "/usr/share/moldsign/PDFStamp"),
                       URL(fileURLWithPath: "/app/share/moldsign/PDFStamp"),
                       Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("share/moldsign-cli/PDFStamp"),
                       URL(fileURLWithPath: "/usr/share/moldsign-cli/PDFStamp")] {
            let url = folder.appendingPathComponent(name).appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: url.path) { return try Data(contentsOf: url) }
        }
        #endif
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "PDFStamp") else {
            throw CardError.signFailed("The signature font is missing")
        }
        return try Data(contentsOf: url)
    }

    static func num(_ n: Double) -> String { String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), n) }

    static func stream(_ data: Data, extra: String = "", filter: String = "/ASCIIHexDecode") -> String {
        let hex = data.hexString + ">"
        return "<< /Length \(hex.utf8.count) /Filter \(filter) \(extra) >>\nstream\n\(hex)\nendstream"
    }

    /// The stamp is drawn in a box of 240 x 96 units. With an emblem the text keeps to the left of it.
    static let emblemArea = (x: 174.0, y: 12.0, width: 64.0, height: 82.0)

    /// PDF forms have their own coordinate space. Image XObjects paint a unit square.
    private static func drawEmblem(width: Double, height: Double, unitSquare: Bool) -> String {
        let area = emblemArea
        let scale = min(area.width / width, area.height / height)
        let x = area.x + (area.width - width * scale) / 2, y = area.y + (area.height - height * scale) / 2
        let sx = unitSquare ? width * scale : scale, sy = unitSquare ? height * scale : scale
        return "q \(num(sx)) 0 0 \(num(sy)) \(num(x)) \(num(y)) cm /E Do Q\n"
    }

    /// The stamp's drawing (240 × 96): its content stream, the resources it names, and the objects behind
    /// them (font, emblem). `allocate` hands out object numbers.
    static func artwork(placement: PDFStampPlacement, reason: String, holder: String, date: Date,
                        allocate: () throws -> Int) throws -> (content: String, resources: String, chunks: [(Int, String)]) {
        if let handwriting = placement.handwriting {
            guard placement.country == .romania, let image = RasterEmblem(handwriting.image) else {
                throw CardError.signFailed(PDFSigningFailure.emblem)
            }
            let object = try allocate()
            let scale = min(240 / Double(image.width), 96 / Double(image.height))
            let w = Double(image.width) * scale, h = Double(image.height) * scale
            let content = "q \(num(w)) 0 0 \(num(h)) \(num((240-w)/2)) \(num((96-h)/2)) cm /E Do Q"
            return (content, "/XObject << /E \(object) 0 R >>",
                    try image.objects(number: object, allocate: allocate, handwriting: true))
        }
        let emblem = try SVGEmblem.form(for: placement.emblem)
        let metrics = String(decoding: try resource("metrics", "txt"), as: UTF8.self).split(separator: "\n").reduce(into: [UInt32: (Int, Int)]()) { m, row in
            let v = row.split(separator: " ").compactMap { Int($0) }; if v.count == 3 { m[UInt32(v[0])] = (v[1], v[2]) }
        }
        let lines = placement.language.lines(holder: holder, date: date, reason: reason,
                                             showsAppName: placement.showsAppName, country: placement.country)
        // Widths in thousandths of a unit at size 1: the room each line has.
        let room = placement.emblem == .none ? (line: 228000.0, boxed: 164000.0, box: 174.0) : (line: 168000.0, boxed: 158000.0, box: 168.0)
        let romanian = placement.country == .romania
        var used: [Int: (UInt32, Int)] = [:]
        var content = romanian ? "q 0.08 0.21 0.44 rg 0 0 3 96 re f 0 g\n" :
            "q 0.65 G 0.5 w 0.5 10 \(num(room.box)) 21 re S 0 g\n"
        for (index, line) in lines.enumerated() {
            var hex = ""; var width = 0
            for scalar in line.unicodeScalars {
                guard let (gid, advance) = metrics[scalar.value] else { throw CardError.signFailed("The signature font cannot display a character in the signer name") }
                used[gid] = (scalar.value, advance); hex += String(format: "%04X", gid); width += advance
            }
            let size = min(index == 5 ? 7.0 : 13.0, (index == 4 ? room.boxed : room.line) / Double(max(width, 1)))
            let x = romanian ? 9 : (index == 4 ? 5 : 0)
            let y = romanian ? [75, 54, 33, 12][index] : [82, 67, 52, 37, 16, 2][index]
            content += "BT /F \(num(size)) Tf 1 0 0 1 \(x) \(y) Tm <\(hex)> Tj ET\n"
        }
        let base = try allocate()
        for _ in 0..<4 { _ = try allocate() }
        var resources = "/Font << /F \(base) 0 R >>"
        var chunks: [(Int, String)] = []
        if let emblem {
            let object = try allocate()
            content += drawEmblem(width: emblem.width, height: emblem.height, unitSquare: false)
            resources += " /XObject << /E \(object) 0 R >>"
            chunks.append((object, "<< /Type /XObject /Subtype /Form /BBox [0 0 \(num(emblem.width)) \(num(emblem.height))] /Length \(emblem.content.utf8.count) >>\nstream\n\(emblem.content)\nendstream"))
        }
        #if os(Linux) || (canImport(ImageIO) && canImport(CoreGraphics))
        if case .raster(let data) = placement.emblem {
            guard let image = RasterEmblem(data) else { throw CardError.signFailed(PDFSigningFailure.emblem) }
            let object = try allocate()
            content += drawEmblem(width: Double(image.width), height: Double(image.height), unitSquare: true)
            resources += " /XObject << /E \(object) 0 R >>"
            chunks += try image.objects(number: object, allocate: allocate)
        }
        #endif
        content += "Q"
        let mappings = used.sorted { $0.key < $1.key }.map { gid, value in
            let utf16 = String(UnicodeScalar(value.0)!).utf16.map { String(format: "%04X", $0) }.joined()
            return "<\(String(format: "%04X", gid))> <\(utf16)>"
        }
        let sections = stride(from: 0, to: mappings.count, by: 100).map { start in
            let group = mappings[start..<min(start+100, mappings.count)]
            return "\(group.count) beginbfchar\n" + group.joined(separator: "\n") + "\nendbfchar\n"
        }.joined()
        let cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /StampUnicode def /CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange\n" + sections + "endcmap CMapName currentdict /CMap defineresource pop end end"
        let font = try resource("LiberationSerif-Regular", "ttf")
        let widths = used.sorted { $0.key < $1.key }.map { "\($0.key) [\($0.value.1)]" }.joined(separator: " ")
        // Descendant and descriptor are direct dictionaries; only binary font/cmap streams need references.
        let descriptor = "<< /Type /FontDescriptor /FontName /LiberationSerif-Regular /Flags 34 /FontBBox [-1000 -1000 2000 2000] /ItalicAngle 0 /Ascent 891 /Descent -216 /CapHeight 655 /StemV 80 /FontFile2 \(base+1) 0 R >>"
        let descendant = "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /LiberationSerif-Regular /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /CIDToGIDMap /Identity /W [\(widths)] /FontDescriptor \(base+4) 0 R >>"
        chunks = [(base, "<< /Type /Font /Subtype /Type0 /BaseFont /LiberationSerif-Regular /Encoding /Identity-H /DescendantFonts [\(base+3) 0 R] /ToUnicode \(base+2) 0 R >>"),
                  (base+1, stream(font, extra: "/Length1 \(font.count)")), (base+2, stream(Data(cmap.utf8))),
                  (base+3, descendant), (base+4, descriptor)] + chunks
        return (content, resources, chunks)
    }

    /// The stamp alone as a one-page PDF of 240 × 96 points, drawn by the code that draws it in a signed
    /// document: what an editor shows while the person chooses the reason, the picture and the lines.
    public static func preview(placement: PDFStampPlacement, holder: String, date: Date = Date()) throws -> Data {
        var next = 5
        let reason = (placement.reason ?? .standard).forCountry(placement.country, language: placement.language)
            .text(placement.language)
        let art = try artwork(placement: placement, reason: reason, holder: holder, date: date,
                              allocate: { next += 1; return next - 1 })
        var objects: [(Int, String)] = [
            (1, "<< /Type /Catalog /Pages 2 0 R >>"),
            (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 96] /Resources << \(art.resources) >> /Contents 4 0 R >>"),
            (4, stream(Data(art.content.utf8))),
        ]
        objects += art.chunks
        objects.sort { $0.0 < $1.0 }
        var out = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (number, body) in objects {
            offsets.append(out.utf8.count)
            out += "\(number) 0 obj\n\(body)\nendobj\n"
        }
        let table = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            let text = String(offset)
            out += String(repeating: "0", count: 10 - text.count) + text + " 00000 n \n"
        }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(out.utf8)
    }

    /// One signature widget on `placement.page`. The other chosen pages carry stamp annotations with GoTo
    /// links to it. Returns the field object and the further objects, in the order they are written.
    static func appearance(document: PDFStructure, catalog: PDFDict, update: inout PDFIncrement, field: Int,
                           signature: Int, name: String, placement: PDFStampPlacement, reason: String,
                           holder: String, date: Date) throws -> (String, [(Int, String)]) {
        try placement.validate()
        if catalog["/Perms"] != nil { throw CardError.signFailed("A certified PDF cannot receive additional stamps") }
        let pages = try pages(document, catalog: catalog)
        let chosen = placement.stampedPages(pageCount: pages.count)
        guard chosen.allSatisfy({ pages.indices.contains($0) }) else { throw fail() }
        let primary = pages[placement.page]

        let (content, resources, artworkChunks) = try artwork(placement: placement, reason: reason, holder: holder, date: date,
                                                             allocate: { try update.allocate() })
        var chunks = artworkChunks
        var kids: [Int] = []; var destination = ""
        for index in chosen {
            let page = pages[index]
            let place = placement.place(on: index, displayedSize: page.displayedSize)
            let widget = try update.allocate(), ap = try update.allocate()
            let isPrimary = page.number == primary.number
            if isPrimary { kids.append(widget) }
            let b = page.box; let w = b[2]-b[0], h = b[3]-b[1]
            func point(_ u: Double, _ v: Double) -> (Double, Double) {
                switch page.rotation {
                case 90: return (b[0]+v*w, b[1]+u*h)
                case 180: return (b[0]+(1-u)*w, b[1]+v*h)
                case 270: return (b[0]+(1-v)*w, b[1]+(1-u)*h)
                default: return (b[0]+u*w, b[1]+(1-v)*h)
                }
            }
            let a = point(place.x, place.y), z = point(place.x+place.width, place.y+place.height)
            let rect = [min(a.0,z.0), min(a.1,z.1), max(a.0,z.0), max(a.1,z.1)].map(num).joined(separator: " ")
            let matrix = [0: "1 0 0 1 0 0", 90: "0 1 -1 0 96 0", 180: "-1 0 0 -1 240 96", 270: "0 -1 1 0 0 240"][page.rotation]!
            let pageRef = "\(page.number) \(document.generation(of: page.number)) R"
            var added = [widget]
            if isPrimary {
                destination = "[\(pageRef) /FitR \(rect)]"
                chunks.append((widget, "<< /Type /Annot /Subtype /Widget /Parent \(field) 0 R /P \(pageRef) /Rect [\(rect)] /F 4 /AP << /N \(ap) 0 R >> >>"))
            } else {
                chunks.append((widget, "<< /Type /Annot /Subtype /Stamp /P \(pageRef) /Rect [\(rect)] /F 4 /AP << /N \(ap) 0 R >> >>"))
                let link = try update.allocate()
                added.append(link)
                chunks.append((link, "<< /Type /Annot /Subtype /Link /P \(pageRef) /Rect [\(rect)] /Border [0 0 0] /Dest \(destination) >>"))
            }
            chunks.append((ap, stream(Data(content.utf8), extra: "/Type /XObject /Subtype /Form /BBox [0 0 240 96] /Matrix [\(matrix)] /Resources << \(resources) >>")))
            var annotations: [PDFValue] = []
            switch try document.resolve(page.dict["/Annots"]) {
            case .array(let items)?: annotations = items
            case nil, .null?: break
            default: throw fail()
            }
            var updated = page.dict
            updated["/Annots"] = .array(annotations + added.map { .ref($0, 0) })
            chunks.append((page.number, updated.serialized))
        }
        let fieldBody = "<< /FT /Sig /T (\(name)) /V \(signature) 0 R /Kids [" + kids.map { "\($0) 0 R" }.joined(separator: " ") + "] >>"
        return (fieldBody, chunks)
    }
}
