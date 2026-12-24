import Foundation

/// Why a PDF cannot be signed, as the text of `CardError.signFailed`. Apps compare with these to show their
/// own wording.
public enum PDFSigningFailure {
    /// The file has an /Encrypt entry: a password, or restrictions on printing and editing. The vendor suite
    /// refuses these too. A signature written without encrypting its own objects would break the file.
    public static let encrypted = "The PDF is protected with a password or restrictions and cannot be signed"
    public static let damaged = "The PDF is damaged or has a structure that is not supported"
    /// The picture chosen for the stamp is not an SVG file the stamp can draw (see `SVGEmblem`).
    public static let emblem = "The stamp picture is not a supported SVG file"
}

/// Where the objects of a PDF are (ISO 32000-1 §7.5): classic cross-reference tables, cross-reference
/// streams, object streams, hybrid files, incremental updates and linearized files, whose last trailer in
/// the file is not the one that names the catalog. Objects are read on request.
///
/// A file whose cross-reference data cannot be followed is read once from start to end instead, as viewers
/// do, and counts as `rebuilt`.
final class PDFStructure {
    enum Location: Equatable {
        case free(next: Int)
        case offset(Int, generation: Int)
        case compressed(stream: Int, index: Int)
    }

    let bytes: [UInt8]
    private(set) var locations: [Int: Location] = [:]
    /// The newest value of each trailer entry along the chain of cross-reference sections.
    private(set) var trailer = PDFDict()
    /// The number after the file's last `startxref`: what `/Prev` of an update names.
    let lastXRefOffset: Int?
    /// Only sections reached via startxref and /Prev may identify a signed revision.
    private(set) var revisionOffsets = Set<Int>()
    private(set) var hasCompleteTrailer = false
    private let allowRebuild: Bool
    /// The newest cross-reference section is a stream, so an update is written as one too.
    private(set) var usesXRefStream = false
    private(set) var rebuilt = false
    private(set) var nextObjectNumber = 1

    private var objectStreams: [Int: (data: [UInt8], index: [(number: Int, offset: Int)])] = [:]
    private var cache: [Int: PDFValue] = [:]

    static func damaged() -> CardError { .signFailed(PDFSigningFailure.damaged) }

    /// No file has more objects than this. A larger number in a table, a size or an object's header is not
    /// believed, so sums of such numbers stay far inside `Int`.
    static let objectNumberLimit = Int(Int32.max)

    /// How many objects a file of this size is believed to list, and how many bytes its object streams may
    /// unpack to in all. A few kilobytes of compressed zeros can otherwise claim millions of table entries or
    /// gigabytes of objects. Past either limit the table is not believed (the file is then read by scanning it)
    /// or the file is refused as damaged. The limits are far above what a writer produces.
    var entryLimit: Int { min(8_388_608, 65_536 + bytes.count) }
    var unpackedLimit: Int { 8 * 1_048_576 + 64 * bytes.count }
    private var unpacked = 0

    /// Bytes before `%PDF-`. Readers count every offset from the header, so `bytes` starts there and the
    /// offsets of an update are written the same way. Zero in an ordinary file.
    let origin: Int

    /// Signature verification requires an authoritative cross-reference chain. Only signing may
    /// repair a broken input and append a fresh cross-reference section.
    init(_ data: Data, allowRebuild: Bool = true) throws {
        self.allowRebuild = allowRebuild
        let all = [UInt8](data)
        guard let header = Self.find("%PDF-", in: all, from: 0, to: min(all.count, 1024)) else { throw Self.damaged() }
        origin = header
        bytes = header == 0 ? all : Array(all[header...])
        if let keyword = Self.findLast("startxref", in: bytes) {
            var parser = PDFParser(bytes, at: keyword + 9)
            lastXRefOffset = try? parser.unsignedInteger()
            var start = parser.position, end = bytes.count
            while start < end, PDFParser.isSpace(bytes[start]) { start += 1 }
            while end > start, PDFParser.isSpace(bytes[end - 1]) { end -= 1 }
            hasCompleteTrailer = bytes[start..<end].elementsEqual("%%EOF".utf8)
        } else {
            lastXRefOffset = nil
        }
        do {
            guard let lastXRefOffset else { throw Self.damaged() }
            try loadChain(from: lastXRefOffset)
            // An encrypted file is refused by the signer; its objects cannot be read here.
            if !isEncrypted { _ = try catalog() }
        } catch {
            guard allowRebuild else { throw error }
            try rebuild()
            if !isEncrypted { _ = try catalog() }
        }
    }

    var isEncrypted: Bool { trailer["/Encrypt"] != nil }

    func root() throws -> (number: Int, generation: Int) {
        guard let root = trailer["/Root"]?.refValue else { throw Self.damaged() }
        return root
    }

    func catalog() throws -> PDFDict {
        guard let catalog = try object(root().number).dictValue, catalog["/Pages"] != nil else { throw Self.damaged() }
        return catalog
    }

    func generation(of number: Int) -> Int {
        if case .offset(_, let generation)? = locations[number] { return generation }
        return 0
    }

    // MARK: - Objects

    /// The object, or null when the file does not define it (§7.3.10).
    func object(_ number: Int, depth: Int = 0) throws -> PDFValue {
        if let cached = cache[number] { return cached }
        guard depth < 32 else { throw Self.damaged() }
        var value = PDFValue.null
        switch locations[number] {
        case nil, .free?:
            break
        case .offset(let offset, let generation)?:
            guard offset >= 0, offset < bytes.count else { throw Self.damaged() }
            var parser = PDFParser(bytes, at: offset)
            guard let object = try? parser.indirectObject(), object.number == number,
                  allowRebuild || object.generation == generation else { throw Self.damaged() }
            value = object.value
        case .compressed(let stream, let index)?:
            let container = try objectStream(stream, depth: depth + 1)
            let matches = container.index.indices.contains(index) && container.index[index].number == number
            guard matches || allowRebuild else { throw Self.damaged() }
            let slot = matches ? container.index[index] : container.index.first { $0.number == number }
            guard let slot, slot.offset < container.data.count else { throw Self.damaged() }
            var parser = PDFParser(container.data, at: slot.offset)
            guard let parsed = try? parser.value() else { throw Self.damaged() }
            value = parsed
        }
        cache[number] = value
        return value
    }

    /// Follows references until an object that is not one.
    func resolve(_ value: PDFValue?, depth: Int = 0) throws -> PDFValue? {
        guard let value else { return nil }
        guard case .ref(let number, _) = value else { return value }
        guard depth < 16 else { throw Self.damaged() }
        return try resolve(object(number, depth: depth + 1), depth: depth + 1)
    }

    private func objectStream(_ number: Int, depth: Int) throws -> (data: [UInt8], index: [(number: Int, offset: Int)]) {
        if let known = objectStreams[number] { return known }
        guard case .offset(let offset, _)? = locations[number], offset >= 0, offset < bytes.count else { throw Self.damaged() }
        var parser = PDFParser(bytes, at: offset)
        guard let object = try? parser.indirectObject(), object.number == number, let dict = object.value.dictValue,
              let start = object.stream, let count = dict["/N"]?.intValue, let first = dict["/First"]?.intValue,
              count >= 0, count <= 1_000_000, first >= 0 else { throw Self.damaged() }
        let data = try decodedStream(dict, from: start, depth: depth)
        guard first <= data.count, data.count <= unpackedLimit - unpacked else { throw Self.damaged() }
        unpacked += data.count
        var header = PDFParser(data, at: 0)
        var index: [(number: Int, offset: Int)] = []
        for _ in 0..<count {
            guard let member = try? header.unsignedInteger(), let relative = try? header.unsignedInteger(),
                  member <= Self.objectNumberLimit, relative <= data.count else { throw Self.damaged() }
            index.append((member, first + relative))
        }
        objectStreams[number] = (data, index)
        return (data, index)
    }

    // MARK: - Streams

    private func rawStream(_ dict: PDFDict, from start: Int, depth: Int) throws -> [UInt8] {
        guard start <= bytes.count else { throw Self.damaged() }
        var length: Int?
        switch dict["/Length"] {
        case .number?: length = dict["/Length"]?.intValue
        case .ref(let number, _)?: length = (try? object(number, depth: depth + 1))?.intValue
        default: break
        }
        if let length, length >= 0, length <= bytes.count - start {
            var parser = PDFParser(bytes, at: start + length)
            if parser.take("endstream") { return Array(bytes[start..<(start + length)]) }
        }
        // /Length is missing or wrong: the data ends before the next "endstream".
        guard var end = Self.find("endstream", in: bytes, from: start, to: bytes.count) else { throw Self.damaged() }
        if end > start, bytes[end - 1] == 0x0A { end -= 1 }
        if end > start, bytes[end - 1] == 0x0D { end -= 1 }
        return Array(bytes[start..<end])
    }

    private func decodedStream(_ dict: PDFDict, from start: Int, depth: Int) throws -> [UInt8] {
        var data = try rawStream(dict, from: start, depth: depth)
        var filters: [String] = []
        // The depth goes along: a filter kept in the very object stream it describes ends as "damaged",
        // not as a call that never returns.
        switch try resolve(dict["/Filter"], depth: depth + 1) {
        case .name(let name)?: filters = [PDFDict.decodedName(name)]
        case .array(let items)?: filters = items.compactMap(\.nameValue)
        default: break
        }
        var parameters: [PDFDict?] = []
        switch try resolve(dict["/DecodeParms"], depth: depth + 1) {
        case .dict(let single)?: parameters = [single]
        case .array(let items)?: parameters = try items.map { try resolve($0, depth: depth + 1)?.dictValue }
        default: break
        }
        for (position, filter) in filters.enumerated() {
            switch filter {
            case "/FlateDecode", "/Fl":
                guard let inflated = try? Inflate.zlib(data) else { throw Self.damaged() }
                data = try Self.withoutPredictor(inflated, parameters.indices.contains(position) ? parameters[position] : nil)
            case "/ASCIIHexDecode", "/AHx":
                var digits: [UInt8] = []
                for byte in data {
                    if byte == UInt8(ascii: ">") { break }
                    if let value = PDFParser.hexValue(byte) { digits.append(value) }
                }
                if digits.count % 2 == 1 { digits.append(0) }
                data = stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
            default:
                throw Self.damaged()
            }
        }
        return data
    }

    /// PNG predictors (10–15), the ones cross-reference and object streams use.
    private static func withoutPredictor(_ data: [UInt8], _ parameters: PDFDict?) throws -> [UInt8] {
        let predictor = parameters?["/Predictor"]?.intValue ?? 1
        guard predictor != 1 else { return data }
        let colors = parameters?["/Colors"]?.intValue ?? 1
        let bits = parameters?["/BitsPerComponent"]?.intValue ?? 8
        let columns = parameters?["/Columns"]?.intValue ?? 1
        // Bounds first: the three numbers come from the file, and their product must not leave Int.
        guard predictor >= 10, (1...32).contains(colors), (1...16).contains(bits), columns > 0, columns <= data.count else {
            throw damaged()
        }
        let pixel = max(1, colors * bits / 8)
        let row = (colors * bits * columns + 7) / 8
        guard row <= data.count else { throw damaged() }
        var out: [UInt8] = []
        out.reserveCapacity(data.count)
        var previous = [UInt8](repeating: 0, count: row)
        var position = 0
        while position + 1 + row <= data.count {
            let kind = data[position]
            var current = Array(data[(position + 1)..<(position + 1 + row)])
            switch kind {
            case 0:
                break
            case 1:
                if pixel < row { for index in pixel..<row { current[index] = current[index] &+ current[index - pixel] } }
            case 2:
                for index in 0..<row { current[index] = current[index] &+ previous[index] }
            case 3:
                for index in 0..<row {
                    let left = index >= pixel ? Int(current[index - pixel]) : 0
                    current[index] = current[index] &+ UInt8((left + Int(previous[index])) / 2)
                }
            case 4:
                for index in 0..<row {
                    let left = index >= pixel ? Int(current[index - pixel]) : 0
                    let up = Int(previous[index])
                    let corner = index >= pixel ? Int(previous[index - pixel]) : 0
                    let estimate = left + up - corner
                    let toLeft = abs(estimate - left), toUp = abs(estimate - up), toCorner = abs(estimate - corner)
                    let chosen = toLeft <= toUp && toLeft <= toCorner ? left : (toUp <= toCorner ? up : corner)
                    current[index] = current[index] &+ UInt8(chosen)
                }
            default:
                throw damaged()
            }
            out += current
            previous = current
            position += 1 + row
        }
        return out
    }

    // MARK: - Cross-reference chain

    private struct Section {
        var entries: [Int: Location]
        var trailer: PDFDict
        var isStream: Bool
    }

    private func loadChain(from first: Int) throws {
        var pending = [first]
        var seen = Set<Int>()
        var newest = true
        var sizes: [Int] = []
        while !pending.isEmpty {
            let offset = pending.removeFirst()
            guard seen.insert(offset).inserted else {
                guard allowRebuild else { throw Self.damaged() }
                continue
            }
            guard seen.count <= 4096 else { throw Self.damaged() }
            var section = try readSection(at: offset)
            revisionOffsets.insert(offset)
            if !allowRebuild { try section.trailer.requireUniqueKeys(["/Root", "/Prev", "/XRefStm", "/Encrypt"]) }
            if newest { usesXRefStream = section.isStream; newest = false }
            // Hybrid file: the stream named by /XRefStm supplies what this table lists as free.
            if !section.isStream, let hybrid = section.trailer["/XRefStm"]?.intValue, seen.insert(hybrid).inserted {
                let extra = try readSection(at: hybrid)
                for (number, location) in extra.entries {
                    if case .offset? = section.entries[number] { continue }
                    if case .free = location { continue }
                    section.entries[number] = location
                }
            }
            for (number, location) in section.entries where locations[number] == nil { locations[number] = location }
            guard locations.count <= entryLimit else { throw Self.damaged() }
            for entry in section.trailer.entries {
                let key = PDFDict.decodedName(entry.key)
                if key == "/Size", let size = entry.value.intValue, size <= Self.objectNumberLimit { sizes.append(size) }
                if ["/Root", "/Info", "/ID", "/Encrypt"].contains(key), trailer[key] == nil { trailer[key] = entry.value }
            }
            if let previous = section.trailer["/Prev"]?.intValue { pending.append(previous) }
        }
        nextObjectNumber = max((sizes.max() ?? 1), (locations.keys.max() ?? 0) + 1)
    }

    private func readSection(at offset: Int) throws -> Section {
        guard offset >= 0, offset < bytes.count else { throw Self.damaged() }
        var parser = PDFParser(bytes, at: offset)
        do {
            if parser.take("xref") {
                var entries: [Int: Location] = [:]
                while !parser.take("trailer") {
                    var start = try parser.unsignedInteger()
                    let count = try parser.unsignedInteger()
                    guard count <= 8_388_608, start <= Self.objectNumberLimit else { throw Self.damaged() }
                    for index in 0..<count {
                        let position = try parser.unsignedInteger()
                        let generation = try parser.unsignedInteger()
                        let free: Bool
                        if parser.take("n") { free = false } else if parser.take("f") { free = true } else { throw Self.damaged() }
                        // Some writers number the first subsection from 1 although it starts with the free head.
                        if index == 0, start == 1, free, generation == 65535 { start = 0 }
                        let number = start + index
                        guard entries[number] == nil else {
                            guard allowRebuild else { throw Self.damaged() }
                            continue
                        }
                        entries[number] = free || position == 0 ? .free(next: position) : .offset(position, generation: generation)
                    }
                }
                guard let trailer = try parser.value().dictValue else { throw Self.damaged() }
                return Section(entries: entries, trailer: trailer, isStream: false)
            }
            let object = try parser.indirectObject()
            guard let dict = object.value.dictValue, let start = object.stream, dict["/Type"]?.nameValue == "/XRef",
                  let widths = dict["/W"]?.arrayValue?.compactMap(\.intValue), widths.count == 3,
                  widths.allSatisfy({ (0...8).contains($0) }), widths[1] > 0 else { throw Self.damaged() }
            let data = try decodedStream(dict, from: start, depth: 0)
            let size = dict["/Size"]?.intValue ?? 0
            let ranges = dict["/Index"]?.arrayValue?.compactMap(\.intValue) ?? [0, size]
            guard ranges.count % 2 == 0 else { throw Self.damaged() }
            let width = widths[0] + widths[1] + widths[2]
            guard data.count / width <= entryLimit else { throw Self.damaged() }
            var entries: [Int: Location] = [:]
            var position = 0
            func field(_ length: Int) -> Int {
                var value = 0
                for _ in 0..<length { value = value << 8 | Int(data[position]); position += 1 }
                return value
            }
            for pair in stride(from: 0, to: ranges.count, by: 2) {
                let first = ranges[pair], count = ranges[pair + 1]
                guard first >= 0, count >= 0, first <= Self.objectNumberLimit, count <= Self.objectNumberLimit else {
                    throw Self.damaged()
                }
                for index in 0..<count {
                    guard position + width <= data.count else { break }
                    let kind = widths[0] == 0 ? 1 : field(widths[0])
                    let second = field(widths[1])
                    let third = field(widths[2])
                    let number = first + index
                    guard entries[number] == nil else {
                        guard allowRebuild else { throw Self.damaged() }
                        continue
                    }
                    switch kind {
                    case 0: entries[number] = .free(next: second)
                    case 1: entries[number] = second == 0 ? .free(next: 0) : .offset(second, generation: third)
                    case 2: entries[number] = .compressed(stream: second, index: third)
                    default: break   // an unknown type is a reference to the null object
                    }
                }
            }
            return Section(entries: entries, trailer: dict, isStream: true)
        } catch {
            throw Self.damaged()
        }
    }

    // MARK: - Reading the whole file when the cross-reference data is unusable

    private func rebuild() throws {
        locations = [:]
        trailer = PDFDict()
        cache = [:]
        objectStreams = [:]
        unpacked = 0
        rebuilt = true
        usesXRefStream = false

        func digit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
        var found: [(number: Int, generation: Int, offset: Int)] = []
        var index = 0
        let keyword = Array("obj".utf8)
        while let at = Self.find(keyword, in: bytes, from: index, to: bytes.count) {
            index = at + 3
            if index < bytes.count, !PDFParser.isSpace(bytes[index]), !PDFParser.isDelimiter(bytes[index]) { continue }
            var cursor = at - 1
            guard cursor >= 0, PDFParser.isSpace(bytes[cursor]) else { continue }
            while cursor >= 0, PDFParser.isSpace(bytes[cursor]) { cursor -= 1 }
            let generationEnd = cursor
            while cursor >= 0, digit(bytes[cursor]) { cursor -= 1 }
            guard cursor < generationEnd, cursor >= 0, PDFParser.isSpace(bytes[cursor]) else { continue }
            let generationStart = cursor + 1
            while cursor >= 0, PDFParser.isSpace(bytes[cursor]) { cursor -= 1 }
            let numberEnd = cursor
            while cursor >= 0, digit(bytes[cursor]) { cursor -= 1 }
            guard cursor < numberEnd, cursor < 0 || PDFParser.isSpace(bytes[cursor]) || PDFParser.isDelimiter(bytes[cursor]),
                  let number = Int(PDFParser.latin1(bytes[(cursor + 1)...numberEnd])), number <= Self.objectNumberLimit,
                  let generation = Int(PDFParser.latin1(bytes[generationStart...generationEnd])) else { continue }
            found.append((number, generation, cursor + 1))
        }
        // Text inside a stream can look like an object header: skip what lies inside stream data.
        var outside: [(number: Int, generation: Int, offset: Int)] = []
        var dataEnd = 0
        for object in found where object.offset >= dataEnd {
            outside.append(object)
            var parser = PDFParser(bytes, at: object.offset)
            guard let parsed = try? parser.indirectObject(), let start = parsed.stream else { continue }
            if case .number? = parsed.value.dictValue?["/Length"], let length = parsed.value.dictValue?["/Length"]?.intValue,
               length >= 0, start <= bytes.count, length <= bytes.count - start {
                var after = PDFParser(bytes, at: start + length)
                if after.take("endstream") { dataEnd = start + length; continue }
            }
            dataEnd = Self.find("endstream", in: bytes, from: start, to: bytes.count) ?? start
        }
        found = outside
        guard !found.isEmpty else { throw Self.damaged() }
        // Later in the file is newer.
        for object in found { locations[object.number] = .offset(object.offset, generation: object.generation) }

        var trailers: [(offset: Int, dict: PDFDict)] = []
        var search = 0
        while let at = Self.find("trailer", in: bytes, from: search, to: bytes.count) {
            search = at + 7
            var parser = PDFParser(bytes, at: search)
            if let dict = (try? parser.value())?.dictValue { trailers.append((at, dict)) }
        }
        var compressed: [Int: (stream: Int, index: Int, offset: Int)] = [:]
        for object in found {
            guard case .offset(let offset, _)? = locations[object.number], offset == object.offset else { continue }
            var parser = PDFParser(bytes, at: object.offset)
            guard let parsed = try? parser.indirectObject(), let dict = parsed.value.dictValue, parsed.stream != nil else { continue }
            switch dict["/Type"]?.nameValue {
            case "/XRef"?:
                trailers.append((object.offset, dict))
            case "/ObjStm"?:
                guard let members = try? objectStream(object.number, depth: 0).index else { continue }
                for (position, member) in members.enumerated() {
                    if let known = compressed[member.number], known.offset > object.offset { continue }
                    compressed[member.number] = (object.number, position, object.offset)
                    guard compressed.count <= entryLimit else { throw Self.damaged() }
                }
            default:
                break
            }
        }
        for (number, member) in compressed {
            if case .offset(let offset, _)? = locations[number], offset > member.offset { continue }
            locations[number] = .compressed(stream: member.stream, index: member.index)
            usesXRefStream = true
        }
        for candidate in trailers.sorted(by: { $0.offset < $1.offset }) {
            for key in ["/Root", "/Info", "/ID", "/Encrypt"] {
                if let value = candidate.dict[key] { trailer[key] = value }
            }
        }
        nextObjectNumber = (locations.keys.max() ?? 0) + 1
    }

    // MARK: - Byte search

    static func find(_ text: String, in bytes: [UInt8], from: Int, to: Int) -> Int? {
        find(Array(text.utf8), in: bytes, from: from, to: to)
    }

    static func find(_ pattern: [UInt8], in bytes: [UInt8], from: Int, to: Int) -> Int? {
        guard let first = pattern.first, from >= 0 else { return nil }
        let last = min(to, bytes.count) - pattern.count
        guard from <= last else { return nil }
        return bytes.withUnsafeBufferPointer { buffer in
            var index = from
            while index <= last {
                if buffer[index] == first {
                    var matched = true
                    for offset in 1..<pattern.count where buffer[index + offset] != pattern[offset] {
                        matched = false
                        break
                    }
                    if matched { return index }
                }
                index += 1
            }
            return nil
        }
    }

    static func findLast(_ text: String, in bytes: [UInt8]) -> Int? {
        let pattern = Array(text.utf8)
        guard bytes.count >= pattern.count else { return nil }
        var index = bytes.count - pattern.count
        while index >= 0 {
            if bytes[index] == pattern[0], Array(bytes[index..<(index + pattern.count)]) == pattern { return index }
            index -= 1
        }
        return nil
    }
}

/// The objects one signature adds to a PDF, and the cross-reference section that makes them part of it.
/// The original bytes stay as they are; everything is appended (§7.5.6).
struct PDFIncrement {
    private let document: PDFStructure
    private var objects: [(number: Int, generation: Int, bytes: [UInt8])] = []
    private(set) var next: Int

    init(_ document: PDFStructure) {
        self.document = document
        next = document.nextObjectNumber
    }

    /// The next free object number. A file whose numbers already reach the limit gets none: a reader, this one
    /// included, would not find an object numbered above it.
    mutating func allocate() throws -> Int {
        guard next <= PDFStructure.objectNumberLimit else { throw PDFStructure.damaged() }
        defer { next += 1 }
        return next
    }

    /// `body` is what stands between `obj` and `endobj`. An object number that exists keeps its generation.
    mutating func put(_ number: Int, _ body: String) {
        let generation = document.generation(of: number)
        let text = "\(number) \(generation) obj\n\(body)\nendobj\n"
        // Bodies are Latin-1 text: one character per byte, as the values copied from the file were read.
        objects.append((number, generation, PDFParser.bytes(text)))
    }

    /// Offset, from the start of the appended bytes, of the first occurrence of `marker` inside object `number`.
    func position(of marker: String, inObject number: Int) -> Int? {
        var offset = 1
        for object in objects {
            if object.number == number {
                return PDFStructure.find(marker, in: object.bytes, from: 0, to: object.bytes.count).map { offset + $0 }
            }
            offset += object.bytes.count
        }
        return nil
    }

    /// Everything to append after the original file, which ends at `appendOffset`.
    mutating func finish(appendOffset: Int) throws -> [UInt8] {
        var out: [UInt8] = [0x0A]
        var offsets: [Int: (offset: Int, generation: Int)] = [:]
        for object in objects {
            offsets[object.number] = (appendOffset + out.count, object.generation)
            out += object.bytes
        }
        let root = try document.root()
        var tail = "/Root \(root.number) \(root.generation) R"
        if !document.rebuilt, let previous = document.lastXRefOffset { tail += " /Prev \(previous)" }
        if let info = document.trailer["/Info"], case .ref = info { tail += " /Info \(info.serialized)" }
        if let id = document.trailer["/ID"]?.arrayValue, id.count == 2 { tail += " /ID \(PDFValue.array(id).serialized)" }

        // A rebuilt file gets a section that lists every object, so the result has sound cross-references.
        var listed: [Int: PDFStructure.Location] = [:]
        if document.rebuilt {
            for (number, location) in document.locations where number > 0 {
                if case .free = location { continue }
                listed[number] = location
            }
        }
        for (number, entry) in offsets { listed[number] = .offset(entry.offset, generation: entry.generation) }
        let numbers = listed.keys.sorted()

        let start = appendOffset + out.count
        guard start < Int(UInt32.max) else { throw PDFStructure.damaged() }
        if document.usesXRefStream {
            let stream = try allocate()
            listed[stream] = .offset(start, generation: 0)
            var rows: [UInt8] = []
            var index: [String] = []
            var run: (first: Int, count: Int)?
            for number in numbers + [stream] {
                if let open = run, open.first + open.count == number {
                    run = (open.first, open.count + 1)
                } else {
                    if let open = run { index.append("\(open.first) \(open.count)") }
                    run = (number, 1)
                }
                switch listed[number] {
                case .offset(let offset, let generation)?:
                    rows += [1, UInt8(offset >> 24 & 0xFF), UInt8(offset >> 16 & 0xFF), UInt8(offset >> 8 & 0xFF), UInt8(offset & 0xFF),
                             UInt8(generation >> 8 & 0xFF), UInt8(generation & 0xFF)]
                case .compressed(let container, let slot)?:
                    rows += [2, UInt8(container >> 24 & 0xFF), UInt8(container >> 16 & 0xFF), UInt8(container >> 8 & 0xFF), UInt8(container & 0xFF),
                             UInt8(slot >> 8 & 0xFF), UInt8(slot & 0xFF)]
                default:
                    rows += [0, 0, 0, 0, 0, 0xFF, 0xFF]
                }
            }
            if let open = run { index.append("\(open.first) \(open.count)") }
            out += PDFParser.bytes("\(stream) 0 obj\n<</Type/XRef /Size \(next) \(tail) /W[1 4 2] /Index[\(index.joined(separator: " "))] /Length \(rows.count)>>\nstream\n")
            out += rows
            out += Array("\nendstream\nendobj\nstartxref\n\(start)\n%%EOF\n".utf8)
        } else {
            func padded(_ value: Int, _ width: Int) -> String {
                let text = String(value)
                return String(repeating: "0", count: max(0, width - text.count)) + text
            }
            var free = 0
            if !document.rebuilt, case .free(let nextFree)? = document.locations[0] { free = nextFree }
            var table = "xref\n0 1\n\(padded(free, 10)) 65535 f \n"
            for number in numbers {
                guard case .offset(let offset, let generation)? = listed[number] else { continue }
                table += "\(number) 1\n\(padded(offset, 10)) \(padded(generation, 5)) n \n"
            }
            table += "trailer\n<</Size \(next) \(tail)>>\nstartxref\n\(start)\n%%EOF\n"
            out += PDFParser.bytes(table)
        }
        return out
    }
}
