import Foundation

/// zlib/deflate decoder (RFC 1950, RFC 1951) for the compressed parts of a PDF's structure: cross-reference
/// streams and object streams. Pure Swift so the core needs no zlib on any platform. Only the structure is
/// inflated, never page content, so speed matters less than being exact; the Adler-32 trailer is not checked.
enum Inflate {
    struct Failure: Error {}

    /// A zlib stream (2-byte header + deflate data). `limit` bounds the output against decompression bombs.
    static func zlib(_ input: [UInt8], limit: Int = 128 << 20) throws -> [UInt8] {
        guard input.count >= 2, input[0] & 0x0F == 8, (Int(input[0]) << 8 | Int(input[1])) % 31 == 0,
              input[1] & 0x20 == 0 else { throw Failure() }
        var reader = BitReader(data: input, position: 2)
        return try deflate(&reader, limit: limit)
    }

    private struct BitReader {
        let data: [UInt8]
        var position: Int
        var buffer: UInt32 = 0
        var count = 0

        init(data: [UInt8], position: Int) { self.data = data; self.position = position }

        mutating func bits(_ need: Int) throws -> Int {
            guard need > 0 else { return 0 }
            var value = buffer
            while count < need {
                guard position < data.count else { throw Failure() }
                value |= UInt32(data[position]) << UInt32(count)
                position += 1
                count += 8
            }
            buffer = value >> UInt32(need)
            count -= need
            return Int(value & ((UInt32(1) << UInt32(need)) - 1))
        }

        mutating func alignToByte() { buffer = 0; count = 0 }
    }

    /// Canonical Huffman table: how many codes of each length, and the symbols in code order.
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(lengths: [Int]) throws {
            symbols = [Int](repeating: 0, count: lengths.count)
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var left = 1
            for length in 1...15 {
                left <<= 1
                left -= counts[length]
                guard left >= 0 else { throw Failure() }   // over-subscribed
            }
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }

        func decode(_ reader: inout BitReader) throws -> Int {
            var code = 0, first = 0, index = 0
            for length in 1...15 {
                code |= try reader.bits(1)
                let count = counts[length]
                if code - count < first { return symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw Failure()
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
                                     67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4,
                                      5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513,
                                       769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10,
                                        11, 11, 12, 12, 13, 13]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static func deflate(_ reader: inout BitReader, limit: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        var last = false
        while !last {
            last = try reader.bits(1) == 1
            switch try reader.bits(2) {
            case 0:
                reader.alignToByte()
                guard reader.position + 4 <= reader.data.count else { throw Failure() }
                let length = Int(reader.data[reader.position]) | Int(reader.data[reader.position + 1]) << 8
                let check = Int(reader.data[reader.position + 2]) | Int(reader.data[reader.position + 3]) << 8
                guard length == ~check & 0xFFFF, reader.position + 4 + length <= reader.data.count,
                      out.count + length <= limit else { throw Failure() }
                out += reader.data[(reader.position + 4)..<(reader.position + 4 + length)]
                reader.position += 4 + length
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for symbol in 144..<256 { lengths[symbol] = 9 }
                for symbol in 256..<280 { lengths[symbol] = 7 }
                try codes(&reader, &out, try Huffman(lengths: lengths),
                          try Huffman(lengths: [Int](repeating: 5, count: 30)), limit)
            case 2:
                let literals = try reader.bits(5) + 257, distances = try reader.bits(5) + 1
                let codeLengths = try reader.bits(4) + 4
                guard literals <= 286, distances <= 30 else { throw Failure() }
                var lengths = [Int](repeating: 0, count: 19)
                for index in 0..<codeLengths { lengths[codeLengthOrder[index]] = try reader.bits(3) }
                let lengthCode = try Huffman(lengths: lengths)
                lengths = [Int](repeating: 0, count: literals + distances)
                var index = 0
                while index < literals + distances {
                    let symbol = try lengthCode.decode(&reader)
                    if symbol < 16 { lengths[index] = symbol; index += 1; continue }
                    var value = 0, repeats = 0
                    switch symbol {
                    case 16:
                        guard index > 0 else { throw Failure() }
                        value = lengths[index - 1]
                        repeats = 3 + (try reader.bits(2))
                    case 17: repeats = 3 + (try reader.bits(3))
                    default: repeats = 11 + (try reader.bits(7))
                    }
                    guard index + repeats <= literals + distances else { throw Failure() }
                    for _ in 0..<repeats { lengths[index] = value; index += 1 }
                }
                guard lengths[256] != 0 else { throw Failure() }
                try codes(&reader, &out, try Huffman(lengths: Array(lengths[0..<literals])),
                          try Huffman(lengths: Array(lengths[literals...])), limit)
            default:
                throw Failure()
            }
        }
        return out
    }

    private static func codes(_ reader: inout BitReader, _ out: inout [UInt8], _ literal: Huffman,
                              _ distance: Huffman, _ limit: Int) throws {
        while true {
            let symbol = try literal.decode(&reader)
            if symbol < 256 {
                guard out.count < limit else { throw Failure() }
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < 29 else { throw Failure() }
                let length = lengthBase[lengthIndex] + (try reader.bits(lengthExtra[lengthIndex]))
                let distanceIndex = try distance.decode(&reader)
                guard distanceIndex < 30 else { throw Failure() }
                let back = distanceBase[distanceIndex] + (try reader.bits(distanceExtra[distanceIndex]))
                guard back <= out.count, out.count + length <= limit else { throw Failure() }
                let start = out.count - back
                for offset in 0..<length { out.append(out[start + offset]) }
            }
        }
    }
}
