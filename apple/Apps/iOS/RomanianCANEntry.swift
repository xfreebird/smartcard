import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import MoldSignKit

/// OCR and keyboard input feed the same editable field. Only the parent starts a card read.
struct RomanianCANEntry: View {
    @Binding var can: String
    var scannedNumber: String? = nil
    @State private var scanned = false
    @FocusState private var editing: Bool

    var body: some View {
        Section {
            HStack(spacing: 8) {
                TextField(L10n.text(.ro_can), text: $can)
                    .keyboardType(.numberPad).textContentType(.none)
                    .font(.body.monospacedDigit())
                    .focused($editing)
                    .accessibilityIdentifier("roSigning.can")
                CANSourceMenu(identifier: "roSigning.scan", value: can, prepare: { editing = false }) { code in
                    if let code {
                        can = code
                        scanned = true
                    } else {
                        editing = true
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 8))
        } footer: {
            Text(L10n.text(scanned ? .ro_can_compare : .ro_can_hint))
        }
        .onAppear {
            if let scannedNumber, can.isEmpty {
                can = scannedNumber
                scanned = true
            }
        }
    }
}

/// Both CAN entry points use the same image sources. The picker grants access to one photo only.
struct CANSourceMenu: View {
    let identifier: String
    let value: String
    let prepare: () -> Void
    let finish: (String?) -> Void
    @State private var camera = false
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        Menu {
            Button {
                prepare()
                camera = true
            } label: {
                Label(L10n.text(.identity_camera), systemImage: "camera")
            }
            Button {
                prepare()
                choosing = true
            } label: {
                Label(L10n.text(.identity_choose), systemImage: "photo")
            }
        } label: {
            Group {
                if photo == nil {
                    Image(systemName: "camera").font(.title3)
                } else {
                    ProgressView()
                }
            }.frame(width: 44, height: 44)
        }
        .buttonStyle(.borderless)
        .disabled(photo != nil)
        .accessibilityLabel(L10n.text(.ro_can_scan))
        .accessibilityIdentifier(identifier)
        .fullScreenCover(isPresented: $camera) {
            RomanianCANCamera { code, _ in
                camera = false
                finish(RomanianCEIProfile.acceptsCAN(code) ? code : nil)
            }
        }
        .photosPicker(isPresented: $choosing, selection: $photo, matching: .images, preferredItemEncoding: .current)
        .onChange(of: value) { _, _ in photo = nil }
        .task(id: photo) {
            guard let photo else { return }
            let result = try? await photo.loadTransferable(type: PrintedCAN.self)
            guard !Task.isCancelled, self.photo == photo else { return }
            self.photo = nil
            if let result { finish(result.number) }
            else { failed = true }
        }
        .task(id: photo) {
            guard let photo else { return }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard self.photo == photo else { return }
            self.photo = nil
            failed = true
        }
        .alert(L10n.text(.ro_scan_failed), isPresented: $failed) {
            Button(L10n.text(.ui_done), role: .cancel) {}
        }
    }
}

private struct PrintedCAN: Transferable {
    let number: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { item in
            guard let code = try await IdentityDocumentScan.scanCAN(item.file),
                  RomanianCEIProfile.acceptsCAN(code) else { throw IdentityDocumentScan.Failure.unreadableRows }
            return PrintedCAN(number: code)
        }
    }
}

struct RomanianCANCamera: View {
    let finish: (String, CGImage?) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var granted = false
    @State private var failed = false
    @State private var torch = false
    @State private var completed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if granted && phase == .active && !completed {
                    CardPreview(expectedHolderID: nil, scanCAN: true, torch: torch) { event in
                        guard !completed, phase == .active else { return }
                        switch event {
                        case .can(let code, let image): complete(code, image)
                        case .unavailable: failed = true; granted = false
                        default: break
                        }
                    }
                    .aspectRatio(CardStream.ratio, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 3)
                                .frame(width: proxy.size.width * 0.8, height: proxy.size.height * 0.28)
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                    }
                    .accessibilityHidden(true)
                    if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)?.hasTorch == true {
                        Button { torch.toggle() } label: {
                            Label(L10n.text(.ro_can_torch), systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill")
                        }
                    }
                } else if failed {
                    Text(L10n.text(.identity_camera_failed)).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                Text(L10n.text(.ro_can_frame)).multilineTextAlignment(.center)
                Button { complete("", nil) } label: {
                    Label(L10n.text(.ro_can_manual), systemImage: "keyboard")
                }
                    .buttonStyle(.borderedProminent)
            }
            .padding().navigationTitle(L10n.text(.ro_can_scan))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { completed = true; dismiss() }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active, !completed else { return }
            #if DEBUG && targetEnvironment(simulator)
            if model.identityOffline {
                if ProcessInfo.processInfo.environment["MSIGN_QA_CEI"] == "1" {
                    complete("012345", nil)
                } else { failed = true }
                return
            }
            #endif
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            let allowed = status == .notDetermined ? await AVCaptureDevice.requestAccess(for: .video) : status == .authorized
            guard !Task.isCancelled, !completed else { return }
            granted = allowed
            failed = !allowed
        }
        .onDisappear { completed = true }
    }

    private func complete(_ code: String, _ image: CGImage?) {
        guard !completed else { return }
        completed = true
        finish(code, image)
    }
}
