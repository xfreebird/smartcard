#if os(Linux) || (canImport(ImageIO) && canImport(CoreGraphics))
import Foundation
#if os(Linux)
import CPCSC
#else
import CoreGraphics
import ImageIO
import zlib
#endif

extension PDFStampEmblem {
    /// Check this limit before reading a selected file. The decoder checks it again.
    public static let maximumRasterBytes = 4 * 1024 * 1024

    /// An oriented, metadata-free PNG for preferences, at most 300 pixels on either side and 512 KiB.
    public static func normalizedRaster(_ data: Data) -> Data? {
        RasterEmblem(data)?.png()
    }
}

/// Only a fresh, bounded sRGB bitmap reaches the PDF writer. Both the picker and the
/// artwork path validate their input, including logos restored from preferences.
struct RasterEmblem {
    private static let maxSide = 300
    private static let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    #if os(Linux)
    private let pixels: [UInt8]
    private let encoded: Data
    let width: Int
    let height: Int
    #else
    private let bitmap: CGContext
    var width: Int { bitmap.width }
    var height: Int { bitmap.height }
    #endif

    init?(_ data: Data) {
        guard data.count <= PDFStampEmblem.maximumRasterBytes else { return nil }
        if data.starts(with: Self.signature) {
            guard Self.checkedPNG(data, stripping: false) != nil else { return nil }
        } else {
            guard data.starts(with: [0xff, 0xd8, 0xff]), data.suffix(2).elementsEqual([0xff, 0xd9]) else { return nil }
        }
        #if os(Linux)
        var rgba = [UInt8](repeating: 0, count: Self.maxSide * Self.maxSide * 4)
        var length = 512 * 1024
        var png = [UInt8](repeating: 0, count: length)
        var w: Int32 = 0, h: Int32 = 0
        let decoded = data.withUnsafeBytes { bytes in
            c_stamp_bitmap(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, Int32(Self.maxSide),
                           &rgba, &w, &h, &png, &length)
        }
        guard decoded == 1, let stripped = Self.checkedPNG(Data(png.prefix(length)), stripping: true) else { return nil }
        pixels = rgba
        width = Int(w)
        height = Int(h)
        encoded = stripped
        #else
        let type = data.starts(with: Self.signature) ? "public.png" : "public.jpeg"
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetType(source) as String? == type, CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (1...8192).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (1...8192).contains(h),
              w * h <= 16_000_000 else { return nil }

        let decoding: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, decoding as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              (1...Self.maxSide).contains(image.width), (1...Self.maxSide).contains(image.height),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        bitmap = context
        #endif
    }

    func png() -> Data? {
        #if os(Linux)
        return encoded
        #else
        let output = NSMutableData()
        guard let image = bitmap.makeImage(),
              let writer = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), output.length <= 512 * 1024 else { return nil }
        return Self.checkedPNG(output as Data, stripping: true)
        #endif
    }

    /// Validate chunk bounds and CRCs before decoding. ImageIO can add ancillary metadata
    /// even to a new bitmap. Only strip it from our own output, after applying orientation.
    private static func checkedPNG(_ data: Data, stripping: Bool) -> Data? {
        guard data.starts(with: signature) else { return nil }
        var result = Data(signature)
        var chunks = data.dropFirst(8)
        var hasPixels = false
        for index in 0..<4096 {
            guard chunks.count >= 12 else { return nil }
            let length = chunks.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= chunks.count - 12 else { return nil }
            let chunk = chunks.prefix(length + 12)
            let kind = String(decoding: chunk.dropFirst(4).prefix(4), as: UTF8.self)
            let checksum = chunk.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            let actual = chunk.withUnsafeBytes { buffer in
                crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress?.advanced(by: 4), uInt(length + 4))
            }
            guard Int(actual) == checksum, (index == 0) == (kind == "IHDR") else { return nil }
            switch kind {
            case "IHDR": guard length == 13 else { return nil }
            case "IDAT": hasPixels = hasPixels || length > 0
            case "acTL", "fcTL", "fdAT": return nil
            case "IEND":
                guard length == 0, chunks.count == 12, hasPixels else { return nil }
                if !stripping { return data }
                result.append(chunk)
                return result
            default: break
            }
            if stripping, ["IHDR", "PLTE", "tRNS", "IDAT"].contains(kind) { result.append(chunk) }
            chunks = chunks.dropFirst(chunk.count)
        }
        return nil
    }

    /// A PDF image uses straight RGB. Separate opacity into a gray soft mask so transparent
    /// pixels reveal the page and partially transparent edges do not acquire a dark fringe.
    func objects(number: Int, allocate: () throws -> Int, handwriting: Bool = false) throws -> [(Int, String)] {
        #if !os(Linux)
        guard let buffer = bitmap.data else { throw CardError.signFailed(PDFSigningFailure.emblem) }
        let pixels = buffer.assumingMemoryBound(to: UInt8.self)
        #endif
        var rgb = [UInt8](), alpha = [UInt8]()
        rgb.reserveCapacity(width * height * 3)
        alpha.reserveCapacity(width * height)
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let a = Int(pixels[offset + 3])
            if handwriting {
                // The chip stores a scan on white paper. Convert luminance to an ink mask so
                // the signature does not cover text under the white part of the scan.
                let lightness = (Int(pixels[offset]) * 54 + Int(pixels[offset+1]) * 183 + Int(pixels[offset+2]) * 19) / 256
                alpha.append(UInt8(clamping: 255 - lightness))
                rgb += [18, 38, 73]
                continue
            }
            alpha.append(UInt8(a))
            for channel in 0..<3 {
                let value = Int(pixels[offset + channel])
                #if os(Linux)
                // GdkPixbuf already supplies straight RGB values.
                rgb.append(a == 0 ? 0 : UInt8(value))
                #else
                rgb.append(a == 0 ? 0 : UInt8(clamping: (value * 255 + a / 2) / a))
                #endif
            }
        }

        func image(_ samples: [UInt8], colorSpace: String, mask: String = "") throws -> String {
            var length = compressBound(uLong(samples.count))
            var compressed = [UInt8](repeating: 0, count: Int(length))
            guard compress2(&compressed, &length, samples, uLong(samples.count), Z_DEFAULT_COMPRESSION) == Z_OK
            else { throw CardError.signFailed(PDFSigningFailure.emblem) }
            let fields = "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) /BitsPerComponent 8 /ColorSpace /\(colorSpace)\(mask)"
            return StampPDF.stream(Data(compressed.prefix(Int(length))), extra: fields, filter: "[/ASCIIHexDecode /FlateDecode]")
        }
        if alpha.allSatisfy({ $0 == 255 }) {
            return [(number, try image(rgb, colorSpace: "DeviceRGB"))]
        }
        let mask = try allocate()
        return [(number, try image(rgb, colorSpace: "DeviceRGB", mask: " /SMask \(mask) 0 R")),
                (mask, try image(alpha, colorSpace: "DeviceGray"))]
    }
}
#endif
