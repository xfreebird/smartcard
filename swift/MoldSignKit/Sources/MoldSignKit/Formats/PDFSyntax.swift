import Foundation

/// One PDF object as written in the file (ISO 32000-1 §7.3). Numbers, strings and names keep their source
/// bytes, so a dictionary that is written again says exactly what it said before; only the entries the
/// signer changes are new.
indirect enum PDFValue {
    case null
    case bool(Bool)
    /// The number's source text ("12", "-0.5", "612.00").
    case number(String)
    /// The string's source bytes with its delimiters: `(…)` or `<…>`.
    case string([UInt8])
    /// The name's source text with the leading slash and any `#xx` escapes.
    case name(String)
    case array([PDFValue])
    case dict(PDFDict)
    case ref(Int, Int)

    var intValue: Int? {
        if case .number(let text) = self { return Int(text) }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let text) = self { return Double(text) ?? Int(text).map(Double.init) }
        return nil
    }

    /// The name without escapes, with its slash ("/Type").
    var nameValue: String? {
        if case .name(let raw) = self { return PDFDict.decodedName(raw) }
        return nil
    }

    var dictValue: PDFDict? {
        if case .dict(let dict) = self { return dict }
        return nil
    }

    var arrayValue: [PDFValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var refValue: (number: Int, generation: Int)? {
        if case .ref(let number, let generation) = self { return (number, generation) }
        return nil
    }

    /// The characters of a string object: literal or hexadecimal, PDFDocEncoding (read as Latin-1) or UTF-16BE.
    var textValue: String? {
        guard case .string(let raw) = self, let bytes = PDFValue.stringBytes(raw) else { return nil }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            var units: [UInt16] = []
            var index = 2
            while index + 1 < bytes.count {
                units.append(UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]))
                index += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        return String(bytes: bytes, encoding: .isoLatin1)
    }

    private static func stringBytes(_ raw: [UInt8]) -> [UInt8]? {
        guard raw.count >= 2 else { return nil }
        if raw[0] == UInt8(ascii: "<") {
            var digits: [UInt8] = []
            for byte in raw.dropFirst().dropLast() where !PDFParser.isSpace(byte) {
                guard let value = PDFParser.hexValue(byte) else { return nil }
                digits.append(value)
            }
            if digits.count % 2 == 1 { digits.append(0) }
            return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
        }
        var out: [UInt8] = []
        var index = 1
        let end = raw.count - 1
        while index < end {
            let byte = raw[index]
            index += 1
            guard byte == UInt8(ascii: "\\"), index < end else {
                // A bare end of line inside a literal string is one line feed.
                if byte == 0x0D {
                    if index < end, raw[index] == 0x0A { index += 1 }
                    out.append(0x0A)
                } else {
                    out.append(byte)
                }
                continue
            }
            let escaped = raw[index]
            index += 1
            switch escaped {
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case 0x0D: if index < end, raw[index] == 0x0A { index += 1 }   // line continuation
            case 0x0A: break
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var value = Int(escaped - UInt8(ascii: "0"))
                var digits = 1
                while digits < 3, index < end, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(raw[index]) {
                    value = value << 3 | Int(raw[index] - UInt8(ascii: "0"))
                    index += 1
                    digits += 1
                }
                out.append(UInt8(truncatingIfNeeded: value))
            default: out.append(escaped)
            }
        }
        return out
    }

    /// The object in PDF syntax, with only the white space the syntax needs.
    func write(to out: inout [UInt8]) {
        func token(_ text: String) {
            // Two regular tokens need white space between them; a delimiter separates by itself.
            if let last = out.last, !PDFParser.isSpace(last), !PDFParser.isDelimiter(last),
               let first = text.utf8.first, !PDFParser.isDelimiter(first) {
                out.append(0x20)
            }
            out += Array(text.utf8)
        }
        switch self {
        case .null: token("null")
        case .bool(let value): token(value ? "true" : "false")
        case .number(let text): token(text)
        case .string(let raw): out += raw
        case .name(let raw): out += PDFParser.bytes(raw)
        case .ref(let number, let generation): token("\(number) \(generation) R")
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for item in items { item.write(to: &out) }
            out.append(UInt8(ascii: "]"))
        case .dict(let dict):
            out += Array("<<".utf8)
            for entry in dict.entries {
                out += PDFParser.bytes(entry.key)
                entry.value.write(to: &out)
            }
            out += Array(">>".utf8)
        }
    }

    var serialized: String {
        var out: [UInt8] = []
        write(to: &out)
        return PDFParser.latin1(out)
    }

    /// A string for text the signer writes itself: a literal for ASCII, UTF-16BE in hex for anything else.
    static func text(_ value: String) -> PDFValue {
        guard value.unicodeScalars.allSatisfy({ $0.value < 0x80 }) else {
            let digits = Array("0123456789ABCDEF".utf8)
            var raw: [UInt8] = Array("<FEFF".utf8)
            for unit in value.utf16 {
                for shift in [12, 8, 4, 0] { raw.append(digits[Int(unit >> UInt16(shift)) & 0xF]) }
            }
            raw.append(UInt8(ascii: ">"))
            return .string(raw)
        }
        let bytes = Array(value.utf8)
        var raw: [UInt8] = [UInt8(ascii: "(")]
        for byte in bytes {
            switch byte {
            case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "\\"): raw += [UInt8(ascii: "\\"), byte]
            case 0x0D: raw += Array("\\r".utf8)
            case 0x0A: raw += Array("\\n".utf8)
            default: raw.append(byte)
            }
        }
        raw.append(UInt8(ascii: ")"))
        return .string(raw)
    }
}

/// A dictionary with its entries in source order. Keys are compared without `#xx` escapes; the last of
/// two equal keys counts, as it does for the readers that accept such a file.
struct PDFDict {
    var entries: [(key: String, value: PDFValue)] = []

    init(_ entries: [(key: String, value: PDFValue)] = []) { self.entries = entries }

    static func decodedName(_ raw: String) -> String {
        guard raw.contains("#") else { return raw }
        let bytes = Array(raw.utf8)
        var out: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "#"), index + 2 < bytes.count,
               let high = PDFParser.hexValue(bytes[index + 1]), let low = PDFParser.hexValue(bytes[index + 2]) {
                out.append(high << 4 | low)
                index += 3
            } else {
                out.append(bytes[index])
                index += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    subscript(_ key: String) -> PDFValue? {
        get { entries.last { Self.decodedName($0.key) == key }?.value }
        set {
            let first = entries.firstIndex { Self.decodedName($0.key) == key }
            guard let newValue else {
                entries.removeAll { Self.decodedName($0.key) == key }
                return
            }
            if let first {
                // The first of several equal keys keeps its place; the others go.
                var kept: [(key: String, value: PDFValue)] = []
                for (index, entry) in entries.enumerated() {
                    if index == first {
                        kept.append((entry.key, newValue))
                    } else if Self.decodedName(entry.key) != key {
                        kept.append(entry)
                    }
                }
                entries = kept
            } else {
                entries.append((key, newValue))
            }
        }
    }

    var serialized: String { PDFValue.dict(self).serialized }
}

struct PDFSyntaxError: Error {
    let offset: Int
}

/// Reads PDF objects from bytes. `position` moves past what was read.
struct PDFParser {
    let bytes: [UInt8]
    var position: Int
    /// Exact source span of a top-level dictionary's /Contents value, including its delimiters.
    private(set) var contentsRange: Range<Int>?

    init(_ bytes: [UInt8], at position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    /// Bytes as text, one character per byte.
    static func latin1<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    /// The reverse of `latin1`: one byte per character. Text read from a file goes back as the bytes it was,
    /// where UTF-8 would write two bytes for each one above 0x7F (a name, an /ID).
    static func bytes(_ text: String) -> [UInt8] {
        text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
    }

    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "["),
             UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"), UInt8(ascii: "%"):
            return true
        default:
            return false
        }
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    private func failure() -> PDFSyntaxError { PDFSyntaxError(offset: position) }

    /// White space and comments.
    mutating func skipSpace() {
        while position < bytes.count {
            let byte = bytes[position]
            if Self.isSpace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while position < bytes.count, bytes[position] != 0x0A, bytes[position] != 0x0D { position += 1 }
            } else {
                return
            }
        }
    }

    /// The characters up to the next white space or delimiter.
    mutating func regularToken() -> String {
        let start = position
        while position < bytes.count, !Self.isSpace(bytes[position]), !Self.isDelimiter(bytes[position]) {
            position += 1
        }
        return Self.latin1(bytes[start..<position])
    }

    /// True, and past it, when the next token is exactly `keyword`.
    mutating func take(_ keyword: String) -> Bool {
        let save = position
        skipSpace()
        let word = Array(keyword.utf8)
        guard position + word.count <= bytes.count, Array(bytes[position..<(position + word.count)]) == word else {
            position = save
            return false
        }
        let after = position + word.count
        if after < bytes.count, !Self.isSpace(bytes[after]), !Self.isDelimiter(bytes[after]) {
            position = save
            return false
        }
        position = after
        return true
    }

    mutating func unsignedInteger() throws -> Int {
        skipSpace()
        let save = position
        let token = regularToken()
        guard !token.isEmpty, token.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
              let value = Int(token) else {
            position = save
            throw failure()
        }
        return value
    }

    private static func isNumber(_ token: String) -> Bool {
        var digits = 0
        for (index, byte) in token.utf8.enumerated() {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digits += 1
            case UInt8(ascii: "+"), UInt8(ascii: "-"): if index != 0 { return false }
            case UInt8(ascii: "."): break
            default: return false
            }
        }
        return digits > 0
    }

    mutating func value(depth: Int = 0) throws -> PDFValue {
        guard depth < 200 else { throw failure() }
        if depth == 0 { contentsRange = nil }
        skipSpace()
        guard position < bytes.count else { throw failure() }
        switch bytes[position] {
        case UInt8(ascii: "<"):
            if position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "<") {
                position += 2
                var dict = PDFDict()
                while true {
                    skipSpace()
                    guard position < bytes.count else { throw failure() }
                    if bytes[position] == UInt8(ascii: ">") {
                        guard position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: ">") else { throw failure() }
                        position += 2
                        return .dict(dict)
                    }
                    guard bytes[position] == UInt8(ascii: "/") else { throw failure() }
                    position += 1
                    let key = "/" + regularToken()
                    skipSpace()
                    let start = position
                    let entry = try value(depth: depth + 1)
                    if depth == 0, PDFDict.decodedName(key) == "/Contents" { contentsRange = start..<position }
                    dict.entries.append((key, entry))
                }
            }
            let start = position
            position += 1
            while position < bytes.count, bytes[position] != UInt8(ascii: ">") {
                guard Self.hexValue(bytes[position]) != nil || Self.isSpace(bytes[position]) else { throw failure() }
                position += 1
            }
            guard position < bytes.count else { throw failure() }
            position += 1
            return .string(Array(bytes[start..<position]))
        case UInt8(ascii: "("):
            let start = position
            var open = 0
            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                if byte == UInt8(ascii: "\\") {
                    position += 1
                } else if byte == UInt8(ascii: "(") {
                    open += 1
                } else if byte == UInt8(ascii: ")") {
                    open -= 1
                    if open == 0 { return .string(Array(bytes[start..<min(position, bytes.count)])) }
                }
            }
            throw failure()
        case UInt8(ascii: "/"):
            position += 1
            return .name("/" + regularToken())
        case UInt8(ascii: "["):
            position += 1
            var items: [PDFValue] = []
            while true {
                skipSpace()
                guard position < bytes.count else { throw failure() }
                if bytes[position] == UInt8(ascii: "]") {
                    position += 1
                    return .array(items)
                }
                items.append(try value(depth: depth + 1))
            }
        default:
            let token = regularToken()
            switch token {
            case "": throw failure()
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default: break
            }
            guard Self.isNumber(token) else { throw failure() }
            // "12 0 R" is a reference; "12 0" followed by anything else is two numbers.
            if let number = Int(token), number >= 0, !token.hasPrefix("+") {
                let save = position
                if let generation = try? unsignedInteger(), take("R") { return .ref(number, generation) }
                position = save
            }
            return .number(token)
        }
    }

    /// `N G obj` and the object after it. `stream` is the offset of the first byte of stream data when the
    /// object is a stream; the caller finds its end from /Length.
    mutating func indirectObject() throws -> (number: Int, generation: Int, value: PDFValue, stream: Int?) {
        let number = try unsignedInteger()
        let generation = try unsignedInteger()
        guard take("obj") else { throw failure() }
        let value = try value()
        let save = position
        guard take("stream") else {
            position = save
            return (number, generation, value, nil)
        }
        // The keyword is followed by CR LF or LF; the data starts right after it.
        if position < bytes.count, bytes[position] == 0x0D { position += 1 }
        if position < bytes.count, bytes[position] == 0x0A { position += 1 }
        return (number, generation, value, position)
    }
}
