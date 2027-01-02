import SwiftUI
import UniformTypeIdentifiers

/// Both sources use the same bounded local OCR as the card scanner. A scan only fills the editable field.
struct DesktopCANEntry: View {
    @Binding var can: String
    @Binding var busy: Bool
    let card: IdentityCardContent
    @State private var camera = false
    @State private var choosing = false
    @State private var error: L10n.Key?
    @State private var scan: Task<Void, Never>?
    @State private var scanned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text(.ro_images_hint)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                IDCardFace(card: card)
                    .frame(width: 194, height: 194 / IDCardFace.ratio)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.text(.ro_can)).fontWeight(.medium)
                    TextField(L10n.text(.ro_can), text: $can)
                        .textFieldStyle(.roundedBorder).font(.body.monospacedDigit())
                        .controlSize(.large)
                        .accessibilityIdentifier("roSigning.can")
                    Text(L10n.text(scanned ? .ro_can_compare : .ro_can_hint))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button { camera = true } label: {
                            Label(L10n.text(.identity_camera), systemImage: "camera")
                        }.accessibilityIdentifier("roSigning.scan")
                        Button(L10n.text(.identity_choose)) { choosing = true }
                            .accessibilityIdentifier("roSigning.photo")
                    }.controlSize(.large)
                }
            }
            if scan != nil { ProgressView().controlSize(.small) }
            if let error {
                Label(L10n.text(error), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(scan != nil)
        .sheet(isPresented: $camera) {
            VStack(spacing: 12) {
                IdentityCamera(expectedHolderID: nil, scanningCAN: true, recognized: { _ in },
                               capture: { image in
                    camera = false
                    recognize { try await IdentityDocumentScan.scanCAN(image) }
                }, failed: { key in camera = false; error = key })
                Button(L10n.text(.ui_cancel)) { camera = false }.keyboardShortcut(.cancelAction)
            }.padding(20).frame(width: 460)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.jpeg, .heic, .heif, .png, .tiff]) { result in
            switch result {
            case .success(let url): recognize { try await IdentityDocumentScan.scanCAN(url) }
            case .failure: error = .ro_scan_failed
            }
        }
        .onDisappear { scan?.cancel(); busy = false }
    }

    private func recognize(_ read: @escaping () async throws -> String?) {
        error = nil
        scanned = false
        busy = true
        scan = Task {
            defer { scan = nil; busy = false }
            let code = try? await read()
            guard !Task.isCancelled else { return }
            if let code {
                can = code
                scanned = true
            } else { error = .ro_scan_failed }
        }
    }
}
