#if os(macOS) || os(iOS)
import CryptoKit
import Foundation
import ImageIO
import MoldSignKit
import UniformTypeIdentifiers
import Vision

/// Local OCR for the Moldovan TD1 rows and the Romanian CAN. Review precedes any card session.
enum IdentityDocumentScan {
    typealias Fields = IdentityDocumentRows.Fields
    typealias Failure = IdentityDocumentRows.Failure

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

    /// Reuse the camera’s card detection for an unassigned card. A selected MD card
    /// continues to require its verified printed rows, even if a photo contains a CAN.
    static func scanNewCardPhoto(_ url: URL) async throws -> (fields: Fields?, can: String?) {
        try Task.checkCancellation()
        let frame = try await Task.detached { try photo(url) }.value
        let result = try await scanCardFrame(frame, allowCAN: true)
        if result.fields != nil || result.can != nil { return result }
        return (try await scan(frame), nil)
    }

    /// A single upright camera frame. This path never opens a file or encodes the frame.
    static func scan(_ image: CGImage) async throws -> Fields {
        try await recognize { image }
    }

    /// A live preview gets another frame shortly. Never start the slower accurate fallback here.
    /// A valid TD1 takes priority. Only a new card can fall back to a reviewed CAN.
    static func cardInput(_ rows: [[String]], allowCAN: Bool) -> (fields: Fields?, can: String?) {
        if let result = try? fields(from: rows, fast: true) { return (result, nil) }
        return (nil, allowCAN ? can(from: rows) : nil)
    }

    static func scanCardFrame(_ image: CGImage, allowCAN: Bool) async throws -> (fields: Fields?, can: String?) {
        try Task.checkCancellation()
        guard (1...maxSide).contains(image.width), (1...maxSide).contains(image.height),
              image.bytesPerRow <= 128 * 1024 * 1024 / image.height else { throw Failure.unreadablePhoto }
        return cardInput(try await candidates(image, level: .fast), allowCAN: allowCAN)
    }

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
        try fields(from: await candidates(image, level: level), fast: level == .fast)
    }

    static func scanCAN(_ url: URL) async throws -> String? {
        try Task.checkCancellation()
        let frame = try await Task.detached { try photo(url) }.value
        try Task.checkCancellation()
        return try await scanCAN(frame)
    }

    static func scanCAN(_ image: CGImage) async throws -> String? {
        guard (1...maxSide).contains(image.width), (1...maxSide).contains(image.height),
              image.bytesPerRow <= 128 * 1024 * 1024 / image.height else { throw Failure.unreadablePhoto }
        return can(from: try await candidates(image, level: .fast))
    }

    // Only accept a complete standalone code. Never extract six digits from a longer
    // identifier or guess a digit from a letter. Conflicting candidates require a new frame.
    static func can(from rows: [[String]]) -> String? {
        IdentityDocumentRows.accessNumber(from: rows)
    }

    private static func candidates(_ image: CGImage, level: VNRequestTextRecognitionLevel) async throws -> [[String]] {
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
            return rows.map { $0.topCandidates(4).map(\.string) }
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

    static func fields(from rows: [[String]], fast: Bool = false) throws -> Fields {
        try IdentityDocumentRows.fields(from: rows, fast: fast)
    }

    private static func digit(_ c: UInt8) -> Bool { (48...57).contains(c) }
    private static func letter(_ c: UInt8) -> Bool { (65...90).contains(c) }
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
