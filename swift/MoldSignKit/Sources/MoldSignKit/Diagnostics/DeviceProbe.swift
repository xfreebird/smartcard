import Foundation

/// A read-only report for checking reader and token compatibility (spec/diagnostics.md §2).
///
/// The probe is read-only by construction. Every command passes `allows`, which knows SELECT, READ BINARY,
/// GET RESPONSE and GET DATA and nothing else: no PIN command, no authentication, no signature, no write.
/// A device that refuses a command is recorded as it answered and is not asked again in another way.
/// What a device returns is printed through `mask`: the layout stays, text and long values do not.
public enum DeviceProbe {
    public static let version = 1
    /// The whole probe sends at most this many commands.
    public static let commandLimit = 120

    /// Applications asked for by name. A five-byte name is a registered owner's prefix: a device that
    /// selects by prefix answers with the full name of its first application under that owner.
    public static let applications: [(id: String, aid: String)] = [
        ("pkcs15", "A000000063504B43532D3135"),
        ("piv", "A000000308000010000100"),
        ("openpgp", "D27600012401"),
        ("gids", "A000000397425446590201"),
        ("idprime", "A000000018800000000662"),
        ("isd", "A000000151000000"),
        ("iasecc", "A000000077030C60000000FE00000500"),
        ("owner-gemalto", "A000000018"),
        ("owner-microsoft", "A000000397"),
        ("owner-pkcs15", "A000000063"),
        ("owner-globalplatform", "A000000151"),
    ]

    /// GET DATA objects that describe a device: the ePass2003 token information, the chip's production
    /// data, the card data of GlobalPlatform, an applet version.
    public static let dataObjects = ["00CA018600", "80CA018600", "00CA9F7F00", "80CA9F7F00", "00CA006600", "00CADF3000"]

    /// True for the commands the probe may send. Everything else never reaches a device.
    public static func allows(_ apdu: Data) -> Bool {
        let bytes = [UInt8](apdu)
        guard bytes.count >= 5, bytes.count <= 22 else { return false }
        switch (bytes[0], bytes[1]) {
        case (0x00, 0xA4):
            // SELECT by file identifier or by name, with or without the answer.
            guard bytes[2] == 0x00 || bytes[2] == 0x04, bytes[3] == 0x00 || bytes[3] == 0x0C else { return false }
            let length = Int(bytes[4])
            guard bytes[2] == 0x00 ? length == 2 : (1...16).contains(length) else { return false }
            return (bytes.count == 5 + length || bytes.count == 6 + length)
        case (0x00, 0xB0), (0x00, 0xC0), (0x00, 0xCA), (0x80, 0xCA):
            return bytes.count == 5
        default:
            return false
        }
    }

    /// Runs the probe and returns the report: plain text, one fact per line.
    public static func run(transport: CardTransport) -> String {
        var session = Session(transport: transport)
        let atr = transport.atr
        session.lines.append("eSemnBun device probe \(version)")
        session.lines.append("atr " + (atr.map { hex(TokenRecognizer.diagnosticATR(atr: $0)) } ?? "-"))
        let match = atr.flatMap { bytes in TokenRecognizer.patterns.first { $0.pattern.matches(bytes) } }
        session.lines.append("family " + (match?.family.rawValue ?? "-"))
        // The ACS client owns CryptoMate64 communication. Recognition alone must not
        // select an applet, start the client, or interrupt an existing reader session.
        let atrOnly = match?.family == .cryptoMate64
        if !atrOnly {
            session.dataObjects()
            session.fileSystem()
            session.applications()
        }
        // Summarize only existing exchanges. A recognized ATR does not prove signing support.
        let confidence = match.map { $0.pattern.mask.allSatisfy { $0 == 0xff } ? "exact" : "masked" }
            ?? (atr?.isEmpty == false ? "unknown" : "unavailable")
        session.lines.append("# summary")
        session.lines.append("atr-match " + confidence)
        let supported = EPass2003Channel.supports(atr: atr) || TokenRecognizer.idPrimeProfile(atr: atr) != nil
        let signing = supported ? "experimental" : (match == nil ? "not-tested" : "unsupported")
        session.lines.append("token-signing " + signing)
        session.lines.append("applications " + (session.statuses.isEmpty ? "-" : session.statuses.joined(separator: ",")))
        session.lines.append("result " + session.result)
        session.lines.append("# end")
        session.lines.append("commands \(session.sent)")
        session.lines.append("power-cycle " + (!atrOnly && transport.powerCycle() ? "yes" : "no"))
        DiagnosticLog.shared.record("device.probe", [
            "family": .code(match?.family.rawValue ?? "unknown"), "result": .code(session.result),
            "commands": .int(session.sent)
        ])
        return session.lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Session

    private struct Session {
        let transport: CardTransport
        var lines: [String] = []
        var sent = 0
        var statuses: [String] = []
        var stopReason: String?
        var stopped: Bool { stopReason != nil }
        var incomplete = false
        var result: String { stopReason ?? (incomplete ? "incomplete" : "complete") }

        /// One command and its answer. nil when the probe has stopped.
        private mutating func exchange(_ apdu: [UInt8]) -> (data: [UInt8], status: Int)? {
            guard !stopped else { return nil }
            guard DeviceProbe.allows(Data(apdu)) else { return stop("refused") }
            guard sent < DeviceProbe.commandLimit else { return stop("limit") }
            sent += 1
            lines.append("> " + DeviceProbe.hex(Data(apdu)))
            guard let answer = try? transport.transmit(Data(apdu)), answer.count >= 2 else { return stop("no-answer") }
            let bytes = [UInt8](answer)
            let status = Int(bytes[bytes.count - 2]) << 8 | Int(bytes[bytes.count - 1])
            let data = Array(bytes.dropLast(2))
            lines.append("< " + DiagnosticLog.hex(UInt16(status)) + " [\(data.count)]")
            return (data, status)
        }

        private mutating func stop(_ reason: String) -> (data: [UInt8], status: Int)? {
            lines.append("! " + reason.replacingOccurrences(of: "-", with: " "))
            stopReason = reason
            return nil
        }

        /// A command with what ISO 7816-4 asks next: the corrected length (6Cxx), the rest (61xx).
        private mutating func command(_ apdu: [UInt8]) -> (data: [UInt8], status: Int)? {
            guard var answer = exchange(apdu) else { return nil }
            if answer.status >> 8 == 0x6C, apdu.count == 5 {
                guard let again = exchange(Array(apdu.prefix(4)) + [UInt8(answer.status & 0xFF)]) else { return nil }
                answer = again
            }
            var rounds = 0
            while answer.status >> 8 == 0x61, rounds < 8 {
                guard let more = exchange([0x00, 0xC0, 0x00, 0x00, UInt8(answer.status & 0xFF)]) else { return nil }
                answer = (answer.data + more.data, more.status)
                rounds += 1
            }
            if answer.status >> 8 == 0x61 { incomplete = true }
            return answer
        }

        private func selected(_ status: Int) -> Bool { status == 0x9000 || status >> 8 == 0x62 }

        mutating func dataObjects() {
            lines.append("# data objects")
            for object in DeviceProbe.dataObjects {
                guard let answer = command([UInt8](Data(hex: object))) else { return }
                guard !answer.data.isEmpty else { continue }
                // Token information and production data can contain serials, even in untagged replies.
                if object.hasSuffix("9F7F00") || object.hasSuffix("018600") {
                    lines.append("= raw[\(answer.data.count)]*")
                } else {
                    lines.append("= " + DeviceProbe.mask(Data(answer.data), .control))
                }
            }
        }

        /// SELECT by file identifier: first with the file's description, then without it for a device
        /// that refuses the first form. A file that is not there (6A82) is not asked for twice.
        private mutating func select(_ file: [UInt8]) -> Bool {
            guard let answer = command([0x00, 0xA4, 0x00, 0x00, 0x02] + file + [0x00]) else { return false }
            if !answer.data.isEmpty { lines.append("= " + DeviceProbe.mask(Data(answer.data), .control)) }
            if selected(answer.status) { return true }
            if answer.status == 0x6A82 { return false }
            guard let plain = command([0x00, 0xA4, 0x00, 0x0C, 0x02] + file) else { return false }
            return selected(plain.status)
        }

        /// The selected file's content, at most 1024 bytes, printed once through the mask.
        private mutating func read() -> [UInt8] {
            var content: [UInt8] = []
            while content.count < 1024 {
                guard let answer = command([0x00, 0xB0, UInt8(content.count >> 8), UInt8(content.count & 0xFF), 0x80]) else { break }
                guard answer.status == 0x9000 || answer.status >> 8 == 0x62 else { break }
                content += answer.data
                if answer.data.count < 0x80 { break }
            }
            if !content.isEmpty { lines.append("= " + DeviceProbe.mask(Data(content), .content)) }
            return content
        }

        /// The master file, the application list, and the PKCS#15 directory with every directory file its
        /// object directory names. Certificates, keys and data objects themselves are not read.
        mutating func fileSystem() {
            lines.append("# files")
            let master: [UInt8] = [0x3F, 0x00], directory: [UInt8] = [0x50, 0x15]
            guard select(master) else { return }
            if select([0x2F, 0x00]) { _ = read() }
            guard !stopped, select(master), select(directory) else { return }
            var paths: [[UInt8]] = []
            if select([0x50, 0x31]) { paths = DeviceProbe.paths(inObjectDirectory: read()) }
            if !stopped, select(master), select(directory), select([0x50, 0x32]) { _ = read() }
            var seen: Set<[UInt8]> = [master + directory + [0x50, 0x31], master + directory + [0x50, 0x32]]
            for path in paths.prefix(12) where !stopped {
                let absolute = path.starts(with: master) ? path : master + directory + path
                guard absolute.count >= 4, absolute.count <= 10, seen.insert(absolute).inserted else { continue }
                var reached = true
                for index in stride(from: 0, to: absolute.count, by: 2) where reached {
                    reached = select(Array(absolute[index..<(index + 2)]))
                }
                if reached { _ = read() }
            }
        }

        mutating func applications() {
            lines.append("# applications")
            for application in DeviceProbe.applications {
                let name = [UInt8](Data(hex: application.aid))
                guard let answer = command([0x00, 0xA4, 0x04, 0x00, UInt8(name.count)] + name + [0x00]) else { return }
                statuses.append(application.id + ":" + DiagnosticLog.hex(UInt16(answer.status)))
                if !answer.data.isEmpty { lines.append("= " + DeviceProbe.mask(Data(answer.data), .control)) }
            }
        }
    }

    // MARK: - Mask

    public enum Mode: String, Sendable {
        /// What SELECT and GET DATA return: descriptions of files and of the device.
        case control
        /// What a file holds.
        case content
    }

    private struct Node {
        let tag: [UInt8]
        let value: [UInt8]
        /// nil for a primitive value, or a constructed one that is not made of well-formed objects.
        let children: [Node]?
    }

    /// The layout of `data` with values kept only where they cannot name a person.
    ///
    /// `tag[length]=HEX` is a kept value, `tag[length]*` a hidden one, `tag[length]{…}` a constructed one,
    /// `pad[n]` filler at the end of a file. Text of any kind is always hidden. In a file's content a value
    /// is kept only when it is a flag, a small number, an object identifier, a short path or an application
    /// name. In a description the values of a file's or the device's own tags stay when they are short;
    /// the tags that carry a holder's data (application class) do not. A kept value that spells five
    /// letters in a row is hidden all the same. Bytes that are not BER-TLV are counted (`opaque[n]`) for a
    /// file and shown up to 64 bytes (`raw[n]=…`) for a description.
    public static func mask(_ data: Data, _ mode: Mode) -> String {
        let bytes = [UInt8](data)
        guard let parsed = parse(bytes[...], depth: 0, padding: true) else {
            switch mode {
            case .content: return "opaque[\(bytes.count)]"
            case .control:
                let shown = Array(bytes.prefix(64))
                if spellsText(shown, letters: 5) { return "raw[\(bytes.count)]*" }
                return "raw[\(bytes.count)]=" + hex(Data(shown)) + (bytes.count > 64 ? "+" : "")
            }
        }
        var parts = parsed.nodes.map { text($0, mode) }
        if parsed.padding > 0 { parts.append("pad[\(parsed.padding)]") }
        return parts.joined(separator: " ")
    }

    private static func text(_ node: Node, _ mode: Mode) -> String {
        let head = hex(Data(node.tag)) + "[\(node.value.count)]"
        if let children = node.children { return head + "{" + children.map { text($0, mode) }.joined(separator: " ") + "}" }
        return keeps(node, mode) ? head + "=" + hex(Data(node.value)) : head + "*"
    }

    private static func keeps(_ node: Node, _ mode: Mode) -> Bool {
        let count = node.value.count
        let first = node.tag[0]
        let single: UInt8? = node.tag.count == 1 ? first : nil
        // An application's name is never text about a person, whatever its bytes spell ("PKCS-15").
        if single == 0x4F || single == 0x84 { return count <= 16 }
        let kept: Bool
        switch mode {
        case .control:
            switch first & 0xC0 {
            case 0x00: kept = single.map { [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x0A].contains($0) } == true && count <= 16
            case 0x40: kept = single == 0x51 && count <= 8   // a path; names, dates and numbers of a holder live here
            case 0x80: kept = count <= 16                     // what describes a file or the device
            default: kept = count <= 8                        // a maker's own short values: versions, flags
            }
        case .content:
            guard let single else { return false }
            switch single {
            case 0x01, 0x02, 0x03, 0x05, 0x0A: kept = count <= 4
            case 0x06: kept = count <= 32
            case 0x04, 0x51: kept = count <= 8
            default: kept = single & 0xE0 == 0x80 && count <= 2
            }
        }
        if single == 0x06 { return kept }
        return kept && !spellsText(node.value, letters: mode == .content ? 3 : 5)
    }

    /// Letters or spaces in a row: a value that may be a word is hidden even where its tag is kept. Three
    /// are enough in a file's content, five in a description (versions and names of chips are short codes).
    static func spellsText(_ bytes: [UInt8], letters: Int) -> Bool {
        var run = 0
        for byte in bytes {
            let letter = (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x20
            run = letter ? run + 1 : 0
            if run >= letters { return true }
        }
        return false
    }

    private static func parse(_ bytes: ArraySlice<UInt8>, depth: Int, padding: Bool) -> (nodes: [Node], padding: Int)? {
        var nodes: [Node] = []
        var position = bytes.startIndex
        let end = bytes.endIndex
        while position < end {
            let first = bytes[position]
            if first == 0x00 || first == 0xFF {
                guard padding, bytes[position..<end].allSatisfy({ $0 == first }) else { return nil }
                return (nodes, end - position)
            }
            var tag = [first]
            position += 1
            if first & 0x1F == 0x1F {
                repeat {
                    guard position < end, tag.count < 3 else { return nil }
                    tag.append(bytes[position])
                    position += 1
                } while tag[tag.count - 1] & 0x80 != 0
            }
            guard position < end else { return nil }
            var length = Int(bytes[position])
            position += 1
            if length == 0x81 {
                guard position < end else { return nil }
                length = Int(bytes[position])
                position += 1
            } else if length == 0x82 {
                guard position + 1 < end else { return nil }
                length = Int(bytes[position]) << 8 | Int(bytes[position + 1])
                position += 2
            } else if length >= 0x80 {
                return nil
            }
            guard length <= end - position else { return nil }
            let value = bytes[position..<(position + length)]
            position += length
            var children: [Node]?
            if first & 0x20 != 0, depth < 8, let inner = parse(value, depth: depth + 1, padding: false) { children = inner.nodes }
            nodes.append(Node(tag: tag, value: Array(value), children: children))
        }
        return (nodes, 0)
    }

    /// Paths named by a PKCS#15 object directory: every OCTET STRING of 2, 4, 6 or 8 bytes in it.
    static func paths(inObjectDirectory content: [UInt8]) -> [[UInt8]] {
        guard let parsed = parse(content[...], depth: 0, padding: true) else { return [] }
        var found: [[UInt8]] = []
        func walk(_ nodes: [Node]) {
            for node in nodes {
                if let children = node.children {
                    walk(children)
                } else if node.tag == [0x04], node.value.count >= 2, node.value.count <= 8, node.value.count % 2 == 0,
                          !found.contains(node.value) {
                    found.append(node.value)
                }
            }
        }
        walk(parsed.nodes)
        return found
    }

    static func hex(_ data: Data) -> String {
        data.map { byte in
            let text = String(byte, radix: 16, uppercase: true)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }
}
