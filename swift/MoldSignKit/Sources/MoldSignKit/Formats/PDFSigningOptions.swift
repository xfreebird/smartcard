import Foundation

/// What a visible stamp needs to know about a document before it is signed.
public enum PDFStampDocument {
    /// Width and height of each page as a viewer shows it (crop box, rotation applied), in points.
    /// Nil when the document cannot receive a stamp (see `StampPDF.pages`).
    public static func pageSizes(_ data: Data) -> [(width: Double, height: Double)]? {
        guard let document = try? PDFStructure(data), let catalog = try? document.catalog(),
              let pages = try? StampPDF.pages(document, catalog: catalog) else { return nil }
        return pages.map(\.displayedSize)
    }

    /// The stamp is drawn 240 units wide and 96 high: the height, as a fraction of the page, for `width`.
    public static func height(forWidth width: Double, page: (width: Double, height: Double)) -> Double {
        width * page.width / page.height * 96 / 240
    }
}

/// The `sign` options of the command line (spec/cli.md): the reason and an optional visible stamp.
public struct PDFSigningOptions {
    public var reason: PDFSignatureReason = .standard
    public var stamp: PDFStampPlacement?

    public struct Invalid: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public init() {}

    /// Takes `--reason` and the `--stamp…` options out of `arguments`. `document` is the PDF to sign and
    /// `read` loads the image named by `--stamp-emblem`.
    public init(arguments: inout [String], document: Data, read: (String) throws -> Data) throws {
        func value(_ name: String) throws -> String? {
            guard let index = arguments.firstIndex(of: name) else { return nil }
            guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else { throw Invalid(message: "\(name) needs a value") }
            defer { arguments.removeSubrange(index...(index + 1)) }
            return arguments[index + 1]
        }
        func flag(_ name: String) -> Bool {
            guard let index = arguments.firstIndex(of: name) else { return false }
            arguments.remove(at: index)
            return true
        }
        if let text = try value("--reason") {
            switch text.lowercased() {
            case "standard": reason = .standard
            case "approved": reason = .approved
            case "endorsed": reason = .endorsed
            default: reason = .custom(text)
            }
        }
        let pages = try value("--stamp")
        let position = try value("--stamp-at")
        let emblem = try value("--stamp-emblem")
        let language = try value("--stamp-language")
        let noAppName = flag("--stamp-no-app-name")
        guard let pages else {
            if position != nil || emblem != nil || language != nil || noAppName || arguments.contains("--stamp-at-page") {
                throw Invalid(message: "The --stamp-… options need --stamp <pages>")
            }
            return
        }
        guard let sizes = PDFStampDocument.pageSizes(document) else {
            throw Invalid(message: "This PDF cannot receive a visible stamp")
        }
        var placement = PDFStampPlacement()
        if let language {
            guard let known = PDFStampLanguage(rawValue: language.lowercased()) else { throw Invalid(message: "--stamp-language is ro, en or ru") }
            placement.language = known
        }
        if pages.lowercased() == "all" {
            placement.allPages = true
        } else if pages.lowercased() == "last" {
            placement.page = sizes.count - 1
        } else {
            guard let chosen = PDFStampPages.parse(pages, pageCount: sizes.count) else {
                throw Invalid(message: "--stamp takes pages such as 1 or 1,3,5-7 (the document has \(sizes.count)), all or last")
            }
            placement = placement.selecting(pages: chosen)
        }
        // Parse all coordinates before the first card operation. Page numbers in the CLI start at one.
        func rectangle(_ text: String, on page: Int) throws -> PDFStampRect {
            let fields = text.split(separator: ",", omittingEmptySubsequences: false)
            let numbers = fields.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard (2...3).contains(fields.count), fields.count == numbers.count, numbers.allSatisfy(\.isFinite) else {
                throw Invalid(message: "Use x,y or x,y,width as fractions of the page from its top left.")
            }
            let width = numbers.count == 3 ? numbers[2] : placement.width
            return PDFStampRect(x: numbers[0], y: numbers[1], width: width,
                                height: PDFStampDocument.height(forWidth: width, page: sizes[page]))
        }
        placement.preservesArtworkAspectRatio = true
        if let position {
            placement.place = try rectangle(position, on: placement.page)
        } else {
            let page = sizes[placement.page]
            placement.height = PDFStampDocument.height(forWidth: placement.width, page: page)
            placement = Self.insidePage(placement, page: page)
        }
        let selected = Set(placement.stampedPages(pageCount: sizes.count))
        while let override = try value("--stamp-at-page") {
            let pair = override.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, let page = Int(pair[0]), page > 0, selected.contains(page - 1),
                  placement.pagePlaces[page - 1] == nil else {
                throw Invalid(message: "Use --stamp-at-page page,x,y[,width] once per page selected by --stamp.")
            }
            let place = try rectangle(String(pair[1]), on: page - 1)
            placement.pagePlaces[page - 1] = place
        }
        switch emblem?.lowercased() {
        case nil, "coat-of-arms"?: placement.emblem = .coatOfArms
        case "none"?: placement.emblem = .none
        default:
            guard let data = try? read(emblem ?? "") else { throw Invalid(message: "Cannot read the stamp emblem.") }
            #if os(Linux) || (canImport(ImageIO) && canImport(CoreGraphics))
            if let png = PDFStampEmblem.normalizedRaster(data) {
                placement.emblem = .raster(png)
                break
            }
            #endif
            guard PDFStampEmblem.canUse(svg: data) else {
                throw Invalid(message: "Use a simple SVG, PNG, JPEG, coat-of-arms or none.")
            }
            placement.emblem = .svg(data)
        }
        placement.showsAppName = !noAppName
        do { try placement.validate() } catch {
            throw Invalid(message: "The stamp does not fit on the page: x, y and width are fractions between 0 and 1")
        }
        stamp = placement.bound(to: document)
    }

    /// The place a stamp takes when none was asked for, on a page it would leave. The default corner is made
    /// for an upright page; on a wide one (a 16:9 slide) the stamp is a third of the page tall and would pass
    /// the bottom edge. It is moved up, as far from the bottom as it is from the left side, and on a page
    /// wider than six times its height it is made narrower too. A place that was asked for is never changed.
    static func insidePage(_ placement: PDFStampPlacement, page: (width: Double, height: Double)) -> PDFStampPlacement {
        var fitted = placement
        guard page.width > 0, page.height > 0, fitted.width > 0, fitted.height > 0 else { return fitted }
        if fitted.height > 1 {
            fitted.width /= fitted.height
            fitted.height = 1
        }
        guard fitted.y + fitted.height > 1 else { return fitted }
        let room = 1 - fitted.height
        let margin = min(fitted.x * page.width / page.height, room / 2)
        fitted.y = max(0, room - margin)
        return fitted
    }
}
