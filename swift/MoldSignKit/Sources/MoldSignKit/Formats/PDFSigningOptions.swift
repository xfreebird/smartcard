import Foundation

/// What a visible stamp needs to know about a document before it is signed.
public enum PDFStampDocument {
    /// Width and height of each page as a viewer shows it (crop box, rotation applied), in points.
    /// Nil when the document cannot receive a stamp (see `StampPDF.pages`).
    public static func pageSizes(_ data: Data) -> [(width: Double, height: Double)]? {
        guard let document = try? PDFStructure(data), let catalog = try? document.catalog(),
              let pages = try? StampPDF.pages(document, catalog: catalog) else { return nil }
        return pages.map { page in
            let width = page.box[2] - page.box[0], height = page.box[3] - page.box[1]
            return page.rotation % 180 == 0 ? (width, height) : (height, width)
        }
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
    /// `read` loads the SVG file named by `--stamp-emblem`.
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
            if position != nil || emblem != nil || language != nil || noAppName {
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
        if let position {
            let numbers = position.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard (2...3).contains(numbers.count), !numbers.contains(nil) else {
                throw Invalid(message: "--stamp-at takes x,y or x,y,width as fractions of the page, from its top left")
            }
            placement.x = numbers[0] ?? 0
            placement.y = numbers[1] ?? 0
            if numbers.count == 3 { placement.width = numbers[2] ?? 0 }
        }
        placement.height = PDFStampDocument.height(forWidth: placement.width, page: sizes[placement.page])
        switch emblem?.lowercased() {
        case nil, "coat-of-arms"?: placement.emblem = .coatOfArms
        case "none"?: placement.emblem = .none
        default:
            guard let data = try? read(emblem ?? ""), PDFStampEmblem.canUse(svg: data) else {
                throw Invalid(message: "--stamp-emblem is coat-of-arms, none or an SVG file with plain shapes (\(PDFSigningFailure.emblem))")
            }
            placement.emblem = .svg(data)
        }
        placement.showsAppName = !noAppName
        do { try placement.validate() } catch {
            throw Invalid(message: "The stamp does not fit on the page: x, y and width are fractions between 0 and 1")
        }
        stamp = placement.bound(to: document)
    }
}
