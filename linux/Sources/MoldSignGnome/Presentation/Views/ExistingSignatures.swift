import CAdwaita
import Foundation
import MoldSignKit

/// Who already signed the PDF that is about to be signed: a person per row, with the company, the time and
/// anything wrong. A row opens the details of that signature.
func existingSignatures(_ reports: [SignatureReport], certificate: SigningService.CertificateSummary?, all: Bool,
                        showAll: @escaping () -> Void, open: @escaping (Int) -> Void) -> Widget {
    let box = vbox(spacing: 2, [gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!])
    addClasses(box, ["existing-signatures"])
    guard !reports.isEmpty else {
        append(box, label(L10n.text(.file_no_signature), classes: ["dim-label", "caption"], wrap: true))
        return box
    }
    let header = hbox(spacing: 6, [label(L10n.text(.file_signatures_existing), classes: ["dim-label", "caption-heading"])])
    if reports.count > 1 { append(header, label(String(reports.count), classes: ["chip"])) }
    append(box, header)
    for index in ExistingSigner.visible(reports, all: all) {
        append(box, existingSignatureRow(reports[index], index: index) { open(index) })
    }
    if !all, reports.count > ExistingSigner.shownAtFirst {
        let more = button(localized(.file_signatures_all, String(reports.count)), classes: ["flat", "accent"], action: showAll)
        gtk_widget_set_halign(more, GTK_ALIGN_START)
        append(box, more)
    }
    if ExistingSigner.includes(certificate, in: reports) {
        append(box, hbox(spacing: 6, [image("dialog-information-symbolic", classes: ["dim-label"]),
                                      label(L10n.text(.file_signed_by_you), classes: ["dim-label", "caption"], wrap: true)]))
    }
    return box
}

private func existingSignatureRow(_ report: SignatureReport, index: Int, open: @escaping () -> Void) -> Widget {
    let verdict = Verdict([report])
    let named = !report.signer.isEmpty && report.signer != "?"
    let name = named ? report.signer : L10n.text(.ui_signature) + " " + String(index + 1)
    var lines = [name]
    let texts = vbox(spacing: 1, [label(name, classes: ["existing-signer"], wrap: true)])
    if !verdict.isValid {
        let problem = verdict.title + (report.extendedAfterSigning ? " · " + L10n.text(.file_extended_after_signing) : "")
        append(texts, label(problem, classes: ["caption", verdict.styleClass], wrap: true))
        lines.append(problem)
    } else { lines.append(verdict.title) }
    let company = report.certificateDetails["Subject · Organization"]?
        .replacingOccurrences(of: #"\s+[0-9]{13}$"#, with: "", options: .regularExpression)
    let time = Validator.readableDate(report.timestampTime ?? report.signingTime)
    for line in [company, time].compactMap({ $0 }) where !line.isEmpty {
        append(texts, label(line, classes: ["dim-label", "caption"], wrap: true))
        lines.append(line)
    }
    gtk_widget_set_hexpand(texts, 1)
    let row = button("", classes: ["flat", "existing-signature"], action: open)
    gtk_button_set_child(row.cast(), hbox(spacing: 10, [image(verdict.icon, classes: [verdict.styleClass]), texts,
                                                        image("go-next-symbolic", classes: ["dim-label"])]))
    setAccessibleLabel(row, lines.joined(separator: ", "))
    return row
}

/// The same facts as in Verify, for one signature.
func presentSignatureDetails(parent: Widget?, report: SignatureReport, index: Int, file: URL) {
    let verdict = Verdict([report])
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.ui_signature) + " " + String(index + 1))
    adw_dialog_set_content_width(dialog, 560)
    adw_dialog_set_content_height(dialog, 620)
    let content = vbox(spacing: 12, [label(verdict.title, classes: ["title-2", verdict.styleClass], wrap: true),
                                     label(verdict.subtitle, classes: ["dim-label"], wrap: true),
                                     VerifyPage.signatureGroup(report, index: index + 1, file: file)])
    margins(content, 18)
    let toolbar = adw_toolbar_view_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
    adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(content))
    adw_dialog_set_child(dialog, toolbar)
    adw_dialog_present(dialog, parent)
}
