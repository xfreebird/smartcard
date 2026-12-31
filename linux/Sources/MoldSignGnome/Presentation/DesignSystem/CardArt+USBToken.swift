import CAdwaita
import Foundation

extension CardArt {
    enum USBToken {
        case ePass2003, safeNet, cryptoMate64

        var brand: String {
            switch self {
            case .ePass2003: return "FEITIAN"
            case .safeNet: return "THALES"
            case .cryptoMate64: return "ACS"
            }
        }
        var title: String {
            switch self {
            case .ePass2003: return "ePass2003"
            case .safeNet: return "SafeNet eToken"
            case .cryptoMate64: return "CryptoMate64"
            }
        }

        /// One immutable surface per illustration, loaded lazily on the GTK thread.
        private static let ePassImage = loadKey("epass2003.png")
        private static let safeNetImage = loadKey("safenet.png")
        var illustration: OpaquePointer? {
            switch self {
            case .ePass2003: return Self.ePassImage
            case .safeNet: return Self.safeNetImage
            case .cryptoMate64: return nil
            }
        }
    }

    private static func loadKey(_ file: String) -> OpaquePointer? {
        let prefix = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let installed = prefix?.appendingPathComponent("share/moldsign/" + file)
        var source = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { source.deleteLastPathComponent() }
        let checkout = source.appendingPathComponent("design/usb-token/" + file)
        for url in [installed, checkout].compactMap({ $0 }) {
            guard let image = cairo_image_surface_create_from_png(url.path) else { continue }
            if cairo_surface_status(image) == CAIRO_STATUS_SUCCESS { return image }
            cairo_surface_destroy(image)
        }
        return nil
    }

    /// Neutral USB glyph for a token without a model-specific illustration.
    private static func drawUSBGlyph(_ cr: OpaquePointer) {
        cairo_set_source_rgba(cr, 1, 1, 1, 0.72)
        roundedRect(cr, -54, -15, 29, 30, 2)
        cairo_fill(cr)
        cairo_set_source_rgb(cr, 0.12, 0.28, 0.64)
        cairo_rectangle(cr, -46, -9, 6, 5)
        cairo_rectangle(cr, -46, 4, 6, 5)
        cairo_fill(cr)
        cairo_set_source_rgba(cr, 1, 1, 1, 0.94)
        roundedRect(cr, -26, -20, 80, 40, 9)
        cairo_fill(cr)

        cairo_set_source_rgb(cr, 0.12, 0.28, 0.64)
        cairo_set_line_width(cr, 2.6)
        cairo_move_to(cr, -4, 0); cairo_line_to(cr, 30, 0)
        cairo_move_to(cr, 3, 0); cairo_line_to(cr, 11, -9); cairo_line_to(cr, 17, -9)
        cairo_move_to(cr, 11, 0); cairo_line_to(cr, 19, 9); cairo_line_to(cr, 25, 9)
        cairo_stroke(cr)
        cairo_arc(cr, -4, 0, 4.4, 0, 2 * .pi)
        cairo_new_sub_path(cr)
        cairo_arc(cr, 17, -9, 3, 0, 2 * .pi)
        cairo_rectangle(cr, 22, 6, 6, 6)
        cairo_move_to(cr, 29, -4); cairo_line_to(cr, 36, 0); cairo_line_to(cr, 29, 4)
        cairo_fill(cr)
    }

    /// Where the product name ends at the latest and the picture lies, turned corners included. The picture keeps
    /// clear of the 32-point options button in the corner, the name keeps clear of the picture.
    static func tokenHeading(width w: Double, token: USBToken) -> (titleEnd: Double, art: ClosedRange<Double>, artWidth: Double) {
        let artWidth = (w < Double(large.width) ? 0.25 : 0.28) * w
        var ratio = 40.0 / 108
        if let key = token.illustration {
            ratio = Double(cairo_image_surface_get_height(key)) / Double(max(1, cairo_image_surface_get_width(key)))
        }
        let half = artWidth / 2 * (cos(.pi / 18) + ratio * sin(.pi / 18))
        let center = w - w * 0.055 - 40 - half
        return (center - half - 0.05 * w, (center - half)...(center + half), artWidth)
    }

    static func drawUSBToken(_ cr: OpaquePointer, width w: Double, height h: Double, token: USBToken,
                             face: Face, font: OpaquePointer?) {
        let inset = w * 0.055, usable = w - 2 * inset
        let heading = tokenHeading(width: w, token: token)
        let pale = RGB(0xC5DAFF)
        cairo_save(cr)
        defer { cairo_restore(cr) }
        roundedRect(cr, 0, 0, w, h, w * 0.045)
        cairo_clip(cr)

        let background = cairo_pattern_create_linear(0, h, w, 0)
        for (position, color) in [(0.0, RGB(0x142751)), (0.55, RGB(0x1A4198)), (1.0, RGB(0x245CD3))] {
            cairo_pattern_add_color_stop_rgb(background, position, color.r, color.g, color.b)
        }
        cairo_set_source(cr, background)
        cairo_paint(cr)
        cairo_pattern_destroy(background)

        let rings = cairo_pattern_create_linear(0.48 * w, 0.55 * h, w, 0)
        cairo_pattern_add_color_stop_rgba(rings, 0, 1, 1, 1, 0)
        cairo_pattern_add_color_stop_rgba(rings, 1, 1, 1, 1, 0.17)
        cairo_set_source(cr, rings)
        cairo_set_line_width(cr, 0.7)
        for index in 0..<17 {
            cairo_new_sub_path(cr)
            cairo_arc(cr, 0.89 * w, 0.13 * h, Double(42 + 9 * index) * w / 400, 0, 2 * .pi)
        }
        cairo_stroke(cr)
        cairo_pattern_destroy(rings)
        roundedRect(cr, 0.5, 0.5, w - 1, h - 1, 0.045 * w - 0.5)
        cairo_set_source_rgba(cr, 1, 1, 1, 0.18)
        cairo_set_line_width(cr, 1)
        cairo_stroke(cr)

        text(cr, token.brand, x: inset, y: h * 0.107, size: max(10, w * 0.03), weight: PANGO_WEIGHT_SEMIBOLD,
             color: pale, letterSpacing: 0.005 * w, font: font)
        // Fit the measured layout as a whole. At a new font size, rounded glyph
        // widths can otherwise make the last letters of “SafeNet eToken” disappear.
        if let title = layout(cr, token.title, size: w * 0.066, weight: PANGO_WEIGHT_BOLD,
                              letterSpacing: 0, maxWidth: nil, font: font) {
            defer { g_object_unref(title.raw) }
            var width: Int32 = 0
            pango_layout_get_pixel_size(title, &width, nil)
            let scale = min(1, (heading.titleEnd - inset) / max(1, Double(width)))
            cairo_save(cr)
            cairo_translate(cr, inset, h * 0.178)
            cairo_scale(cr, scale, scale)
            cairo_set_source_rgb(cr, 1, 1, 1)
            cairo_move_to(cr, 0, 0)
            pango_cairo_show_layout(cr, title)
            cairo_restore(cr)
        }
        cairo_save(cr)
        let artworkWidth = heading.artWidth
        cairo_translate(cr, (heading.art.lowerBound + heading.art.upperBound) / 2, h * 0.25)
        cairo_rotate(cr, -.pi / 18)
        if let key = token.illustration {
            let width = Double(cairo_image_surface_get_width(key)), height = Double(cairo_image_surface_get_height(key))
            let scale = artworkWidth / width
            cairo_scale(cr, scale, scale)
            cairo_set_source_surface(cr, key, -width / 2, -height / 2)
            cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BEST)
            cairo_paint(cr)
        } else {
            cairo_scale(cr, artworkWidth / 108, artworkWidth / 108)
            drawUSBGlyph(cr)
        }
        cairo_restore(cr)

        let middle = h * 0.554
        if let holder = face.tokenHolder {
            // Leave space for two lines of a long name, with the issuer directly below.
            let issuerSize = max(11, w * 0.035)
            let issuer = L10n.text(.ui_issuer_2)
            let issuerHeight = measure(cr, issuer, size: issuerSize, weight: PANGO_WEIGHT_NORMAL, font: font).h
            let natural = measure(cr, holder, size: w * 0.06, weight: PANGO_WEIGHT_SEMIBOLD, font: font).w
            let nameSize = w * 0.06 * max(0.76, min(1, usable / max(1, natural)))
            if let name = layout(cr, holder, size: nameSize, weight: PANGO_WEIGHT_SEMIBOLD,
                                 letterSpacing: 0, maxWidth: usable, font: font) {
                defer { g_object_unref(name.raw) }
                pango_layout_set_wrap(name, PANGO_WRAP_WORD_CHAR)
                // Pango's negative limit applies to each paragraph. Give a lone
                // holder two lines, or reserve one each for holder and organization.
                pango_layout_set_height(name, holder.contains("\n") ? -1 : -2)
                var nameHeight: Int32 = 0
                pango_layout_get_pixel_size(name, nil, &nameHeight)
                let gap = w * 0.011
                let y = middle - (Double(nameHeight) + gap + issuerHeight) / 2
                cairo_set_source_rgb(cr, 1, 1, 1)
                cairo_move_to(cr, inset, y)
                pango_cairo_show_layout(cr, name)
                let issuerY = y + Double(nameHeight) + gap
                let label = text(cr, issuer, x: inset, y: issuerY, size: issuerSize, weight: PANGO_WEIGHT_NORMAL,
                                 color: pale, font: font)
                let valueX = inset + label.w + 0.015 * w
                text(cr, face.issuer ?? "—", x: valueX, y: issuerY, size: issuerSize, weight: PANGO_WEIGHT_MEDIUM,
                     color: .white, maxWidth: w - inset - valueX, font: font)
            }
        } else {
            let caption = L10n.text(.token_signing_certificates)
            let radius = w * 0.034, gap = w * 0.024
            let room = usable - 2 * radius - gap
            let desired = w * 0.0525
            let natural = measure(cr, caption, size: desired, weight: PANGO_WEIGHT_SEMIBOLD, font: font)
            let size = desired * min(1, room / max(1, natural.w))
            let bounds = measure(cr, caption, size: size, weight: PANGO_WEIGHT_SEMIBOLD, font: font)
            text(cr, caption, x: inset, y: middle - bounds.h / 2, size: size, weight: PANGO_WEIGHT_SEMIBOLD,
                 color: .white, maxWidth: room, font: font)
            let badgeX = inset + min(bounds.w, room) + gap + radius
            cairo_set_source_rgba(cr, 1, 1, 1, 0.17)
            cairo_arc(cr, badgeX, middle, radius, 0, 2 * .pi)
            cairo_fill(cr)
            let count = String(face.tokenCertificateCount)
            let badgeSize = w * 0.0375
            let digits = measure(cr, count, size: badgeSize, weight: PANGO_WEIGHT_BOLD, font: font)
            text(cr, count, x: badgeX - digits.w / 2, y: middle - digits.h / 2, size: badgeSize,
                 weight: PANGO_WEIGHT_BOLD, color: .white, font: font)
        }

        cairo_set_source_rgba(cr, 1, 1, 1, 0.24)
        cairo_move_to(cr, inset, 0.77 * h)
        cairo_line_to(cr, w - inset, 0.77 * h)
        cairo_stroke(cr)
        let centerY = h * 0.877
        let size = max(11, w * 0.035)
        let dot = w * 0.0115, padding = w * 0.02
        let start = inset + 2 * dot + padding
        if face.state == .chooseCertificate {
            cairo_set_source_rgb(cr, 1, 1, 1)
            roundedRect(cr, inset, centerY - 4, 5, 7, 1)
            cairo_rectangle(cr, inset + 1, centerY - 7, 3, 2)
            cairo_rectangle(cr, inset + 2, centerY + 3, 1, 4)
            cairo_fill(cr)
            let line = measure(cr, face.reader, size: size, weight: PANGO_WEIGHT_NORMAL, font: font)
            text(cr, face.reader, x: start, y: centerY - line.h / 2, size: size, weight: PANGO_WEIGHT_NORMAL,
                 color: .white, maxWidth: w - inset - start, font: font)
            return
        }
        let color: RGB
        let status: String
        switch face.state {
        case .busy: (color, status) = (RGB(0xFFD16B), L10n.text(.ui_signing))
        case .changingPIN: (color, status) = (RGB(0xFFD16B), L10n.text(.ui_changing_pin))
        case .reading: (color, status) = (RGB(0xFFD16B), L10n.text(.ui_reading_the_card))
        case .problem(let message): (color, status) = (RGB(0xFFB8B8), message)
        case .away(let message): (color, status) = (pale, message)
        case .saved: (color, status) = (pale, L10n.text(.linux_wallet_saved))
        default: (color, status) = (RGB(0x65EDBE), L10n.text(.ui_ready_to_sign))
        }
        let natural = measure(cr, status, size: size, weight: PANGO_WEIGHT_SEMIBOLD, font: font)
        var room = w - inset - start
        var statusCenter = centerY
        if let until = face.validUntil {
            let full = L10n.text(.ui_valid_until) + " " + until
            let width = measure(cr, full, size: size, weight: PANGO_WEIGHT_NORMAL, font: font).w
            let expiry = width + natural.w + padding <= room ? full : until
            let bounds = measure(cr, expiry, size: size, weight: PANGO_WEIGHT_NORMAL, font: font)
            // Keep both pieces readable when a locale or a narrow wallet needs
            // more room. Never reduce the status to tiny text to retain one row.
            let stacked = bounds.w + natural.w + padding > room
            statusCenter = stacked ? h * 0.83 : centerY
            let expiryCenter = stacked ? h * 0.94 : centerY
            text(cr, expiry, x: w - inset - bounds.w, y: expiryCenter - bounds.h / 2, size: size,
                 weight: PANGO_WEIGHT_NORMAL, color: pale, font: font)
            if !stacked { room -= bounds.w + padding }
        }
        cairo_set_source_rgb(cr, color.r, color.g, color.b)
        cairo_arc(cr, inset + dot, statusCenter, dot, 0, 2 * .pi)
        cairo_fill(cr)
        text(cr, status, x: start, y: statusCenter - natural.h / 2, size: size, weight: PANGO_WEIGHT_SEMIBOLD,
             color: .white, maxWidth: room, font: font)
    }
}
