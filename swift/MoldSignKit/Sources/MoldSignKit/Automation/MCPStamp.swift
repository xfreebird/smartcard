#if os(macOS) || os(Linux)
import CoreFoundation
import Foundation

/// A suggestion for the desktop editor. Only page selection and geometry come from the client.
public struct MCPStamp: Equatable, Sendable {
    private static let maxItems = 64
    private static let maxPages = 512
    private static let maxText = 1024
    private static let defaults = PDFStampPlacement().place

    private enum Pages: Equatable, Sendable {
        case last, all, list([Int])
    }
    private let pages: Pages
    private let shared: PDFStampRect
    private let overrides: [Int: PDFStampRect]

    public static var schema: [String: Any] {
        var properties: [String: [String: Any]] = [
            "x": ["type": "number", "minimum": 0, "maximum": 0.9],
            "y": ["type": "number", "minimum": 0, "exclusiveMaximum": 1],
            "width": ["type": "number", "minimum": 0.1, "maximum": 1]
        ]
        var item = properties
        item["page"] = ["type": "integer", "minimum": 1]
        let override: [String: Any] = ["type": "object", "properties": item,
                                       "required": ["page", "x", "y", "width"], "additionalProperties": false]
        properties["x"]?["default"] = defaults.x
        properties["y"]?["default"] = defaults.y
        properties["width"]?["default"] = defaults.width
        properties["pages"] = ["type": "string", "default": "last", "maxLength": maxText,
                               "description": "last, all, or up to \(maxItems) one-based entries such as 1,3-5. Select up to \(maxPages) pages without repeats."]
        properties["placements"] = ["type": "array", "maxItems": maxItems, "items": override,
                                    "description": "Override the shared position and width once per selected page."]
        return ["type": "object", "additionalProperties": false, "properties": properties,
                "description": "Suggest a visible stamp for user review and editing. Use fractions of the displayed page from the top left. x + width must be at most 1. Height adjusts to fit."]
    }

    public init?(_ object: [String: Any]) {
        guard Set(object.keys).isSubset(of: ["pages", "x", "y", "width", "placements"]),
              let text = (object["pages"] ?? "last") as? String,
              let selection = Self.parsePages(text), let rect = Self.rect(object),
              let items = (object["placements"] ?? []) as? [[String: Any]], items.count <= Self.maxItems else {
            return nil
        }
        var places = [Int: PDFStampRect]()
        for item in items {
            guard Set(item.keys) == ["page", "x", "y", "width"],
                  let page = Self.number(item["page"]) as? Int, page > 0,
                  places[page - 1] == nil, let place = Self.rect(item) else { return nil }
            places[page - 1] = place
        }
        pages = selection
        shared = rect
        overrides = places
    }

    /// Reject invalid page references before opening the editor. Fitting a template to a
    /// different document could silently drop a page the client asked the user to review.
    public func placement(pageCount: Int) -> PDFStampPlacement? {
        guard pageCount > 0, overrides.keys.allSatisfy({ $0 < pageCount }) else { return nil }
        var result = PDFStampPlacement(pagePlaces: overrides)
        result.place = shared
        result.preservesArtworkAspectRatio = true
        switch pages {
        case .all:
            guard pageCount <= Self.maxPages else { return nil }
            result.allPages = true
        case .last:
            guard overrides.keys.allSatisfy({ $0 == pageCount - 1 }) else { return nil }
            result = result.selecting(pages: [pageCount - 1])
        case .list(let chosen):
            guard let last = chosen.last, last < pageCount, Set(overrides.keys).isSubset(of: chosen) else { return nil }
            result = result.selecting(pages: chosen)
        }
        return result
    }

    private static func number(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number
    }

    private static func rect(_ fields: [String: Any]) -> PDFStampRect? {
        guard let x = number(fields["x"] ?? defaults.x)?.doubleValue,
              let y = number(fields["y"] ?? defaults.y)?.doubleValue,
              let width = number(fields["width"] ?? defaults.width)?.doubleValue,
              (0.1...1).contains(width), x >= 0, x + width <= 1, (0..<1).contains(y) else { return nil }
        // The editor and writer resolve the real height separately on each rotated page.
        return PDFStampRect(x: x, y: y, width: width, height: min(defaults.height, 1 - y))
    }

    private static func parsePages(_ text: String) -> Pages? {
        if text == "last" { return .last }
        if text == "all" { return .all }
        guard text.utf8.count <= maxText else { return nil }
        let items = text.split(separator: ",", omittingEmptySubsequences: false)
        guard items.count <= maxItems else { return nil }
        var result = Set<Int>()
        for item in items {
            let ends = item.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            // Bound the expansion before iterating, including when an endpoint is Int.max.
            guard (1...2).contains(ends.count),
                  ends.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let start = Int(ends[0]), let end = Int(ends[ends.count - 1]),
                  start > 0, end >= start, end - start < maxPages - result.count else { return nil }
            for index in (start - 1)..<end where !result.insert(index).inserted { return nil }
        }
        return result.isEmpty ? nil : .list(result.sorted())
    }
}
#endif
