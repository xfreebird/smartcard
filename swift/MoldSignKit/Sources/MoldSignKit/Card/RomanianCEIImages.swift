import Foundation

/// One explicitly requested CEI read. The verified document and signing identity stay together.
/// The SOD checks file integrity against its document signer. Country trust requires a separate CSCA policy.
public struct RomanianCEIImages: Sendable, CustomStringConvertible, CustomReflectable {
    public let document: IdentityDocument?
    public let handwriting: Data?
    public let certificate: SigningService.CertificateSummary
    public var portrait: Data { document?.portrait ?? Data() }
    public var holder: String { certificate.holder }

    public enum Part: String, CaseIterable, Sendable {
        case details, signature
    }

    public func savedPreview(_ part: Part) throws -> Data {
        switch part {
        case .details:
            guard let document else { throw RomanianCEIError.unavailable }
            return try document.savedPreview(certificateDER: certificate.der)
        case .signature:
            guard let handwriting else { throw RomanianCEIError.unavailable }
            return certificate.der.sha256() + handwriting
        }
    }

    public static func restore(certificateDER: Data, details: Data?, signature: Data?) throws -> Self {
        guard (1...4096).contains(certificateDER.count), details != nil || signature != nil else {
            throw RomanianCEIError.invalidInput
        }
        try CEISignature.requireP384Certificate(certificateDER)
        let document = try details.map { try IdentityDocument(savedPreview: $0, certificateDER: certificateDER) }
        if let document, document.issuingState != "ROU" { throw RomanianCEIError.identityMismatch }
        let handwriting = try signature.map { data in
            guard data.prefix(32) == certificateDER.sha256() else { throw RomanianCEIError.identityMismatch }
            let image = Data(data.dropFirst(32))
            try IdentityDocument.validateHandwriting(image)
            return image
        }
        return Self(document: document, handwriting: handwriting,
                    certificate: .init(der: certificateDER, country: .romania))
    }
    public var description: String { "RomanianCEIImages(<redacted>)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    /// The caller owns the connection. A contact read additionally requires the selected reader's certificate.
    public static func read(on transport: CardTransport, access: RomanianCEIProfile.Access, can: String,
                            expectedCertificate: Data? = nil) throws -> Self {
        guard RomanianCEIProfile.acceptsCAN(can), TokenRecognizer.family(atr: transport.atr) == nil,
              access == .nfc || (transport.isLocalReader && expectedCertificate != nil) else {
            throw RomanianCEIError.invalidInput
        }
        // A reader reaches the card's contacts, and a card may answer for the travel application over the
        // contactless channel only: other programs report so, and no card was asked by this project. Through
        // a reader a refusal on the way there is reported as that (`contactlessOnly`). A 63xx status is the
        // card's word about the access number and stays what it is. Nothing is asked twice.
        func reached<T>(bare: (() -> UInt16?)? = nil, _ step: () throws -> T) throws -> T {
            do { return try step() } catch CardError.apduError(let status) where access == .contact && status >> 8 != 0x63 {
                throw RomanianCEIError.contactlessOnly
            } catch RomanianCEIError.invalidResponse where access == .contact {
                // Two bytes outside the protected form that are a refusal are the card's word too. Success in
                // two bytes, or an answer that is not the protocol's, stays an answer that cannot be believed.
                if let status = bare?(), status >> 8 != 0x63 { throw RomanianCEIError.contactlessOnly }
                throw RomanianCEIError.invalidResponse
            }
        }
        let parameters = try reached { try PACE.readParameters(on: transport) }
        let channel = try reached { try PACE.establish(on: transport, parameters: parameters, can: can) }
        let document: IdentityDocument
        let signature: Data?
        do {
            defer { channel.disconnect() }
            // Inside the channel a card that has no such application through the contacts may answer with a
            // bare status, which the channel does not take for a protected answer.
            try reached(bare: { channel.bareRefusal }) { try CEIAPDU.select(Data(hex: "A0000002471001"), on: channel, p2: 0) }
            func file(_ file: BACSession.File) throws -> Data? {
                try BACSession.readFile(file) { ins, parameters, data, le in
                    var command = Data([0, ins, UInt8(parameters >> 8), UInt8(parameters & 255)])
                    if !data.isEmpty { command += Data([UInt8(data.count)]) + data }
                    if let le { command.append(UInt8(le)) }
                    let reply = try channel.transmit(command)
                    guard reply.count >= 2 else { throw RomanianCEIError.invalidResponse }
                    return (Data(reply.dropLast(2)), UInt16(reply[reply.count-2]) << 8 | UInt16(reply.last!))
                }
            }
            guard let sod = try file(.securityObject), let dg1 = try file(.machineReadableZone),
                  let dg2 = try file(.face) else { throw RomanianCEIError.invalidResponse }
            let dg7 = try file(.handwriting)
            try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: dg2, dg11: nil, dg7: dg7, country: .romania)
            document = try IdentityDocument(dg1: dg1, dg2: dg2, dg11: nil)
            guard document.issuingState == "ROU" else { throw RomanianCEIError.identityMismatch }
            signature = try dg7.map(IdentityDocument.handwriting)
        }
        try Task.checkCancellation()
        // Re-select on this connection, without reusing the eMRTD SSC or sending a PIN.
        let card: RomanianCEICard
        switch access {
        case .contact: card = try RomanianCEICard.open(transport: transport, access: .contact)
        case .nfc: card = try RomanianCEICard.openNational(on: transport, parameters: parameters, can: can)
        }
        let der = try card.readSigningCertificate()
        guard expectedCertificate == nil || expectedCertificate == der else { throw RomanianCEIError.identityMismatch }
        let cert = SigningService.CertificateSummary(der: der, country: .romania)
        return Self(document: document, handwriting: signature, certificate: cert)
    }

    /// A document-local appearance. The binding remains attached when the user moves the image.
    public func signaturePlacement() throws -> PDFStampPlacement {
        guard let handwriting, let png = PDFStampEmblem.normalizedRaster(handwriting) else {
            throw RomanianCEIError.unavailable
        }
        var placement = PDFStampPlacement(emblem: .none, showsAppName: false)
        placement.country = .romania
        placement.handwriting = .init(image: png, certificateSHA256: certificate.der.sha256(), holder: holder)
        return placement
    }
}
