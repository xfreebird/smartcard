#if os(Linux)
import Glibc
#else
import Darwin
#endif
import XCTest
@testable import MoldSignGnome

final class MCPFolderTests: XCTestCase {
    private let manager = FileManager.default
    private let pdf = Data("%PDF-1.7\nsynthetic input\n%%EOF\n".utf8)
    private let signed = Data("%PDF-1.7\nsynthetic output\n%%EOF\n".utf8)

    private func makeDirectory() throws -> URL {
        let root = manager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testSelectionRequiresAPhysicalDirectory() throws {
        let root = try makeDirectory()
        let file = root.appendingPathComponent("a.pdf")
        let link = root.appendingPathComponent("link")
        try pdf.write(to: file)
        try manager.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try MCPFolder.select(url: file))
        XCTAssertThrowsError(try MCPFolder.select(url: link))
        let child = root.appendingPathComponent("child")
        try manager.createDirectory(at: child, withIntermediateDirectories: false)
        XCTAssertThrowsError(try MCPFolder.select(url: link.appendingPathComponent("child")))
        let selection = try MCPFolder.select(url: child)
        try manager.moveItem(at: child, to: root.appendingPathComponent("old-child"))
        try manager.createDirectory(at: child, withIntermediateDirectories: false)
        XCTAssertThrowsError(try MCPFolder(selection: selection))
    }

    func testExactNamesOnlyAndNoPathDecoding() throws {
        let root = try makeDirectory()
        let folder = try MCPFolder(selection: MCPFolder.select(url: root))
        let name = "Înțelegere 100%25.PdF"
        try pdf.write(to: root.appendingPathComponent(name))
        XCTAssertEqual(try folder.readPDF(named: name), pdf)
        XCTAssertThrowsError(try folder.readPDF(named: name.lowercased()))
        XCTAssertThrowsError(try folder.readPDF(named: "Înțelegere 100%.PdF"))
        // Reject direction overrides, isolates and marks that could disguise the reviewed name.
        for scalar in "\u{61C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}".unicodeScalars {
            XCTAssertFalse(MCPFolder.isPDFName("file\(scalar)fdp.pdf"))
        }
        for invalid in ["", ".pdf", ".hidden.pdf", "a.txt", "a.pdf.txt", "a.pdf ", "a.pdf/../b.pdf",
                        "../a.pdf", "/a.pdf", "a/b.pdf", "a/\u{301}b.pdf", "a\\b.pdf", "a:b.pdf",
                        "a\u{0}.pdf", "a\nb.pdf", "a\u{202e}b.pdf", String(repeating: "a", count: 252) + ".pdf"] {
            XCTAssertFalse(MCPFolder.isPDFName(invalid))
            XCTAssertThrowsError(try folder.readPDF(named: invalid))
            XCTAssertThrowsError(try folder.saveSignedPDF(signed, originalName: invalid, id: UUID()))
        }
    }

    func testRejectsSymlinksHardLinksDirectoriesAndPipes() throws {
        let root = try makeDirectory()
        let outside = try makeDirectory().appendingPathComponent("outside.pdf")
        try pdf.write(to: outside)
        try manager.createSymbolicLink(at: root.appendingPathComponent("symlink.pdf"), withDestinationURL: outside)
        try manager.linkItem(at: outside, to: root.appendingPathComponent("hardlink.pdf"))
        try manager.createDirectory(at: root.appendingPathComponent("directory.pdf"), withIntermediateDirectories: false)
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe.pdf").path, 0o600), 0)
        let folder = try MCPFolder(selection: MCPFolder.select(url: root))
        let hidden = root.appendingPathComponent(".hidden.pdf")
        try pdf.write(to: hidden)
        for name in [".hidden.pdf", "symlink.pdf", "hardlink.pdf", "directory.pdf", "pipe.pdf"] {
            XCTAssertThrowsError(try folder.readPDF(named: name))
        }
    }

    func testRejectsInvalidContentAndOversizedFiles() throws {
        let root = try makeDirectory()
        let folder = try MCPFolder(selection: MCPFolder.select(url: root))
        let file = root.appendingPathComponent("invalid.pdf")
        let invalid = Data("a text file".utf8)
        try invalid.write(to: file)
        XCTAssertThrowsError(try folder.readPDF(named: "invalid.pdf"))
        XCTAssertThrowsError(try folder.saveSignedPDF(invalid, originalName: "invalid.pdf", id: UUID()))
        try pdf.write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 32 * 1024 * 1024 + 1)
        try handle.close()
        XCTAssertThrowsError(try folder.readPDF(named: "invalid.pdf"))
    }

    func testPathDisclosureRejectsAReplacedAncestorEvenIfLinkReachesSameDirectory() throws {
        let root = try makeDirectory()
        let old = root.appendingPathComponent("parent")
        let moved = root.appendingPathComponent("moved")
        let child = old.appendingPathComponent("selected")
        try manager.createDirectory(at: child, withIntermediateDirectories: true)
        let folder = try MCPFolder(selection: MCPFolder.select(url: child))
        let output = try folder.saveSignedPDF(signed, originalName: "form.pdf", id: UUID())
        XCTAssertEqual(folder.validatedPath, child.path)
        XCTAssertEqual(folder.validatedPath(for: output), child.appendingPathComponent(output.name).path)
        try manager.moveItem(at: old, to: moved)
        try manager.createSymbolicLink(at: old, withDestinationURL: moved)
        XCTAssertNil(folder.validatedPath)
        XCTAssertNil(folder.validatedPath(for: output))
        try manager.removeItem(at: old)
        try manager.createDirectory(at: child, withIntermediateDirectories: true)
        XCTAssertNil(folder.validatedPath)
        XCTAssertNil(folder.validatedPath(for: output))
    }

    func testReplacingSelectedPathCannotRedirectReadsOrWrites() throws {
        let root = try makeDirectory()
        let original = root.appendingPathComponent("selected")
        let moved = root.appendingPathComponent("moved")
        let other = try makeDirectory()
        try manager.createDirectory(at: original, withIntermediateDirectories: false)
        try pdf.write(to: original.appendingPathComponent("a.pdf"))
        try signed.write(to: other.appendingPathComponent("a.pdf"))
        let folder = try MCPFolder(selection: MCPFolder.select(url: original))
        try manager.moveItem(at: original, to: moved)
        try manager.createSymbolicLink(at: original, withDestinationURL: other)
        XCTAssertEqual(try folder.readPDF(named: "a.pdf"), pdf)
        let name = try folder.saveSignedPDF(signed, originalName: "a.pdf", id: UUID()).name
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent(name)), signed)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: other.path), ["a.pdf"])
    }

    func testPrivateOutputCannotOverwriteAnExistingFileOrSymlinkAndLeavesNoTemporaryFiles() throws {
        let root = try makeDirectory()
        let folder = try MCPFolder(selection: MCPFolder.select(url: root))
        let id = UUID()
        let input = root.appendingPathComponent("a.pdf")
        try pdf.write(to: input)
        let name = try folder.saveSignedPDF(signed, originalName: "a.pdf", id: id).name
        XCTAssertEqual(name, "a-semnat-\(id.uuidString).pdf")
        let output = root.appendingPathComponent(name)
        let attributes = try manager.attributesOfItem(atPath: output.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        XCTAssertThrowsError(try folder.saveSignedPDF(pdf, originalName: "a.pdf", id: id))
        XCTAssertEqual(try Data(contentsOf: output), signed)
        try manager.removeItem(at: output)
        try manager.createSymbolicLink(at: output, withDestinationURL: input)
        XCTAssertThrowsError(try folder.saveSignedPDF(signed, originalName: "a.pdf", id: id))
        XCTAssertEqual(try Data(contentsOf: input), pdf)
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: output.path), input.path)
        XCTAssertEqual(try Set(manager.contentsOfDirectory(atPath: root.path)), ["a.pdf", name])
    }
}
