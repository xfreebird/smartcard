import SwiftUI
import AVFoundation
import MoldSignKit

/// The code is returned to the signing sheet only after the user confirms it.
struct RomanianCANEntry: View {
    @Binding var can: String
    var scannedNumber: String? = nil
    @State private var draft = ""
    @State private var crop: CGImage?
    @State private var scanning = false
    @State private var reviewing = false
    @FocusState private var editing: Bool

    var body: some View {
        Section {
            if !can.isEmpty {
                Button { can = ""; reviewing = true; editing = true } label: {
                    Label(L10n.text(.ro_can_edit), systemImage: "pencil")
                }
            } else if reviewing {
                if let crop {
                    Image(decorative: crop, scale: 1).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
                TextField(L10n.text(.ro_can), text: $draft)
                    .keyboardType(.numberPad).textContentType(.none)
                    .font(.title2.monospacedDigit()).tracking(6)
                    .focused($editing).accessibilityIdentifier("roSigning.can")
                Text(L10n.text(.ro_can_compare)).font(.callout).foregroundStyle(.secondary)
                Button(L10n.text(.ro_can_next)) {
                    guard RomanianCEIProfile.acceptsCAN(draft) else { return }
                    can = draft
                    crop = nil
                    editing = false
                }.disabled(!RomanianCEIProfile.acceptsCAN(draft))
                    .accessibilityIdentifier("roSigning.canConfirm")
            }
            if can.isEmpty {
                Button { editing = false; scanning = true } label: {
                    Label(L10n.text(reviewing ? .ro_can_again : .ro_can_scan), systemImage: "camera")
                }.accessibilityIdentifier("roSigning.scan")
                if !reviewing {
                    Button(L10n.text(.ro_can_manual)) { reviewing = true; editing = true }
                        .accessibilityIdentifier("roSigning.manual")
                }
            }
        } header: {
            Text(L10n.text(reviewing && can.isEmpty ? .ro_can_review : .ro_can))
        } footer: {
            if can.isEmpty { Text(L10n.text(.ro_can_hint)) }
        }
        .onAppear {
            if let scannedNumber, draft.isEmpty && can.isEmpty && !reviewing {
                draft = scannedNumber
                reviewing = true
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            RomanianCANCamera { code, image in
                scanning = false
                reviewing = true
                draft = code
                crop = image
                editing = image == nil
            }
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
                Button(L10n.text(.ro_can_manual)) { complete("", nil) }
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
