import SwiftUI
import AVFoundation
import CoreImage
import Combine

/// The preview and output share a video-only session. Discard every frame except the one
/// requested by Capture. Never use a movie output, the photo library, or a temporary file.
private final class CameraStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "md.esemnbun.card-camera", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    // All mutable state belongs to queue, including delegate delivery.
    private var waiting: (@MainActor (CGImage?) -> Void)?
    private var onReady: (@MainActor (Bool) -> Void)?
    private var stopped = false

    func start(device: AVCaptureDevice, ready: @escaping @MainActor (Bool) -> Void) {
        queue.async { [self] in
            guard !stopped, let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return DispatchQueue.main.async { ready(false) } }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            else if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else { return DispatchQueue.main.async { ready(false) } }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)
            onReady = ready
            session.startRunning()
            if !session.isRunning { fail() }
        }
    }

    func capture(_ receive: @escaping @MainActor (CGImage?) -> Void) {
        queue.async { [self] in
            guard !stopped, session.isRunning, waiting == nil else { return DispatchQueue.main.async { receive(nil) } }
            waiting = receive
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !stopped else { return }
        if let ready = onReady {
            onReady = nil
            DispatchQueue.main.async { ready(true) }
        }
        guard let receive = waiting else { return }
        waiting = nil
        guard let buffer = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferGetWidth(buffer) <= 4096, CVPixelBufferGetHeight(buffer) <= 4096 else {
            return DispatchQueue.main.async { receive(nil) }
        }
        let image = CIImage(cvPixelBuffer: buffer)
        let frame = CIContext(options: [.cacheIntermediates: false]).createCGImage(image, from: image.extent)
        DispatchQueue.main.async { receive(frame) }
    }

    private func fail() {
        if let ready = onReady { DispatchQueue.main.async { ready(false) } }
        onReady = nil
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            waiting = nil
            onReady = nil
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        // Keep the printed characters readable, including on a front-facing camera.
        if let connection = (view.layer as? AVCaptureVideoPreviewLayer)?.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }
}

struct IdentityCamera: View {
    let capture: (CGImage) -> Void
    let failed: (L10n.Key) -> Void
    @State private var devices: [AVCaptureDevice] = []
    @State private var selection = ""
    @State private var stream: CameraStream?
    @State private var ready = false
    @State private var taking = false

    static var available: Bool { AVCaptureDevice.default(for: .video) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text(.identity_camera_intro)).fixedSize(horizontal: false, vertical: true)
            ZStack {
                Color.black
                if let stream {
                    CameraPreview(session: stream.session).id(ObjectIdentifier(stream))
                }
                if ready {
                    RoundedRectangle(cornerRadius: 13).stroke(.white, lineWidth: 2)
                        .frame(width: 380, height: 240)
                        .overlay(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6).stroke(.yellow, lineWidth: 2)
                                .background(.yellow.opacity(0.08)).frame(width: 362, height: 77)
                                .padding(.bottom, 9)
                        }.shadow(radius: 2).accessibilityHidden(true)
                } else {
                    ProgressView().colorScheme(.dark)
                }
            }
            .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 12)).privacySensitive()
            Text(L10n.text(.identity_position)).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                if devices.count > 1 {
                    Picker(L10n.text(.identity_camera_select), selection: $selection) {
                        ForEach(devices, id: \.uniqueID) { device in
                            Text(verbatim: device.localizedName).tag(device.uniqueID)
                        }
                    }.frame(maxWidth: 320).disabled(taking)
                }
                Spacer()
                Button {
                    guard let stream, ready, !taking else { return }
                    taking = true
                    stream.capture { [weak stream] frame in
                        guard let stream, stream === self.stream else { return }
                        stop()
                        if let frame { capture(frame) } else { failed(.identity_camera_failed) }
                    }
                } label: {
                    Label(L10n.text(.identity_capture), systemImage: "camera")
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!ready || taking).accessibilityIdentifier("identity.capture")
            }
        }
        .task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else { return failed(.identity_camera_denied) }
            // The permission prompt can briefly take focus. Never start a camera in the background.
            for _ in 0..<20 where !NSApp.isActive {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard NSApp.isActive else { return failed(.identity_camera_failed) }
            devices = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video,
                position: .unspecified).devices
            guard let device = devices.first else { return failed(.identity_camera_failed) }
            selection = device.uniqueID
        }
        .onChange(of: selection) { _, id in
            stop()
            guard NSApp.isActive, let device = devices.first(where: { $0.uniqueID == id }) else {
                return failed(.identity_camera_failed)
            }
            let next = CameraStream()
            stream = next
            next.start(device: device) { [weak next] success in
                guard let next, next === stream else { return }
                if success { ready = true } else { stop(); failed(.identity_camera_failed) }
            }
        }
        .task(id: selection.isEmpty ? nil : (ready && !taking ? nil : selection)) {
            guard !selection.isEmpty, !ready || taking else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if stream != nil && (!ready || taking) { stop(); failed(.identity_camera_failed) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification).receive(on: DispatchQueue.main)) { event in
            if let device = event.object as? AVCaptureDevice, device.uniqueID == selection {
                stop()
                failed(.identity_camera_failed)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification).receive(on: DispatchQueue.main)) { event in
            if let stream, let session = event.object as? AVCaptureSession, session === stream.session {
                stop()
                failed(.identity_camera_failed)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if stream != nil { stop(); failed(.identity_camera_failed) }
        }
        .onDisappear { stop() }
    }

    private func stop() {
        stream?.stop()
        stream = nil
        ready = false
        taking = false
    }
}
