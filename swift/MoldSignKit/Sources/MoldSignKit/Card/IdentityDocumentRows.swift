import Foundation

/// Validate the machine-readable lines of a Moldovan TD1 card before offering
/// the transcription for review. Device-specific recognition stays in the apps.
public enum IdentityDocumentRows {
    /// Accept one unambiguous printed number. Never infer missing digits from other fields.
    public static func accessNumber(from rows: [[String]]) -> String? {
        var match: String?
        for row in rows {
            for candidate in row {
                let text = candidate.trimmingCharacters(in: .whitespaces)
                let value = text.hasPrefix("CAN ") ? String(text.dropFirst(4)) : text
                guard RomanianCEIProfile.acceptsCAN(value) else { continue }
                if let match, match != value { return nil }
                match = value
            }
        }
        return match
    }

    private static let maxRows = 128
    public struct Fields: Sendable, Equatable {
        public let documentNumber, birthDate, expiryDate: String
        public let holderID: String?

        public init(documentNumber: String, birthDate: String, expiryDate: String, holderID: String?) {
            self.documentNumber = documentNumber
            self.birthDate = birthDate
            self.expiryDate = expiryDate
            self.holderID = holderID
        }
    }

    public enum Failure: Error { case unreadablePhoto, unreadableRows, ambiguousRows }

    /// The fast character recognizer can return a letter for the final, numeric-only
    /// composite check digit. Normalize that glyph alone. Never repair document data,
    /// fill a missing character or supply the expected digit from the checksum.
    private static func compositeDigit(_ glyph: UInt8) -> UInt8 {
        switch glyph {
        case 79: 48  // O → 0
        case 73: 49  // I → 1
        case 90: 50  // Z → 2
        case 83: 53  // S → 5
        case 66: 56  // B → 8
        default: glyph
        }
    }

    public static func fields(from rows: [[String]], fast: Bool = false) throws -> Fields {
        guard rows.count <= maxRows else { throw Failure.unreadableRows }
        var upper = [(Int, [UInt8])](), middle = [(Int, [UInt8])]()
        for (index, row) in rows.enumerated() {
            guard row.count <= 4 else { throw Failure.unreadableRows }
            for reading in row {
                guard reading.utf8.count <= 64, reading.utf8.allSatisfy({ $0 < 128 }) else { continue }
                let bytes = reading.uppercased().utf8.filter { $0 != 32 }
                guard bytes.count == 30, bytes.allSatisfy({ $0 == 60 || letter($0) || digit($0) }) else { continue }
                if (bytes.starts(with: "IDMDA".utf8) || bytes.starts(with: "I<MDA".utf8)),
                   bytes[15..<28].allSatisfy(digit), check(bytes[5..<14]) == bytes[14] {
                    upper.append((index, bytes))
                } else if bytes[15..<18].elementsEqual("MDA".utf8), [70, 77, 60].contains(bytes[7]),
                          bytes[0..<6].allSatisfy(digit), bytes[8..<14].allSatisfy(digit),
                          check(bytes[0..<6]) == bytes[6], check(bytes[8..<14]) == bytes[14] {
                    middle.append((index, bytes))
                }
            }
        }
        guard upper.count <= 16, middle.count <= 16 else { throw Failure.unreadableRows }
        var unique: Fields?
        for (i, a) in upper {
            for (j, b) in middle where i != j {
                try Task.checkCancellation()
                var composite = Array(a[5..<30])
                composite += b[0..<7]
                composite += b[8..<15]
                composite += b[18..<29]
                let reported = fast ? compositeDigit(b[29]) : b[29]
                guard check(composite[...]) == reported else { continue }
                // Strip right padding only after the checks over the exact printed field.
                var number = String(decoding: a[5..<14], as: UTF8.self)
                while number.last == "<" { number.removeLast() }
                let birth = String(decoding: b[0..<6], as: UTF8.self)
                let expiry = String(decoding: b[8..<14], as: UTF8.self)
                guard TravelDocumentReader.validInput(documentNumber: number, birthDate: birth, expiryDate: expiry) else {
                    continue
                }
                let result = Fields(documentNumber: number, birthDate: birth, expiryDate: expiry,
                                    holderID: String(decoding: a[15..<28], as: UTF8.self))
                guard unique == nil || unique == result else { throw Failure.ambiguousRows }
                unique = result
            }
        }
        guard let unique else { throw Failure.unreadableRows }
        return unique
    }

    private static func digit(_ c: UInt8) -> Bool { (48...57).contains(c) }
    private static func letter(_ c: UInt8) -> Bool { (65...90).contains(c) }

    /// ICAO Doc 9303 parts 3 and 5. Input is already restricted to MRZ characters.
    private static func check(_ bytes: ArraySlice<UInt8>) -> UInt8 {
        let weights = [7, 3, 1]
        var total = 0
        for (index, byte) in bytes.enumerated() {
            let value = byte == 60 ? 0 : Int(byte) - (letter(byte) ? 55 : 48)
            total += value * weights[index % 3]
        }
        return UInt8(48 + total % 10)
    }
}
