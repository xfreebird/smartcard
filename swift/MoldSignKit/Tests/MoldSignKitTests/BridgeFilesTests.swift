import XCTest
@testable import MoldSignKit

final class BridgeFilesTests: XCTestCase {
    private let fm = FileManager.default

    private func directory() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testReadsAuthorizedInputsInOrderAndCreatesOnePrivateOutputBesideTheFirst() throws {
        let root = try directory()
        let first = root.appendingPathComponent("șablon.txt")
        let second = try directory().appendingPathComponent("note.bin")
        let output = root.appendingPathComponent("signed.XAdES")
        let bytes = [Data("first".utf8), Data(repeating: 0xAA, count: 70_000)]
        try bytes[0].write(to: first)
        try bytes[1].write(to: second)
        let files = try BridgeFiles(inputs: [first.path, second.path], output: output.path, pdf: false)
        XCTAssertEqual(try files.read(), bytes)
        XCTAssertFalse(fm.fileExists(atPath: output.path))
        try files.write(bytes[1])
        XCTAssertThrowsError(try files.write(bytes[0]))
        XCTAssertEqual(try Data(contentsOf: output), bytes[1])
        let attributes = try fm.attributesOfItem(atPath: output.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testRejectsMalformedPathsWrongFormatAndOtherDestinations() throws {
        let root = try directory()
        let input = root.appendingPathComponent("contract.PDF")
        let output = root.appendingPathComponent("signed.pdf")
        let text = root.appendingPathComponent("contract.txt")
        let bytes = Data("document".utf8)
        try bytes.write(to: input)
        try bytes.write(to: text)
        let files = try BridgeFiles(inputs: [input.path], output: output.path, pdf: true)
        XCTAssertEqual(try files.read(), [bytes])
        for path in ["contract.PDF", input.path + "\0.pdf", root.path + "/./contract.PDF",
                     root.path + "/../" + root.lastPathComponent + "/contract.PDF", text.path] {
            XCTAssertThrowsError(try BridgeFiles(inputs: [path], output: output.path, pdf: true), path)
        }
        for path in ["relative.pdf", input.path, output.path + ".xml", output.path + "\0.pdf",
                     root.path + "/../signed.pdf", root.path + "/file\n.pdf",
                     try directory().appendingPathComponent("signed.pdf").path] {
            XCTAssertThrowsError(try BridgeFiles(inputs: [input.path], output: path, pdf: true), path)
        }
        XCTAssertThrowsError(try BridgeFiles(inputs: [], output: output.path, pdf: true))
        XCTAssertThrowsError(try BridgeFiles(inputs: [text.path], output: output.path, pdf: false))
        XCTAssertThrowsError(try BridgeFiles(inputs: [root.path], output: root.path + ".xml", pdf: false))
    }

    func testRejectsLinksInEveryComponentAndRacingOutputCreation() throws {
        let root = try directory()
        let real = root.appendingPathComponent("real")
        let alias = root.appendingPathComponent("alias")
        let input = real.appendingPathComponent("input.txt")
        let link = real.appendingPathComponent("link.txt")
        let output = real.appendingPathComponent("signed.xml")
        let bytes = Data("original".utf8)
        try fm.createDirectory(at: real, withIntermediateDirectories: false)
        try bytes.write(to: input)
        try fm.createSymbolicLink(at: alias, withDestinationURL: real)
        try fm.createSymbolicLink(at: link, withDestinationURL: input)
        XCTAssertThrowsError(try BridgeFiles(inputs: [link.path], output: output.path, pdf: false))
        XCTAssertThrowsError(try BridgeFiles(inputs: [alias.path + "/input.txt"], output: alias.path + "/signed.xml", pdf: false))
        let files = try BridgeFiles(inputs: [input.path], output: output.path, pdf: false)
        try fm.createSymbolicLink(at: output, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertThrowsError(try BridgeFiles(inputs: [input.path], output: output.path, pdf: false))
        XCTAssertThrowsError(try files.write(Data()))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("missing").path))
        try fm.removeItem(at: output)
        try bytes.write(to: output)
        XCTAssertThrowsError(try files.write(Data()))
        XCTAssertEqual(try Data(contentsOf: output), bytes)
    }

    func testReplacingInputAndDirectoryCannotRedirectReadsOrWrites() throws {
        let root = try directory()
        let input = root.appendingPathComponent("input.pdf")
        let output = root.appendingPathComponent("signed.pdf")
        let original = Data("original".utf8)
        try original.write(to: input)
        let files = try BridgeFiles(inputs: [input.path], output: output.path, pdf: true)
        try fm.moveItem(at: input, to: root.appendingPathComponent("old.pdf"))
        try Data("replaced".utf8).write(to: input)
        XCTAssertEqual(try files.read(), [original])
        let moved = try directory().appendingPathComponent("moved")
        try fm.moveItem(at: root, to: moved)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        XCTAssertThrowsError(try files.write(original))
        XCTAssertFalse(fm.fileExists(atPath: output.path))
        XCTAssertFalse(fm.fileExists(atPath: moved.appendingPathComponent("signed.pdf").path))
    }

    func testLimitsApplyAcrossInputsAndGrowthAfterOpeningFails() throws {
        let root = try directory()
        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        let output = root.appendingPathComponent("signed.xml")
        try Data([0]).write(to: first)
        try Data([1]).write(to: second)
        let files = try BridgeFiles(inputs: [first.path], output: output.path, pdf: false)
        let writer = try FileHandle(forWritingTo: first)
        try writer.truncate(atOffset: 64 << 20)
        try writer.close()
        XCTAssertThrowsError(try files.read())
        XCTAssertThrowsError(try BridgeFiles(inputs: [first.path, second.path], output: output.path, pdf: false))
    }
}
