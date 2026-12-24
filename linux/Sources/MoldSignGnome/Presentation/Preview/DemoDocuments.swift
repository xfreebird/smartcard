#if MOLDSIGN_DEMO
import Foundation

/// Scratch documents are valid, unsigned PDFs, visibly marked DEMO. They never leave the temp folder
/// unless the user explicitly opens/copies one. The mock result must never be presented as a real signature.
final class DemoDocuments {
    let directory: URL
    let input: URL
    let result: URL
    let text: URL

    init() throws {
        let root = ProcessInfo.processInfo.environment["MSIGN_DEMO_WORK_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        directory = root.appendingPathComponent("esemnbun-demo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        input = directory.appendingPathComponent(DemoMode.screenshotCapture ? "Contract.pdf" : "contract.pdf")
        result = directory.appendingPathComponent(DemoMode.screenshotCapture ? "Contract-result.pdf" : "demo-result-UNSIGNED.pdf")
        text = directory.appendingPathComponent(DemoMode.screenshotCapture ? "Declaration.txt" : "note.txt")
        let pdf = Self.pdf()
        try pdf.write(to: input)
        try pdf.write(to: result)
        try "DEMO ONLY — no real signature.\n".write(to: text, atomically: true, encoding: .utf8)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private static func pdf() -> Data {
        // Give the stamp editor a real layout to work with, including room for both signatures.
        let stream = """
        0.11 0.25 0.50 rg
        BT /F1 25 Tf 50 760 Td (Contract  /  2026-001) Tj ET
        BT /F1 13 Tf 432 762 Td (15.05.2026) Tj ET
        50 740 495 2 re f
        0.1 0.12 0.16 rg
        BT /F1 16 Tf 50 701 Td (POPESCU ION) Tj ET
        BT /F1 16 Tf 321 701 Td (RUSU ANA) Tj ET
        0.75 0.78 0.82 rg
        50 646 495 3 re f 50 622 462 3 re f 50 598 488 3 re f 50 574 315 3 re f
        50 518 495 3 re f 50 494 470 3 re f 50 470 292 3 re f
        50 150 220 1 re f 321 150 224 1 re f
        0.28 0.30 0.33 rg
        BT /F1 12 Tf 50 129 Td (POPESCU ION) Tj ET
        BT /F1 12 Tf 321 129 Td (RUSU ANA) Tj ET
        BT /F1 12 Tf 50 43 Td (DEMO ONLY - UNSIGNED DOCUMENT) Tj ET
        """
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream",
        ]
        var bytes = Data("%PDF-1.4\n".utf8)
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(bytes.count)
            bytes.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xref = bytes.count
        bytes.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() { bytes.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
        bytes.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return bytes
    }
}
#endif
