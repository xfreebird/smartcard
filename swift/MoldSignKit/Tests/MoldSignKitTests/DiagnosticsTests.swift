import XCTest
@testable import MoldSignKit

/// A device described by spec/diagnostics/vectors.json: files by identifier, exact answers, and a status
/// for everything else. It records every command, so a test can prove what never reached it.
final class ScriptedDevice: CardTransport {
    let readerName = "Scripted reader"
    let atr: Data?
    private let files: [String: [String: Any]]
    private let answers: [String: String]
    private let otherwise: String
    private let canPowerCycle: Bool
    private var current: Data?
    private(set) var commands: [Data] = []
    private(set) var powerCycles = 0

    init(_ entry: [String: Any]) {
        let text = entry["atr"] as? String ?? ""
        atr = text.isEmpty ? nil : Data(hex: text)
        files = entry["files"] as? [String: [String: Any]] ?? [:]
        answers = entry["answers"] as? [String: String] ?? [:]
        otherwise = entry["otherwise"] as? String ?? "6A82"
        canPowerCycle = entry["powerCycle"] as? Bool ?? false
    }

    func disconnect() {}
    func powerCycle() -> Bool { powerCycles += 1; return canPowerCycle }

    func transmit(_ apdu: Data) throws -> Data {
        commands.append(apdu)
        let bytes = [UInt8](apdu)
        let key = apdu.hexString.uppercased()
        if let exact = answers[key] {
            guard !exact.isEmpty else { throw CardError.cardNotResponding }
            return Data(hex: exact)
        }
        if bytes.count >= 7, bytes[1] == 0xA4, bytes[2] == 0x00, bytes[4] == 2,
           let file = files[Data(bytes[5..<7]).hexString.uppercased()] {
            current = (file["content"] as? String).map { Data(hex: $0) }
            return bytes[3] == 0x0C ? Data([0x90, 0x00]) : Data(hex: file["select"] as? String ?? "9000")
        }
        if bytes.count == 5, bytes[1] == 0xB0, let content = current {
            let offset = Int(bytes[2]) << 8 | Int(bytes[3])
            guard offset < content.count else { return Data([0x6B, 0x00]) }
            return Data(content.dropFirst(offset).prefix(Int(bytes[4]))) + Data([0x90, 0x00])
        }
        return Data(hex: otherwise)
    }
}

/// spec/diagnostics.md and spec/diagnostics/vectors.json: the log that cannot hold a name, and the probe that
/// cannot change a device. `MSIGN_RECORD_VECTORS=1` writes this core's output into the file.
final class DiagnosticsTests: XCTestCase {
    private static let url = VectorTests.repoRoot.appendingPathComponent("spec/diagnostics/vectors.json")
    private var recording: Bool { ProcessInfo.processInfo.environment["MSIGN_RECORD_VECTORS"] == "1" }

    private func vectors() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.url)) as? [String: Any])
    }

    private func save(_ vectors: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: vectors, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: Self.url)
    }

    private func value(_ field: [Any]) -> DiagnosticValue {
        switch field[1] as? String {
        case "int": return .int(field[2] as? Int ?? 0)
        case "bool": return .bool(field[2] as? Bool ?? false)
        case "hex": return .hex(Data(hex: field[2] as? String ?? ""))
        default: return .code(field[2] as? String ?? "")
        }
    }

    func testVectors() throws {
        var vectors = try vectors()
        for entry in try XCTUnwrap(vectors["codes"] as? [[String: String]]) {
            XCTAssertEqual(DiagnosticLog.clean(entry["text"] ?? ""), entry["code"])
        }
        for entry in try XCTUnwrap(vectors["readers"] as? [[String: String]]) {
            XCTAssertEqual(DiagnosticLog.readerCode(entry["name"] ?? ""), entry["code"])
        }
        for entry in try XCTUnwrap(vectors["allowed"] as? [[String: Any]]) {
            let apdu = entry["apdu"] as? String ?? ""
            XCTAssertEqual(DeviceProbe.allows(Data(hex: apdu)), entry["allowed"] as? Bool, apdu)
        }
        var stamps = try XCTUnwrap(vectors["stamps"] as? [[String: Any]])
        for index in stamps.indices {
            let text = DiagnosticLog.stamp(Date(timeIntervalSince1970: Double(stamps[index]["milliseconds"] as? Int ?? 0) / 1000))
            if recording { stamps[index]["text"] = text } else { XCTAssertEqual(text, stamps[index]["text"] as? String) }
        }
        var lines = try XCTUnwrap(vectors["lines"] as? [[String: Any]])
        for index in lines.indices {
            let fields = (lines[index]["fields"] as? [[Any]] ?? []).map { ($0[0] as? String ?? "", value($0)) }
            let line = DiagnosticLog.line(event: lines[index]["event"] as? String ?? "", fields: fields)
            if recording { lines[index]["line"] = line } else { XCTAssertEqual(line, lines[index]["line"] as? String) }
        }
        var masks = try XCTUnwrap(vectors["masks"] as? [[String: Any]])
        for index in masks.indices {
            let mode = try XCTUnwrap(DeviceProbe.Mode(rawValue: masks[index]["mode"] as? String ?? ""))
            let text = DeviceProbe.mask(Data(hex: masks[index]["data"] as? String ?? ""), mode)
            if recording { masks[index]["text"] = text } else { XCTAssertEqual(text, masks[index]["text"] as? String, masks[index]["name"] as? String ?? "") }
        }
        var paths = try XCTUnwrap(vectors["paths"] as? [[String: Any]])
        for index in paths.indices {
            let found = DeviceProbe.paths(inObjectDirectory: [UInt8](Data(hex: paths[index]["data"] as? String ?? "")))
                .map { Data($0).hexString.uppercased() }
            if recording { paths[index]["paths"] = found } else { XCTAssertEqual(found, paths[index]["paths"] as? [String]) }
        }
        var probes = try XCTUnwrap(vectors["probes"] as? [[String: Any]])
        for index in probes.indices {
            let device = ScriptedDevice(probes[index])
            let report = DeviceProbe.run(transport: device)
            XCTAssertTrue(device.commands.allSatisfy(DeviceProbe.allows), "a command outside the rules was sent")
            XCTAssertLessThanOrEqual(device.commands.count, DeviceProbe.commandLimit)
            XCTAssertEqual(device.powerCycles, 1)
            if recording { probes[index]["report"] = report } else { XCTAssertEqual(report, probes[index]["report"] as? String, probes[index]["name"] as? String ?? "") }
        }
        if recording {
            vectors["stamps"] = stamps; vectors["lines"] = lines; vectors["masks"] = masks
            vectors["paths"] = paths; vectors["probes"] = probes
            try save(vectors)
        }
    }

    func testSummaryRecordsFinalSelectStatusAndContinuationLimit() {
        let select = "00A404000CA000000063504B43532D313500"
        let getResponse = "00C0000001"
        for (response, result, rounds) in [("6982", "complete", 1), ("6101", "incomplete", 8)] {
            let device = ScriptedDevice(["answers": [select: "6101", getResponse: response]])
            let report = DeviceProbe.run(transport: device)
            XCTAssertTrue(report.contains("applications pkcs15:\(response),piv:6A82,"))
            XCTAssertTrue(report.contains("result \(result)\n# end"))
            XCTAssertEqual(device.commands.filter { $0 == Data(hex: getResponse) }.count, rounds)
        }
    }

    /// Nothing invented for the vectors survives the mask: not a name, not a label, not a long value.
    func testNoTextOfTheDeviceReachesTheReport() throws {
        let vectors = try vectors()
        let probes = try XCTUnwrap(vectors["probes"] as? [[String: Any]])
        let report = DeviceProbe.run(transport: ScriptedDevice(probes[0]))
        for secret in ["Ion Exemplu", "Example Maker", "User PIN", "Example Signing", "Example applet", "Second certificate"] {
            let hex = Data(secret.utf8).hexString.uppercased()
            XCTAssertFalse(report.uppercased().contains(hex), secret)
            XCTAssertFalse(report.contains(secret), secret)
        }
        // The token's serial number (10 bytes in the token information) and the key identifier (20 bytes).
        XCTAssertFalse(report.contains("0102030405060708090A"))
        XCTAssertFalse(report.contains("A1B2C3D4E5F60718293A4B5C6D7E8F9001122334"))
        // What a driver needs stays: where the files are and how the PIN is described.
        XCTAssertTrue(report.contains("04[6]=3F0050154B01"), report)
        XCTAssertTrue(report.contains("80[1]=01"), report)
        XCTAssertTrue(report.contains("4F[12]=A000000063504B43532D3135"), report)
    }

    // The simulated card signs with Security.framework, which Linux does not have.
    #if canImport(Security)
    func testTheEidCardIsProbedWithoutAuthenticationOrPin() throws {
        let state = SimulatedCardState()
        let card = SimulatedCosmoXCard(state: state)
        let report = DeviceProbe.run(transport: card)
        XCTAssertTrue(report.hasPrefix("eSemnBun device probe 1\natr -\nfamily -\n"))
        XCTAssertEqual(state.verifyAttempts, 0)
        XCTAssertEqual(state.authentications, 0)
        XCTAssertEqual(state.powerCycles, 1)
    }
    #endif

    // MARK: - Log file

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)/log.jsonl")
    }

    #if canImport(Security)
    func testTheLogRecordsACardSessionWithoutPinNameOrCertificate() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let log = DiagnosticLog.shared
        XCTAssertTrue(log.start(file: file, app: "tests", version: "1.2.3", platform: "macOS-27.2", language: "ro"))
        defer { log.stop() }
        let state = SimulatedCardState(pin: "4821")
        let service = SigningService()
        service.transportFactory = { _ in SimulatedCosmoXCard(state: state) }
        let savedSink = MSLog.sink
        MSLog.sink = nil
        defer { MSLog.sink = savedSink }
        // The timestamp comes from 127.0.0.1: without this the signer asks the public server.
        let tsa = try LoopbackTimestampAuthority()
        defer { tsa.stop() }
        let signed = try service.signPDF(try Fixtures.data("unsigned.pdf"), pin: "4821")
        XCTAssertThrowsError(try service.signPDF(try Fixtures.data("unsigned.pdf"), pin: "0000")) { error in
            guard case CardError.wrongPIN(let left) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(left, 2)
        }
        XCTAssertEqual(tsa.requests.count, 1, "one timestamp for the one signature, asked of the loopback responder")
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact && report.signatureValid, report.summary)
        log.stop()

        let text = try String(contentsOf: file, encoding: .utf8)
        let lines = text.split(separator: "\n")
        XCTAssertTrue(lines[0].contains("\"e\":\"log.start\",\"schema\":1,\"app\":\"tests\",\"version\":\"1.2.3\""))
        for line in lines {
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], String(line))
        }
        for event in ["card.session", "card.authenticated", "card.exchange", "\"card.pin\",\"result\":\"accepted\"",
                      "\"card.pin\",\"result\":\"wrong\",\"left\":2", "pdf.sign", "card.session.done",
                      "\"card.session.failed\",\"error\":\"card.wrong-pin.2\""] {
            XCTAssertTrue(text.contains(event), event)
        }
        // Not the PIN in any form, not the holder, not the certificate, not the signature.
        let identity = TestIdentity.shared
        for secret in ["4821", "0000", "34383231", "TEST SEMNATAR", "SEMNATAR",
                       identity.certDER.prefix(24).hexString.uppercased(), identity.certDER.sha1().hexString.uppercased()] {
            XCTAssertFalse(text.uppercased().contains(secret.uppercased()), secret)
        }
    }
    #endif

    func testProbeLogIncludesOutcomeWithoutCardBytes() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let log = DiagnosticLog.shared
        XCTAssertTrue(log.start(file: file, app: "tests", version: "1", platform: "test", language: "en"))
        defer { log.stop() }
        let device = ScriptedDevice(["atr": "3BFF1800008131804380318065B0A1B2C3D412021082900055",
                                     "answers": ["00CA018600": "8406A1B2C3D455669000", "80CA018600": ""]])
        _ = DeviceProbe.run(transport: device)
        log.stop()
        let text = try String(contentsOf: file, encoding: .utf8)
        let events = try text.split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        let event = try XCTUnwrap(events.first { $0["e"] as? String == "device.probe" })
        XCTAssertEqual(Set(event.keys), ["t", "e", "family", "result", "commands"])
        XCTAssertEqual(event["family"] as? String, "idprime")
        XCTAssertEqual(event["result"] as? String, "no-answer")
        XCTAssertEqual(event["commands"] as? Int, 2)
        XCTAssertFalse(text.contains("A1B2C3D4"))
    }

    func testTheLogIsSilentUntilStartedAndGoneWhenDeleted() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let log = DiagnosticLog()
        log.record("card.authenticated")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(log.start(file: file, app: "tests", version: "1", platform: "p", language: "en"))
        log.record("card.authenticated")
        log.stop()
        log.record("card.recovered")
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(text.split(separator: "\n").count, 2)
        // A second start continues the same file.
        XCTAssertTrue(log.start(file: file, app: "tests", version: "1", platform: "p", language: "en"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count, 3)
        log.delete(file: file)
        XCTAssertFalse(log.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTheLogKeepsItsNewestHalfAtTheSizeLimit() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let log = DiagnosticLog()
        XCTAssertTrue(log.start(file: file, app: "tests", version: "1", platform: "p", language: "en"))
        let filler = Data(repeating: 0xAB, count: 64)
        for index in 0..<9000 { log.record("card.exchange", ["n": .int(index), "atr": .hex(filler)]) }
        log.stop()
        let data = try Data(contentsOf: file)
        XCTAssertLessThanOrEqual(data.count, DiagnosticLog.sizeLimit)
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        XCTAssertTrue(lines[0].contains("log.trimmed"))
        XCTAssertTrue(lines.last?.contains("\"n\":8999") == true)
        for line in lines { XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(line.utf8)), String(line.prefix(80))) }
    }

    func testErrorsBecomeCodesNotDescriptions() {
        XCTAssertEqual(DiagnosticLog.code(for: CardError.apduError(0x6985)), "card.sw.6985")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.apduError(0x0061)), "card.sw.0061")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.wrongPIN(remaining: 1)), "card.wrong-pin.1")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.signFailed("TSA: no answer from /Users/ion")), "sign.timestamp")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.signFailed("contract of Ion.pdf is broken")), "sign.failed")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.signFailed(PDFSigningFailure.encrypted)), "pdf.encrypted")
        XCTAssertEqual(DiagnosticLog.code(for: CardError.signFailed(PDFSigningFailure.damaged)), "pdf.damaged")
        XCTAssertEqual(DiagnosticLog.code(for: TrustServices.NetworkError.http("http://tsp.pki.gov.md/moldsign2/", 503)), "net.http.503")
        XCTAssertEqual(DiagnosticLog.code(for: TrustServices.NetworkError.transport("http://x", "reset by peer")), "net.transport")
        struct Odd: Error { let path = "/Users/ion/contract.pdf" }
        XCTAssertEqual(DiagnosticLog.code(for: Odd()), "other.Odd")
        XCTAssertEqual(DiagnosticLog.code(for: NSError(domain: "/Users/ion", code: 7, userInfo: [NSFilePathErrorKey: "/Users/ion/x"])), "other.NSError")
    }
}
