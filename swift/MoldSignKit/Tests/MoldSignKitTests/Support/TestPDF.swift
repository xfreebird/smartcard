import Foundation
@testable import MoldSignKit

/// Small PDFs written from object bodies, with a correct classic cross-reference table.
enum TestPDF {
    static func build(_ objects: [(Int, String)], root: Int, trailerExtra: String = "") -> Data {
        var out = Array("%PDF-1.7\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
        var offsets: [Int: Int] = [:]
        for (number, body) in objects {
            offsets[number] = out.count
            out += Array("\(number) 0 obj\n\(body)\nendobj\n".unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
        }
        let size = (objects.map(\.0).max() ?? 0) + 1
        let start = out.count
        var table = "xref\n0 \(size)\n0000000000 65535 f \n"
        for number in 1..<size {
            if let offset = offsets[number] {
                table += String(format: "%010d 00000 n \n", offset)
            } else {
                table += "0000000000 65535 f \n"
            }
        }
        table += "trailer\n<< /Size \(size) /Root \(root) 0 R \(trailerExtra) >>\nstartxref\n\(start)\n%%EOF\n"
        // One byte per character, like the objects: `trailerExtra` may hold bytes above 0x7F.
        return Data(out + table.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
    }

    /// Signs without a card or a network: a fixed signature value and a timestamp token from the fixtures.
    /// A static function, because XCTest on Linux cannot make a test case just to borrow its helper.
    static func sign(_ pdf: Data) throws -> Data {
        let oid = DER.tlv(0x06, Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x02, 0x0E]))
        let timestamp = DER.seq(oid + DER.tlv(0x31, try Fixtures.data("tstoken.der")))
        return try PAdESSigner().signPDF(pdf, certDER: Fixtures.dummySignerCert, tsaUnsignedAttr: timestamp) { _ in
            Data(repeating: 0xAB, count: 512)
        }
    }

    /// The update a signing call appended, as Latin-1 text, with stamp streams decoded for searching.
    static func update(_ signed: Data, after original: Data) -> String {
        String(data: signed.dropFirst(original.count), encoding: .isoLatin1) ?? ""
    }

    /// Every ASCIIHex stream in `text`, decoded.
    static func hexStreams(_ text: String) -> [String] {
        var out: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "/Filter /ASCIIHexDecode") {
            guard let start = rest.range(of: "stream\n", range: open.upperBound..<rest.endIndex)?.upperBound,
                  let end = rest.range(of: ">\nendstream", range: start..<rest.endIndex) else { break }
            out.append(String(decoding: Data(hex: String(rest[start..<end.lowerBound])), as: UTF8.self))
            rest = rest[end.upperBound...]
        }
        return out
    }
}
