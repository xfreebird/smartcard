import SwiftUI
import MoldSignKit

/// One physical token occupies one page, even before a signing certificate is chosen.
struct USBTokenFace: View {
    let slot: CardSlot
    let width: CGFloat
    let busy: Bool

    private var scale: CGFloat { width / 400 }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: width * IDCardFace.cornerRatio, style: .continuous)
    }
    private var secondaryInk: Color { Color(rgb: 0xC5DAFF) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2 * scale) {
                    Text(verbatim: "FEITIAN")
                        .font(.system(size: max(10, 12 * scale), weight: .semibold))
                        .tracking(2 * scale).foregroundStyle(secondaryInk)
                    Text(verbatim: "ePass2003")
                        .font(.system(size: 26 * scale, weight: .bold, design: .rounded))
                }
                Spacer(minLength: 0)
                USBKeyIllustration()
                    .frame(width: 138 * scale, height: 48 * scale)
                    .rotationEffect(.degrees(-12))
                    .padding(.trailing, 4 * scale)
            }
            .frame(height: 60 * scale)
            VStack(alignment: .leading, spacing: 5 * scale) {
                if let certificate = slot.certificate {
                    Text(verbatim: certificate.holder)
                        .font(.system(size: 24 * scale, weight: .semibold))
                        .lineLimit(2).minimumScaleFactor(0.74)
                    HStack(spacing: 6 * scale) {
                        Text(L10n.text(.ui_issuer)).foregroundStyle(secondaryInk)
                        Text(verbatim: certificate.issuerName).fontWeight(.medium)
                    }
                    .font(.system(size: max(11, 14 * scale))).lineLimit(1).minimumScaleFactor(0.85)
                } else {
                    HStack(spacing: 10 * scale) {
                        Text(L10n.text(.token_signing_certificates))
                            .font(.system(size: 21 * scale, weight: .semibold))
                            .lineLimit(2)
                        Text(verbatim: String(slot.tokenCertificates.count))
                            .font(.system(size: 15 * scale, weight: .bold, design: .rounded))
                            .frame(width: 26 * scale, height: 26 * scale)
                            .background(.white.opacity(0.17), in: Circle())
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Rectangle().fill(.white.opacity(0.22)).frame(height: 1)
            HStack(spacing: 8 * scale) {
                if let certificate = slot.certificate {
                    Circle().fill(Color(rgb: busy ? 0xFFD16B : 0x65EDBE))
                        .frame(width: 9 * scale, height: 9 * scale)
                    Text(L10n.text(busy ? .ui_signing : .ui_ready_to_sign))
                        .fontWeight(.semibold)
                    Spacer(minLength: 4)
                    // Preserve the entire date when longer translations share a narrow footer.
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: certificate.signingExpiry).fixedSize()
                        HStack(spacing: 5 * scale) {
                            Image(systemName: "calendar")
                            Text(verbatim: certificate.signingExpiryDate)
                        }
                    }
                    .monospacedDigit().foregroundStyle(secondaryInk)
                } else {
                    Image(systemName: "cable.connector")
                    Text(verbatim: slot.reader)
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
        .help(slot.reader)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slot.tokenAccessibilityLabel)
        .accessibilityValue(busy ? L10n.text(.ui_signing) : "")
        .accessibilityIdentifier("signing.token.face")
    }
}

/// Scales as a single drawing so that the USB plug stays legible in the menu bar.
private struct USBKeyIllustration: View {
    var body: some View {
        GeometryReader { geometry in
            let s = geometry.size.width / 138
            HStack(spacing: -4 * s) {
                RoundedRectangle(cornerRadius: 2 * s)
                    .fill(LinearGradient(colors: [Color(rgb: 0xE7EFFC), Color(rgb: 0xA4B4CE), .white,
                                                  Color(rgb: 0xB2C5DD)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 34 * s, height: 34 * s)
                    .overlay {
                        VStack(spacing: 8 * s) {
                            ForEach(0..<2) { _ in
                                Rectangle().fill(Color(rgb: 0x36486A)).frame(width: 7 * s, height: 5 * s)
                            }
                        }
                    }
                HStack(spacing: 0) {
                    Capsule().fill(Color(rgb: 0x65EDBE)).frame(width: 4 * s, height: 15 * s)
                        .shadow(color: .mint, radius: 3 * s)
                    Spacer()
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 23 * s)).foregroundStyle(.white)
                    Spacer()
                    Circle().fill(Color(rgb: 0x10234B)).frame(width: 10 * s, height: 10 * s)
                        .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: s))
                }
                .padding(.horizontal, 13 * s)
                .frame(width: 108 * s, height: 48 * s)
                .background(LinearGradient(colors: [Color(rgb: 0x559CFF), Color(rgb: 0x245DD2), Color(rgb: 0x133783)],
                                           startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 16 * s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
                    .strokeBorder(.white.opacity(0.45), lineWidth: s))
            }
            .shadow(color: .black.opacity(0.3), radius: 4 * s, y: 4 * s)
        }
        .accessibilityHidden(true)
    }
}
