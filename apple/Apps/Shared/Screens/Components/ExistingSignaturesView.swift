import SwiftUI
import MoldSignKit

/// Who already signed the PDF that is about to be signed: a person per row, with the company, the time and
/// anything wrong. A row opens the details of that signature.
struct ExistingSignaturesView: View {
    let reports: [Validator.Report]
    let certificate: SigningService.CertificateSummary?
    @State private var showsAll = false
    @State private var details: Details?

    private struct Details: Identifiable {
        let index: Int
        let report: Validator.Report
        var id: Int { index }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.vertical, 8)
            if reports.isEmpty {
                Label(L10n.text(.file_no_signature), systemImage: "seal")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text(L10n.text(.file_signatures_existing))
                    if reports.count > 1 {
                        Text(verbatim: "\(reports.count)").monospacedDigit()
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.primary.opacity(0.07), in: Capsule())
                    }
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                ForEach(ExistingSigner.visible(reports, all: showsAll), id: \.self) { index in
                    row(reports[index], index: index)
                }
                if !showsAll, reports.count > ExistingSigner.shownAtFirst {
                    Button(L10n.text(.file_signatures_all, reports.count)) { showsAll = true }
                        .buttonStyle(.plain).font(.subheadline).foregroundStyle(Theme.brand)
                        .frame(minHeight: rowHeight).contentShape(Rectangle())
                        .accessibilityIdentifier("sign.existing.all")
                }
                if ExistingSigner.includes(certificate, in: reports) {
                    Label(L10n.text(.file_signed_by_you), systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                        .accessibilityIdentifier("sign.existing.you")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $details) { ExistingSignatureDetails(report: $0.report, index: $0.index) }
    }

    private var rowHeight: CGFloat {
        #if os(iOS)
        44
        #else
        30
        #endif
    }

    private func row(_ report: Validator.Report, index: Int) -> some View {
        let state = state(of: report)
        let company = report.organizationLabel
        let time = Validator.readableDate(report.timestampTime ?? report.signingTime)
        return Button { details = Details(index: index, report: report) } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: state.symbol).font(.title3).foregroundStyle(state.tint).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: report.signerName ?? L10n.text(.ui_signature_count, index + 1))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    if let problem = state.problem {
                        Text(verbatim: problem).font(.caption).foregroundStyle(state.tint)
                    }
                    if let company { Text(verbatim: company).font(.caption).foregroundStyle(.secondary) }
                    Text(verbatim: time).font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6).frame(minHeight: rowHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state.problem ?? Verdict([report]).title)
        .accessibilityIdentifier("sign.existing.signer.\(index + 1)")
    }

    private func state(of report: Validator.Report) -> (symbol: String, tint: Color, problem: String?) {
        let verdict = Verdict([report])
        switch report.listStatus {
        case .signed: return ("checkmark.seal.fill", Theme.success, nil)
        case .extended:
            return ("exclamationmark.triangle.fill", Theme.warning,
                    verdict.title + " · " + L10n.text(.file_extended_after_signing))
        case .other: return (verdict.symbol, verdict.tint, verdict.title)
        }
    }
}

/// The same facts as in Verify, for one signature.
private struct ExistingSignatureDetails: View {
    let report: Validator.Report
    let index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let verdict = Verdict([report])
                    VerdictBadge(title: verdict.title, subtitle: verdict.subtitle, symbol: verdict.symbol, tint: verdict.tint)
                    SignatureSection(report: report, index: index)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(L10n.text(.ui_signature_count, index + 1))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.ui_done)) { dismiss() }.accessibilityIdentifier("sign.existing.done")
                }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 520)
        #endif
    }
}
