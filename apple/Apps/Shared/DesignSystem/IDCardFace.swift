import ImageIO
import SwiftUI

#if os(macOS)
import AppKit
import Combine

/// A sheet or menu can become key while the main window's controls turn inactive.
/// A nonactivating menu also owns focus while its particular window is visible and key.
@MainActor @Observable
final class IdentityDisplayPrivacy {
    static let shared = IdentityDisplayPrivacy()
    private(set) var isActive = NSApp?.isActive == true
    @ObservationIgnored private weak var menuWindow: NSWindow?
    @ObservationIgnored private var events: AnyCancellable?

    private init() {
        let changes = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                       NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                       NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification]
        events = Publishers.MergeMany(changes.map { NotificationCenter.default.publisher(for: $0) })
            .sink { [weak self] note in
                guard let self else { return }
                if let window = note.object as? NSWindow, window !== self.menuWindow { return }
                self.refresh(closing: note.name == NSWindow.willCloseNotification)
            }
    }

    func trackMenuWindow(_ window: NSWindow?) {
        menuWindow = window
        refresh()
    }

    private func refresh(closing: Bool = false) {
        let active = Self.isFocused(appActive: NSApp?.isActive == true,
                                    menuVisible: !closing && menuWindow?.isVisible == true,
                                    menuKey: menuWindow?.isKeyWindow == true)
        if isActive != active { isActive = active }
    }

    nonisolated static func isFocused(appActive: Bool, menuVisible: Bool, menuKey: Bool) -> Bool {
        appActive || (menuVisible && menuKey)
    }
}
#endif

/// The card starts with certificate data. An optional chip portrait replaces the silhouette
/// for this card only. Every length scales with the card width, from the popover to a phone.
struct IDCardFace: View {
    static let ratio: CGFloat = (1 + sqrt(5)) / 2
    static let cornerRatio: CGFloat = 0.045
    static let ink = Color(rgb: 0x1E2230)
    private static let muted = Color(rgb: 0x5A6070)
    private static let navy = Color(rgb: 0x283A8C)
    private static let burgundy = Color(rgb: 0x9E2A3F)

    let card: IdentityCardContent
    var busy = false
    /// Actual trailing action width, excluding the small gap beside the status.
    var disclosureWidth: CGFloat = 0
    /// In the expanded list: the status strip says the card is the one used for signing.
    var inUse = false
    var savedStatus: String?
    var wrappingWidth: CGFloat? = nil
    var portrait: Data? = nil
    var illustration: CGImage? = nil
    /// Only the unlocked NFC home card opts in to the iOS app switcher.
    var allowsSwitcherPreview = false
    @State private var decodedPortrait: (data: Data, image: CGImage)?
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        Group {
            if let w = wrappingWidth {
                wrappingFace(width: w)
            } else {
                fixedFace
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.black.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2.5)
        .help(card.reader)
    }

    private var fixedFace: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                paper
                countryHeading(w: w)
                    .frame(width: w * 0.32, alignment: .leading)
                    .offset(x: w * 0.045, y: h * 0.055)
                documentHeading(w: w)
                    .frame(width: w * 0.36, alignment: .leading)
                    .offset(x: w * 0.465, y: h * 0.055)
                Chip()
                    .frame(width: w * 0.10, height: w * 0.075)
                    .offset(x: w * 0.855, y: (h - w * 0.075) / 2)
                fields(w: w, h: h)
                let reserved = disclosureWidth > 0 ? disclosureWidth + w * 0.017 : 0
                status(w: w)
                    .frame(width: max(0, w * 0.635 - reserved), alignment: .leading)
                    .offset(x: w * 0.32, y: h * 0.835)
            }
        }
        .aspectRatio(Self.ratio, contentMode: .fit)
    }

    /// Retain the original artwork and field columns. A longer name or status can
    /// increase the height rather than competing with the next field.
    private func wrappingFace(width w: CGFloat) -> some View {
        let h = w / Self.ratio
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: w * 0.10) {
                countryHeading(w: w)
                    .frame(width: w * 0.32, alignment: .leading)
                documentHeading(w: w)
                    .frame(width: w * 0.36, alignment: .leading)
            }
            .padding(.leading, w * 0.045)
            .padding(.top, h * 0.055)
            .padding(.bottom, h * 0.07)

            VStack(alignment: .leading, spacing: h * 0.025) {
                field(card.labels.surname, card.surname, w: w)
                    .frame(width: w * 0.50, alignment: .leading)
                field(card.labels.givenNames, card.givenNames, w: w)
                    .frame(width: w * 0.50, alignment: .leading)
                HStack(alignment: .top, spacing: w * 0.025) {
                    field(card.labels.validUntil, card.validUntil, w: w)
                        .frame(width: w * 0.32, alignment: .leading)
                    field(card.labels.issuer, card.issuer, w: w)
                        .frame(width: w * 0.29, alignment: .leading)
                }
                status(w: w)
                    .padding(.top, h * 0.015)
            }
            .frame(width: w * 0.635, alignment: .leading)
            .padding(.leading, w * 0.32)
            .padding(.bottom, h * 0.06)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: w, alignment: .leading)
        .frame(minHeight: h)
        .background { paper }
        .overlay(alignment: .topTrailing) {
            Chip()
                .frame(width: w * 0.10, height: w * 0.075)
                .padding(.trailing, w * 0.045)
                .padding(.top, h * 0.38)
        }
    }

    private var shape: some InsettableShape {
        GeometryShape(cornerRatio: Self.cornerRatio)
    }

    // MARK: Text

    private func countryHeading(w: CGFloat) -> some View {
        heading(card.isRomanian ? "ROMÂNIA" : "REPUBLICA MOLDOVA",
                card.isRomanian ? "ROMANIA" : "REPUBLIC OF MOLDOVA",
                color: card.isRomanian ? .white : Self.navy, w: w)
    }

    private func documentHeading(w: CGFloat) -> some View {
        heading(card.isRomanian ? "CARTE ELECTRONICĂ" : "CARTE DE IDENTITATE",
                card.isRomanian ? "ELECTRONIC ID" : "IDENTITY CARD",
                color: card.isRomanian ? .white : Self.burgundy, w: w)
    }

    private func heading(_ first: String, _ second: String, color: Color, w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: w * 0.004) {
            Text(verbatim: first).font(.system(size: w * 0.034, weight: .bold)).tracking(w * 0.0012)
            Rectangle().frame(height: 0.6).opacity(0.55)
            Text(verbatim: second).font(.system(size: w * 0.025, weight: .medium))
            Rectangle().frame(height: 0.6).opacity(0.55)
        }
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder private func fields(w: CGFloat, h: CGFloat) -> some View {
        let nameWidth = w * 0.50
        field(card.labels.surname, card.surname, w: w)
            .frame(width: nameWidth, alignment: .leading)
            .offset(x: w * 0.32, y: h * 0.29)
        field(card.labels.givenNames, card.givenNames, w: w)
            .frame(width: nameWidth, alignment: .leading)
            .offset(x: w * 0.32, y: h * 0.46)
        field(card.labels.validUntil, card.validUntil, w: w)
            .frame(width: w * 0.32, alignment: .leading)
            .offset(x: w * 0.32, y: h * 0.63)
        field(card.labels.issuer, card.issuer, w: w)
            .frame(width: w * 0.29, alignment: .leading)
            .offset(x: w * 0.665, y: h * 0.63)
    }

    private func field(_ label: String, _ value: String?, w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: w * 0.004) {
            Text(verbatim: label)
                .font(.system(size: w * 0.026))
                .italic()
                .foregroundStyle(Self.muted)
            Text(verbatim: (value?.isEmpty == false ? value! : "—").uppercased())
                .font(.system(size: w * 0.047, weight: .semibold))
                .foregroundStyle(Self.ink)
                .redacted(reason: value == nil ? .placeholder : [])
        }
        .lineLimit(wrappingWidth == nil ? 1 : nil)
        .minimumScaleFactor(wrappingWidth == nil ? 0.55 : 1)
        .fixedSize(horizontal: false, vertical: wrappingWidth != nil)
    }

    private func status(w: CGFloat) -> some View {
        let (text, color, isProblem) = statusLine
        let checked = inUse && !isProblem && !busy && card.hasIdentity
        return HStack(spacing: w * 0.015) {
            if savedStatus != nil {
                Image(systemName: "lock.fill")
                    .font(.system(size: w * 0.036, weight: .semibold))
                    .foregroundStyle(Self.muted)
            } else if checked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: w * 0.036, weight: .semibold))
                    .foregroundStyle(Color(rgb: 0x2350D8))
            } else {
                Circle().fill(color).frame(width: w * 0.024, height: w * 0.024)
            }
            Text(savedStatus ?? (checked ? card.labels.selected : text))
                .foregroundStyle(isProblem ? color : checked ? Color(rgb: 0x2350D8) : Self.ink)
                .font(.system(size: w * 0.033, weight: .medium))
                .minimumScaleFactor(disclosureWidth > 0 ? 0.72 : 1)
                .lineLimit(wrappingWidth == nil ? 1 : nil)
                .fixedSize(horizontal: false, vertical: wrappingWidth != nil)
        }
    }

    private var statusLine: (String, Color, Bool) {
        if let problem = card.problem { return (problem, Color(rgb: 0xC62828), true) }
        if !card.hasIdentity { return (card.labels.reading, Color(rgb: 0xD08A00), false) }
        if busy { return (card.labels.signing, Color(rgb: 0x2350D8), false) }
        return (card.labels.ready, Color(rgb: 0x1E9E55), false)
    }

    // MARK: Drawing

    private var paper: some View {
        // A reader slot survives a card swap. Never draw the previous thumbnail during the next decode.
        // SwiftUI sets the privacy reason during a switcher snapshot even for a
        // non-sensitive Canvas. Only the NFC home preview permits that reason.
        let visible = redactionReasons.isEmpty || (allowsSwitcherPreview && redactionReasons == .privacy)
        let decoded = decodedPortrait?.data == portrait ? decodedPortrait?.image : nil
        let image = visible ? (portrait == nil ? illustration : decoded) : nil
        return Canvas { context, size in
            if card.isRomanian { Self.drawRomanianPaper(context, size, image: image) }
            else { Self.drawPaper(context, size, hueShift: card.hueShift, image: image) }
        }
        .privacySensitive(portrait != nil && !allowsSwitcherPreview)
        .task(id: portrait) {
            decodedPortrait = nil
            guard let portrait, !Task.isCancelled else { return }
            let thumbnail = await Task.detached(priority: .userInitiated) { Self.thumbnail(portrait) }.value
            guard let thumbnail, !Task.isCancelled else { return }
            decodedPortrait = (portrait, thumbnail)
        }
        .onDisappear { decodedPortrait = nil }
    }

    nonisolated static func thumbnail(_ bytes: Data) -> CGImage? {
        guard !bytes.isEmpty, bytes.count <= 2 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, type == "public.jpeg" || type == "public.jpeg-2000",
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = info[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
              width * height <= 8_000_000 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              (1...512).contains(image.width), (1...512).contains(image.height) else { return nil }
        return image
    }

    private static func drawPaper(_ context: GraphicsContext, _ size: CGSize, hueShift: Double, image: CGImage?) {
        let w = size.width, h = size.height
        let line = max(0.5, w / 520)
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [Color(rgb: 0xF4EAF0), Color(rgb: 0xECEFF7), Color(rgb: 0xF6F0E1)]),
                                           startPoint: .zero, endPoint: CGPoint(x: w, y: h)))

        // guilloche: two families of sine waves woven across the card
        let rose = Color(hue: (317 + hueShift) / 360, saturation: 0.32, brightness: 0.74)
        let blue = Color(hue: (222 + hueShift) / 360, saturation: 0.34, brightness: 0.84)
        for family in 0..<2 {
            for i in 0..<12 {
                var wave = Path()
                let base = h * (0.03 + CGFloat(i) * 0.085)
                let amplitude = h * (family == 0 ? 0.04 : 0.03)
                let period = w * (family == 0 ? 0.55 : 0.8)
                let phase = CGFloat(i) * 0.35 + (family == 0 ? 0 : .pi)
                for x in stride(from: CGFloat(0), through: w, by: 2) {
                    let point = CGPoint(x: x, y: base + amplitude * sin(2 * .pi * x / period + phase))
                    if x == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                }
                context.stroke(wave, with: .color((i.isMultiple(of: 2) ? rose : blue).opacity(family == 0 ? 0.35 : 0.22)),
                               lineWidth: line)
            }
        }

        // rosette behind the fields
        let center = CGPoint(x: w * 0.78, y: h * 0.62)
        let petal = Path(ellipseIn: CGRect(x: -w * 0.22, y: -w * 0.075, width: w * 0.44, height: w * 0.15))
        for k in 0..<8 {
            let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: CGFloat(k) * .pi / 8)
            context.stroke(petal.applying(transform), with: .color(Color(rgb: 0xC9B48A).opacity(0.3)), lineWidth: line)
        }

        // neutral shield between the headings (never the state coat of arms)
        let s = CGRect(x: w * 0.394, y: h * 0.06, width: w * 0.05, height: w * 0.06)
        var shield = Path()
        shield.move(to: CGPoint(x: s.minX, y: s.minY))
        shield.addLine(to: CGPoint(x: s.maxX, y: s.minY))
        shield.addLine(to: CGPoint(x: s.maxX, y: s.minY + s.height * 0.5))
        shield.addQuadCurve(to: CGPoint(x: s.midX, y: s.maxY), control: CGPoint(x: s.maxX, y: s.minY + s.height * 0.86))
        shield.addQuadCurve(to: CGPoint(x: s.minX, y: s.minY + s.height * 0.5), control: CGPoint(x: s.minX, y: s.minY + s.height * 0.86))
        shield.closeSubpath()
        context.fill(shield, with: .color(Color(rgb: 0xE9D9B4).opacity(0.7)))
        context.stroke(shield, with: .color(Color(rgb: 0x8C6A3A)), lineWidth: max(0.6, w / 400))
        let inner = shield.applying(CGAffineTransform(translationX: s.midX, y: s.midY).scaledBy(x: 0.62, y: 0.62)
            .translatedBy(x: -s.midX, y: -s.midY))
        context.stroke(inner, with: .color(Color(rgb: 0x8C6A3A).opacity(0.6)), lineWidth: line)

        drawPortrait(context, size, image: image)
    }

    private static func drawRomanianPaper(_ context: GraphicsContext, _ size: CGSize, image: CGImage?) {
        let w = size.width, h = size.height
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [Color(rgb: 0xEFF7FA), Color(rgb: 0xD5E7F3)]),
            startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
        for index in 0..<7 {
            let radius = w * (0.15 + 0.045 * CGFloat(index))
            let circle = CGRect(x: w * 0.93 - radius, y: h * 0.77 - radius, width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: circle), with: .color(Color(rgb: 0x4796B7).opacity(0.18)), lineWidth: 0.8)
        }
        context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h * 0.235)), with: .color(Color(rgb: 0x123666)))
        let flag: [UInt32] = [0x1D5DB3, 0xF8D142, 0xD43542]
        for (index, color) in flag.enumerated() {
            let stripe = CGRect(x: w * (0.39 + CGFloat(index) * 0.015), y: h * 0.065, width: w * 0.015, height: h * 0.098)
            context.fill(Path(stripe), with: .color(Color(rgb: color)))
        }
        drawPortrait(context, size, image: image)
    }

    private static func drawPortrait(_ context: GraphicsContext, _ size: CGSize, image: CGImage?) {
        let w = size.width, h = size.height, line = max(0.5, w / 520)
        let photo = CGRect(x: w * 0.045, y: h * 0.30, width: w * 0.20, height: w * 0.20 * 5 / 3)
        let frame = Path(roundedRect: photo, cornerRadius: w * 0.02, style: .continuous)
        context.fill(frame, with: .linearGradient(Gradient(colors: [Color(rgb: 0xD9DCE3), Color(rgb: 0xBFC4CF)]),
                                                  startPoint: CGPoint(x: photo.midX, y: photo.minY),
                                                  endPoint: CGPoint(x: photo.midX, y: photo.maxY)))
        var portrait = context
        portrait.clip(to: frame)
        if let image {
            let scale = max(photo.width / CGFloat(image.width), photo.height / CGFloat(image.height))
            let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
            let bounds = CGRect(x: photo.midX - width / 2, y: photo.midY - height / 2, width: width, height: height)
            portrait.draw(Image(decorative: image, scale: 1), in: bounds)
        } else {
            drawSilhouette(portrait, in: photo)
        }
        context.stroke(frame, with: .color(.black.opacity(0.12)), lineWidth: line)
    }

    private static func drawSilhouette(_ portrait: GraphicsContext, in photo: CGRect) {
        let unit = photo.width
        let headCenterY = photo.minY + photo.height * 0.34
        let head = CGRect(x: photo.midX - unit * 0.23, y: headCenterY - unit * 0.23,
                          width: unit * 0.46, height: unit * 0.46)
        var person = Path(ellipseIn: head)
        let shoulderY = headCenterY + unit * 0.31
        let shoulderBase = shoulderY + unit * 0.36
        var torso = Path()
        torso.move(to: CGPoint(x: photo.midX - unit * 0.46, y: shoulderBase))
        torso.addCurve(to: CGPoint(x: photo.midX, y: shoulderY),
                       control1: CGPoint(x: photo.midX - unit * 0.44, y: shoulderY + unit * 0.11),
                       control2: CGPoint(x: photo.midX - unit * 0.23, y: shoulderY))
        torso.addCurve(to: CGPoint(x: photo.midX + unit * 0.46, y: shoulderBase),
                       control1: CGPoint(x: photo.midX + unit * 0.23, y: shoulderY),
                       control2: CGPoint(x: photo.midX + unit * 0.44, y: shoulderY + unit * 0.11))
        torso.closeSubpath()
        person.addPath(torso)
        portrait.fill(person, with: .color(Color(rgb: 0x8E95A3)))
    }
}

/// Rounded rectangle whose corner radius follows the width (ID-1 corners scale with the card).
private struct GeometryShape: InsettableShape {
    var cornerRatio: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        return Path(roundedRect: r, cornerRadius: rect.width * cornerRatio, style: .continuous)
    }

    func inset(by amount: CGFloat) -> GeometryShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

/// Gold contact chip.
private struct Chip: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            RoundedRectangle(cornerRadius: w * 0.16, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.84, blue: 0.45), Color(red: 0.80, green: 0.62, blue: 0.22)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    Path { p in
                        // Eight regions: three pads on either side and two in the middle.
                        let left = w * 0.32, right = w * 0.68
                        p.move(to: CGPoint(x: left, y: 0)); p.addLine(to: CGPoint(x: left, y: h))
                        p.move(to: CGPoint(x: right, y: 0)); p.addLine(to: CGPoint(x: right, y: h))
                        for y in [CGFloat(1) / 3, CGFloat(2) / 3] {
                            p.move(to: CGPoint(x: 0, y: h * y)); p.addLine(to: CGPoint(x: left, y: h * y))
                            p.move(to: CGPoint(x: right, y: h * y)); p.addLine(to: CGPoint(x: w, y: h * y))
                        }
                        p.move(to: CGPoint(x: left, y: h * 0.5)); p.addLine(to: CGPoint(x: right, y: h * 0.5))
                    }
                    .stroke(Color(red: 0.55, green: 0.40, blue: 0.10).opacity(0.55), lineWidth: 0.8)
                }
        }
        .accessibilityHidden(true)
    }
}
