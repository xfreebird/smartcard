import Foundation
import CPCSC

/// Warm reset on the current PC/SC handle. Wrappers can forward this capability to the
/// underlying reader. CryptoTokenKit keeps its exclusive session open throughout the read.
public protocol TravelDocumentResetting: CardTransport {
    func reset() throws
}

#if os(macOS) || os(Linux)
extension PCSCTransport: TravelDocumentResetting {}
#endif

/// The travel-document application has its own access control, independent of the signing PIN.
/// The caller owns the connection and supplies any previously selected holder.
/// Each explicit read starts a fresh session. No authentication or read command is retried.
public enum TravelDocumentReader {
    public enum Failure: Error, Equatable {
        case invalidInput, applicationUnavailable, connectionLost, readerBusy, authenticationFailed
        case invalidResponse, fileUnavailable, invalidDocument, wrongCard, integrityFailed
    }

    /// MRZ document number (up to nine characters) and the two YYMMDD fields, without check digits.
    public static func validInput(documentNumber: String, birthDate: String, expiryDate: String) -> Bool {
        BACAccess(documentNumber, birthDate, expiryDate) != nil
    }

    /// Only the travel application, either selected by Core NFC at discovery or
    /// opened directly on the fresh tag or sensitive reader session. The caller closes it.
    public static func readMobile(transport: CardTransport, documentNumber: String, birthDate: String,
                                  expiryDate: String, travelApplicationSelected: Bool,
                                  expectedHolderID: String?) throws -> IdentityDocument {
        try Task.checkCancellation()
        if let expectedHolderID, !validHolderID(expectedHolderID) { throw Failure.invalidInput }
        let document = try read(transport: transport, documentNumber: documentNumber, birthDate: birthDate,
                                expiryDate: expiryDate, selection: travelApplicationSelected ? .alreadySelected : .direct)
        try Task.checkCancellation()
        try checkMobileHolder(issuingState: document.issuingState, personalNumber: document.personalNumber,
                                   expectedHolderID: expectedHolderID)
        return document
    }

    static func validHolderID(_ value: String) -> Bool {
        value.utf8.count == 13 && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    // Require a signed DG11 identifier even for manual entry. Compare it against
    // the selected reader holder or the printed identifier when one is available.
    static func checkMobileHolder(issuingState: String, personalNumber: String?, expectedHolderID: String?) throws {
        guard issuingState == "MDA" else { throw Failure.invalidDocument }
        guard let personalNumber else { throw Failure.fileUnavailable }
        guard validHolderID(personalNumber) else { throw Failure.invalidDocument }
        if let expectedHolderID, personalNumber != expectedHolderID { throw Failure.wrongCard }
    }

    public static func read(transport: CardTransport, documentNumber: String, birthDate: String,
                            expiryDate: String) throws -> IdentityDocument {
        try read(transport: transport, documentNumber: documentNumber, birthDate: birthDate,
                 expiryDate: expiryDate, selection: .reader)
    }

    private static func read(transport: CardTransport, documentNumber: String, birthDate: String,
                             expiryDate: String, selection: BACSession.Selection) throws -> IdentityDocument {
        guard let access = BACAccess(documentNumber, birthDate, expiryDate) else { throw Failure.invalidInput }
        guard TokenRecognizer.family(atr: transport.atr) == nil else { throw Failure.wrongCard }
        var generator = SystemRandomNumberGenerator()
        let random = Data((0..<24).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        var session = try BACSession.open(transport, access: access, random: random, selection: selection)
        guard let sod = try session.file(.securityObject),
              let dg1 = try session.file(.machineReadableZone),
              let dg2 = try session.file(.face) else { throw Failure.fileUnavailable }
        let dg11 = try session.file(.personalDetails)
        try Task.checkCancellation()
        do {
            try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: dg2, dg11: dg11)
        } catch {
            throw Failure.integrityFailed
        }
        do {
            let document = try IdentityDocument(dg1: dg1, dg2: dg2, dg11: dg11)
            guard document.documentNumber == access.number,
                  document.birthDate == birthDate, document.expiryDate == expiryDate else { throw Failure.invalidDocument }
            return document
        } catch {
            throw Failure.invalidDocument
        }
    }
}

/// ICAO Doc 9303-11 §9.7.2 / Appendix D. Only the standard-width TD1 document-number field is supported.
struct BACAccess {
    let number: String
    let seed: Data

    init?(_ number: String, _ birth: String, _ expiry: String) {
        guard (1...9).contains(number.utf8.count), Self.validDate(birth), Self.validDate(expiry) else { return nil }
        var field = Array(number.utf8)
        while field.last == 60 { field.removeLast() }
        guard !field.isEmpty, field.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else { return nil }
        self.number = String(decoding: field, as: UTF8.self)
        field.append(contentsOf: repeatElement(60, count: 9 - field.count))
        var information = Data()
        for bytes in [field, Array(birth.utf8), Array(expiry.utf8)] {
            var checksum = 0
            for (i, byte) in bytes.enumerated() {
                let value = byte == 60 ? 0 : Int(byte) - (byte <= 57 ? 48 : 55)
                checksum += value * [7, 3, 1][i % 3]
            }
            information.append(contentsOf: bytes)
            information.append(UInt8(48 + checksum % 10))
        }
        seed = Data(information.sha1().prefix(16))
    }

    private static func validDate(_ text: String) -> Bool {
        guard text.utf8.count == 6, text.utf8.allSatisfy({ (48...57).contains($0) }), let date = Int(text) else { return false }
        let year = date / 10000, month = date / 100 % 100, day = date % 100
        let days = [0, 31, year % 4 == 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...12).contains(month) && day >= 1 && day <= days[month]
    }
}

/// BAC's prescribed two-key TDEA and ISO 9797-1 algorithm 3 are local to this protocol.
private struct BACKeys {
    private let encryption, mac: Data

    init(seed: Data) {
        func derive(_ counter: UInt8) -> Data {
            let digest = (seed + Data([0, 0, 0, counter])).sha1()
            // Adjust odd parity for each DES component and expand K1 || K2 to K1 || K2 || K1.
            let key = Data(digest.prefix(16).map { $0.nonzeroBitCount.isMultiple(of: 2) ? $0 ^ 1 : $0 })
            return key + key.prefix(8)
        }
        encryption = derive(1)
        mac = derive(2)
    }

    private func cbc(_ bytes: Data, key: Data, encrypt: Bool) throws -> Data {
        let input = [UInt8](bytes)
        var output = [UInt8](repeating: 0, count: input.count)
        guard c_bac_tdea_cbc(encrypt ? 1 : 0, [UInt8](key), key.count, input, input.count, &output) == 0 else {
            throw TravelDocumentReader.Failure.invalidResponse
        }
        return Data(output)
    }

    func encrypt(_ plaintext: Data) throws -> Data { try cbc(plaintext, key: encryption, encrypt: true) }
    func decrypt(_ ciphertext: Data) throws -> Data { try cbc(ciphertext, key: encryption, encrypt: false) }

    func tag(_ message: Data) throws -> Data {
        let padded = AES.iso9797Pad(message, blockSize: 8)
        var last = Data(padded.suffix(8))
        if padded.count > 8 {
            // CBC under K1 for all preceding blocks. Repeating K1 uses the same provider on both platforms.
            let k1 = Data(mac.prefix(8))
            let prior = try cbc(Data(padded.dropLast(8)), key: k1 + k1 + k1, encrypt: true)
            last = AES.xorBytes(last, prior.suffix(8))
        }
        return try cbc(last, key: mac, encrypt: true)
    }

    func authentic(_ bytes: Data, tag expected: Data) throws -> Bool {
        guard expected.count == 8 else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(try tag(bytes), expected) { difference |= a ^ b }
        return difference == 0
    }
}

/// One read-only BAC session. The injectable terminal randomness is internal for the ICAO worked example.
struct BACSession {
    typealias Failure = TravelDocumentReader.Failure
    private let transport: CardTransport
    private let keys: BACKeys
    private var counter: UInt64

    enum Selection { case reader, direct, alreadySelected }

    static func open(_ transport: CardTransport, access: BACAccess, random: Data,
                     selection: Selection = .reader) throws -> Self {
        guard random.count == 24 else { throw Failure.invalidInput }
        if selection != .alreadySelected {
            let selected = try exchange(transport, Data(hex: "00A4040C07A0000002471001"))
            // On mobile tolerate response data with a successful SELECT. The exchange
            // already bounds the complete response to 256 bytes plus SW1/SW2.
            guard selected.suffix(2) == Data([0x90, 0]), selection == .direct || selected.count == 2 else {
                throw Failure.applicationUnavailable
            }
        }
        let challenge = try exchange(transport, Data([0, 0x84, 0, 0, 8]))
        guard challenge.count == 10, challenge.suffix(2) == Data([0x90, 0]) else { throw Failure.authenticationFailed }
        let cardNonce = Data(challenge.prefix(8)), terminalNonce = Data(random.prefix(8))
        let terminalSecret = Data(random.suffix(16))
        let accessKeys = BACKeys(seed: access.seed)
        let encrypted = try accessKeys.encrypt(terminalNonce + cardNonce + terminalSecret)
        let command = try Data([0, 0x82, 0, 0, 40]) + encrypted + accessKeys.tag(encrypted) + Data([40])
        let reply = try exchange(transport, command)
        guard reply.count == 42, reply.suffix(2) == Data([0x90, 0]) else { throw Failure.authenticationFailed }
        let ciphertext = Data(reply.prefix(32))
        guard try accessKeys.authentic(ciphertext, tag: reply.subdata(in: 32..<40)) else { throw Failure.authenticationFailed }
        let plain = try accessKeys.decrypt(ciphertext)
        guard plain.prefix(16) == cardNonce + terminalNonce else { throw Failure.authenticationFailed }
        let seed = AES.xorBytes(terminalSecret, plain.suffix(16))
        let initial = (cardNonce.suffix(4) + terminalNonce.suffix(4)).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Self(transport: transport, keys: BACKeys(seed: seed), counter: initial)
    }

    private static func exchange(_ transport: CardTransport, _ command: Data) throws -> Data {
        var next = command, data = Data()
        // GET RESPONSE continues the original command on transports that split a short APDU.
        for _ in 0..<4 {
            try Task.checkCancellation()
            let reply: Data
            do { reply = try transport.transmit(next) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation(); throw Failure.connectionLost }
            try Task.checkCancellation()
            guard reply.count >= 2, reply.count <= 258 - data.count else { throw Failure.invalidResponse }
            let status = Data(reply.suffix(2))
            if status[0] != 0x61 { return data + reply }
            data += reply.dropLast(2)
            next = Data([0, 0xC0, 0, 0, status[1]])
        }
        throw Failure.invalidResponse
    }

    private mutating func nextCounter() -> Data {
        counter &+= 1
        var value = counter.bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }

    private mutating func send(_ ins: UInt8, parameters: Int, data: Data = Data(), le: Int? = nil) throws -> (Data, UInt16) {
        let header = Data([0x0C, ins, UInt8(parameters >> 8), UInt8(parameters & 255)])
        var objects = Data()
        if !data.isEmpty {
            let cipher = try keys.encrypt(AES.iso9797Pad(data, blockSize: 8))
            objects += ins.isMultiple(of: 2) ? DER.tlv(0x87, Data([1]) + cipher) : DER.tlv(0x85, cipher)
        }
        if let le { objects += DER.tlv(0x97, Data([UInt8(le)])) }
        let authenticated = nextCounter() + AES.iso9797Pad(header, blockSize: 8) + objects
        objects += try DER.tlv(0x8E, keys.tag(authenticated))
        let response = try Self.exchange(transport, header + Data([UInt8(objects.count)]) + objects + Data([0]))
        return try unwrap(response, odd: !ins.isMultiple(of: 2))
    }

    private mutating func unwrap(_ reply: Data, odd: Bool) throws -> (Data, UInt16) {
        // The authenticated status and MAC must be the final two objects, in order.
        let ssc = nextCounter()
        guard reply.count >= 16 else { throw Failure.invalidResponse }
        let body = Data(reply.dropLast(2)), statusOffset = body.count - 14
        guard body[statusOffset] == 0x99, body[statusOffset + 1] == 2,
              body[statusOffset + 4] == 0x8E, body[statusOffset + 5] == 8,
              try keys.authentic(ssc + body.prefix(statusOffset + 4), tag: body.suffix(8)) else {
            throw Failure.invalidResponse
        }
        let status = body.subdata(in: (statusOffset + 2)..<(statusOffset + 4))
        guard reply.suffix(2) == Data([0x90, 0]) || reply.suffix(2) == status else { throw Failure.invalidResponse }
        let sw = UInt16(status[0]) << 8 | UInt16(status[1])
        if statusOffset == 0 { return (Data(), sw) }
        guard let object = try? DER.element(body, at: 0), object.range.upperBound == statusOffset,
              object.tag == (odd ? 0x85 : 0x87) else { throw Failure.invalidResponse }
        var ciphertext = body.subdata(in: object.content)
        if !odd {
            guard ciphertext.first == 1 else { throw Failure.invalidResponse }
            ciphertext = Data(ciphertext.dropFirst())
        }
        guard !ciphertext.isEmpty, ciphertext.count % 8 == 0 else { throw Failure.invalidResponse }
        var plain = try keys.decrypt(ciphertext)
        while plain.last == 0 { plain.removeLast() }
        guard plain.last == 0x80, plain.count > ciphertext.count - 8 else { throw Failure.invalidResponse }
        plain.removeLast()
        return (plain, sw)
    }

    enum File: UInt8 {
        case machineReadableZone = 1, face = 2, handwriting = 7, personalDetails = 11, securityObject = 29

        var limit: Int {
            switch self {
            case .machineReadableZone: return 1024
            case .face, .handwriting: return 256 * 1024
            case .personalDetails: return 16 * 1024
            case .securityObject: return 64 * 1024
            }
        }

        var tag: UInt8 {
            switch self {
            case .machineReadableZone: return 0x61
            case .face: return 0x75
            case .handwriting: return 0x67
            case .personalDetails: return 0x6B
            case .securityObject: return 0x77
            }
        }
    }

    mutating func file(_ file: File) throws -> Data? {
        try Self.readFile(file) { try send($0, parameters: $1, data: $2, le: $3) }
    }

    // The LDS file format and offset rules are identical over BAC and PACE.
    static func readFile(_ file: File, send: (UInt8, Int, Data, Int?) throws -> (Data, UInt16)) throws -> Data? {
        let (selection, sw) = try send(0xA4, 0x020C, Data([1, file.rawValue]), nil)
        guard selection.isEmpty else { throw Failure.invalidResponse }
        if (file == .personalDetails || file == .handwriting) && sw == 0x6A82 { return nil }
        guard sw == 0x9000 else { throw Failure.fileUnavailable }
        var value = try readBinary(offset: 0, count: 4, send: send)
        if value[1] == 0x83 { value += try readBinary(offset: 4, count: 1, send: send) }
        guard value[0] == file.tag, let (header, size) = try? DER.header(value, at: 0),
              size > 0, header + size >= value.count, header + size <= file.limit else { throw Failure.invalidDocument }
        let total = header + size
        while value.count < total {
            value += try readBinary(offset: value.count, count: min(216, total - value.count), send: send)
        }
        return value
    }

    // ICAO Doc 9303-10 §3.6.6. B0 has 15 offset bits. B1 uses DO54 for the offset and DO53 for the reply.
    mutating func readBinary(offset: Int, count: Int) throws -> Data {
        try Self.readBinary(offset: offset, count: count) { try send($0, parameters: $1, data: $2, le: $3) }
    }

    private static func readBinary(offset: Int, count: Int,
                                   send: (UInt8, Int, Data, Int?) throws -> (Data, UInt16)) throws -> Data {
        guard (0..<File.face.limit).contains(offset), (1...216).contains(count) else { throw Failure.invalidInput }
        if offset < 0x8000 {
            let (data, sw) = try send(0xB0, offset, Data(), count)
            guard sw == 0x9000, data.count == count else { throw Failure.invalidResponse }
            return data
        }
        var bytes = Data([UInt8((offset >> 8) & 255), UInt8(offset & 255)])
        if offset >= 0x10000 { bytes.insert(UInt8(offset >> 16), at: 0) }
        let length = count + (count < 128 ? 2 : 3)
        let (data, sw) = try send(0xB1, 0, DER.tlv(0x54, bytes), length)
        guard sw == 0x9000, let value = try? DER.element(data, at: 0), value.tag == 0x53,
              value.content.count == count, value.range.upperBound == data.count else { throw Failure.invalidResponse }
        return data.subdata(in: value.content)
    }
}
