import Foundation

/// Supplies isolated input/output fixtures without exposing file-generation implementation details.
protocol DemoDocumentProviding: Sendable {
    var directory: URL { get }
    func inputs() throws -> [URL]
    func output() throws -> URL
}

extension DemoDocumentProviding {
    var samplePDF: URL { directory.appendingPathComponent("contract.pdf") }
    var sampleNote: URL { directory.appendingPathComponent("note.txt") }

    /// Match complete private fixture URLs without inspecting or resolving an incoming file.
    func acceptsInputs(_ urls: [URL]) -> Bool {
        urls.allSatisfy { $0 == samplePDF || $0 == sampleNote }
    }
}
