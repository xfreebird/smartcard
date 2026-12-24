#if os(macOS) || os(Linux)
import Foundation

/// Desktop apps pin a user-selected directory using their platform APIs.
public protocol MCPInputFolder: Sendable {
    var canSave: Bool { get }
    func readPDF(named name: String, remainingBytes: Int) throws -> Data
}

/// Only these immutable snapshots may reach the preview or signer. Jobs keep metadata only.
public struct MCPDocument: Sendable {
    public let filename: String
    public let hash: String
    public let stamp: PDFStampPlacement?
    public let bytes: Data

    public init(filename: String, hash: String, stamp: PDFStampPlacement?, bytes: Data) {
        self.filename = filename
        self.hash = hash
        self.stamp = stamp
        self.bytes = bytes
    }
}

public enum MCPPreflight: Sendable {
    case report([String: String])
    case sign([MCPDocument])

    public static let inputLimit = 32 * 1024 * 1024
    private static let unavailable = Self.report(["error": "PDF_UNAVAILABLE",
        "next_step": "Call get_pdf_folder to locate the selected folder. Do not guess paths or retry automatically."])

    private static func verify(_ pdf: Data) -> Self {
        let reports = Validator.validatePDF(pdf)
        let status: String
        if reports.isEmpty { status = "no_recognized_signature" }
        else if reports.contains(where: { !$0.signatureValid || !$0.contentIntact }) { status = "invalid" }
        else { status = reports.allSatisfy(\.chainTrusted) ? "valid" : "unconfirmed" }
        return .report(["status": status, "signature_count": String(reports.count), "input_sha256": pdf.sha256().hexString])
    }

    public static func inspect(_ folder: any MCPInputFolder, _ call: MCPCall) -> Self {
        let requests: [MCPRequestedPDF]
        switch call {
        case .verifyPDF(let filename):
            guard let pdf = try? folder.readPDF(named: filename, remainingBytes: inputLimit) else { return .unavailable }
            return verify(pdf)
        case .prepareSigning(let filename, let stamp, let expected):
            requests = [MCPRequestedPDF(filename: filename, stamp: stamp, expectedSHA256: expected)]
        case .prepareSigningBatch(let items):
            requests = items
        default: return .unavailable
        }
        guard folder.canSave else { return .report(["error": "FOLDER_NOT_WRITABLE"]) }
        var remaining = inputLimit
        var documents: [MCPDocument] = []
        for request in requests {
            guard let pdf = try? folder.readPDF(named: request.filename, remainingBytes: remaining) else {
                return .unavailable
            }
            remaining -= pdf.count
            let hash = pdf.sha256().hexString
            if let expected = request.expectedSHA256, hash.lowercased() != expected {
                return .report(["error": "PDF_MISMATCH",
                                "next_step": "Stop. The selected PDF does not match the requested SHA-256. Do not retry automatically."])
            }
            var stamp: PDFStampPlacement?
            if requests.count > 1 || request.stamp != nil {
                guard let sizes = PDFStampDocument.pageSizes(pdf), !sizes.isEmpty else {
                    return request.stamp == nil ? .unavailable : .report(["error": "INVALID_STAMP"])
                }
                if let suggestion = request.stamp {
                    guard var placement = suggestion.placement(pageCount: sizes.count) else {
                        return .report(["error": "INVALID_STAMP"])
                    }
                    placement.documentSHA256 = hash
                    stamp = placement
                }
            }
            documents.append(MCPDocument(filename: request.filename, hash: hash, stamp: stamp, bytes: pdf))
        }
        return .sign(documents)
    }
}
#endif
