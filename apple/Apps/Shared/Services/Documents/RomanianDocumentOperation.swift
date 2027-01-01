import Foundation
import MoldSignKit

struct RomanianSigningCredentials: Sendable {
    let can: String?
    let pin: String
}

struct RomanianSigningRequest: Identifiable {
    let id = UUID()
    let contactless: Bool
    let name: String
    let holder: String?
    func accepts(_ credentials: RomanianSigningCredentials) -> Bool {
        RomanianCEIProfile.PINRole.signing.accepts(credentials.pin) &&
        (contactless ? credentials.can.map(RomanianCEIProfile.acceptsCAN) == true : credentials.can == nil)
    }
}

enum RomanianDocumentOperation {
    static func readInput(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        var bytes = Data()
        while true {
            try Task.checkCancellation()
            let part = try file.read(upToCount: min(1024 * 1024, limit + 1 - bytes.count)) ?? Data()
            if part.isEmpty { break }
            bytes += part
            guard bytes.count <= limit else { throw RomanianCEIError.invalidInput }
        }
        guard !bytes.isEmpty else { throw RomanianCEIError.invalidInput }
        try Task.checkCancellation()
        return bytes
    }

    static func sign(_ pdf: Data, item: SignItem, credentials: RomanianSigningCredentials,
                      transport: CardTransport) throws -> URL {
        let card = try RomanianCEICard.open(transport: transport, access: .nfc, can: credentials.can)
        let certificate = try card.readSigningCertificate()
        let signed = try PAdESSigner().signRomanianPDF(pdf, certificate: certificate, appearance: item.stamp) { digest in
            try card.signSHA384(digest, expectedCertificate: certificate, pin: credentials.pin)
        }
        return try write(signed, item: item)
    }

    static func write(_ signed: Data, item: SignItem) throws -> URL {
        try Task.checkCancellation()
        let output = CoreDocumentSigner.outputURL(for: item.url, format: .padesB)
        try signed.write(to: output, options: .withoutOverwriting)
        return output
    }
}
