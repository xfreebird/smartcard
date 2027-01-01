import Foundation

/// Contents of ICAO Doc 9303 data groups. Parsing checks the encoding, not issuer authenticity.
/// Dates retain the century information supplied by the document (YYMMDD in DG1, YYYYMMDD in DG11).
public struct IdentityDocument: Sendable {
    public let documentNumber, surname, givenNames, nationality, issuingState, sex, birthDate, expiryDate: String
    public let portrait: Data
    public let birthPlace, address, personalNumber, fullName, fullBirthDate: String?

    private static let portraitLimit = 256 * 1024

    /// Fictional display records for the in-app demos. No reader, certificate,
    /// access credentials or persistent identity store participates.
    public static func demo(holder: String, index: Int, jpeg: Data) throws -> Self {
        let names = holder.uppercased().split(separator: " ", maxSplits: 1)
        guard let first = names.first, (0...99).contains(index),
              jpeg.count <= portraitLimit, jpeg.starts(with: [0xff, 0xd8]) else { throw Invalid.document }
        return Self(demoSurname: String(first), given: names.count > 1 ? String(names[1]) : "",
                    number: index + 1, jpeg: jpeg)
    }

    private init(demoSurname: String, given: String, number: Int, jpeg: Data) {
        surname = demoSurname
        givenNames = given
        fullName = [surname, givenNames].filter { !$0.isEmpty }.joined(separator: " ")
        documentNumber = String(format: "EA%06d", number)
        personalNumber = String(format: "TEST-%02d", number)
        nationality = "MDA"
        issuingState = "MDA"
        sex = "<"
        fullBirthDate = "19900915"
        birthDate = "900915"
        expiryDate = "350513"
        birthPlace = "Chișinău"
        address = "Strada Exemplu \(number), Chișinău"
        portrait = jpeg
    }

    public init(dg1: Data, dg2: Data, dg11: Data?) throws {
        guard dg1.count <= 128, dg2.count <= Self.portraitLimit, (dg11?.count ?? 0) <= 16_384 else { throw Invalid.document }
        let mrz = try Reader(dg1).only(0x61).only(0x5F1F)
        let bytes = Array(mrz.data)
        func letter(_ c: UInt8) -> Bool { (65...90).contains(c) }
        func alpha(_ c: UInt8) -> Bool { c == 60 || letter(c) }
        func field(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

        // Part 5 §4.2.2. The three 30-character TD1 lines are contiguous on the chip.
        guard bytes.count == 90, bytes.allSatisfy({ alpha($0) || (48...57).contains($0) }),
              [65, 67, 73].contains(bytes[0]), alpha(bytes[1]),
              bytes[2..<5].allSatisfy(alpha), bytes[45..<48].allSatisfy(alpha),
              [70, 77, 60].contains(bytes[37]), bytes[60...].allSatisfy(alpha) else { throw Invalid.document }
        issuingState = Self.words(field(2..<5))
        nationality = Self.words(field(45..<48))
        sex = field(37..<38)
        birthDate = field(30..<36)
        expiryDate = field(38..<44)
        let names = field(60..<90).components(separatedBy: "<<")
        surname = Self.words(names[0])
        givenNames = Self.words(names.dropFirst().joined(separator: "<"))
        guard !surname.isEmpty, !issuingState.isEmpty, !nationality.isEmpty,
              Self.validDate(birthDate), Self.validDate(expiryDate) else { throw Invalid.document }

        // Part 5 §4.2.4. A long number moves its check digit to the end of the continuation.
        var number = Array(bytes[5..<14])
        var digit = bytes[14]
        if digit == 60 {
            guard let end = bytes[15..<30].firstIndex(of: 60), end >= 17 else { throw Invalid.document }
            number += bytes[15..<(end - 1)]
            digit = bytes[end - 1]
        }
        documentNumber = Self.words(String(decoding: number, as: UTF8.self))
        var composite = Array(bytes[5..<37])
        composite += bytes[38..<45]
        composite += bytes[48..<59]
        guard !documentNumber.isEmpty, Self.check(number) == digit,
              Self.check(bytes[30..<36]) == bytes[36], Self.check(bytes[38..<44]) == bytes[44],
              Self.check(composite) == bytes[59] else { throw Invalid.document }

        portrait = try Self.readPortrait(dg2)
        let details = try dg11.map(Self.details) ?? [:]
        fullName = details[0x5F0E]
        personalNumber = details[0x5F10]
        birthPlace = details[0x5F11]
        address = details[0x5F42]
        fullBirthDate = details[0x5F2B]
        if let fullBirthDate, !fullBirthDate.hasSuffix(birthDate) { throw Invalid.document }
    }

    private static func words(_ text: String, separator: String = " ") -> String {
        text.split(separator: "<").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: separator)
    }

    private static func check(_ bytes: some Sequence<UInt8>) -> UInt8 {
        let weights = [7, 3, 1]
        var sum = 0
        for (index, c) in bytes.enumerated() {
            let value = c == 60 ? 0 : Int(c) - (c >= 65 ? 55 : 48)
            sum += value * weights[index % 3]
        }
        return UInt8(48 + sum % 10)
    }

    private static func validDate(_ date: String) -> Bool {
        guard [6, 8].contains(date.utf8.count), date.utf8.allSatisfy({ (48...57).contains($0) }),
              let year = Int(date.dropLast(4)), let month = Int(date.suffix(4).prefix(2)), let day = Int(date.suffix(2)),
              (1...12).contains(month), date.count == 6 || year > 0 else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...days[month - 1]).contains(day)
    }

    // Part 10, tables 71–72. Read only display fields. Other elements can be binary.
    private static func details(_ dg11: Data) throws -> [Int: String] {
        var group = try Reader(dg11).only(0x6B)
        var tags = Set<Int>()
        var listed: [Int]?
        var result = [Int: String]()
        while !group.data.isEmpty {
            let tag = try group.tag()
            var value = try group.value()
            guard tags.count < 24, tags.insert(tag).inserted else { throw Invalid.document }
            if tag == 0x5C {
                guard tags.count == 1, value.data.count <= 48 else { throw Invalid.document }
                var list = [Int]()
                while !value.data.isEmpty { list.append(try value.tag()) }
                listed = list
            } else if tag == 0x5F2B {
                // Legacy documents also use four packed decimal bytes.
                let date = value.data.count == 4 ? value.data.hexString : String(decoding: value.data, as: UTF8.self)
                guard date.count == 8, validDate(date) else { throw Invalid.document }
                result[tag] = date
            } else if [0x5F0E, 0x5F10, 0x5F11, 0x5F42].contains(tag) {
                guard value.data.count <= 99, let text = String(data: value.data, encoding: .utf8),
                      text.rangeOfCharacter(from: .controlCharacters) == nil else { throw Invalid.document }
                let formatted = words(text, separator: tag == 0x5F11 || tag == 0x5F42 ? ", " : " ")
                if !formatted.isEmpty { result[tag] = formatted }
            }
        }
        if let listed, listed.count != tags.count - 1 || Set(listed) != tags.subtracting([0x5C]) {
            throw Invalid.document
        }
        return result
    }

    // Part 10 §4.7.2.1. Follow each CBEFF template, without searching unrelated bytes for an image marker.
    private static func readPortrait(_ dg2: Data) throws -> Data {
        var group = try Reader(dg2).only(0x75).only(0x7F61)
        let count = try group.element(0x02).data
        guard count.count == 1, let instances = count.first, (1...9).contains(instances) else { throw Invalid.document }
        var portrait: Data?
        for _ in 0..<instances {
            var template = try group.element(0x7F60)
            var header = try template.element(0xA1)
            var fields = [Int: Data]()
            while !header.data.isEmpty {
                let tag = try header.tag()
                let bytes = try header.value().data
                guard (0x80...0x88).contains(tag), fields[tag] == nil, bytes.count <= 8 else { throw Invalid.document }
                fields[tag] = bytes
            }
            if let type = fields[0x81] {
                guard (1...3).contains(type.count), type.drop(while: { $0 == 0 }).elementsEqual([2]) else {
                    throw Invalid.document
                }
            }
            guard fields[0x87] == Data([1, 1]), fields[0x88] == Data([0, 8]),
                  [0x5F2E, 0x7F2E].contains(try template.tag()) else { throw Invalid.document }
            let record = try template.value()
            guard template.data.isEmpty else { throw Invalid.document }
            let image = try record.face()
            if portrait == nil { portrait = image }
        }
        guard group.data.isEmpty, let portrait else { throw Invalid.document }
        return portrait
    }

    /// ICAO Doc 9303-10 §4.7.7. A single declared JPEG, with no trailing data or competing images.
    static func handwriting(_ dg7: Data) throws -> Data {
        guard dg7.count <= portraitLimit else { throw Invalid.document }
        var group = try Reader(dg7).only(0x67)
        guard try group.element(0x02).data == Data([1]) else { throw Invalid.document }
        let image = try group.element(0x5F43)
        guard group.data.isEmpty else { throw Invalid.document }
        _ = try image.imageSize(0)
        return Data(image.data)
    }

    static func validateHandwriting(_ data: Data) throws {
        guard data.count <= portraitLimit else { throw Invalid.document }
        _ = try Reader(data).imageSize(0)
    }

    // Do not include document bytes or identifying fields in errors.
    private enum Invalid: Error { case document }

    /// A bounded, forward-only cursor. Each nested reader can see only its enclosing value.
    private struct Reader {
        var data: Data
        init(_ data: Data) { self.data = data }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= data.count else { throw Invalid.document }
            let part = data.prefix(count)
            data = data.dropFirst(count)
            return part
        }

        mutating func int(_ count: Int) throws -> Int {
            try take(count).reduce(0) { ($0 << 8) | Int($1) }
        }

        mutating func tag() throws -> Int {
            let first = try int(1)
            guard first != 0, first != 0xFF else { throw Invalid.document }
            if first & 31 != 31 { return first }
            let second = try int(1)
            guard (1...127).contains(second) else { throw Invalid.document }
            return first << 8 | second
        }

        mutating func value() throws -> Reader {
            var length = try int(1)
            if length >= 128 {
                let width = length - 128
                guard (1...3).contains(width), data.first != 0 else { throw Invalid.document }
                length = try int(width)
                guard length >= 128 else { throw Invalid.document }
            }
            return Reader(try take(length))
        }

        mutating func element(_ expected: Int) throws -> Reader {
            guard try tag() == expected else { throw Invalid.document }
            return try value()
        }

        func only(_ expected: Int) throws -> Reader {
            var copy = self
            let item = try copy.element(expected)
            guard copy.data.isEmpty else { throw Invalid.document }
            return item
        }

        // ISO/IEC 19794-5:2005 §§5.4–5.8. Lengths include the record or image's own length field.
        func face() throws -> Data {
            var record = self
            guard try record.take(4) == Data("FAC\0".utf8), try record.take(4) == Data("010\0".utf8),
                  try record.int(4) == data.count else { throw Invalid.document }
            let count = try record.int(2)
            guard (1...9).contains(count) else { throw Invalid.document }
            var first: Data?
            for _ in 0..<count {
                let length = try record.int(4)
                var face = Reader(try record.take(length - 4))
                let features = try face.int(2)
                _ = try face.take(14 + 8 * features)
                let kind = try face.int(1), format = try face.int(1)
                let width = try face.int(2), height = try face.int(2)
                _ = try face.take(6)
                guard kind <= 2, try face.imageSize(format) == (width, height) else { throw Invalid.document }
                if first == nil { first = Data(face.data) }
            }
            guard record.data.isEmpty, let first else { throw Invalid.document }
            return first
        }

        /// Check the encoded dimensions before handing compressed data to an image decoder.
        /// This checks framing, not the entropy-coded pixel data.
        func imageSize(_ format: Int) throws -> (Int, Int) {
            func boundedSize(_ width: Int, _ height: Int) throws -> (Int, Int) {
                guard (1...4096).contains(width), (1...4096).contains(height) else { throw Invalid.document }
                return (width, height)
            }
            var image = self
            var dimensions: (Int, Int)?
            if format == 0 {
                guard try image.int(2) == 0xFFD8, data.suffix(2) == Data([0xFF, 0xD9]) else { throw Invalid.document }
                for _ in 0..<128 {
                    let marker = try image.int(2)
                    guard marker > 0xFF00, marker < 0xFFFF else { throw Invalid.document }
                    let size = try image.int(2)
                    var segment = Reader(try image.take(size - 2))
                    if (0xFFC0...0xFFC2).contains(marker) {
                        guard dimensions == nil, try segment.int(1) == 8 else { throw Invalid.document }
                        let height = try segment.int(2)
                        dimensions = try boundedSize(segment.int(2), height)
                        let channels = try segment.int(1)
                        guard (1...4).contains(channels), segment.data.count == 3 * channels else { throw Invalid.document }
                    } else if marker == 0xFFDA {
                        guard let dimensions, size >= 8, image.data.count > 2 else { throw Invalid.document }
                        return dimensions
                    }
                }
                throw Invalid.document
            }
            guard format == 1 else { throw Invalid.document }
            // JPEG 2000, either a raw codestream or one inside a JP2 box.
            if !data.starts(with: [0xFF, 0x4F]) {
                guard try image.take(12) == Data([0, 0, 0, 12, 0x6A, 0x50, 32, 32, 13, 10, 0x87, 10]) else {
                    throw Invalid.document
                }
                var stream: Reader?
                for _ in 0..<64 {
                    if image.data.isEmpty { break }
                    let size = try image.int(4), type = try image.int(4)
                    var box = Reader(try image.take(size == 0 ? image.data.count : size - 8))
                    if type == 0x6A703268 { // jp2h
                        guard dimensions == nil, try box.int(4) == 22, try box.int(4) == 0x69686472, // ihdr
                              box.data.count >= 14 else { throw Invalid.document }
                        let height = try box.int(4)
                        dimensions = try boundedSize(box.int(4), height)
                    } else if type == 0x6A703263 { // jp2c
                        guard dimensions != nil, stream == nil else { throw Invalid.document }
                        stream = box
                    }
                }
                guard image.data.isEmpty, let stream else { throw Invalid.document }
                image = stream
            }
            guard try image.int(4) == 0xFF4FFF51, image.data.suffix(2) == Data([0xFF, 0xD9]) else { throw Invalid.document }
            let size = try image.int(2)
            var siz = Reader(try image.take(size - 2))
            _ = try siz.take(2)
            let x = try siz.int(4), y = try siz.int(4)
            let actual = try boundedSize(x - siz.int(4), y - siz.int(4))
            if let dimensions, dimensions != actual { throw Invalid.document }
            _ = try siz.take(16)
            let channels = try siz.int(2)
            guard (1...4).contains(channels), siz.data.count == 3 * channels, image.data.count > 2 else { throw Invalid.document }
            return actual
        }
    }
}

extension IdentityDocument: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "IdentityDocument(<redacted>)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

extension IdentityDocument {
    private static let previewHeader = Data([0x49, 0x44, 0x50, 1]) // IDP, version 1
    private static let previewLimit = portraitLimit + 1024

    /// For protected Keychain storage or an approved transfer over an encrypted link.
    /// Contains the certificate digest, 13 length-prefixed UTF-8 fields, the original
    /// portrait and a corruption checksum. No raw chip records are retained.
    public func savedPreview(certificateDER: Data) throws -> Data {
        guard (1...4096).contains(certificateDER.count) else { throw Invalid.document }
        return try encodedPreview(binding: certificateDER.sha256())
    }

    /// Both the NFC and contact interfaces present the same verified document and portrait.
    /// Keep this namespace independent of signing certificates, which can be renewed separately.
    public var documentReference: String {
        let fields = ["eSemnBun document v1", issuingState, documentNumber, birthDate, expiryDate]
        let bytes = Data(fields.joined(separator: "\u{0}").utf8) + portrait.sha256()
        return bytes.sha256().hexString.lowercased()
    }

    /// Match the holder before sharing a saved copy. This is a consistency check,
    /// not evidence that the chip is present or the document is current.
    public func matchesSigningCertificate(_ certificateDER: Data) -> Bool {
        guard issuingState == "MDA", let personalNumber,
              TravelDocumentReader.validHolderID(personalNumber) else { return false }
        return SigningService.CertificateSummary(der: certificateDER).subjectSerialNumber == personalNumber
    }

    public func mobilePreview() throws -> Data {
        try encodedPreview(binding: Data(documentReference.utf8).sha256())
    }

    private func encodedPreview(binding: Data) throws -> Data {
        var bytes = Self.previewHeader
        bytes.reserveCapacity(portrait.count + 1024)
        bytes.append(binding)
        let fields: [String?] = [documentNumber, surname, givenNames, nationality, issuingState, sex,
                                 birthDate, expiryDate, birthPlace, address, personalNumber, fullName, fullBirthDate]
        for field in fields {
            let text = (field ?? "").utf8
            guard let length = UInt8(exactly: text.count) else { throw Invalid.document }
            bytes.append(length)
            bytes.append(contentsOf: text)
        }
        bytes.append(portrait)
        let checksum = bytes.sha256()
        bytes.append(checksum)
        guard bytes.count <= Self.previewLimit else { throw Invalid.document }
        return bytes
    }

    /// Restores a previously parsed preview for the same certificate. This does not
    /// authenticate a document or establish that its chip is currently present.
    public init(savedPreview: Data, certificateDER: Data) throws {
        guard (1...4096).contains(certificateDER.count), (68...Self.previewLimit).contains(savedPreview.count) else {
            throw Invalid.document
        }
        try self.init(savedPreview: savedPreview, binding: certificateDER.sha256())
    }

    public init(mobilePreview: Data, reference: String) throws {
        guard reference.utf8.count == 64 else { throw Invalid.document }
        try self.init(savedPreview: mobilePreview, binding: Data(reference.utf8).sha256())
        guard documentReference == reference else { throw Invalid.document }
    }

    /// Separate framing and corruption checks from the caller's identity check.
    private struct PreviewRecord {
        let binding: Data
        let fields: Reader

        init(_ data: Data) throws {
            guard (68...IdentityDocument.previewLimit).contains(data.count) else { throw Invalid.document }
            var reader = Reader(data.dropLast(32))
            guard try reader.take(4) == IdentityDocument.previewHeader,
                  data.suffix(32) == data.dropLast(32).sha256() else { throw Invalid.document }
            binding = try reader.take(32)
            fields = reader
        }
    }

    #if os(macOS)
    /// For the Mac Settings viewer after authenticating to the selected Keychain item.
    /// Some earlier copies predate the public certificate index. The archived
    /// fingerprint is retained, but the copy proves no current card identity.
    public struct LocalPreview: Sendable {
        public let document: IdentityDocument
        private let binding: Data

        public init(authenticatedCopy data: Data) throws {
            let record = try PreviewRecord(data)
            document = try IdentityDocument(previewFields: record.fields)
            binding = record.binding
        }

        public func matches(certificateDER: Data) -> Bool {
            (1...4096).contains(certificateDER.count) && certificateDER.sha256() == binding
        }
    }
    #endif

    private init(savedPreview: Data, binding: Data) throws {
        let record = try PreviewRecord(savedPreview)
        guard record.binding == binding else { throw Invalid.document }
        try self.init(previewFields: record.fields)
    }

    private init(previewFields: Reader) throws {
        var reader = previewFields

        func text(_ limit: Int) throws -> String {
            let count = try reader.int(1)
            guard count <= limit, let value = String(data: try reader.take(count), encoding: .utf8),
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { throw Invalid.document }
            return value
        }
        func mrz(_ limit: Int, digits: Bool = false, allowEmpty: Bool = false) throws -> String {
            let value = try text(limit)
            guard allowEmpty || !value.isEmpty, !value.hasPrefix(" "), !value.hasSuffix(" "), !value.contains("  "),
                  value.utf8.allSatisfy({ $0 == 32 || (65...90).contains($0) || (digits && (48...57).contains($0)) })
            else { throw Invalid.document }
            return value
        }
        func optional(_ limit: Int) throws -> String? {
            let value = try text(limit)
            return value.isEmpty ? nil : value
        }

        documentNumber = try mrz(22, digits: true)
        surname = try mrz(30)
        givenNames = try mrz(28, allowEmpty: true)
        nationality = try mrz(3)
        issuingState = try mrz(3)
        sex = try text(1)
        birthDate = try text(6)
        expiryDate = try text(6)
        guard givenNames.isEmpty || surname.count + 2 + givenNames.count <= 30,
              ["M", "F", "<"].contains(sex), Self.validDate(birthDate), Self.validDate(expiryDate)
        else { throw Invalid.document }

        // Up to 99 DG11 bytes. Each separator in a place or address expands to ", ".
        birthPlace = try optional(148)
        address = try optional(148)
        personalNumber = try optional(99)
        fullName = try optional(99)
        fullBirthDate = try optional(8)
        if let date = fullBirthDate, date.count != 8 || !Self.validDate(date) || !date.hasSuffix(birthDate) {
            throw Invalid.document
        }
        guard reader.data.count <= Self.portraitLimit else { throw Invalid.document }
        _ = try reader.imageSize(reader.data.starts(with: [0xFF, 0xD8]) ? 0 : 1)
        portrait = Data(reader.data)
    }
}
