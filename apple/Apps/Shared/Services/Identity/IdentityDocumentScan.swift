#if os(macOS) || os(iOS)
import CryptoKit
import Foundation
import ImageIO
import MoldSignKit
import UniformTypeIdentifiers
import Vision

/// Locally transcribe the two checked TD1 rows. The caller reviews the fields before starting any card session.
enum IdentityDocumentScan {
    struct Fields: Sendable, Equatable {
        let documentNumber, birthDate, expiryDate: String
        let holderID: String?
    }

    enum Failure: Error { case unreadablePhoto, unreadableRows, ambiguousRows }

    /// The printed form is day-first. Keep the two-digit year required by the chip.
    static func manual(documentNumber: String, birthDate: String, expiryDate: String) -> Fields? {
        guard documentNumber.utf8.count <= 64 else { return nil }
        let trimmed = documentNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let number = trimmed.uppercased().replacingOccurrences(of: " ", with: "")
        guard number.utf8.allSatisfy({ letter($0) || digit($0) }),
              let birth = date(birthDate), let expiry = date(expiryDate),
              TravelDocumentReader.validInput(documentNumber: number, birthDate: birth, expiryDate: expiry) else {
            return nil
        }
        return Fields(documentNumber: number, birthDate: birth, expiryDate: expiry, holderID: nil)
    }

    private static func date(_ text: String) -> String? {
        guard text.utf8.count <= 32 else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String]
        if value.utf8.count == 8, value.utf8.allSatisfy(digit) {
            parts = [String(value.prefix(2)), String(value.dropFirst(2).prefix(2)), String(value.suffix(4))]
        } else if let separator = value.first(where: { "./-".contains($0) }) {
            parts = value.split(separator: separator, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            parts = value.split(separator: " ").map(String.init)
        }
        guard parts.count == 3, parts.allSatisfy({ $0.utf8.allSatisfy(digit) }),
              (1...2).contains(parts[0].count), (1...2).contains(parts[1].count), [2, 4].contains(parts[2].count),
              let day = Int(parts[0]), let month = Int(parts[1]), let year = Int(parts[2]) else { return nil }
        // A four-digit year can disambiguate a leap day before conversion to the MRZ year.
        if parts[2].count == 4 {
            guard year > 0 else { return nil }
            if day == 29, month == 2, year % 100 == 0, year % 400 != 0 { return nil }
        }
        return String(format: "%02d%02d%02d", year % 100, month, day)
    }

    static func scan(_ url: URL) async throws -> Fields {
        try await recognize { try photo(url) }
    }

    /// A single upright camera frame. This path never opens a file or encodes the frame.
    static func scan(_ image: CGImage) async throws -> Fields {
        try await recognize { image }
    }

    /// A live preview gets another frame shortly. Never start the slower accurate fallback here.
    static func scanLiveFrame(_ image: CGImage) async throws -> Fields {
        try Task.checkCancellation()
        guard (1...maxSide).contains(image.width), (1...maxSide).contains(image.height),
              image.bytesPerRow <= 128 * 1024 * 1024 / image.height else { throw Failure.unreadablePhoto }
        return try await recognizeRows(image, level: .fast)
    }

    /// A single response lets a cancelled caller leave even while Vision is loading its model.
    static func recognize(_ load: @escaping @Sendable () throws -> CGImage) async throws -> Fields {
        try Task.checkCancellation()
        let (responses, output) = AsyncStream<Result<Fields, Failure>>.makeStream()
        let worker = Task.detached(priority: .userInitiated) {
            defer { output.finish() }
            do {
                try Task.checkCancellation()
                let image = try load()
                guard (1...maxSide).contains(image.width), (1...maxSide).contains(image.height),
                      image.bytesPerRow <= 128 * 1024 * 1024 / image.height else { throw Failure.unreadablePhoto }
                try Task.checkCancellation()
                let result = try await readRows(image)
                output.yield(.success(result))
            } catch {
                // Foundation and Vision errors can include a file path.
                output.yield(.failure((error as? Failure) ?? .unreadablePhoto))
            }
        }
        output.onTermination = { reason in
            if case .cancelled = reason { worker.cancel() }
        }
        var iterator = responses.makeAsyncIterator()
        let response = await iterator.next()
        try Task.checkCancellation()
        guard let response else { throw Failure.unreadableRows }
        return try response.get()
    }

    /// VNRequest is mutable. The only operation exposed across queues is its cancellation hook.
    private struct VisionCancellation: @unchecked Sendable {
        private let request: VNRequest
        init(_ request: VNRequest) { self.request = request }
        func schedule() {
            DispatchQueue.global(qos: .userInitiated).async { self.request.cancel() }
        }
    }

    private static func readRows(_ image: CGImage) async throws -> Fields {
        // The accurate model can take minutes to compile on first use. The character
        // recognizer is sufficient for clean TD1 rows and avoids that startup cost.
        do {
            return try await recognizeRows(image, level: .fast)
        } catch Failure.unreadableRows {
            try Task.checkCancellation()
            return try await recognizeRows(image, level: .accurate)
        }
    }

    private static func recognizeRows(_ image: CGImage, level: VNRequestTextRecognitionLevel) async throws -> Fields {
        let request = VNRecognizeTextRequest()
        // Use the revision tested with the Moldovan TD1 layout while Vision still offers it.
        if VNRecognizeTextRequest.supportedRevisions.contains(2) { request.revision = 2 }
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        request.recognitionLevel = level
        let cancellation = VisionCancellation(request)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
            try Task.checkCancellation()
            guard let rows = request.results, rows.count <= maxRows else { throw Failure.unreadableRows }
            return try fields(from: rows.map { $0.topCandidates(4).map(\.string) }, fast: level == .fast)
        } onCancel: {
            // The cancellation handler can run inline on the thread dismissing the sheet.
            cancellation.schedule()
        }
    }

    private static let maxBytes = 32 * 1024 * 1024
    private static let maxRows = 128
    private static let maxSide = 4096

    private static func readPhoto(_ url: URL) throws -> Data {
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost" else { throw Failure.unreadablePhoto }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize,
              (1...maxBytes).contains(size) else { throw Failure.unreadablePhoto }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: size + 1), bytes.count == size else { throw Failure.unreadablePhoto }
        return bytes
    }

    static func acceptsImage(width: Int, height: Int) -> Bool {
        (1...12_000).contains(width) && (1...12_000).contains(height) && width * height <= 50_000_000
    }

    private static func photo(_ url: URL) throws -> CGImage {
        let bytes = try readPhoto(url)
        try Task.checkCancellation()
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.jpeg, .heic, .heif, .png, .tiff].contains(where: { $0.identifier == type }),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              acceptsImage(width: width, height: height) else { throw Failure.unreadablePhoto }

        // Apply EXIF orientation once, always from the selected image rather than an embedded preview.
        let decoding: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decoding as CFDictionary) else {
            throw Failure.unreadablePhoto
        }
        return image
    }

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

    static func fields(from rows: [[String]], fast: Bool = false) throws -> Fields {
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

/// In-memory input for an explicit chip read. Keep the version 1 decoder for
/// older installations which saved just these fields, without the photo.
struct IdentityAccessFields: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let documentNumber, birthDate, expiryDate: String
    private let certificateDigest: String

    private static let version = 1
    private static let certificateKey = CodingUserInfoKey(rawValue: "IdentityAccessFields.certificateDER")!
    private enum Invalid: Error { case payload }

    /// The caller has already verified the saved copy against this exact certificate.
    /// Use the chip's YYMMDD dates directly, never the localized display strings.
    init?(document: IdentityDocument, certificateDER: Data) {
        guard document.issuingState == "MDA",
              document.personalNumber == nil || document.matchesSigningCertificate(certificateDER) else { return nil }
        self.init(documentNumber: document.documentNumber, birthDate: document.birthDate,
                  expiryDate: document.expiryDate, certificateDER: certificateDER)
    }

    init?(documentNumber: String, birthDate: String, expiryDate: String, certificateDER: Data) {
        guard (1...4096).contains(certificateDER.count),
              (1...9).contains(documentNumber.utf8.count), !documentNumber.contains("<"),
              TravelDocumentReader.validInput(documentNumber: documentNumber, birthDate: birthDate, expiryDate: expiryDate)
        else { return nil }
        self.documentNumber = documentNumber
        self.birthDate = birthDate
        self.expiryDate = expiryDate
        certificateDigest = Data(SHA256.hash(data: certificateDER)).base64EncodedString()
    }

    func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    static func decode(_ text: String, certificateDER: Data) -> Self? {
        // The version 1 tuple is 71 ASCII bytes plus the unpadded document number.
        guard (72...80).contains(text.utf8.count) else { return nil }
        let decoder = JSONDecoder()
        decoder.userInfo[certificateKey] = certificateDER
        guard let fields = try? decoder.decode(Self.self, from: Data(text.utf8)),
              (try? fields.encoded()) == text else { return nil }
        return fields
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(Self.version)
        try values.encode(documentNumber)
        try values.encode(birthDate)
        try values.encode(expiryDate)
        try values.encode(certificateDigest)
    }

    init(from decoder: Decoder) throws {
        // A decoder without the selected card's certificate cannot restore access fields.
        guard let certificate = decoder.userInfo[Self.certificateKey] as? Data else { throw Invalid.payload }
        var values = try decoder.unkeyedContainer()
        guard try values.decode(Int.self) == Self.version,
              let fields = try Self(documentNumber: values.decode(String.self), birthDate: values.decode(String.self),
                                    expiryDate: values.decode(String.self), certificateDER: certificate),
              try values.decode(String.self) == fields.certificateDigest, values.isAtEnd else { throw Invalid.payload }
        self = fields
    }

    var description: String { "IdentityAccessFields(<redacted>)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The source is the chip's portrait. Keep the same input limits as IDCardFace.thumbnail,
/// but decode all pixels, baking orientation into a fresh sRGB bitmap.
enum IdentityPortraitExport {
    private enum Failure: Error { case invalidPortrait, encoding }

    static func png(from data: Data) throws -> Data {
        try Task.checkCancellation()
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= 2 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source) as String?, type == "public.jpeg" || type == "public.jpeg-2000",
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = info[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
              width * height <= 8_000_000,
              let orientation = CGImagePropertyOrientation(rawValue: info[kCGImagePropertyOrientation] as? UInt32 ?? 1),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              image.width == width, image.height == height else { throw Failure.invalidPortrait }

        try Task.checkCancellation()
        let pixels = try orientedPixels(image, orientation: orientation)
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.encoding
        }
        CGImageDestinationAddImage(writer, pixels, nil)
        guard CGImageDestinationFinalize(writer) else { throw Failure.encoding }
        try Task.checkCancellation()
        return try withoutMetadata(output as Data)
    }

    private static func orientedPixels(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> CGImage {
        let sideways = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: sideways ? image.height : image.width,
                                      height: sideways ? image.width : image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure.encoding }
        context.interpolationQuality = .none
        context.translateBy(x: CGFloat(context.width) / 2, y: CGFloat(context.height) / 2)
        switch orientation {
        case .left, .leftMirrored: context.rotate(by: .pi / 2)
        case .right, .rightMirrored: context.rotate(by: -.pi / 2)
        case .down, .downMirrored: context.rotate(by: .pi)
        default: break
        }
        if [.upMirrored, .downMirrored, .leftMirrored, .rightMirrored].contains(orientation) {
            context.scaleBy(x: -1, y: 1)
        }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        context.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        guard let result = context.makeImage() else { throw Failure.encoding }
        return result
    }

    /// ImageIO can add an eXIf block even to a new bitmap. Keep only PNG critical chunks,
    /// each including its original CRC. Only the bytes just encoded by ImageIO enter this pass.
    private static func withoutMetadata(_ png: Data) throws -> Data {
        var output = png.prefix(8)
        var chunks = png.dropFirst(8)
        while chunks.count >= 12 {
            let count = chunks.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard count <= chunks.count - 12 else { throw Failure.encoding }
            let kind = String(decoding: chunks.dropFirst(4).prefix(4), as: UTF8.self)
            if ["IHDR", "PLTE", "IDAT", "IEND"].contains(kind) { output.append(chunks.prefix(count + 12)) }
            chunks = chunks.dropFirst(count + 12)
            if kind == "IEND", chunks.isEmpty { return output }
        }
        throw Failure.encoding
    }
}
#endif
