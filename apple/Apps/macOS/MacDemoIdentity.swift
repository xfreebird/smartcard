import AppKit
import SwiftUI
import MoldSignKit

/// Only DemoServices' fictional, empty-DER certificates have a sample document.
/// Each AppModel owns its own set. Leaving demo mode drops the samples and saved flags.
struct MacDemoIdentity {
    private(set) var documents: [String: IdentityDocument] = [:]
    private(set) var saved: Set<String> = []

    @MainActor init(cards: [CardSlot] = []) {
        for (index, slot) in cards.enumerated() {
            guard let cert = slot.certificate, cert.der.isEmpty,
                  let jpeg = Self.avatar(index),
                  let document = try? IdentityDocument.demo(holder: cert.holder, index: index, jpeg: jpeg) else { continue }
            documents[cert.sha1Hex] = document
            // Show both View and Read in the default two-card wallet.
            if index == 0 { saved.insert(cert.sha1Hex) }
        }
    }

    mutating func save(_ id: String) {
        if documents[id] != nil { saved.insert(id) }
    }

    mutating func remove(_ id: String) { saved.remove(id) }

    /// Illustrated avatars, drawn locally. There is no camera, Photos, or image download in demo mode.
    @MainActor private static func avatar(_ index: Int) -> Data? {
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 240, pixelsHigh: 300,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: image) else { return nil }
        let g = graphics.cgContext
        g.translateBy(x: 0, y: 300)
        g.scaleBy(x: 1, y: -1)
        func color(_ rgb: Int) -> CGColor {
            CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rgb: Int) {
            g.setFillColor(color(rgb))
            g.fillEllipse(in: CGRect(x: x, y: y, width: w, height: h))
        }
        func patch(_ points: [CGPoint], _ rgb: Int) {
            g.setFillColor(color(rgb))
            g.addLines(between: points)
            g.closePath()
            g.fillPath()
        }
        let alternate = !index.isMultiple(of: 2)
        let hair = alternate ? 0x684331 : 0x273449
        let skin = alternate ? 0xE5AB83 : 0xF3BE99
        g.setFillColor(color(alternate ? 0xD8F0EB : 0xDCEAFB))
        g.fill(CGRect(x: 0, y: 0, width: 240, height: 300))
        if index % 3 == 2 { oval(44, 47, 152, 198, hair) }
        oval(4, 226, 232, 181, alternate ? 0x285968 : 0x314F88)
        oval(92, 178, 56, 76, 0xD99876)
        patch([CGPoint(x: 78,y: 231), CGPoint(x: 120,y: 249), CGPoint(x: 162,y: 231),
               CGPoint(x: 120,y: 295)], 0xF8FAFF)
        oval(52, 39, 136, 146, hair)
        for x: CGFloat in [48, 165] { oval(x, 127, 27, 41, 0xE9A783) }
        oval(60, 60, 120, 150, skin)
        oval(57, 44, 114, 41, hair)
        oval(84, 34, 86, 48, hair)
        for x: CGFloat in [94, 146] {
            oval(x - 13, 111, 26, 5, hair)
            oval(x - 5, 126, 10, 13, 0x243044)
            oval(x - 3, 127, 3, 3, 0xFFFFFF)
            if alternate {
                g.setStrokeColor(color(hair))
                g.setLineWidth(3)
                g.strokeEllipse(in: CGRect(x: x - 22, y: 114, width: 44, height: 38))
            }
        }
        if alternate { g.strokeLineSegments(between: [CGPoint(x: 116,y: 132), CGPoint(x: 124,y: 132)]) }
        patch([CGPoint(x: 120,y: 136), CGPoint(x: 112,y: 155), CGPoint(x: 123,y: 155)], 0xC78060)
        g.setStrokeColor(color(0x984F4B))
        g.setLineWidth(4)
        g.setLineCap(.round)
        g.move(to: CGPoint(x: 103, y: 171))
        g.addQuadCurve(to: CGPoint(x: 137, y: 171), control: CGPoint(x: 120, y: 183))
        g.strokePath()
        return image.representation(using: .jpeg, properties: [.compressionFactor: 0.95])
    }
}

/// Reuse the real fields, copy controls, and export panel, but never mount the live chip or unlock flow.
struct MacDemoDocumentSheet: View {
    let account: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var message: L10n.Key?

    var body: some View {
        let saved = model.demoIdentity.saved.contains(account)
        let cert = model.knownSigningCertificates.first { $0.sha1Hex == account }
            ?? model.cards.compactMap(\.certificate).first { $0.sha1Hex == account }
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.text(.identity_details), systemImage: "person.text.rectangle")
                    .font(.title2.weight(.semibold))
                Spacer()
                Label(L10n.text(saved ? .identity_preview_source : .identity_chip),
                      systemImage: saved ? "lock.open.fill" : "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(saved ? Theme.brand : Theme.success)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(saved ? Theme.brandSoft : Theme.successSoft, in: Capsule())
            }
            if model.showsDemoNotice { DemoModeBanner() }
            MacIdentityValues(certificateExpiry: cert?.notAfter, message: $message) {
                model.demoMode ? model.demoIdentity.documents[account] : nil
            }
            if let message {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger)
            }
            Divider()
            HStack {
                Spacer()
                if !saved {
                    Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(L10n.text(.mobile_save_card)) { model.saveDemoIdentity(account) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(!model.canChangeSigningMethod)
                        .accessibilityIdentifier("identity.demo.save")
                } else {
                    Button(L10n.text(.ui_done)) { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width: 632).fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.demoMode) { _, _ in dismiss() }
    }
}
