import AppKit

/// Menu-bar glyph with the connection badge (docs/10 §0.2b, UX-11): green while the card can be used, gray otherwise.
/// The badge's shape says where the card is: a dot for a reader on this Mac, a small phone for a paired phone.
///
/// Like most menu-bar extras (GitHub's, for one) the glyph is a solid disc with the symbol cut out of it: the disc is
/// drawn in `labelColor` (resolved at draw time, so it follows light/dark/tinted menu bars) and the `signature` symbol
/// is punched through, so the menu bar shows through it. Only the badge carries color, set off by a clear ring.
enum StatusIcon {
    enum Source { case reader, phone }

    static func image(connected: Bool, source: Source = .reader) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let disc = NSRect(x: 0.5, y: 1, width: 16, height: 16)
            NSColor.labelColor.setFill()
            NSBezierPath(ovalIn: disc).fill()

            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .black)
            if let glyph = NSImage(systemSymbolName: "signature", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                // bold strokes, scaled into the disc with a margin (the symbol image is wider than the disc)
                let width: CGFloat = 12, height = width * glyph.size.height / glyph.size.width
                let rect = NSRect(x: disc.midX - width / 2, y: disc.midY - height / 2, width: width, height: height)
                glyph.draw(in: rect, from: .zero, operation: .destinationOut, fraction: 1)
            }

            let badge: NSBezierPath, ring: NSBezierPath
            switch source {
            case .reader:
                let dot = NSRect(x: 12.5, y: 0.5, width: 7, height: 7)
                badge = NSBezierPath(ovalIn: dot)
                ring = NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5))
            case .phone:
                // An upright handset: the same corner, taller than wide, so it cannot be taken for the dot.
                let body = NSRect(x: 13.5, y: 0, width: 6, height: 10)
                badge = NSBezierPath(roundedRect: body, xRadius: 1.6, yRadius: 1.6)
                ring = NSBezierPath(roundedRect: body.insetBy(dx: -1.5, dy: -1.5), xRadius: 3, yRadius: 3)
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            ring.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            (connected ? NSColor.systemGreen : NSColor.systemGray).setFill()
            badge.fill()
            if source == .phone {
                // The screen: a lighter inset, so the shape reads as a phone and not as a bar.
                NSColor.white.withAlphaComponent(0.55).setFill()
                NSBezierPath(roundedRect: NSRect(x: 14.5, y: 2, width: 4, height: 6.5), xRadius: 0.6, yRadius: 0.6).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
