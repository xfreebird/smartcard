import MoldSignKit
import SwiftUI

/// A display-only card. Demo screens never enter the scan, PIN or Keychain flows.
struct MobileDemoCard: Identifiable {
    let id: String
    let document: IdentityDocument
    let illustration: CGImage?
    // Decode the two static drawings once. Paging can mount and discard offscreen
    // card views before the asynchronous decoder for live portraits starts.
    @MainActor private static let drawings = portraits.map { IDCardFace.thumbnail($0) }

    @MainActor init?(_ certificate: SigningService.CertificateSummary?, model: AppModel) {
        // The sample document is a Moldovan one: a fictional CEI shows its own face instead.
        guard model.demoMode, let certificate, !certificate.isUSBToken, certificate.country == .moldova else { return nil }
        let samples = model.cards.compactMap(\.certificate).filter { !$0.isUSBToken } + model.knownSigningCertificates
        guard let index = samples.firstIndex(where: { $0.sha1Hex == certificate.sha1Hex && $0.der == certificate.der }),
              let document = try? IdentityDocument.demo(holder: certificate.holder, index: index,
                                                       jpeg: Self.portraits[index % Self.portraits.count]) else { return nil }
        id = certificate.sha1Hex
        self.document = document
        illustration = Self.drawings[index % Self.drawings.count]
    }

    @MainActor private static let portraits = [false, true].map { alternate -> Data in
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 220, height: 280), format: format)
        return renderer.jpegData(withCompressionQuality: 0.92) { _ in
            func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: UIColor) {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(x: x, y: y, width: width, height: height)).fill()
            }
            let navy = UIColor(red: 0.12, green: 0.17, blue: 0.3, alpha: 1)
            let skin = UIColor(red: 0.92, green: 0.71, blue: 0.55, alpha: 1)
            let hair = alternate ? UIColor.brown : navy
            UIColor(red: 0.87, green: 0.92, blue: 0.97, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 220, height: 280))
            oval(2, 213, 216, 143, alternate ? .systemTeal : .systemIndigo)
            oval(85, 164, 50, 75, skin)
            oval(48, 32, 124, 137, hair)
            oval(54, 54, 112, 146, skin)
            for x in [CGFloat(44), 159] { oval(x, 119, 17, 32, skin) }
            oval(48, 36, 100, 49, hair)
            oval(130, 48, 39, 44, hair)
            for x in [CGFloat(81), 132] { oval(x, 117, 8, 11, navy) }
            let smile = UIBezierPath()
            smile.move(to: CGPoint(x: 94, y: 160))
            smile.addQuadCurve(to: CGPoint(x: 126, y: 160), controlPoint: CGPoint(x: 110, y: 172))
            smile.lineWidth = 3
            navy.setStroke()
            smile.stroke()
        }
    }
}

struct MobileDemoCardSheet: View {
    let sample: MobileDemoCard
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let doc = sample.document
        NavigationStack {
            List {
                IDCardFace(card: .mobile(doc, saved: true, sample: true), illustration: sample.illustration)
                    .frame(maxWidth: 400).frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                Section(L10n.text(.identity_details)) {
                    row(.identity_name, doc.fullName)
                    row(.identity_number, doc.documentNumber)
                    row(.identity_personal, doc.personalNumber)
                    row(.identity_birth, IdentityCardContent.documentBirthDate(doc.fullBirthDate ?? doc.birthDate))
                    row(.identity_expiry, IdentityCardContent.documentExpiryDate(doc.expiryDate))
                    row(.identity_nationality, doc.nationality)
                    row(.identity_state, doc.issuingState)
                    row(.identity_place, doc.birthPlace)
                    row(.identity_address, doc.address)
                }
            }
            .navigationTitle(L10n.text(.identity_title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.ui_done)) { dismiss() }
                        .accessibilityIdentifier("demo.identity.done")
                }
            }
        }
    }

    @ViewBuilder private func row(_ key: L10n.Key, _ value: String?) -> some View {
        if let value {
            MobileDetailRow(key: key, value: value, copied: .constant(nil), showsCopyButton: false)
        }
    }
}
