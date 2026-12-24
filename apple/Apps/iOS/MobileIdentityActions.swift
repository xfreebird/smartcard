import CoreTransferable
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Document and signing certificate details share the same layout and copy behavior.
struct MobileDetailRow: View {
    let key: L10n.Key
    let value: String
    @Binding var copied: L10n.Key?
    var showsCopyButton = true
    var monospaced = false
    var identifierPrefix = "identity.copy"
    @Environment(\.scenePhase) private var phase
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        let label = L10n.text(key)
        let feedback = copied == key
        HStack(spacing: 8) {
            LabeledContent(label) {
                Text(verbatim: displayValue)
                    .font(monospaced ? .callout.monospaced() : .body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text(verbatim: value))
            }
            .labeledContentStyle(MobileFieldLayout())
            .accessibilityElement(children: .combine)
            if showsCopyButton {
                Button {
                    // Keep the value off Universal Clipboard. Let iOS expire just this item.
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: value]], options: [
                        .localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 60)
                    ])
                    copied = key
                    AccessibilityNotification.Announcement(L10n.text(.identity_copied, label)).post()
                } label: {
                    Image(systemName: feedback ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(feedback ? Theme.success : Color.secondary)
                        .nativeButtonIconFrame()
                }
                .nativeButtonStyle(.borderless)
                .buttonBorderShape(.circle)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(phase != .active || !redaction.isEmpty)
                .accessibilityLabel(L10n.text(feedback ? .identity_copied : .identity_copy_value, label))
                .accessibilityIdentifier("\(identifierPrefix).\(key.rawValue)")
            }
        }
        .frame(minHeight: 44)
        .task(id: feedback) {
            guard feedback else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if copied == key { copied = nil }
        }
        .onDisappear { if copied == key { copied = nil } }
    }

    // Avoid a trailing line with just one or two digits. Display breaks are never copied.
    private var displayValue: String {
        if key == .ui_sha_1 && value.count == 40 {
            let groups = stride(from: 0, to: 40, by: 4).map { String(value.dropFirst($0).prefix(4)) }
            return groups.prefix(5).joined(separator: " ") + "\n" + groups.suffix(5).joined(separator: " ")
        }
        if key == .ui_serial_number && value.count > 24 {
            let split = (value.count + 1) / 2
            return String(value.prefix(split)) + "\n" + String(value.dropFirst(split))
        }
        return value
    }
}

/// Short rows share a baseline. Longer values get the full width below their label,
/// with a consistent trailing edge whether or not the copy button is present.
private struct MobileFieldLayout: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                configuration.label.fixedSize()
                Spacer(minLength: 0)
                configuration.content.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                configuration.label
                configuration.content.frame(maxWidth: .infinity, alignment: .trailing)
            }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

struct MobilePhotoExportButton: View {
    let portrait: Data
    @Binding var error: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.redactionReasons) private var redaction
    @State private var choosingDestination = false
    @State private var exportingToFiles = false
    @State private var savingToPhotos = false
    @State private var saved = false

    var body: some View {
        Button {
            saved = false
            choosingDestination = true
        } label: {
            Label(L10n.text(saved ? .identity_exported : .identity_export),
                  systemImage: saved ? "checkmark" : "square.and.arrow.up")
                .foregroundStyle(saved ? Theme.success : Theme.brand)
        }
        .nativeButtonStyle()
        .disabled(exportingToFiles || savingToPhotos || phase != .active || !redaction.isEmpty)
        .accessibilityIdentifier("identity.export")
        .confirmationDialog(L10n.text(.identity_export_title), isPresented: $choosingDestination,
                            titleVisibility: .visible) {
            Button(L10n.text(.identity_export_files)) { exportingToFiles = true }
            Button(L10n.text(.identity_export_photos)) { savingToPhotos = true }
            Button(L10n.text(.ui_cancel), role: .cancel) {}
        }
        .fileExporter(isPresented: $exportingToFiles, item: CardPhoto(portrait: portrait),
                      contentTypes: [.png], defaultFilename: L10n.text(.identity_photo_filename) + ".png") { result in
            switch result {
            case .success:
                didSave()
            case .failure(let failure):
                if (failure as? CocoaError)?.code != .userCancelled {
                    error = L10n.text(.identity_export_error)
                }
            }
        }
        .task(id: savingToPhotos) {
            guard savingToPhotos else { return }
            defer { savingToPhotos = false }
            // The system prompt can briefly make the scene inactive. Closing the viewer
            // or locking the phone cancels this task before it can submit a new copy.
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard !Task.isCancelled else { return }
            guard access == .authorized || access == .limited else {
                error = L10n.text(.identity_export_photos_denied)
                return
            }
            do {
                try await CardPhoto(portrait: portrait).saveToPhotos()
                if !Task.isCancelled { didSave() }
            } catch {
                if !Task.isCancelled { self.error = L10n.text(.identity_export_error) }
            }
        }
        .task(id: saved) {
            guard saved else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            saved = false
        }
    }

    private func didSave() {
        saved = true
        AccessibilityNotification.Announcement(L10n.text(.identity_exported)).post()
    }
}

/// Both destinations receive the full-resolution, metadata-free PNG without a staging file.
private struct CardPhoto: Transferable {
    let portrait: Data

    func saveToPhotos() async throws {
        let png = try IdentityPortraitExport.png(from: portrait)
        try Task.checkCancellation()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { photo in
            try IdentityPortraitExport.png(from: photo.portrait)
        }
    }
}
