import CAdwaita
import Foundation
import MoldSignKit

/// "Reason": the standard text, Approved, Endorsed, or the person's own words (at most 80 characters).
/// Two rows for a boxed list or a preferences group; the second is there only for "Other reason…".
/// The stamp editor and Preferences show the same rows. The widgets' signal handlers keep this object alive.
final class SignatureReasonRows {
    let kind: Widget
    let words: Widget
    /// The person chose a reason. Never called for `show`.
    var changed: ((PDFSignatureReason) -> Void)?
    private var updating = false

    /// `standardLabel`: what the first choice writes when it is not "MoldSign signature" (a Romanian card).
    init(_ reason: PDFSignatureReason, standardLabel: String? = nil) {
        kind = comboRow(title: L10n.text(.stamp_reason),
                        labels: [standardLabel ?? L10n.text(.reason_standard), L10n.text(.reason_approved),
                                 L10n.text(.reason_endorsed), L10n.text(.reason_custom)])
        words = adw_entry_row_new()!
        adw_preferences_row_set_title(words.cast(), escapeMarkup(L10n.text(.reason_custom_field)))
        show(reason)
        // notify:: passes the GParamSpec: the one-argument handler form.
        onSignal(kind, "notify::selected") { _ in
            guard !self.updating else { return }
            setVisible(self.words, self.isCustom)
            self.changed?(self.reason)
        }
        onSignal(words, "changed") {
            guard !self.updating else { return }
            let text = self.text
            if text.count > PDFSignatureReason.maximumLength {
                self.updating = true
                gtk_editable_set_text(self.words.opaque, String(text.prefix(PDFSignatureReason.maximumLength)))
                gtk_editable_set_position(self.words.opaque, -1)
                self.updating = false
            }
            if self.isCustom { self.changed?(self.reason) }
        }
    }

    private var isCustom: Bool { adw_combo_row_get_selected(kind.cast()) == 3 }

    private var text: String { String(cString: gtk_editable_get_text(words.opaque)) }

    /// What the rows say now.
    var reason: PDFSignatureReason {
        switch adw_combo_row_get_selected(kind.cast()) {
        case 1: return .approved
        case 2: return .endorsed
        case 3: return .custom(String(text.prefix(PDFSignatureReason.maximumLength)))
        default: return .standard
        }
    }

    /// Shows `reason` without reporting a choice. The person's own words stay in the field while another
    /// reason is chosen, so that coming back to "Other reason…" finds them.
    func show(_ reason: PDFSignatureReason) {
        updating = true
        defer { updating = false }
        var index: UInt32 = 0
        switch reason {
        case .standard: index = 0
        case .approved: index = 1
        case .endorsed: index = 2
        case .custom(let own):
            index = 3
            if own != text { gtk_editable_set_text(words.opaque, own) }
        }
        if adw_combo_row_get_selected(kind.cast()) != index { adw_combo_row_set_selected(kind.cast(), index) }
        setVisible(words, index == 3)
    }

    func setSensitive(_ sensitive: Bool) {
        gtk_widget_set_sensitive(kind, sensitive ? 1 : 0)
        gtk_widget_set_sensitive(words, sensitive ? 1 : 0)
    }
}
