import Foundation

/// A QR code (ISO/IEC 18004, model 2) for the pairing link the computer shows (spec/phone-signer.md §3.1).
/// Byte mode, error correction level M, the smallest version that fits, the mask with the lowest penalty.
/// Written here because the GNOME app has no system generator; the C# port mirrors it and both are held to
/// `spec/vectors/qr-code.json`. Apple apps may keep using Core Image.
public struct QRCode: Equatable, Sendable {
    /// Modules per side (21…177), without the quiet zone.
    public let size: Int
    /// `modules[y][x]`, true for a dark module.
    public let modules: [[Bool]]
    public let version: Int
    public let mask: Int

    /// Light modules a reader needs around the code.
    public static let quietZone = 4

    public init?(text: String) { self.init(bytes: Data(text.utf8)) }

    /// nil when `bytes` do not fit the largest code (2331 bytes at level M).
    public init?(bytes: Data) {
        let payload = [UInt8](bytes)
        guard let version = (1...40).first(where: { Self.capacityBits($0) >= 4 + ($0 < 10 ? 8 : 16) + payload.count * 8 }) else {
            return nil
        }
        // Mode, length, data, terminator, padding.
        var bits: [Bool] = []
        func append(_ value: Int, _ count: Int) { for shift in stride(from: count - 1, through: 0, by: -1) { bits.append(value >> shift & 1 == 1) } }
        append(0b0100, 4)
        append(payload.count, version < 10 ? 8 : 16)
        payload.forEach { append(Int($0), 8) }
        let capacity = Self.capacityBits(version)
        append(0, min(4, capacity - bits.count))
        append(0, (8 - bits.count % 8) % 8)
        var pad = 0xEC
        while bits.count < capacity { append(pad, 8); pad ^= 0xEC ^ 0x11 }
        var codewords = [UInt8](repeating: 0, count: bits.count / 8)
        for (index, bit) in bits.enumerated() where bit { codewords[index >> 3] |= 0x80 >> UInt8(index & 7) }

        var grid = Grid(version: version)
        grid.drawFunctionPatterns()
        grid.drawCodewords(Self.interleaved(codewords, version: version))
        var best = (mask: 0, penalty: Int.max)
        for mask in 0..<8 {
            grid.applyMask(mask)
            grid.drawFormatBits(mask)
            let penalty = grid.penalty()
            if penalty < best.penalty { best = (mask, penalty) }
            grid.applyMask(mask)   // XOR again: back to the unmasked data
        }
        grid.applyMask(best.mask)
        grid.drawFormatBits(best.mask)
        self.version = version
        mask = best.mask
        size = grid.size
        modules = grid.modules
    }

    /// Rows of `0`/`1`, for vectors and tests.
    public var rows: [String] { modules.map { String($0.map { $0 ? "1" : "0" }) } }

    // MARK: Capacity and error correction (level M)

    private static let eccPerBlock = [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26,
                                      26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28]
    private static let blockCount = [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16,
                                     17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49]

    /// Modules left for data and error correction once the function patterns are placed.
    private static func rawModules(_ version: Int) -> Int {
        var result = (16 * version + 128) * version + 64
        if version >= 2 {
            let alignments = version / 7 + 2
            result -= (25 * alignments - 10) * alignments - 55
            if version >= 7 { result -= 36 }
        }
        return result
    }

    private static func capacityBits(_ version: Int) -> Int {
        (rawModules(version) / 8 - eccPerBlock[version] * blockCount[version]) * 8
    }

    /// Splits the data into blocks, adds Reed–Solomon codewords to each and interleaves them.
    private static func interleaved(_ data: [UInt8], version: Int) -> [UInt8] {
        let blocks = blockCount[version], eccLength = eccPerBlock[version]
        let raw = rawModules(version) / 8
        let shortBlocks = blocks - raw % blocks
        let shortLength = raw / blocks
        let divisor = ReedSolomon.divisor(degree: eccLength)
        var parts: [[UInt8]] = []
        var offset = 0
        for index in 0..<blocks {
            let length = shortLength - eccLength + (index < shortBlocks ? 0 : 1)
            var block = Array(data[offset..<offset + length])
            offset += length
            let ecc = ReedSolomon.remainder(block, divisor: divisor)
            if index < shortBlocks { block.append(0) }   // placeholder, skipped below
            parts.append(block + ecc)
        }
        var result: [UInt8] = []
        for position in 0..<parts[0].count {
            for (index, block) in parts.enumerated() where position != shortLength - eccLength || index >= shortBlocks {
                result.append(block[position])
            }
        }
        return result
    }

    private enum ReedSolomon {
        static func multiply(_ x: UInt8, _ y: UInt8) -> UInt8 {
            var z = 0
            for shift in stride(from: 7, through: 0, by: -1) {
                z = (z << 1) ^ ((z >> 7) * 0x11D)
                z ^= Int(y >> UInt8(shift) & 1) * Int(x)
            }
            return UInt8(z & 0xFF)
        }

        static func divisor(degree: Int) -> [UInt8] {
            var result = [UInt8](repeating: 0, count: degree - 1) + [1]
            var root: UInt8 = 1
            for _ in 0..<degree {
                for index in result.indices {
                    result[index] = multiply(result[index], root)
                    if index + 1 < result.count { result[index] ^= result[index + 1] }
                }
                root = multiply(root, 2)
            }
            return result
        }

        static func remainder(_ data: [UInt8], divisor: [UInt8]) -> [UInt8] {
            var result = [UInt8](repeating: 0, count: divisor.count)
            for byte in data {
                let factor = byte ^ result.removeFirst()
                result.append(0)
                for index in result.indices { result[index] ^= multiply(divisor[index], factor) }
            }
            return result
        }
    }

    // MARK: Modules

    private struct Grid {
        let version: Int
        let size: Int
        var modules: [[Bool]]
        var isFunction: [[Bool]]

        init(version: Int) {
            self.version = version
            size = version * 4 + 17
            modules = Array(repeating: Array(repeating: false, count: size), count: size)
            isFunction = modules
        }

        mutating func setFunction(_ x: Int, _ y: Int, _ dark: Bool) {
            modules[y][x] = dark
            isFunction[y][x] = true
        }

        private var alignmentPositions: [Int] {
            guard version > 1 else { return [] }
            let count = version / 7 + 2
            let step = version == 32 ? 26 : (version * 4 + count * 2 + 1) / (count * 2 - 2) * 2
            var result = [6]
            var position = size - 7
            for _ in 0..<count - 1 {
                result.insert(position, at: 1)
                position -= step
            }
            return result
        }

        mutating func drawFunctionPatterns() {
            for index in 0..<size {
                setFunction(6, index, index % 2 == 0)
                setFunction(index, 6, index % 2 == 0)
            }
            for (centerX, centerY) in [(3, 3), (size - 4, 3), (3, size - 4)] {
                for dy in -4...4 {
                    for dx in -4...4 {
                        let (x, y) = (centerX + dx, centerY + dy)
                        guard (0..<size).contains(x), (0..<size).contains(y) else { continue }
                        let distance = max(abs(dx), abs(dy))
                        setFunction(x, y, distance != 2 && distance != 4)
                    }
                }
            }
            let positions = alignmentPositions
            for (i, centerY) in positions.enumerated() {
                for (j, centerX) in positions.enumerated() {
                    // The three corners with finder patterns have no alignment pattern.
                    let last = positions.count - 1
                    if (i == 0 && j == 0) || (i == 0 && j == last) || (i == last && j == 0) { continue }
                    for dy in -2...2 {
                        for dx in -2...2 { setFunction(centerX + dx, centerY + dy, max(abs(dx), abs(dy)) != 1) }
                    }
                }
            }
            drawFormatBits(0)   // reserves the modules; the real mask is written later
            drawVersion()
        }

        /// Error correction level and mask, twice, each protected by a BCH code.
        mutating func drawFormatBits(_ mask: Int) {
            let data = 0 << 3 | mask   // level M is 00
            var remainder = data
            for _ in 0..<10 { remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537) }
            let bits = (data << 10 | remainder) ^ 0x5412
            func bit(_ index: Int) -> Bool { bits >> index & 1 == 1 }
            for index in 0...5 { setFunction(8, index, bit(index)) }
            setFunction(8, 7, bit(6))
            setFunction(8, 8, bit(7))
            setFunction(7, 8, bit(8))
            for index in 9..<15 { setFunction(14 - index, 8, bit(index)) }
            for index in 0..<8 { setFunction(size - 1 - index, 8, bit(index)) }
            for index in 8..<15 { setFunction(8, size - 15 + index, bit(index)) }
            setFunction(8, size - 8, true)
        }

        private mutating func drawVersion() {
            guard version >= 7 else { return }
            var remainder = version
            for _ in 0..<12 { remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25) }
            let bits = version << 12 | remainder
            for index in 0..<18 {
                let dark = bits >> index & 1 == 1
                let (a, b) = (size - 11 + index % 3, index / 3)
                setFunction(a, b, dark)
                setFunction(b, a, dark)
            }
        }

        /// Two columns at a time from the right edge, going up and down, skipping function modules.
        mutating func drawCodewords(_ data: [UInt8]) {
            var index = 0
            var right = size - 1
            while right >= 1 {
                if right == 6 { right = 5 }
                for vertical in 0..<size {
                    for column in 0..<2 {
                        let x = right - column
                        let upward = (right + 1) & 2 == 0
                        let y = upward ? size - 1 - vertical : vertical
                        if !isFunction[y][x], index < data.count * 8 {
                            modules[y][x] = data[index >> 3] >> UInt8(7 - index & 7) & 1 == 1
                            index += 1
                        }
                    }
                }
                right -= 2
            }
        }

        mutating func applyMask(_ mask: Int) {
            for y in 0..<size {
                for x in 0..<size where !isFunction[y][x] {
                    let invert: Bool
                    switch mask {
                    case 0: invert = (x + y) % 2 == 0
                    case 1: invert = y % 2 == 0
                    case 2: invert = x % 3 == 0
                    case 3: invert = (x + y) % 3 == 0
                    case 4: invert = (x / 3 + y / 2) % 2 == 0
                    case 5: invert = x * y % 2 + x * y % 3 == 0
                    case 6: invert = (x * y % 2 + x * y % 3) % 2 == 0
                    default: invert = ((x + y) % 2 + x * y % 3) % 2 == 0
                    }
                    if invert { modules[y][x].toggle() }
                }
            }
        }

        /// The standard's four rules: long runs, 2×2 blocks, finder look-alikes, dark/light balance.
        func penalty() -> Int {
            var result = 0
            for horizontal in [true, false] {
                for line in 0..<size {
                    var runColor = false
                    var run = 0
                    var history = [Int](repeating: 0, count: 7)
                    for position in 0..<size {
                        let dark = horizontal ? modules[line][position] : modules[position][line]
                        if dark == runColor {
                            run += 1
                            if run == 5 { result += 3 } else if run > 5 { result += 1 }
                        } else {
                            addHistory(run, &history)
                            if !runColor { result += countPatterns(history) * 40 }
                            runColor = dark
                            run = 1
                        }
                    }
                    result += terminateAndCount(runColor, run, &history) * 40
                }
            }
            for y in 0..<size - 1 {
                for x in 0..<size - 1 {
                    let color = modules[y][x]
                    if color == modules[y][x + 1], color == modules[y + 1][x], color == modules[y + 1][x + 1] { result += 3 }
                }
            }
            let dark = modules.reduce(0) { $0 + $1.filter { $0 }.count }
            let total = size * size
            result += ((abs(dark * 20 - total * 10) + total - 1) / total - 1) * 10
            return result
        }

        private func addHistory(_ run: Int, _ history: inout [Int]) {
            var length = run
            if history[0] == 0 { length += size }   // a light border before the first run
            history.removeLast()
            history.insert(length, at: 0)
        }

        /// 1:1:3:1:1 dark-light-dark-light-dark with four light modules on one side.
        private func countPatterns(_ history: [Int]) -> Int {
            let unit = history[1]
            let core = unit > 0 && history[2] == unit && history[3] == unit * 3 && history[4] == unit && history[5] == unit
            return (core && history[0] >= unit * 4 && history[6] >= unit ? 1 : 0)
                + (core && history[6] >= unit * 4 && history[0] >= unit ? 1 : 0)
        }

        private func terminateAndCount(_ runColor: Bool, _ run: Int, _ history: inout [Int]) -> Int {
            var length = run
            if runColor {   // ends on a dark run: close it, then the light border follows
                addHistory(length, &history)
                length = 0
            }
            length += size
            addHistory(length, &history)
            return countPatterns(history)
        }
    }
}
