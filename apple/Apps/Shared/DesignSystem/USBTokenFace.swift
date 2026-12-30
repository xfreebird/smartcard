import SwiftUI

/// Ready-to-display values. The token view has no access to the reader or certificate bytes.
struct USBTokenContent {
    struct Selection {
        let holder: String
        let organization: String?
        let issuerLabel: String
        let issuerName: String
        let expiry: String
        let expiryDate: String
        let status: String
        let busy: Bool
    }

    let brand: String
    let title: String
    /// An unavailable product image uses the neutral USB connector symbol.
    let artwork: String?
    let reader: String
    let certificatesLabel: String
    let count: Int
    let selection: Selection?
    let accessibilityLabel: String
}

/// One physical token occupies one page, even before a signing certificate is chosen.
struct USBTokenFace: View {
    let token: USBTokenContent
    let width: CGFloat
    /// The owning screen supplies the menu, separately from the card's combined
    /// accessibility label. Keep the product artwork clear of its hit target.
    var reservesOptions = false

    // The screens also run inside an isolated test bundle, outside the application.
    private final class Artwork {}
    static let artworkBundle = Bundle(for: Artwork.self)

    private var scale: CGFloat { width / 400 }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: width * IDCardFace.cornerRatio, style: .continuous)
    }
    private var secondaryInk: Color { Color(rgb: 0xC5DAFF) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(verbatim: token.brand)
                        .font(.system(size: max(10, 12 * scale), weight: .semibold))
                        .tracking(2 * scale).foregroundStyle(secondaryInk)
                    Text(verbatim: token.title)
                        .font(.system(size: 24 * scale, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.78)
                }
                // The artwork is tilted past its own frame: keep it clear of the title.
                Spacer(minLength: 18 * scale)
                if let artwork = token.artwork {
                    Image(artwork, bundle: Self.artworkBundle)
                        .resizable().interpolation(.high).antialiased(true).scaledToFit()
                        .frame(width: (reservesOptions ? 108 : 140) * scale)
                        .rotationEffect(.degrees(-10))
                        .shadow(color: .black.opacity(0.32), radius: 4 * scale, y: 4 * scale)
                        .padding(.trailing, 4 * scale)
                } else {
                    Image(systemName: "cable.connector")
                        .font(.system(size: 40 * scale, weight: .medium))
                        .frame(width: 60 * scale, height: 60 * scale)
                        .background(.white.opacity(0.13), in: Circle())
                }
            }
            .padding(.trailing, reservesOptions ? 34 : 0)
            .frame(height: 60 * scale)
            VStack(alignment: .leading, spacing: 5 * scale) {
                if let certificate = token.selection {
                    Text(verbatim: certificate.holder)
                        .font(.system(size: 24 * scale, weight: .semibold))
                        .lineLimit(certificate.organization == nil ? 2 : 1).minimumScaleFactor(0.74)
                    if let organization = certificate.organization {
                        Text(verbatim: organization)
                            .font(.system(size: max(11, 15 * scale), weight: .medium))
                            .lineLimit(2).minimumScaleFactor(0.85)
                    }
                    HStack(spacing: 6 * scale) {
                        Text(verbatim: certificate.issuerLabel).foregroundStyle(secondaryInk)
                        Text(verbatim: certificate.issuerName).fontWeight(.medium)
                    }
                    .font(.system(size: max(11, 14 * scale))).lineLimit(1).minimumScaleFactor(0.85)
                } else {
                    HStack(spacing: 10 * scale) {
                        Text(verbatim: token.certificatesLabel)
                            .font(.system(size: 21 * scale, weight: .semibold))
                            .lineLimit(2)
                        Text(verbatim: String(token.count))
                            .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
                            .frame(width: 26 * scale, height: 26 * scale)
                            .background(.white.opacity(0.17), in: Circle())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
            Group {
                if let certificate = token.selection {
                    // Measure the whole footer before shortening its date label.
                    // The compact variant still keeps every date digit visible.
                    ViewThatFits(in: .horizontal) {
                        footer(certificate, compact: false)
                        footer(certificate, compact: true)
                    }
                } else {
                    HStack(spacing: 8 * scale) {
                        Image(systemName: "cable.connector")
                        Text(verbatim: token.reader)
                    }
                }
            }
            .font(.system(size: max(11, 14 * scale)))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.top, 16 * scale)
        }
        .padding(22 * scale)
        .frame(width: width, height: width / IDCardFace.ratio)
        .foregroundStyle(.white)
        .background {
            LinearGradient(colors: [Color(rgb: 0x142751), Color(rgb: 0x1A4198), Color(rgb: 0x245CD3)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
                .overlay {
                    // Fine concentric lines behind the connector, fading out before the text.
                    Canvas { context, size in
                        for index in 0..<17 {
                            let radius = CGFloat(42 + index * 9) * scale
                            let circle = CGRect(x: size.width * 0.89 - radius, y: size.height * 0.13 - radius,
                                                width: 2 * radius, height: 2 * radius)
                            context.stroke(Path(ellipseIn: circle), with: .color(.white.opacity(0.14)), lineWidth: 0.7)
                        }
                    }
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .topTrailing))
                }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
        .help(token.reader)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(token.accessibilityLabel)
        .accessibilityValue(token.selection?.status ?? "")
        .accessibilityIdentifier("signing.token.face")
    }

    private func footer(_ certificate: USBTokenContent.Selection, compact: Bool) -> some View {
        HStack(spacing: 8 * scale) {
            Circle().fill(Color(rgb: certificate.busy ? 0xFFD16B : 0x65EDBE))
                .frame(width: 9 * scale, height: 9 * scale)
            Text(verbatim: certificate.status)
                .fontWeight(.semibold)
                .lineLimit(1).minimumScaleFactor(0.75)
                .fixedSize(horizontal: !compact, vertical: false)
            Spacer(minLength: 4)
            Group {
                if compact {
                    HStack(spacing: 5 * scale) {
                        Image(systemName: "calendar")
                        Text(verbatim: certificate.expiryDate)
                    }
                } else {
                    Text(verbatim: certificate.expiry)
                }
            }
            .monospacedDigit().foregroundStyle(secondaryInk)
            .fixedSize()
            .layoutPriority(1)
        }
    }
}
