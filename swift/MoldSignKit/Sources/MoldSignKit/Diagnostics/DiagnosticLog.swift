import Foundation

/// What one field of a diagnostic event may hold (spec/diagnostics.md §1). There is no free text: a name,
/// a path or a document cannot be written by mistake, because nothing here takes a sentence.
public enum DiagnosticValue: Sendable {
    case int(Int)
    case bool(Bool)
    /// Card bytes that say nothing about a person: an ATR, a status word, an application id. At most 64.
    case hex(Data)
    /// A word from the program itself: letters, digits and `._:+-`, at most 64. Anything else is written
    /// as `invalid`.
    case code(String)
}

/// The log a person turns on in Settings to send to the developer (spec/diagnostics.md §1).
///
/// Off by default. It records what the app did and how the card or the network answered: the kind of each
/// card command with its status word, sizes, timings, error codes. It never receives a PIN, a key, a
/// certificate, a holder's name, a document, a file name or a web address. Nothing is sent anywhere: the
/// file stays on the device until its owner shares it.
public final class DiagnosticLog: @unchecked Sendable {
    public static let shared = DiagnosticLog()
    public static let schema = 1
    /// The file never grows past this: the oldest half goes first.
    public static let sizeLimit = 1 << 20

    private let lock = NSLock()
    private var url: URL?
    private var handle: FileHandle?
    private var size = 0
    /// Tests fix the time.
    var now: () -> Date = { Date() }

    public init() {}

    public var isEnabled: Bool { lock.lock(); defer { lock.unlock() }; return handle != nil }
    public var file: URL? { lock.lock(); defer { lock.unlock() }; return url }

    /// Starts writing to `file` (continuing what is there) with one `log.start` line.
    @discardableResult
    public func start(file: URL, app: String, version: String, platform: String, language: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        closeLocked()
        let manager = FileManager.default
        try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: file.path) { manager.createFile(atPath: file.path, contents: nil) }
        guard let opened = try? FileHandle(forWritingTo: file) else { return false }
        size = Int(opened.seekToEndOfFile())
        handle = opened
        url = file
        writeLocked("log.start", [("schema", .int(Self.schema)), ("app", .code(app)), ("version", .code(version)),
                                  ("platform", .code(platform)), ("language", .code(language))])
        return true
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        closeLocked()
    }

    /// Stops and removes the file.
    public func delete(file: URL) {
        lock.lock(); defer { lock.unlock() }
        if url == file { closeLocked() }
        try? FileManager.default.removeItem(at: file)
    }

    public func record(_ event: StaticString, _ fields: KeyValuePairs<StaticString, DiagnosticValue> = [:]) {
        lock.lock(); defer { lock.unlock() }
        guard handle != nil else { return }
        writeLocked("\(event)", fields.map { ("\($0.key)", $0.value) })
    }

    /// An error as its code, never as its description (descriptions carry paths and names).
    public func record(_ event: StaticString, error: Error) {
        record(event, ["error": .code(Self.code(for: error))])
    }

    // MARK: - Rules

    /// A word that is safe to write, or `invalid`.
    public static func clean(_ code: String) -> String {
        let allowed = code.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2E || byte == 0x5F || byte == 0x3A || byte == 0x2B || byte == 0x2D
        }
        return allowed && !code.isEmpty && code.utf8.count <= 64 ? code : "invalid"
    }

    /// A reader's product name as a code: every other character becomes `-`. Product names come from the
    /// reader's driver, not from the person.
    public static func readerCode(_ name: String) -> String {
        var out = ""
        for scalar in name.unicodeScalars.prefix(48) {
            let value = scalar.value
            let keep = (value >= 0x30 && value <= 0x39) || (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
                || value == 0x2E || value == 0x5F
            out.unicodeScalars.append(keep ? scalar : "-")
        }
        // Some PC/SC names include a serial number alongside the reader model.
        if out.isEmpty { return "unknown" }
        return out.replacingOccurrences(of: "(?i)(?:serial|s-n|sn)[-_.]+[a-z0-9_.-]+|[a-f0-9]{8,}",
                                        with: "redacted", options: .regularExpression)
    }

    /// The code of an error: its kind and, for a card, the status word.
    public static func code(for error: Error) -> String {
        switch error {
        case is UnsupportedTokenError: return "card.unsupported-token"
        case let card as CardError:
            switch card {
            case .noReader: return "card.no-reader"
            case .noCard: return "card.no-card"
            case .cardNotResponding: return "card.not-responding"
            case .macVerificationFailed: return "card.mac"
            case .apduError(let status): return "card.sw." + hex(status)
            case .signFailed(PDFSigningFailure.encrypted): return "pdf.encrypted"
            case .signFailed(PDFSigningFailure.damaged): return "pdf.damaged"
            case .signFailed(PDFSigningFailure.emblem): return "pdf.emblem"
            case .signFailed(let message): return message.hasPrefix("TSA") ? "sign.timestamp" : "sign.failed"
            case .wrongPIN(let remaining): return "card.wrong-pin." + (remaining.map(String.init) ?? "unknown")
            case .pinBlocked: return "card.pin-blocked"
            case .cardChanged: return "card.changed"
            }
        case let network as TrustServices.NetworkError:
            switch network {
            case .transport: return "net.transport"
            case .http(_, let status): return "net.http.\(status)"
            }
        default:
            let name = String(describing: type(of: error))
            return clean("other." + String(name.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil) }.prefix(40)))
        }
    }

    static func hex(_ status: UInt16) -> String {
        let text = String(status, radix: 16, uppercase: true)
        return String(repeating: "0", count: 4 - text.count) + text
    }

    /// One line of the file, without the time (the form the cross-platform vectors compare).
    static func line(event: String, fields: [(String, DiagnosticValue)]) -> String {
        var out = "\"e\":\"" + clean(event) + "\""
        for (key, value) in fields {
            out += ",\"" + clean(key) + "\":"
            switch value {
            case .int(let number): out += String(number)
            case .bool(let flag): out += flag ? "true" : "false"
            case .hex(let data):
                let bytes = key == "atr" ? TokenRecognizer.diagnosticATR(atr: data) : data
                out += "\"" + bytes.prefix(64).hexString + "\""
            case .code(let code): out += "\"" + clean(code) + "\""
            }
        }
        return out
    }

    // MARK: - File

    private func writeLocked(_ event: String, _ fields: [(String, DiagnosticValue)]) {
        guard let handle else { return }
        let text = "{\"t\":\"" + Self.stamp(now()) + "\"," + Self.line(event: event, fields: fields) + "}\n"
        let data = Data(text.utf8)
        handle.write(data)
        size += data.count
        if size > Self.sizeLimit { trimLocked() }
    }

    /// Keeps the newest half, from the start of a line.
    private func trimLocked() {
        guard let url, let all = try? Data(contentsOf: url) else { return }
        var tail = Data(all.suffix(Self.sizeLimit / 2))
        if let newline = tail.firstIndex(of: 0x0A) { tail = Data(tail[(newline + 1)...]) }
        let kept = Data("{\"t\":\"\(Self.stamp(now()))\",\"e\":\"log.trimmed\"}\n".utf8) + tail
        handle?.closeFile()
        handle = nil
        guard (try? kept.write(to: url, options: .atomic)) != nil, let opened = try? FileHandle(forWritingTo: url) else {
            self.url = nil
            return
        }
        size = Int(opened.seekToEndOfFile())
        handle = opened
    }

    private func closeLocked() {
        handle?.closeFile()
        handle = nil
        url = nil
        size = 0
    }

    /// UTC, to the millisecond: `2026-12-22T19:58:48.337Z`.
    static func stamp(_ date: Date) -> String {
        let total = Int((date.timeIntervalSince1970 * 1000).rounded(.down))
        let millis = ((total % 1000) + 1000) % 1000
        var seconds = (total - millis) / 1000
        let second = ((seconds % 60) + 60) % 60; seconds = (seconds - second) / 60
        let minute = ((seconds % 60) + 60) % 60; seconds = (seconds - minute) / 60
        let hour = ((seconds % 24) + 24) % 24
        var days = (seconds - hour) / 24
        // Days since 1970-01-01 to a civil date (proleptic Gregorian).
        days += 719_468
        let era = (days >= 0 ? days : days - 146_096) / 146_097
        let dayOfEra = days - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shifted = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * shifted + 2) / 5 + 1
        let month = shifted < 10 ? shifted + 3 : shifted - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        func pad(_ value: Int, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))T\(pad(hour, 2)):\(pad(minute, 2)):\(pad(second, 2)).\(pad(millis, 3))Z"
    }
}
