import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// Shared current-file verification presentation for Verify and saved-document details.
struct VerificationDocumentView: View {
    let url: URL
    let reports: [Validator.Report]
    @Environment(AppModel.self) private var model
    @State private var importingOriginals = false
    @State private var companions: [URL] = []
    @State private var checkedReports: [Validator.Report]?
    @State private var checking = false
    @State private var unavailable = false
    private var displayedReports: [Validator.Report] { checking || unavailable ? [] : (checkedReports ?? reports) }

    var body: some View {
        if model.demoNotices.simulatedResults {
            VStack(alignment: .leading, spacing: 8) {
                Label(url.lastPathComponent, systemImage: "doc.text").font(.headline)
                Text(L10n.text(.demo_verify_success)).font(.headline)
                Text(L10n.text(.demo_verify_description)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 12))
        } else {
            verification
        }
    }

    private var verification: some View {
        VStack(alignment: .leading, spacing: 16) {
            let verdict = Verdict(displayedReports)
            #if os(iOS)
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text(url.lastPathComponent)
                        .font(.headline).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "doc.text.fill").foregroundStyle(Theme.brand)
                }
                if !checking && !unavailable {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: verdict.symbol)
                            .font(.title2).foregroundStyle(verdict.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verdict.title).font(.headline).foregroundStyle(verdict.tint)
                            Text(verdict.subtitle).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(verdict.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityElement(children: .combine)
                }
            }
            #else
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: verdict.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(verdict.tint)
                    .accessibilityLabel(verdict.title)
                VStack(alignment: .leading, spacing: 4) {
                    Text(url.lastPathComponent)
                        .font(.headline).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verdict.title).font(.subheadline.weight(.medium))
                    Text(verdict.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            #endif
            if url.pathExtension.lowercased() == "xml" {
                if !displayedReports.flatMap(\.missingDetachedReferences).isEmpty {
                    Text(displayedReports.flatMap(\.missingDetachedReferences).joined(separator: "\n"))
                        .font(.caption).textSelection(.enabled)
                }
                Button { importingOriginals = true } label: {
                    Label(L10n.text(.verify_choose_originals), systemImage: "doc.badge.plus")
                }
                .nativeButtonStyle(.automatic)
                .accessibilityIdentifier("verify.chooseOriginals")
                if checking { ProgressView(L10n.text(.ui_verifying)).accessibilityIdentifier("verify.originalsLoading") }
                if unavailable { Text(L10n.text(.saved_unavailable)).foregroundStyle(.secondary) }
            }
            ForEach(Array(displayedReports.enumerated()), id: \.offset) { index, report in
                #if os(iOS)
                Divider()
                #endif
                FullWidthDisclosure(captureKey: "signature") {
                    VStack(alignment: .leading, spacing: 4) {
                        #if os(iOS)
                        Text(L10n.text(.ui_signature_count, index + 1) + " · " + report.level)
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(L10n.text(.ui_author_value, report.signer)).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        #else
                        Text(L10n.text(.ui_author_value, report.signer)).font(.headline)
                        Text(L10n.text(.ui_signature_count, index + 1)).font(.subheadline)
                        #endif
                        if let idnp = report.signerIDNP { Text(L10n.text(.ui_idnp_value, idnp)) }
                        Text(Validator.readableDate(report.signingTime)).foregroundStyle(.secondary)
                    }
                } content: {
                    SignatureSection(report: report, index: index + 1)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(iOS)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.09)))
        #else
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
        #endif
        .fileImporter(isPresented: $importingOriginals, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                // Start a fresh task identity even if the same originals are selected again.
                companions = urls
                selectionGeneration = UUID()
                checking = true
                unavailable = false
                checkedReports = nil
            }
        }
        .task(id: selectionGeneration) {
            guard !companions.isEmpty else { return }
            let generation = selectionGeneration
            do {
                let result = try await model.inspectDocument(url, companions: companions)
                guard !Task.isCancelled, selectionGeneration == generation else { return }
                checkedReports = result
                checking = false
            } catch {
                guard !Task.isCancelled, selectionGeneration == generation else { return }
                unavailable = true
                checking = false
            }
        }
    }
    @State private var selectionGeneration = UUID()
}
