#if DEBUG && targetEnvironment(simulator)
import MoldSignKit
import UIKit

/// Fictional simulator cards. No reader, camera or Keychain access.
@MainActor
enum MobileIdentitySample {
    static func copy(_ index: Int) throws -> MobileIdentityVault.Copy {
        let rows: String, name: String, birth: String, color: UIColor
        switch index {
        case 0:
            rows = "IDMDAT000000014<<<<<<<<<<<<<<<" + "9003152F3503155MDA<<<<<<<<<<<8"
            name = "EXEMPLU<<ANA"
            birth = "19900315"
            color = .systemIndigo
        case 1:
            rows = "IDMDAT000000025<<<<<<<<<<<<<<<" + "8510231M3610239MDA<<<<<<<<<<<2"
            name = "MODEL<<VICTOR"
            birth = "19851023"
            color = .systemTeal
        default:
            throw MobileIdentityVault.Failure.invalidCopy
        }
        let zone = rows + name.padding(toLength: 30, withPad: "<", startingAt: 0)
        let dg1 = tlv(0x61, tlv(0x5F1F, Data(zone.utf8)))
        var details = tlv(0x5F0E, Data(name.utf8))
        details += tlv(0x5F10, Data("TEST-0\(index + 1)".utf8))
        details += tlv(0x5F2B, Data(birth.utf8))
        details += tlv(0x5F11, Data("Oraș Demo".utf8))
        details += tlv(0x5F42, Data("Strada Exemplu \(index + 1)<Cartierul Universității<Oraș Demo<Republica Moldova".utf8))
        let document = try IdentityDocument(dg1: dg1, dg2: portrait(color), dg11: tlv(0x6B, details))
        return MobileIdentityVault.Copy(document)
    }

    // Minimal fictional subject for the existing certificate holder decoder.
    // This sample never reaches a reader or signing service.
    static func readerCertificate() -> SigningService.CertificateSummary {
        let serial = tlv(0x06, Data([0x55, 0x04, 0x05])) + tlv(0x0C, Data("TEST-01".utf8))
        let subject = tlv(0x30, tlv(0x31, tlv(0x30, serial)))
        let empty = tlv(0x30, Data())
        let key = tlv(0x30, empty + tlv(0x03, Data([0, 1])))
        let fields = tlv(0x02, Data([1])) + empty + empty + empty + subject + key
        return .init(der: tlv(0x30, tlv(0x30, fields)), holder: "Exemplu Ana", subjectDN: "CN=Exemplu Ana",
                     issuer: "CN=Demo", issuerName: "Demo", serialDecimal: "1",
                     sha1Hex: String(repeating: "1", count: 40), notAfter: nil)
    }

    private static func portrait(_ color: UIColor) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let bounds = CGRect(x: 0, y: 0, width: 220, height: 280)
        let config = UIImage.SymbolConfiguration(pointSize: 148, weight: .medium)
        guard let icon = UIImage(systemName: "person.fill", withConfiguration: config) else {
            throw MobileIdentityVault.Failure.invalidCopy
        }
        let jpeg = UIGraphicsImageRenderer(bounds: bounds, format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(bounds)
            color.withAlphaComponent(0.12).setFill()
            context.fill(bounds)
            icon.withTintColor(color, renderingMode: .alwaysOriginal).draw(at: CGPoint(
                x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2))
        }
        // A single JPEG face record with no feature points, wrapped in a DG2 biometric template.
        var face = big(32 + jpeg.count, 4) + Data(repeating: 0, count: 16)
        face += Data([1, 0]) + big(Int(bounds.width), 2) + big(Int(bounds.height), 2)
        face += Data(repeating: 0, count: 6) + jpeg
        var record = Data("FAC\0".utf8) + Data("010\0".utf8)
        record += big(14 + face.count, 4) + Data([0, 1]) + face
        let header = tlv(0xA1, Data([0x81, 1, 2, 0x87, 2, 1, 1, 0x88, 2, 0, 8]))
        let template = tlv(0x7F60, header + tlv(0x5F2E, record))
        return tlv(0x75, tlv(0x7F61, Data([2, 1, 1]) + template))
    }

    private static func big(_ value: Int, _ count: Int) -> Data {
        Data((0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }

    private static func tlv(_ tag: Int, _ data: Data) -> Data {
        let size = data.count < 128 ? 0 : data.count <= 255 ? 1 : data.count <= 65_535 ? 2 : 3
        var encoded = big(tag, tag < 256 ? 1 : 2)
        if size > 0 { encoded.append(0x80 | UInt8(size)) }
        return encoded + big(data.count, max(1, size)) + data
    }
}
#endif
