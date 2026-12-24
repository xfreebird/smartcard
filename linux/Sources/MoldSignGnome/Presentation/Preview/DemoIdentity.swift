import CAdwaita
import Foundation
import MoldSignKit

extension DemoMode {
    /// Match the existing fictional certificate order, independent of delayed reader callbacks.
    var identities: [IdentityCards.Preview] {
        snapshot.slots.enumerated().compactMap { index, slot in
            guard let cert = certificates[slot.name], let jpeg = Self.avatar(index),
                  let document = try? IdentityDocument.demo(holder: cert.holder, index: index, jpeg: jpeg)
            else { return nil }
            return IdentityCards.Preview(document: document, certificate: cert)
        }
    }

    /// Flat-colour illustrations with different silhouettes for each demo card.
    /// Cairo and GdkPixbuf run entirely in memory, without a display or camera.
    private static func avatar(_ index: Int) -> Data? {
        guard let surface = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 220, 280) else { return nil }
        defer { cairo_surface_destroy(surface) }
        guard let cr = cairo_create(surface) else { return nil }
        defer { cairo_destroy(cr) }
        func ink(_ rgb: Int) {
            cairo_set_source_rgb(cr, Double(rgb >> 16) / 255, Double(rgb >> 8 & 255) / 255, Double(rgb & 255) / 255)
        }
        func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) {
            cairo_save(cr)
            cairo_translate(cr, cx, cy)
            cairo_scale(cr, rx, ry)
            cairo_arc(cr, 0, 0, 1, 0, 2 * .pi)
            cairo_restore(cr)
            cairo_fill(cr)
        }
        let accent = [0x3654C5, 0x00817D, 0x7E42AC, 0x2C6997][index]
        let hair = [0x242E52, 0x622F48, 0x975233, 0x3F343E][index]
        let skin = [0xF2B98E, 0xF5C3A1, 0xF8C99C, 0xD99570][index]
        ink(0xFFFFFF)
        cairo_paint(cr)
        ink(accent)
        cairo_paint_with_alpha(cr, 0.12)
        ink(hair)
        if index == 1 { ellipse(110, 136, 72, 98) }
        ellipse(110, 96, 61, 68)
        ink(accent)
        ellipse(110, 278, 94, 75)
        ink(skin)
        cairo_rectangle(cr, 90, 173, 40, 38)
        cairo_fill(cr)
        ellipse(110, 210, 20, 15)
        for x in [58.0, 162.0] { ellipse(x, 130, 10, 14) }
        ellipse(110, 125, 51, 66)
        ink(hair)
        ellipse(89, 68, 42, 24)
        ellipse(137, 64, 32, 28)
        for x in [89.0, 131.0] { ellipse(x, 125, 4, 6) }
        cairo_set_line_width(cr, 3)
        cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
        if index == 0 || index == 3 {
            for x in [89.0, 131.0] { cairo_arc(cr, x, 125, 16, 0, 2 * .pi); cairo_stroke(cr) }
            cairo_move_to(cr, 105, 124)
            cairo_line_to(cr, 115, 124)
            cairo_stroke(cr)
        }
        cairo_arc(cr, 110, 144, 19, .pi * 0.26, .pi * 0.74)
        cairo_stroke(cr)
        guard let pixels = gdk_pixbuf_get_from_surface(surface, 0, 0, 220, 280) else { return nil }
        defer { g_object_unref(pixels.raw) }
        var output: UnsafeMutablePointer<CChar>?
        var length: gsize = 0
        guard gdk_pixbuf_save_to_bufferv(pixels, &output, &length, "jpeg", nil, nil, nil) != 0,
              let output else { return nil }
        defer { g_free(output) }
        return Data(bytes: output, count: Int(length))
    }
}
