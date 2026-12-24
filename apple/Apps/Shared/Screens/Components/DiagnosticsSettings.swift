import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// Settings → Diagnostics: the log a person can send to the developer, and the report about a device we
/// do not support yet (spec/diagnostics.md). Nothing leaves the device unless the person shares it.
struct DiagnosticsSettings: View {
    @Environment(AppModel.self) private var model
    /// Owned by the settings form, which presents the report (`deviceReportSheet`).
    @Binding var showsReport: Bool
    @State private var enabled = AppDiagnostics.isRecording
    @State private var startFailed = AppDiagnostics.failedToStart
    @State private var hasContent = AppDiagnostics.hasContent
    #if os(macOS)
    @State private var saving = false
    #endif

    var body: some View {
        Section {
            ExperimentalTokenSettings()
            // The switch shows what is so: a log whose file could not be created is off, with the reason below.
            Toggle(L10n.text(.diag_log), isOn: Binding(get: { enabled }, set: { value in
                startFailed = !AppDiagnostics.setEnabled(value)
                refresh(keepingFailure: true)
            })).accessibilityIdentifier("settings.diagnosticLog")
            if startFailed {
                Text(L10n.text(.diag_log_failed)).font(.callout).foregroundStyle(.red)
                    .accessibilityIdentifier("settings.diagnosticLog.failed")
            }
            if hasContent {
                ShareLink(item: AppDiagnostics.file) { Label(L10n.text(.diag_share), systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("settings.diagnosticLog.share")
                #if os(macOS)
                Button { saving = true } label: { Label(L10n.text(.diag_save), systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("settings.diagnosticLog.save")
                    .fileExporter(isPresented: $saving, document: TextFile(data: (try? Data(contentsOf: AppDiagnostics.file)) ?? Data()),
                                  contentType: .plainText, defaultFilename: "esemnbun-diagnostics.jsonl") { _ in }
                #endif
                Button(role: .destructive) {
                    AppDiagnostics.delete()
                    refresh()
                } label: { Label(L10n.text(.diag_delete), systemImage: "trash") }
                    .accessibilityIdentifier("settings.diagnosticLog.delete")
            }
            if !model.demoMode {
                Button { showsReport = true } label: { Label(L10n.text(.diag_probe), systemImage: "doc.text.magnifyingglass") }
                    .accessibilityIdentifier("settings.deviceReport")
            }
        } header: {
            Text(L10n.text(.diag_title))
        } footer: {
            Text(L10n.text(.diag_log_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { refresh() }
    }

    private func refresh(keepingFailure: Bool = false) {
        enabled = AppDiagnostics.isRecording
        hasContent = AppDiagnostics.hasContent
        if !keepingFailure { startFailed = AppDiagnostics.failedToStart }
    }
}

/// The device report, presented by the settings form. On the section, the sheet belonged to each of the
/// section's rows: on an iPhone and an iPad the report closed as soon as it opened.
private struct DeviceReportPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            DeviceReportSheet().environment(model)
                #if os(iOS)
                .appPreferences()
                #endif
        }
    }
}

extension View {
    func deviceReportSheet(isPresented: Binding<Bool>) -> some View {
        modifier(DeviceReportPresenter(isPresented: isPresented))
    }
}

/// A text file handed to the system's save and share sheets.
struct TextFile: FileDocument, Transferable {
    static let readableContentTypes: [UTType] = [.plainText]
    var data: Data
    var name = "esemnbun-device-report.txt"

    init(data: Data, name: String = "esemnbun-device-report.txt") {
        self.data = data
        self.name = name
    }

    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { $0.data }.suggestedFileName { $0.name }
    }
}

/// A retry must retire the old report before another device can answer.
/// Otherwise unplugging the reader can leave a shareable report beside a failure.
@MainActor @Observable
final class DeviceReportSession {
    private(set) var report: String?
    private(set) var failed = false
    private(set) var reading = false

    func read(using model: AppModel) async {
        guard !reading else { return }
        reading = true
        failed = false
        report = nil
        defer { reading = false }
        let result = await model.deviceReport()
        guard !Task.isCancelled else { return }
        report = result
        failed = result == nil
    }
}

/// Reads the device in the reader with read-only commands and shows the report before anything is shared.
struct DeviceReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var session: DeviceReportSession

    init(session: DeviceReportSession? = nil) {
        _session = State(initialValue: session ?? DeviceReportSession())
    }
    #if os(macOS)
    @State private var saving = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L10n.text(.diag_probe_detail)).font(.callout).foregroundStyle(.secondary)
                    Button {
                        Task { await session.read(using: model) }
                    } label: {
                        if session.reading { ProgressView().controlSize(.small) } else { Text(L10n.text(.diag_probe_run)) }
                    }.buttonStyle(.borderedProminent).disabled(session.reading).accessibilityIdentifier("deviceReport.read")
                    if session.failed {
                        Text(L10n.text(.diag_probe_none)).font(.callout).foregroundStyle(.red)
                            .accessibilityIdentifier("deviceReport.failed")
                    }
                    if let report = session.report {
                        Text(verbatim: report).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityIdentifier("deviceReport.text")
                        HStack(spacing: 12) {
                            ShareLink(item: TextFile(data: Data(report.utf8)), preview: SharePreview(L10n.text(.diag_probe_title))) {
                                Label(L10n.text(.diag_probe_share), systemImage: "square.and.arrow.up")
                            }.accessibilityIdentifier("deviceReport.share")
                            #if os(macOS)
                            Button { saving = true } label: { Label(L10n.text(.diag_probe_save), systemImage: "square.and.arrow.down") }
                                .fileExporter(isPresented: $saving, document: TextFile(data: Data(report.utf8)), contentType: .plainText,
                                              defaultFilename: "esemnbun-device-report.txt") { _ in }
                            #endif
                        }
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(L10n.text(.diag_probe_title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.ui_done)) { dismiss() }.accessibilityIdentifier("deviceReport.done")
                }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 520)
        #endif
    }
}
