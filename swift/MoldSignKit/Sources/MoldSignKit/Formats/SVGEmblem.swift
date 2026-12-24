import Foundation

/// Turns a simple SVG drawing into PDF drawing operators for the picture on the signature stamp.
///
/// Supported: `svg`, `g`, `path` (every path command, arcs included), `rect`, `circle`, `ellipse`, `line`,
/// `polyline`, `polygon`; `fill`, `stroke`, `stroke-width`, `fill-rule`, line caps and joins, `transform`,
/// given as attributes, in `style="…"` or by a `<style>` block with class, element or id selectors.
/// Not supported, and refused instead of drawn wrong: text, embedded images, `use`, gradients and
/// patterns, clipping, masks and filters. Opacity is ignored (the shape is drawn solid) unless it is zero.
/// The parser reads no external entities and resolves no references, so a hostile file can only fail.
enum SVGEmblem {
    struct Form: Equatable {
        /// Drawing operators for a box of `width` x `height` units with the origin at the bottom left.
        let content: String
        let width: Double
        let height: Double
    }

    static let maximumInput = 512 * 1024
    static let maximumOutput = 2 * 1024 * 1024

    static func failure() -> CardError { .signFailed(PDFSigningFailure.emblem) }

    private static let cacheLock = NSLock()
    private static var coatOfArms: Form?

    static func form(for emblem: PDFStampEmblem) throws -> Form? {
        switch emblem {
        case .none:
            return nil
        #if os(Linux) || (canImport(ImageIO) && canImport(CoreGraphics))
        case .raster:
            return nil // Drawn as an Image XObject by StampPDF.
        #endif
        case .svg(let data):
            return try convert(data)
        case .coatOfArms:
            cacheLock.lock()
            defer { cacheLock.unlock() }
            if let coatOfArms { return coatOfArms }
            let form = try convert(StampPDF.resource("coat-of-arms", "svg"))
            coatOfArms = form
            return form
        }
    }

    static func convert(_ svg: Data) throws -> Form {
        guard svg.count <= maximumInput, let text = String(data: svg, encoding: .utf8) else { throw failure() }
        let root = try XML.parse(text)
        guard root.name == "svg" else { throw failure() }
        var box = numbers(root.attributes["viewBox"] ?? "")
        if box.count != 4 {
            guard let width = length(root.attributes["width"]), let height = length(root.attributes["height"]) else { throw failure() }
            box = [0, 0, width, height]
        }
        guard box[2] > 0, box[3] > 0, box.allSatisfy({ $0.isFinite && abs($0) < 1e7 }) else { throw failure() }
        var renderer = Renderer(rules: rules(in: root))
        renderer.out = "1 0 0 -1 \(fmt(-box[0])) \(fmt(box[1] + box[3])) cm\n"
        try renderer.draw(root, inherited: Style(), depth: 0, isRoot: true)
        guard renderer.shapes > 0 else { throw failure() }
        return Form(content: renderer.out, width: box[2], height: box[3])
    }

    // MARK: - Numbers

    /// At most `decimals` decimals, no trailing zeros, never "-0". Written with integer arithmetic after one
    /// rounding step (`floor(|value| * 10^decimals + 0.5)`) so that every port prints the same digits.
    static func fmt(_ value: Double, decimals: Int = 3) -> String {
        guard value.isFinite, abs(value) < 1e9 else { return "0" }
        var unit = 1
        for _ in 0..<decimals { unit *= 10 }
        let total = Int((abs(value) * Double(unit) + 0.5).rounded(.down))
        if total == 0 { return "0" }
        var text = String(total / unit)
        let fraction = total % unit
        if fraction != 0 {
            var digits = String(fraction)
            digits = String(repeating: "0", count: decimals - digits.count) + digits
            while digits.hasSuffix("0") { digits.removeLast() }
            text += "." + digits
        }
        return value < 0 ? "-" + text : text
    }

    /// Every number in `text`, as SVG writes them: "1.5.5" is 1.5 and .5, "10-5" is 10 and -5.
    static func numbers(_ text: String) -> [Double] {
        var scanner = NumberScanner(Array(text.utf8))
        var out: [Double] = []
        while let value = scanner.number() { out.append(value) }
        return out
    }

    /// A length in user units; `px` or no unit as written, physical units at 96 per inch.
    static func length(_ text: String?) -> Double? {
        guard let text else { return nil }
        var scanner = NumberScanner(Array(text.utf8))
        guard let value = scanner.number() else { return nil }
        let unit = String(decoding: scanner.bytes[scanner.position...], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        switch unit {
        case "", "px": return value
        case "pt": return value * 96 / 72
        case "mm": return value * 96 / 25.4
        case "cm": return value * 96 / 2.54
        case "in": return value * 96
        default: return nil
        }
    }

    struct NumberScanner {
        let bytes: [UInt8]
        var position = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipSeparators() {
            while position < bytes.count, bytes[position] == 0x20 || bytes[position] == 0x09 || bytes[position] == 0x0A
                    || bytes[position] == 0x0D || bytes[position] == UInt8(ascii: ",") { position += 1 }
        }

        mutating func number() -> Double? {
            skipSeparators()
            let start = position
            func digit(_ at: Int) -> Bool { at < bytes.count && bytes[at] >= UInt8(ascii: "0") && bytes[at] <= UInt8(ascii: "9") }
            if position < bytes.count, bytes[position] == UInt8(ascii: "-") || bytes[position] == UInt8(ascii: "+") { position += 1 }
            var digits = 0
            while digit(position) { position += 1; digits += 1 }
            if position < bytes.count, bytes[position] == UInt8(ascii: ".") {
                position += 1
                while digit(position) { position += 1; digits += 1 }
            }
            guard digits > 0 else { position = start; return nil }
            if position < bytes.count, bytes[position] == UInt8(ascii: "e") || bytes[position] == UInt8(ascii: "E") {
                var exponent = position + 1
                if exponent < bytes.count, bytes[exponent] == UInt8(ascii: "-") || bytes[exponent] == UInt8(ascii: "+") { exponent += 1 }
                if digit(exponent) {
                    while digit(exponent) { exponent += 1 }
                    position = exponent
                }
            }
            return Double(String(decoding: bytes[start..<position], as: UTF8.self))
        }

        /// One arc flag: a single 0 or 1, which may touch the next number.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard position < bytes.count, bytes[position] == UInt8(ascii: "0") || bytes[position] == UInt8(ascii: "1") else { return nil }
            defer { position += 1 }
            return bytes[position] == UInt8(ascii: "1")
        }

        mutating func command() -> UInt8? {
            skipSeparators()
            guard position < bytes.count else { return nil }
            let byte = bytes[position]
            guard (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z")),
                  byte != UInt8(ascii: "e"), byte != UInt8(ascii: "E") else { return nil }
            position += 1
            return byte
        }

        var atEnd: Bool {
            var copy = self
            copy.skipSeparators()
            return copy.position >= copy.bytes.count
        }
    }

    // MARK: - Style

    struct Style {
        var fill: String = "black"
        var stroke: String = "none"
        var strokeWidth: String = "1"
        var fillRule: String = "nonzero"
        var lineCap: String = "butt"
        var lineJoin: String = "miter"
        var miterLimit: String = "4"
        var hidden = false
    }

    private static let inheritedProperties = ["fill", "stroke", "stroke-width", "fill-rule", "stroke-linecap",
                                              "stroke-linejoin", "stroke-miterlimit", "visibility"]

    /// The CSS color names, each followed by its hex value. Shared with the other ports: spec/pdf/stamp-vectors.json.
    static let namedColors: [String: String] = {
        let list = """
        aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc
        bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a
        burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed
        cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b
        darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f
        darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b
        darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff
        dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22
        fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080
        green 008000 greenyellow adff2f grey 808080 honeydew f0fff0 hotpink ff69b4 indianred cd5c5c
        indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00
        lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3
        lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1 lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa
        lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32
        linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3
        mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585
        midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080
        oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6
        palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9
        peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399
        red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460
        seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd
        slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c
        teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3
        white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        var table: [String: String] = [:]
        for index in stride(from: 0, to: list.count - 1, by: 2) { table[list[index]] = list[index + 1] }
        return table
    }()

    /// Red, green and blue from 0 to 1; nil for "none". Anything that is not a plain color is refused.
    static func color(_ text: String) throws -> (Double, Double, Double)? {
        let value = text.trimmingCharacters(in: .whitespaces).lowercased()
        if value == "none" || value == "transparent" { return nil }
        if value == "currentcolor" { return (0, 0, 0) }
        if value.hasPrefix("#") {
            let digits = Array(value.utf8.dropFirst()).compactMap(PDFParser.hexValue)
            if digits.count == 3, value.utf8.count == 4 {
                return (Double(digits[0] * 17) / 255, Double(digits[1] * 17) / 255, Double(digits[2] * 17) / 255)
            }
            if digits.count == 6, value.utf8.count == 7 {
                return (Double(digits[0] << 4 | digits[1]) / 255, Double(digits[2] << 4 | digits[3]) / 255, Double(digits[4] << 4 | digits[5]) / 255)
            }
            throw failure()
        }
        if value.hasPrefix("rgb("), value.hasSuffix(")") {
            let inner = String(value.dropFirst(4).dropLast())
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 3 else { throw failure() }
            let channels = parts.compactMap { part -> Double? in
                if part.hasSuffix("%") { return Double(part.dropLast()).map { min(max($0, 0), 100) / 100 } }
                return Double(part).map { min(max($0, 0), 255) / 255 }
            }
            guard channels.count == 3 else { throw failure() }
            return (channels[0], channels[1], channels[2])
        }
        guard let named = namedColors[value] else { throw failure() }
        return try color("#" + named)
    }

    private struct Rule {
        let element: String?
        let className: String?
        let id: String?
        let declarations: [(String, String)]
        var rank: Int { id != nil ? 2 : (className != nil ? 1 : 0) }
    }

    private static func declarations(_ text: String) -> [(String, String)] {
        text.split(separator: ";").compactMap { part in
            guard let colon = part.firstIndex(of: ":") else { return nil }
            let name = part[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : (name, value)
        }
    }

    private static func rules(in root: XML.Node) -> [Rule] {
        var sheets: [String] = []
        func collect(_ node: XML.Node, _ depth: Int) {
            guard depth < 64 else { return }
            if node.name == "style" { sheets.append(node.text) }
            for child in node.children { collect(child, depth + 1) }
        }
        collect(root, 0)
        var rules: [Rule] = []
        for sheet in sheets {
            var css = sheet
            while let open = css.range(of: "/*"), let close = css.range(of: "*/", range: open.upperBound..<css.endIndex) {
                css.removeSubrange(open.lowerBound..<close.upperBound)
            }
            for block in css.split(separator: "}") {
                guard let brace = block.firstIndex(of: "{") else { continue }
                let body = declarations(String(block[block.index(after: brace)...]))
                for selector in block[..<brace].split(separator: ",") {
                    let name = selector.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, !name.contains(" "), !name.contains(">"), !name.contains(":"), !name.contains("[") else { continue }
                    if name.hasPrefix("#") {
                        rules.append(Rule(element: nil, className: nil, id: String(name.dropFirst()), declarations: body))
                    } else if let dot = name.firstIndex(of: ".") {
                        let element = String(name[..<dot])
                        rules.append(Rule(element: element.isEmpty ? nil : element, className: String(name[name.index(after: dot)...]), id: nil, declarations: body))
                    } else {
                        rules.append(Rule(element: name, className: nil, id: nil, declarations: body))
                    }
                }
            }
        }
        return rules.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }

    // MARK: - Drawing

    private struct Renderer {
        let rules: [Rule]
        var out = ""
        var shapes = 0
        var elements = 0

        /// Presentation attributes, then style rules, then the element's own `style`.
        func resolved(_ node: XML.Node) -> [String: String] {
            var properties = node.attributes
            let classes = (node.attributes["class"] ?? "").split(separator: " ").map(String.init)
            for rule in rules {
                if let element = rule.element, element != node.name { continue }
                if let name = rule.className, !classes.contains(name) { continue }
                if let id = rule.id, id != node.attributes["id"] { continue }
                for (name, value) in rule.declarations { properties[name] = value }
            }
            for (name, value) in declarations(node.attributes["style"] ?? "") { properties[name] = value }
            return properties
        }

        mutating func draw(_ node: XML.Node, inherited: Style, depth: Int, isRoot: Bool = false) throws {
            elements += 1
            guard depth < 64, elements <= 50_000, out.utf8.count <= maximumOutput else { throw failure() }
            let properties = resolved(node)
            for name in ["clip-path", "mask", "filter"] {
                if let value = properties[name], value.trimmingCharacters(in: .whitespaces) != "none" { throw failure() }
            }
            if properties["display"]?.trimmingCharacters(in: .whitespaces) == "none" { return }
            var style = inherited
            func own(_ name: String) -> String? {
                guard let value = properties[name]?.trimmingCharacters(in: .whitespaces), value != "inherit", !value.isEmpty else { return nil }
                return value
            }
            if let value = own("fill") { style.fill = value }
            if let value = own("stroke") { style.stroke = value }
            if let value = own("stroke-width") { style.strokeWidth = value }
            if let value = own("fill-rule") { style.fillRule = value }
            if let value = own("stroke-linecap") { style.lineCap = value }
            if let value = own("stroke-linejoin") { style.lineJoin = value }
            if let value = own("stroke-miterlimit") { style.miterLimit = value }
            if let value = own("visibility") { style.hidden = value != "visible" }

            switch node.name {
            case "svg" where !isRoot:
                throw failure()   // a drawing inside the drawing has its own coordinates
            case "svg", "g", "a":
                let matrix = try isRoot ? nil : transform(properties["transform"])
                if let matrix { out += "q \(matrix) cm\n" }
                for child in node.children { try draw(child, inherited: style, depth: depth + 1) }
                if matrix != nil { out += "Q\n" }
                return
            case "switch":
                // Illustrator wraps the drawing in a switch beside a foreignObject for its own use.
                if let child = node.children.first(where: { $0.name != "foreignObject" }) {
                    try draw(child, inherited: style, depth: depth + 1)
                }
                return
            case "defs", "title", "desc", "metadata", "style", "namedview", "linearGradient", "radialGradient",
                 "pattern", "clipPath", "mask", "filter", "symbol", "marker":
                return
            case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon":
                break
            default:
                throw failure()   // text, image, use, foreignObject and anything unknown
            }

            var path = Path()
            switch node.name {
            case "path":
                try path.add(data: properties["d"] ?? "")
            case "rect":
                let x = length(properties["x"]) ?? 0, y = length(properties["y"]) ?? 0
                guard let width = length(properties["width"]), let height = length(properties["height"]), width >= 0, height >= 0 else { throw failure() }
                var rx = length(properties["rx"]), ry = length(properties["ry"])
                if rx == nil { rx = ry }
                if ry == nil { ry = rx }
                path.rectangle(x, y, width, height, min(max(rx ?? 0, 0), width / 2), min(max(ry ?? 0, 0), height / 2))
            case "circle":
                guard let radius = length(properties["r"]), radius >= 0 else { throw failure() }
                path.ellipse(length(properties["cx"]) ?? 0, length(properties["cy"]) ?? 0, radius, radius)
            case "ellipse":
                guard let rx = length(properties["rx"]), let ry = length(properties["ry"]), rx >= 0, ry >= 0 else { throw failure() }
                path.ellipse(length(properties["cx"]) ?? 0, length(properties["cy"]) ?? 0, rx, ry)
            case "line":
                path.move(length(properties["x1"]) ?? 0, length(properties["y1"]) ?? 0)
                path.line(length(properties["x2"]) ?? 0, length(properties["y2"]) ?? 0)
                style.fill = "none"
            default:
                let points = numbers(properties["points"] ?? "")
                guard points.count >= 4, points.count % 2 == 0 else { throw failure() }
                path.move(points[0], points[1])
                for index in stride(from: 2, to: points.count, by: 2) { path.line(points[index], points[index + 1]) }
                if node.name == "polygon" { path.close() }
            }
            func invisible(_ name: String) -> Bool { numbers(properties[name] ?? "1").first == 0 }
            let fill = style.hidden || invisible("opacity") || invisible("fill-opacity") ? nil : try color(style.fill)
            let width = length(style.strokeWidth) ?? 1
            let stroke = style.hidden || invisible("opacity") || invisible("stroke-opacity") || width <= 0 ? nil : try color(style.stroke)
            guard !path.operators.isEmpty, fill != nil || stroke != nil else { return }
            shapes += 1
            let matrix = try transform(properties["transform"])
            out += "q\n"
            if let matrix { out += "\(matrix) cm\n" }
            if let fill { out += "\(fmt(fill.0)) \(fmt(fill.1)) \(fmt(fill.2)) rg\n" }
            if let stroke {
                out += "\(fmt(stroke.0)) \(fmt(stroke.1)) \(fmt(stroke.2)) RG \(fmt(width)) w\n"
                let caps = ["butt": 0, "round": 1, "square": 2], joins = ["miter": 0, "round": 1, "bevel": 2]
                if let cap = caps[style.lineCap.trimmingCharacters(in: .whitespaces)], cap != 0 { out += "\(cap) J\n" }
                if let join = joins[style.lineJoin.trimmingCharacters(in: .whitespaces)], join != 0 { out += "\(join) j\n" }
                if let limit = numbers(style.miterLimit).first, limit >= 1, limit != 4 { out += "\(fmt(limit)) M\n" }
            }
            out += path.operators
            let evenOdd = style.fillRule.trimmingCharacters(in: .whitespaces) == "evenodd"
            switch (fill != nil, stroke != nil) {
            case (true, true): out += evenOdd ? "B*\n" : "B\n"
            case (true, false): out += evenOdd ? "f*\n" : "f\n"
            default: out += "S\n"
            }
            out += "Q\n"
        }

        /// The `transform` attribute as the six numbers of one PDF matrix, or nil without one.
        func transform(_ text: String?) throws -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var matrix = (a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0)
            func multiply(_ m: (Double, Double, Double, Double, Double, Double)) {
                matrix = (matrix.a * m.0 + matrix.c * m.1, matrix.b * m.0 + matrix.d * m.1,
                          matrix.a * m.2 + matrix.c * m.3, matrix.b * m.2 + matrix.d * m.3,
                          matrix.a * m.4 + matrix.c * m.5 + matrix.e, matrix.b * m.4 + matrix.d * m.5 + matrix.f)
            }
            var rest = Substring(text)
            while let open = rest.firstIndex(of: "(") {
                guard let close = rest[open...].firstIndex(of: ")") else { throw failure() }
                let name = rest[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\r\n"))
                let values = numbers(String(rest[rest.index(after: open)..<close]))
                rest = rest[rest.index(after: close)...]
                switch (name, values.count) {
                case ("matrix", 6): multiply((values[0], values[1], values[2], values[3], values[4], values[5]))
                case ("translate", 1): multiply((1, 0, 0, 1, values[0], 0))
                case ("translate", 2): multiply((1, 0, 0, 1, values[0], values[1]))
                case ("scale", 1): multiply((values[0], 0, 0, values[0], 0, 0))
                case ("scale", 2): multiply((values[0], 0, 0, values[1], 0, 0))
                case ("rotate", 1), ("rotate", 3):
                    let angle = values[0] * .pi / 180
                    if values.count == 3 { multiply((1, 0, 0, 1, values[1], values[2])) }
                    multiply((cos(angle), sin(angle), -sin(angle), cos(angle), 0, 0))
                    if values.count == 3 { multiply((1, 0, 0, 1, -values[1], -values[2])) }
                case ("skewX", 1): multiply((1, 0, tan(values[0] * .pi / 180), 1, 0, 0))
                case ("skewY", 1): multiply((1, tan(values[0] * .pi / 180), 0, 1, 0, 0))
                default: throw failure()
                }
            }
            guard rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw failure() }
            let values = [matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f]
            guard values.allSatisfy(\.isFinite) else { throw failure() }
            // Six decimals for the scale part: three would distort small drawings.
            return values.prefix(4).map { fmt($0, decimals: 6) }.joined(separator: " ") + " " + fmt(matrix.e) + " " + fmt(matrix.f)
        }
    }

    /// Path construction operators. Curves other than cubic Béziers are converted to them.
    struct Path {
        var operators = ""
        private var current = (x: 0.0, y: 0.0)
        private var start = (x: 0.0, y: 0.0)
        /// Second control point of the last cubic, or the control point of the last quadratic.
        private var control: (x: Double, y: Double)?
        private var controlIsCubic = false

        mutating func move(_ x: Double, _ y: Double) {
            operators += "\(fmt(x)) \(fmt(y)) m\n"
            current = (x, y); start = (x, y); control = nil
        }

        mutating func line(_ x: Double, _ y: Double) {
            operators += "\(fmt(x)) \(fmt(y)) l\n"
            current = (x, y); control = nil
        }

        mutating func cubic(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double, _ y: Double) {
            operators += "\(fmt(x1)) \(fmt(y1)) \(fmt(x2)) \(fmt(y2)) \(fmt(x)) \(fmt(y)) c\n"
            current = (x, y); control = (x2, y2); controlIsCubic = true
        }

        mutating func quadratic(_ x1: Double, _ y1: Double, _ x: Double, _ y: Double) {
            let from = current
            cubic(from.x + 2 * (x1 - from.x) / 3, from.y + 2 * (y1 - from.y) / 3,
                  x + 2 * (x1 - x) / 3, y + 2 * (y1 - y) / 3, x, y)
            control = (x1, y1); controlIsCubic = false
        }

        mutating func close() {
            operators += "h\n"
            current = start; control = nil
        }

        mutating func rectangle(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ rx: Double, _ ry: Double) {
            guard width > 0, height > 0 else { return }
            guard rx > 0, ry > 0 else {
                move(x, y); line(x + width, y); line(x + width, y + height); line(x, y + height); close()
                return
            }
            let kx = rx * 0.5522847498, ky = ry * 0.5522847498
            move(x + rx, y)
            line(x + width - rx, y)
            cubic(x + width - rx + kx, y, x + width, y + ry - ky, x + width, y + ry)
            line(x + width, y + height - ry)
            cubic(x + width, y + height - ry + ky, x + width - rx + kx, y + height, x + width - rx, y + height)
            line(x + rx, y + height)
            cubic(x + rx - kx, y + height, x, y + height - ry + ky, x, y + height - ry)
            line(x, y + ry)
            cubic(x, y + ry - ky, x + rx - kx, y, x + rx, y)
            close()
        }

        mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) {
            guard rx > 0, ry > 0 else { return }
            let kx = rx * 0.5522847498, ky = ry * 0.5522847498
            move(cx + rx, cy)
            cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry)
            cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy)
            cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry)
            cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy)
            close()
        }

        /// An elliptical arc from the current point (SVG 1.1 appendix F.6), as cubic Béziers of at most 90 degrees.
        mutating func arc(_ rx: Double, _ ry: Double, _ rotation: Double, _ large: Bool, _ sweep: Bool, _ x: Double, _ y: Double) throws {
            let from = current
            var rx = abs(rx), ry = abs(ry)
            guard rx > 0, ry > 0, from.x != x || from.y != y else { line(x, y); return }
            let phi = rotation * .pi / 180, cosPhi = cos(phi), sinPhi = sin(phi)
            let dx = (from.x - x) / 2, dy = (from.y - y) / 2
            let x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy
            let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
            if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
            let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
            let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
            var factor = denominator == 0 ? 0 : max(0, numerator / denominator).squareRoot()
            if large == sweep { factor = -factor }
            let cxp = factor * rx * y1 / ry, cyp = -factor * ry * x1 / rx
            let cx = cosPhi * cxp - sinPhi * cyp + (from.x + x) / 2, cy = sinPhi * cxp + cosPhi * cyp + (from.y + y) / 2
            func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
                atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            }
            let theta = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
            var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
            if !sweep, delta > 0 { delta -= 2 * .pi }
            if sweep, delta < 0 { delta += 2 * .pi }
            // Coordinates too large for a double make the angles "not a number": such a drawing is refused.
            guard theta.isFinite, delta.isFinite else { throw failure() }
            let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
            let step = delta / Double(segments)
            let handle = 4.0 / 3.0 * tan(step / 4)
            var angleNow = theta
            for index in 0..<segments {
                let next = angleNow + step
                func point(_ a: Double, _ ex: Double, _ ey: Double) -> (Double, Double) {
                    let px = rx * (cos(a) + ex), py = ry * (sin(a) + ey)
                    return (cosPhi * px - sinPhi * py + cx, sinPhi * px + cosPhi * py + cy)
                }
                let first = point(angleNow, -handle * sin(angleNow), handle * cos(angleNow))
                let second = point(next, handle * sin(next), -handle * cos(next))
                // The last segment ends exactly where the arc was told to end.
                let end = index == segments - 1 ? (x, y) : point(next, 0, 0)
                cubic(first.0, first.1, second.0, second.1, end.0, end.1)
                angleNow = next
            }
            control = nil
        }

        mutating func add(data: String) throws {
            var scanner = NumberScanner(Array(data.utf8))
            var command: UInt8 = 0
            var steps = 0
            while !scanner.atEnd {
                steps += 1
                guard steps <= 400_000 else { throw failure() }
                if let next = scanner.command() {
                    command = next
                    if command == UInt8(ascii: "Z") || command == UInt8(ascii: "z") { close(); continue }
                } else if command == UInt8(ascii: "M") {
                    command = UInt8(ascii: "L")     // further pairs after a move are lines
                } else if command == UInt8(ascii: "m") {
                    command = UInt8(ascii: "l")
                } else if command == 0 || command == UInt8(ascii: "Z") || command == UInt8(ascii: "z") {
                    throw failure()
                }
                let relative = command >= UInt8(ascii: "a")
                let base: (x: Double, y: Double) = relative ? current : (0, 0)
                func take(_ count: Int) throws -> [Double] {
                    var values: [Double] = []
                    for _ in 0..<count {
                        guard let value = scanner.number(), value.isFinite else { throw failure() }
                        values.append(value)
                    }
                    return values
                }
                switch command | 0x20 {
                case UInt8(ascii: "m"):
                    let v = try take(2); move(base.x + v[0], base.y + v[1])
                case UInt8(ascii: "l"):
                    let v = try take(2); line(base.x + v[0], base.y + v[1])
                case UInt8(ascii: "h"):
                    let v = try take(1); line(base.x + v[0], current.y)
                case UInt8(ascii: "v"):
                    let v = try take(1); line(current.x, base.y + v[0])
                case UInt8(ascii: "c"):
                    let v = try take(6)
                    cubic(base.x + v[0], base.y + v[1], base.x + v[2], base.y + v[3], base.x + v[4], base.y + v[5])
                case UInt8(ascii: "s"):
                    let v = try take(4)
                    let mirrored = control != nil && controlIsCubic ? (2 * current.x - control!.x, 2 * current.y - control!.y) : (current.x, current.y)
                    cubic(mirrored.0, mirrored.1, base.x + v[0], base.y + v[1], base.x + v[2], base.y + v[3])
                case UInt8(ascii: "q"):
                    let v = try take(4); quadratic(base.x + v[0], base.y + v[1], base.x + v[2], base.y + v[3])
                case UInt8(ascii: "t"):
                    let v = try take(2)
                    let mirrored = control != nil && !controlIsCubic ? (2 * current.x - control!.x, 2 * current.y - control!.y) : (current.x, current.y)
                    quadratic(mirrored.0, mirrored.1, base.x + v[0], base.y + v[1])
                case UInt8(ascii: "a"):
                    let radii = try take(3)
                    guard let large = scanner.flag(), let sweep = scanner.flag() else { throw failure() }
                    let v = try take(2)
                    try arc(radii[0], radii[1], radii[2], large, sweep, base.x + v[0], base.y + v[1])
                default:
                    throw failure()
                }
            }
        }
    }

    // MARK: - XML

    /// Elements and attributes only: no entity declarations, no external references, no namespaces.
    enum XML {
        final class Node {
            let name: String
            var attributes: [String: String] = [:]
            var children: [Node] = []
            var text = ""
            init(name: String) { self.name = name }
        }

        static func parse(_ source: String) throws -> Node {
            let bytes = Array(source.utf8)
            var position = 0
            var stack: [Node] = []
            var root: Node?
            func starts(_ text: String) -> Bool {
                let pattern = Array(text.utf8)
                return position + pattern.count <= bytes.count && Array(bytes[position..<(position + pattern.count)]) == pattern
            }
            func skip(past text: String) throws {
                guard let end = PDFStructure.find(text, in: bytes, from: position, to: bytes.count) else { throw failure() }
                position = end + text.utf8.count
            }
            func decoded(_ raw: ArraySlice<UInt8>) -> String {
                var text = String(decoding: raw, as: UTF8.self)
                guard text.contains("&") else { return text }
                for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] {
                    text = text.replacingOccurrences(of: entity, with: value)
                }
                return text
            }
            func local(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }
            func nameCharacter(_ byte: UInt8) -> Bool {
                !(byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == UInt8(ascii: "=")
                  || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/") || byte == UInt8(ascii: "<"))
            }
            func skipSpace() {
                while position < bytes.count, bytes[position] == 0x20 || bytes[position] == 0x09 || bytes[position] == 0x0A || bytes[position] == 0x0D { position += 1 }
            }
            var count = 0
            while position < bytes.count {
                guard bytes[position] == UInt8(ascii: "<") else {
                    let start = position
                    while position < bytes.count, bytes[position] != UInt8(ascii: "<") { position += 1 }
                    if let open = stack.last, open.name == "style" { open.text += decoded(bytes[start..<position]) }
                    continue
                }
                if starts("<!--") { try skip(past: "-->"); continue }
                if starts("<![CDATA[") {
                    let start = position + 9
                    try skip(past: "]]>")
                    if let open = stack.last, open.name == "style" { open.text += String(decoding: bytes[start..<(position - 3)], as: UTF8.self) }
                    continue
                }
                if starts("<?") { try skip(past: "?>"); continue }
                if starts("<!") {
                    // A document type, with or without an internal subset. Its entities are never expanded.
                    var depth = 0
                    while position < bytes.count {
                        let byte = bytes[position]
                        position += 1
                        if byte == UInt8(ascii: "[") { depth += 1 }
                        if byte == UInt8(ascii: "]") { depth -= 1 }
                        if byte == UInt8(ascii: ">"), depth <= 0 { break }
                    }
                    continue
                }
                if starts("</") {
                    try skip(past: ">")
                    guard !stack.isEmpty else { throw failure() }
                    stack.removeLast()
                    continue
                }
                position += 1
                var start = position
                while position < bytes.count, nameCharacter(bytes[position]) { position += 1 }
                guard position > start else { throw failure() }
                let node = Node(name: local(String(decoding: bytes[start..<position], as: UTF8.self)))
                count += 1
                guard count <= 50_000, stack.count < 64 else { throw failure() }
                var selfClosing = false
                while true {
                    skipSpace()
                    guard position < bytes.count else { throw failure() }
                    if bytes[position] == UInt8(ascii: ">") { position += 1; break }
                    if bytes[position] == UInt8(ascii: "/") {
                        position += 1
                        guard position < bytes.count, bytes[position] == UInt8(ascii: ">") else { throw failure() }
                        position += 1
                        selfClosing = true
                        break
                    }
                    start = position
                    while position < bytes.count, nameCharacter(bytes[position]) { position += 1 }
                    guard position > start else { throw failure() }
                    let name = String(decoding: bytes[start..<position], as: UTF8.self)
                    skipSpace()
                    guard position < bytes.count, bytes[position] == UInt8(ascii: "=") else { throw failure() }
                    position += 1
                    skipSpace()
                    guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") || bytes[position] == UInt8(ascii: "'") else { throw failure() }
                    let quote = bytes[position]
                    position += 1
                    start = position
                    while position < bytes.count, bytes[position] != quote { position += 1 }
                    guard position < bytes.count else { throw failure() }
                    // Namespaced attributes (xlink:href, xml:space) keep their prefix and are never read.
                    node.attributes[name] = decoded(bytes[start..<position])
                    position += 1
                }
                if let parent = stack.last { parent.children.append(node) } else if root == nil { root = node } else { throw failure() }
                if !selfClosing { stack.append(node) }
            }
            guard let root, stack.isEmpty else { throw failure() }
            return root
        }
    }
}

extension PDFStampEmblem {
    /// True when `svg` can be drawn on the stamp. Apps check a file with this before they keep it.
    public static func canUse(svg: Data) -> Bool {
        (try? SVGEmblem.convert(svg)) != nil
    }
}
